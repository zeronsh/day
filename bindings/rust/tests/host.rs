#![cfg(not(miri))]

use day::*;
use std::cell::Cell;
use std::collections::HashMap;
use std::future::Future;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::mpsc::{channel, Sender};
use std::sync::{Arc, Mutex};
use std::task::{Context, Poll, Wake};
use std::time::{Duration, Instant};

const PLUGINS: usize = 120;
const THREADS: usize = 4;
const ITEMS: usize = 60;
const FULL: usize = 64 << 20;

const LIBRARY: &str = "
export const scale = 3
export class Shelf {
	#items = new Map
	put(key, n) { this.#items.set(key, { n, cell: new Cell(n) }) }
	remove(key) { return this.#items.delete(key) }
	sum() { let sum = 0; for (const { n, cell } of this.#items.values()) sum += n * scale + cell.value; return sum }
}
";

const PLUGIN: &str = "
import { Shelf, scale } from './shelf.js'
const shelf = new Shelf
let waited = 0
export const put = (key, n) => { shelf.put(key, n); return host.add(n, scale) }
export const remove = key => shelf.remove(key)
export const sum = () => shelf.sum()
export const later = async n => { const got = await host.wait(n); await null; return waited += got }
export const all = async () => { await null; return waited }
export const ask = n => host.ask(n)
export const read = async name => { const { value } = await import(name); return value }
export const digest = seed => {
	const list = Array.from({ length: 60 }, (_, i) => seed * (i + 7) % 1009).sort((a, b) => a - b)
	const text = JSON.stringify(list.map(n => ({ n })))
	const numbers = text.match(/\\d+/g).map(Number), back = JSON.parse(text)
	return numbers.reduce((sum, n, i) => (sum * 31 + n + back[i].n) % 1000003, 0)
}
export const flip = bytes => { const view = new Uint8Array(bytes); view.reverse(); return view.slice(1) }
export const fail = depth => {
	if (depth === 0) throw new RangeError('at the bottom')
	return fail(depth - 1) + 1
}
export const boom = () => { try { host.boom() } finally { waited += 0 } }
export const spin = () => { try { for (;;); } catch { return 1 } finally { for (;;); } }
export const hog = () => { const all = []; for (;;) all.push(new Array(500).fill({}), 'x'.repeat(100) + all.length) }
export const burden = n => {
	const made = []
	for (let i = 0; i < n; i++) made.push({ i, text: `${i}`, cell: new Cell(i), run: () => i })
	return made.reduce((sum, { text, cell, run }) => sum + Number(text) + cell.value + run(), 0)
}
";

struct Random(u64);

impl Random {
    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mixed = (self.0 ^ self.0 >> 30).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        let mixed = (mixed ^ mixed >> 27).wrapping_mul(0x94d0_49bb_1331_11eb);
        mixed ^ mixed >> 31
    }
    fn below(&mut self, most: usize) -> usize {
        (self.next() % most.max(1) as u64) as usize
    }
}

#[derive(Default)]
struct World {
    tokens: AtomicUsize,
    made: AtomicUsize,
    actions: AtomicUsize,
}

struct Token(Arc<World>);

impl Token {
    fn new(world: &Arc<World>) -> Token {
        world.tokens.fetch_add(1, Ordering::Relaxed);
        Token(world.clone())
    }
}

impl Drop for Token {
    fn drop(&mut self) {
        self.0.tokens.fetch_sub(1, Ordering::Relaxed);
    }
}

struct Slot {
    value: Cell<f64>,
    _token: Token,
}

struct Modules;

impl Loader for Modules {
    fn load(&self, name: &str, _: &str) -> Result<Option<String>> {
        if let Some(number) = name.strip_prefix("number/") {
            return Ok(Some(format!("export const value = {number} * 2")));
        }
        Ok((name == "shelf.js").then(|| LIBRARY.into()))
    }
}

type Waiting = Arc<Mutex<Vec<(Resolver, f64)>>>;

struct Plugin {
    vm: Vm,
    exports: Ref,
    waiting: Waiting,
    promises: Vec<Ref>,
    items: HashMap<usize, f64>,
    waited: f64,
    calls: usize,
}

fn settled<'s>(scope: &Scope<'s>, promise: Value<'s>) -> Option<Result<f64>> {
    match promise.promise_state(scope) {
        PromiseState::Fulfilled(value) => Some(value.to(scope)),
        PromiseState::Rejected(reason) => Some(Err(Error::thrown(scope, reason))),
        PromiseState::Pending => None,
        PromiseState::NotAPromise => Some(promise.to(scope)),
    }
}

fn digest(seed: usize) -> f64 {
    let mut list: Vec<usize> = (0..60).map(|i| seed * (i + 7) % 1009).collect();
    list.sort();
    list.iter().fold(0, |sum, n| (sum * 31 + n * 2) % 1_000_003) as f64
}

impl Plugin {
    fn new(world: &Arc<World>, random: &mut Random) -> Result<Plugin> {
        let mut vm = Vm::new()?;
        world.made.fetch_add(1, Ordering::Relaxed);
        vm.set_memory_limit(FULL);
        vm.set_loader(Modules);
        let waiting = Waiting::default();
        let helper = if random.below(8) == 0 { Some(Mutex::new(Vm::new()?)) } else { None };
        let exports = vm.enter(|scope| -> Result<Ref> {
            let host = scope.object()?;
            let token = Token::new(world);
            let add = move |_: &mut Scope<'_>, (a, b): (f64, f64)| {
                let _ = &token;
                Ok(a + b)
            };
            host.set(scope, "add", scope.function("add", add)?)?;
            let list = waiting.clone();
            let wait = move |scope: &mut Scope<'_>, (n,): (f64,)| {
                let (promise, resolver) = scope.promise()?;
                list.lock().unwrap().push((resolver, n));
                Ok(scope.hold(promise))
            };
            host.set(scope, "wait", scope.function("wait", wait)?)?;
            let ask = move |_: &mut Scope<'_>, (n,): (f64,)| match &helper {
                Some(vm) => vm.lock().unwrap().enter(|scope| scope.eval("ask", &format!("/\\d+/.exec('n{n}')[0] * 2"))?.to_number(scope)),
                None => Ok(n * 2.0),
            };
            host.set(scope, "ask", scope.function("ask", ask)?)?;
            host.set(scope, "boom", scope.function("boom", |_, ()| -> Result<()> { std::panic::panic_any(7u8) })?)?;
            scope.set("host", host)?;
            let world = world.clone();
            let class = scope.class::<Slot>("Cell").constructor(move |_, (n,): (f64,)| Ok(Slot { value: Cell::new(n), _token: Token::new(&world) }));
            scope.set("Cell", class.getter("value", |slot, _| Ok(slot.value.get())).finish()?)?;
            let module = scope.eval_module("plugin.js", PLUGIN)?;
            scope.run_jobs()?;
            match module.promise_state(scope) {
                PromiseState::Fulfilled(exports) => Ok(scope.hold(exports)),
                PromiseState::Rejected(reason) => Err(Error::thrown(scope, reason)),
                _ => Err(Error::msg("the plugin does not start")),
            }
        })?;
        Ok(Plugin { vm, exports, waiting, promises: Vec::new(), items: HashMap::new(), waited: 0.0, calls: 0 })
    }

    fn call(&mut self, name: &str, args: &[f64]) -> Result<f64> {
        self.calls += 1;
        let exports = &self.exports;
        self.vm.enter(|scope| {
            let args = args.iter().map(|n| scope.value(*n)).collect::<Result<Vec<_>>>()?;
            let made = exports.get(scope)?.call_method(scope, name, &args[..])?;
            scope.run_jobs()?;
            settled(scope, made).unwrap_or_else(|| Err(Error::msg("pending")))
        })
    }

    fn sum(&self) -> f64 {
        self.items.values().sum::<f64>() * 4.0
    }

    fn start(&mut self, n: f64) {
        let exports = &self.exports;
        let promise = self.vm.enter(|scope| {
            let made = exports.get(scope)?.call_method(scope, "later", (n,))?;
            Ok::<_, Error>(scope.hold(made))
        });
        self.promises.push(promise.unwrap());
    }

    fn ring(&mut self) {
        let due = std::mem::take(&mut *self.waiting.lock().unwrap());
        let more: f64 = due.iter().map(|(_, n)| n).sum();
        let promises = std::mem::take(&mut self.promises);
        assert_eq!(due.len(), promises.len());
        self.waited += more;
        let waited = self.waited;
        self.vm
            .enter(|scope| -> Result<()> {
                for (resolver, n) in due {
                    resolver.resolve(scope, n)?;
                }
                scope.run_jobs()?;
                let mut most: f64 = 0.0;
                for promise in &promises {
                    let value = promise.get(scope)?;
                    most = most.max(settled(scope, value).unwrap()?);
                }
                assert!(promises.is_empty() || most == waited);
                Ok(())
            })
            .unwrap();
        assert_eq!(self.call("all", &[]).unwrap(), waited);
    }

    fn stopped(&mut self, random: &mut Random, stopper: &Sender<Interrupter>) {
        let timed = random.below(2) == 0;
        if timed {
            self.vm.set_time_limit(Some(Duration::from_millis(1 + random.below(3) as u64))).unwrap();
        } else {
            stopper.send(self.vm.interrupter()).unwrap();
        }
        let error = self.call("spin", &[]).unwrap_err();
        assert_eq!(error.kind(), if timed { ErrorKind::TimeLimit } else { ErrorKind::Interrupted });
        assert!(error.stack().is_empty() || error.stack().contains("plugin.js:"), "{error:?}");
        self.vm.set_time_limit(None).unwrap();
    }

    fn starved(&mut self, world: &Arc<World>, random: &mut Random) {
        let room = [0, 4 << 10, 64 << 10, 512 << 10, 2 << 20][random.below(5)] + random.below(4096);
        self.vm.set_memory_limit(self.vm.memory_used() + room);
        if random.below(2) == 0 {
            let error = self.call("hog", &[]).unwrap_err();
            assert_eq!(error.name(), "RangeError", "{error:?}");
            assert!(!is_weighed() || error.message() == "Heap limit exceeded", "{error:?}");
        }
        for _ in 0..3 {
            let n = random.below(400);
            match self.call("burden", &[n as f64]) {
                Ok(sum) => assert_eq!(sum, (n * n.saturating_sub(1) / 2 * 3) as f64),
                Err(error) => assert_eq!(error.name(), "RangeError", "{error:?}"),
            }
        }
        let made = self.vm.enter(|scope| -> Result<()> {
            for i in 0..random.below(60) {
                let token = Token::new(world);
                let function = scope.function("held", move |_, ()| {
                    let _ = &token;
                    Ok(())
                })?;
                let slot = scope.host(Slot { value: Cell::new(i as f64), _token: Token::new(world) })?;
                let token = Token::new(world);
                let task = async move {
                    let _ = token;
                    Ok(1)
                };
                scope.array(&[function, slot, scope.spawn(task)?, scope.value(Bytes(vec![1; i * 64]))?])?;
            }
            Ok(())
        });
        assert!(made.as_ref().is_ok() || made.as_ref().is_err_and(|error| error.name() == "RangeError"), "{made:?}");
        self.vm.set_memory_limit(FULL);
        drive(&mut self.vm);
    }

    fn act(&mut self, world: &Arc<World>, random: &mut Random, stopper: &Sender<Interrupter>) {
        world.actions.fetch_add(1, Ordering::Relaxed);
        let n = random.below(1000) as f64;
        match random.below(32) {
            0..=6 => {
                let key = random.below(ITEMS);
                self.items.insert(key, n);
                assert_eq!(self.call("put", &[key as f64, n]).unwrap(), n + 3.0);
            }
            7..=8 => {
                let key = random.below(ITEMS);
                self.items.remove(&key);
                let exports = &self.exports;
                self.vm.enter(|scope| exports.get(scope)?.call_method(scope, "remove", (key,)).map(drop)).unwrap();
            }
            9..=11 => assert_eq!(self.call("sum", &[]).unwrap(), self.sum()),
            12..=14 => self.start(n),
            15..=16 => self.ring(),
            17..=19 => assert_eq!(self.call("digest", &[n]).unwrap(), digest(n as usize)),
            20 => assert_eq!(self.call("ask", &[n]).unwrap(), n * 2.0),
            21 => {
                let depth = random.below(300);
                let error = self.call("fail", &[depth as f64]).unwrap_err();
                assert_eq!(error.to_string(), "RangeError: at the bottom");
                assert_eq!(error.stack().lines().next().unwrap().trim(), "at fail (plugin.js:20:25)");
            }
            22 => {
                let error = self.call("boom", &[]).unwrap_err();
                assert_eq!(error.kind(), ErrorKind::Panic, "{error:?}");
                assert_eq!(*error.into_panic().unwrap().downcast::<u8>().unwrap(), 7);
            }
            23 => {
                let bytes: Vec<u8> = (0..random.below(5000) + 1).map(|i| (i * 7) as u8).collect();
                let exports = &self.exports;
                let given = bytes.clone();
                let back = self.vm.enter(|scope| exports.get(scope)?.call_method(scope, "flip", (Bytes(given),))?.to::<Bytes>(scope)).unwrap();
                assert!(back.0.iter().eq(bytes.iter().rev().skip(1)));
            }
            24 => self.stopped(random, stopper),
            25 => self.starved(world, random),
            26 => {
                let number = random.below(8);
                let exports = &self.exports;
                let read = self.vm.enter(|scope| {
                    let made = exports.get(scope)?.call_method(scope, "read", (format!("number/{number}"),))?;
                    scope.run_jobs()?;
                    settled(scope, made).unwrap()
                });
                assert_eq!(read.unwrap(), number as f64 * 2.0);
            }
            27 => {
                let turns = random.below(100);
                let mut left = turns;
                let future = std::future::poll_fn(move |cx| {
                    if left == 0 {
                        return Poll::Ready(Ok(turns as f64));
                    }
                    left -= 1;
                    cx.waker().wake_by_ref();
                    Poll::Pending
                });
                let promise = self.vm.enter(|scope| scope.spawn(future).map(|promise| scope.hold(promise))).unwrap();
                drive(&mut self.vm);
                let made = self.vm.enter(|scope| {
                    let promise = promise.get(scope)?;
                    settled(scope, promise).unwrap()
                });
                assert_eq!(made.unwrap(), turns as f64);
            }
            28..=30 => drop(self.vm.idle(Duration::from_micros(random.below(500) as u64))),
            _ => {
                self.vm.collect();
                let used = self.vm.memory_used();
                assert!(used < 1 << 20 || !is_weighed(), "{used} bytes after {} calls", self.calls);
            }
        }
    }
}

struct Again;

impl Wake for Again {
    fn wake(self: Arc<Self>) {}
}

fn drive(vm: &mut Vm) {
    let waker = Arc::new(Again).into();
    let mut drive = std::pin::pin!(vm.drive());
    while drive.as_mut().poll(&mut Context::from_waker(&waker)).map(Result::unwrap).is_pending() {}
}

fn status(name: &str) -> usize {
    let text = std::fs::read_to_string("/proc/self/status").unwrap_or_default();
    text.lines().find_map(|line| line.strip_prefix(name)?.strip_prefix(':')?.split_whitespace().next()?.parse().ok()).unwrap_or_default()
}

fn resident() -> usize {
    #[cfg(all(target_os = "linux", target_env = "gnu"))]
    {
        extern "C" {
            fn malloc_trim(pad: usize) -> i32;
        }
        unsafe { malloc_trim(0) };
    }
    status("RssAnon")
}

fn maps() -> usize {
    std::fs::read_to_string("/proc/self/maps").unwrap_or_default().lines().count()
}

fn pace(vm: &mut Vm) -> Duration {
    let work = "{ let sum = 0; for (let i = 0; i < 20000; i++) sum += [i, `${i}`].length; sum }";
    let run = |_| {
        let from = Instant::now();
        assert_eq!(vm.enter(|scope| scope.eval("pace", work)?.to_number(scope)).unwrap(), 40_000.0);
        from.elapsed()
    };
    let from = Instant::now();
    (0..12).take_while(|turn| *turn == 0 || from.elapsed() < Duration::from_millis(100)).map(run).min().unwrap()
}

fn live(world: &Arc<World>, pool: &Mutex<Vec<Plugin>>, seed: u64, until: Instant) {
    std::thread::scope(|threads| {
        for thread in 0..THREADS {
            let mut random = Random(seed.wrapping_mul(1000) + thread as u64);
            threads.spawn(move || {
                let (stopper, wanted) = channel::<Interrupter>();
                let stopping = std::thread::spawn(move || {
                    for interrupter in wanted {
                        std::thread::sleep(Duration::from_millis(1));
                        interrupter.interrupt();
                    }
                });
                while Instant::now() < until {
                    let taken = {
                        let mut pool = pool.lock().unwrap();
                        let index = random.below(pool.len());
                        pool.swap_remove(index)
                    };
                    let mut plugin = taken;
                    for _ in 0..1 + random.below(12) {
                        plugin.act(world, &mut random, &stopper);
                    }
                    if random.below(12) == 0 {
                        let next = Plugin::new(world, &mut random).unwrap();
                        drop(std::mem::replace(&mut plugin, next));
                    }
                    pool.lock().unwrap().push(plugin);
                }
                drop(stopper);
                stopping.join().unwrap();
            });
        }
    });
}

fn end(pool: Mutex<Vec<Plugin>>, random: &mut Random) {
    let mut plugins = pool.into_inner().unwrap();
    std::thread::scope(|threads| {
        while !plugins.is_empty() {
            let mut some: Vec<Plugin> = (0..random.below(20).min(plugins.len() - 1) + 1).map(|_| plugins.swap_remove(random.below(plugins.len()))).collect();
            let from = random.below(some.len());
            some.rotate_left(from);
            threads.spawn(move || drop(some));
        }
    });
}

fn setting(name: &str, usual: u64) -> u64 {
    std::env::var(name).ok().and_then(|text| text.parse().ok()).unwrap_or(usual)
}

fn is_weighed() -> bool {
    setting("DAY_HOST_WEIGHED", 0) == 1
}

#[test]
fn a_waiting_function_keeps_only_its_own() {
    if !is_weighed() {
        return;
    }
    let many = |name: &str| (0..40).map(|i| format!("{name}{i}")).collect::<Vec<_>>();
    let (one, all) = (many("one"), many("all"));
    let litter = format!("{{ const make = () => {{ const all = []; for (let i = 0; i < 100000; i++) all.push({{ i }}); let {} = all; return [{}].length }}; make() }}", all.join(" = all, "), all.join(", "));
    let body = format!("; let {} = first; return [{}]", one.join(" = first, "), one.join(", "));
    for start in [format!("async () => {{ const first = await new Promise(() => {{}}){body} }}"), format!("function* () {{ const first = yield{body} }}")] {
        let used = [0, 1, 2, 3, 4].map(|depth| {
            let mut vm = Vm::new().unwrap();
            vm.enter(|scope| scope.eval("a", &format!("var kept = [], start = {start}")).map(drop)).unwrap();
            let work = format!("{litter}; {{ const made = start(); made.next?.(); kept.push(made) }}");
            deeper(depth, &mut || vm.enter(|scope| scope.eval("a", &work).map(drop)).unwrap());
            vm.collect();
            vm.memory_used()
        });
        assert!(used.iter().filter(|used| **used >= 1 << 20).count() <= 1, "{used:?} bytes are kept by {start}");
    }
}

fn deeper(steps: usize, work: &mut dyn FnMut()) {
    let room = std::hint::black_box([0u8; 1000]);
    if steps == 0 { work() } else { deeper(steps - 1, work) }
    std::hint::black_box(&room);
}

#[test]
fn many_plugins_live_long() {
    let (seconds, seed) = (setting("DAY_HOST_SECONDS", 18), setting("DAY_HOST_SEED", 1));
    let hook = std::panic::take_hook();
    std::panic::set_hook(Box::new(move |info| {
        if info.payload().downcast_ref::<u8>().is_none() {
            eprintln!("seed {seed}");
            hook(info);
        }
    }));
    let world = Arc::new(World::default());
    let mut random = Random(seed);
    const ROUNDS: u32 = 6;
    let round = Duration::from_secs(seconds) / ROUNDS;
    let from = Instant::now();
    let mut seen = Vec::new();
    let start = resident();
    for turn in 0..ROUNDS {
        let mut fresh = Vm::new().unwrap();
        let first = pace(&mut fresh);
        let pool = Mutex::new((0..PLUGINS).map(|_| Plugin::new(&world, &mut random).unwrap()).collect::<Vec<_>>());
        let full = resident();
        live(&world, &pool, seed.wrapping_mul(ROUNDS.into()) + u64::from(turn), from + round * (turn + 1));
        let used = resident();
        let last = pace(&mut fresh);
        drop(fresh);
        end(pool, &mut random);
        assert_eq!(world.tokens.load(Ordering::SeqCst), 0);
        seen.push((resident(), maps(), first, last));
        println!("{full} KB with {PLUGINS} new plugins, {used} KB used, {:?}", seen[turn as usize]);
    }
    println!(
        "seed {seed}: {} VMs, {} actions, {start} KB at first, {} KB at last, {} threads",
        world.made.load(Ordering::Relaxed),
        world.actions.load(Ordering::Relaxed),
        seen[ROUNDS as usize - 1].0,
        status("Threads")
    );
    if is_weighed() && start > 0 {
        let (second, last) = (seen[1], seen[ROUNDS as usize - 1]);
        assert!(last.0 < start + 4096 && last.0 < second.0 + 1024, "the process keeps memory");
        assert!(last.1 < second.1 + 64, "the process keeps mappings");
    }
}
