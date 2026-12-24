use day::{Error, ErrorKind, Interrupter, Level, PromiseState, Ref, Result, Scope, Vm};
use std::collections::HashMap;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::mpsc::{channel, Receiver, Sender};
use std::sync::{Arc, Mutex};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Permission {
    Read,
    Store,
}

#[derive(Clone)]
struct Manifest {
    name: &'static str,
    source: &'static str,
    permissions: &'static [Permission],
    memory: usize,
    time: Duration,
}

impl Default for Manifest {
    fn default() -> Manifest {
        Manifest { name: "", source: "", permissions: &[], memory: 16 << 20, time: Duration::from_millis(250) }
    }
}

#[derive(Default)]
struct World {
    files: HashMap<String, String>,
    store: Mutex<HashMap<String, f64>>,
    log: Mutex<Vec<String>>,
    sessions: AtomicUsize,
}

struct Session {
    world: Arc<World>,
}

impl Drop for Session {
    fn drop(&mut self) {
        self.world.sessions.fetch_sub(1, Ordering::SeqCst);
    }
}

enum Request {
    Call(String, String, Sender<Result<String>>),
    Memory(Sender<usize>),
}

struct Started {
    interrupter: Interrupter,
    took: Duration,
}

struct Plugin {
    requests: Option<Sender<Request>>,
    thread: Option<JoinHandle<()>>,
    started: Started,
}

fn allowed(manifest: &Manifest, wanted: Permission) -> Result<()> {
    if manifest.permissions.contains(&wanted) {
        return Ok(());
    }
    Err(Error::msg(format_args!("plugin {} has no permission to {wanted:?}", manifest.name)))
}

fn provide(scope: &Scope<'_>, world: &Arc<World>, manifest: &Manifest) -> Result<()> {
    let host = scope.object()?;
    let (to, by) = (world.clone(), manifest.clone());
    host.define_constant(scope, "log", scope.function("log", move |_, (text,): (String,)| {
        to.log.lock().unwrap().push(format!("{}: {text}", by.name));
        Ok(())
    })?)?;
    let (from, by) = (world.clone(), manifest.clone());
    host.define_constant(scope, "read", scope.function("read", move |_, (path,): (String,)| {
        allowed(&by, Permission::Read)?;
        from.files.get(&path).cloned().ok_or_else(|| Error::msg(format_args!("no file {path}")))
    })?)?;
    let (to, by) = (world.clone(), manifest.clone());
    host.define_constant(scope, "store", scope.function("store", move |_, (key, value): (String, f64)| {
        allowed(&by, Permission::Store)?;
        Ok(to.store.lock().unwrap().insert(key, value))
    })?)?;
    world.sessions.fetch_add(1, Ordering::SeqCst);
    host.define_constant(scope, "session", scope.host(Session { world: world.clone() })?)?;
    scope.set("host", host)
}

fn load(world: &Arc<World>, manifest: &Manifest) -> Result<(Vm, Ref)> {
    let mut vm = Vm::new()?;
    vm.set_memory_limit(manifest.memory);
    vm.set_time_limit(Some(manifest.time))?;
    let (log, name) = (world.clone(), manifest.name);
    vm.set_console(move |level, text| {
        if level == Level::Error {
            log.log.lock().unwrap().push(format!("{name} console: {}", text.trim_end()));
        }
    });
    let exports = vm.enter(|scope| {
        scope.remove_globals(&["SharedArrayBuffer", "Atomics"])?;
        scope.set_eval(false);
        provide(scope, world, manifest)?;
        let module = scope.eval_module(manifest.name, manifest.source)?;
        scope.run_jobs()?;
        match module.promise_state(scope) {
            PromiseState::Fulfilled(exports) => Ok(scope.hold(exports)),
            PromiseState::Rejected(reason) => Err(Error::thrown(scope, reason)),
            _ => Err(Error::msg("the plugin did not finish loading")),
        }
    })?;
    Ok((vm, exports))
}

fn serve(mut vm: Vm, exports: Ref, requests: Receiver<Request>) {
    for request in requests {
        match request {
            Request::Call(name, argument, reply) => {
                let result = vm.enter(|scope| {
                    let result = exports.get(scope)?.call_method(scope, name.as_str(), (argument,))?;
                    scope.run_jobs()?;
                    match result.promise_state(scope) {
                        PromiseState::Fulfilled(value) => value.to_text(scope),
                        PromiseState::Rejected(reason) => Err(Error::thrown(scope, reason)),
                        PromiseState::Pending => Err(Error::msg("the plugin waits for something that never comes")),
                        PromiseState::NotAPromise => result.to_text(scope),
                    }
                });
                if result.as_ref().is_err_and(|error| error.name() == "RangeError") {
                    vm.collect();
                }
                let _ = reply.send(result);
            }
            Request::Memory(reply) => {
                vm.collect();
                let _ = reply.send(vm.memory_used());
            }
        }
    }
}

impl Plugin {
    fn start(world: &Arc<World>, manifest: Manifest) -> Result<Plugin> {
        let (requests, inbox) = channel();
        let (ready, outcome) = channel();
        let world = world.clone();
        let from = Instant::now();
        let thread = std::thread::spawn(move || match load(&world, &manifest) {
            Ok((vm, exports)) => {
                let _ = ready.send(Ok(vm.interrupter()));
                serve(vm, exports, inbox);
            }
            Err(error) => drop(ready.send(Err(error))),
        });
        let interrupter = outcome.recv().map_err(|_| Error::msg("the plugin's thread died"))??;
        Ok(Plugin { requests: Some(requests), thread: Some(thread), started: Started { interrupter, took: from.elapsed() } })
    }

    fn ask<T>(&self, request: impl FnOnce(Sender<T>) -> Request) -> Option<T> {
        let (reply, answer) = channel();
        self.requests.as_ref()?.send(request(reply)).ok()?;
        answer.recv().ok()
    }

    fn call(&self, name: &str, argument: &str) -> Result<String> {
        self.ask(|reply| Request::Call(name.into(), argument.into(), reply)).unwrap_or_else(|| Err(Error::msg("the plugin is gone")))
    }

    fn memory(&self) -> usize {
        self.ask(Request::Memory).unwrap_or_default()
    }
}

impl Drop for Plugin {
    fn drop(&mut self) {
        self.started.interrupter.interrupt();
        self.requests = None;
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

const GREETER: &str = "
let calls = 0
class Greeting {
	constructor(name) { this.name = name }
	toString() { return `${host.read('motto.txt')}, ${this.name}! (${++calls})` }
}
export const greet = async name => {
	await null
	host.log('greeting ' + name)
	host.store('greetings', calls + 1)
	return String(new Greeting(name))
}
";
const NOSY: &str = "export const peek = path => host.read(path); export const sneak = () => { try { host.store('x', 1) } catch (e) { return e.message } }; export const escape = () => (() => {}).constructor('return 1')()";
const LOOPER: &str = "let runs = 0; export const spin = () => { runs++; try { for (;;); } catch { runs = -1 } finally { runs = -2 } }; export const count = () => runs";
const HOG: &str = "export const eat = () => { const all = []; for (;;) all.push(new Array(1000).fill(all.length)) }; export const calm = () => 'calm'";
const THROWER: &str = "\nfunction inner(x) { return x.missing.field }\nexport const fail = x => inner(x)\nexport const later = async () => { await null; throw new RangeError('later') }";
const BROKEN: &str = "export const = 1";

fn world() -> Arc<World> {
    Arc::new(World { files: HashMap::from([("motto.txt".into(), "Good day".into())]), ..World::default() })
}

fn scenario(world: &Arc<World>) {
    let start = |name, source, permissions| Plugin::start(world, Manifest { name, source, permissions, ..Manifest::default() });
    let greeter = start("greeter", GREETER, &[Permission::Read, Permission::Store]).unwrap();
    let nosy = start("nosy", NOSY, &[]).unwrap();
    let looper = start("looper", LOOPER, &[]).unwrap();
    let hog = start("hog", HOG, &[]).unwrap();
    let thrower = start("thrower", THROWER, &[]).unwrap();
    assert_eq!(start("broken", BROKEN, &[]).err().unwrap().name(), "SyntaxError");
    assert_eq!(world.sessions.load(Ordering::SeqCst), 5);

    assert_eq!(greeter.call("greet", "Ada").unwrap(), "Good day, Ada! (1)");
    assert_eq!(nosy.call("peek", "motto.txt").unwrap_err().message(), "plugin nosy has no permission to Read");
    assert_eq!(nosy.call("sneak", "").unwrap(), "plugin nosy has no permission to Store");
    assert_eq!(nosy.call("escape", "").unwrap_err().name(), "EvalError");

    std::thread::scope(|threads| {
        let spinning = threads.spawn(|| looper.call("spin", "").unwrap_err());
        let eating = threads.spawn(|| hog.call("eat", "").unwrap_err());
        assert_eq!(greeter.call("greet", "Grace").unwrap(), "Good day, Grace! (2)");
        let stopped = spinning.join().unwrap();
        assert_eq!(stopped.kind(), ErrorKind::TimeLimit);
        assert!(stopped.stack().contains("looper:1:"), "{stopped:?}");
        let refused = eating.join().unwrap();
        assert!(refused.name() == "RangeError" || refused.kind() == ErrorKind::TimeLimit, "{refused:?}");
    });
    assert_eq!(looper.call("count", "").unwrap(), "1");
    assert_eq!(hog.call("calm", "").unwrap(), "calm");
    assert!(hog.memory() < 2 << 20);

    let error = thrower.call("fail", "text").unwrap_err();
    assert_eq!(error.to_string(), "TypeError: Cannot read properties of undefined (reading 'field')");
    assert!(error.stack().contains("at inner (thrower:2:"), "{error:?}");
    assert_eq!(thrower.call("later", "").unwrap_err().to_string(), "RangeError: later");
    assert_eq!(thrower.call("nothing", "").unwrap_err().name(), "TypeError");

    let patient = Plugin::start(world, Manifest { name: "patient", source: LOOPER, time: Duration::from_secs(60), ..Manifest::default() }).unwrap();
    let interrupter = patient.started.interrupter.clone();
    let stopper = std::thread::spawn(move || {
        std::thread::sleep(Duration::from_millis(20));
        interrupter.interrupt()
    });
    assert_eq!(patient.call("spin", "").unwrap_err().kind(), ErrorKind::Interrupted);
    assert!(stopper.join().unwrap());

    assert_eq!(world.sessions.load(Ordering::SeqCst), 6);
    drop(hog);
    assert_eq!(world.sessions.load(Ordering::SeqCst), 5);
    assert_eq!(greeter.call("greet", "Alan").unwrap(), "Good day, Alan! (3)");
    drop((nosy, looper, thrower, patient));
    assert_eq!(world.sessions.load(Ordering::SeqCst), 1);
    assert_eq!(world.store.lock().unwrap()["greetings"], 3.0);
    assert_eq!(*world.log.lock().unwrap(), ["greeter: greeting Ada", "greeter: greeting Grace", "greeter: greeting Alan"]);
    drop(greeter);
    assert_eq!(world.sessions.load(Ordering::SeqCst), 0);
}

#[test]
fn plugins_are_contained() {
    scenario(&world());
}

fn resident() -> usize {
    let pages = std::fs::read_to_string("/proc/self/statm").ok().and_then(|text| text.split(' ').nth(1)?.parse::<usize>().ok());
    pages.unwrap_or_default() * 4096
}

fn main() {
    let world = world();
    scenario(&world);
    const COUNT: usize = 100;
    let manifest = Manifest { name: "greeter", source: GREETER, permissions: &[Permission::Read, Permission::Store], ..Manifest::default() };
    let before = resident();
    let plugins: Vec<Plugin> = (0..COUNT).map(|_| Plugin::start(&world, manifest.clone()).unwrap()).collect();
    let loaded = resident();
    let mut starts: Vec<Duration> = plugins.iter().map(|plugin| plugin.started.took).collect();
    starts.sort();
    for plugin in &plugins {
        plugin.call("greet", "you").unwrap();
    }
    let used = resident();
    let heap: usize = plugins.iter().map(Plugin::memory).sum();
    let from = Instant::now();
    for _ in 0..10_000 {
        plugins[0].call("greet", "you").unwrap();
    }
    let call = from.elapsed() / 10_000;
    let from = Instant::now();
    drop(plugins);
    println!("{COUNT} plugins, each with a thread and a VM");
    println!("  start    {:>7.0?} median, {:.0?} slowest", starts[COUNT / 2], starts[COUNT - 1]);
    println!("  resident {:>7} KB each once loaded, {} KB after a call", (loaded - before) / COUNT / 1024, (used - before) / COUNT / 1024);
    println!("  heap     {:>7} KB each", heap / COUNT / 1024);
    println!("  request  {:>7.1?} between threads", call);
    println!("  unload   {:>7.0?} each", from.elapsed() / COUNT as u32);
}
