use serde::{Deserialize, Serialize};
use std::hint::black_box;
use std::time::{Duration, Instant};

#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct Item {
    name: String,
    count: u32,
    ratio: f64,
    tags: Vec<String>,
}

pub fn item() -> Item {
    Item { name: "thing".into(), count: 1, ratio: 0.5, tags: vec!["a".into(), "b".into(), "c".into()] }
}

pub const KERNELS: [&str; 6] = ["calls", "fields", "arrays", "strings", "maps", "methods"];
pub const MEMORY: usize = 64 << 20;
pub const TIME: Duration = Duration::from_secs(5);

pub fn limited() -> bool {
    std::env::var_os("NO_LIMITS").is_none()
}

pub trait Engine: Sized {
    fn start() -> Self;
    fn greet(&mut self, name: &str) -> String;
    fn heap(&mut self) -> usize;
    fn add(&mut self, count: usize) -> f64;
    fn echo(&mut self, count: usize) -> usize;
    fn touch(&mut self, count: usize) -> u32;
    fn named(&mut self, name: &str, argument: f64) -> f64;
    fn kernel(&mut self, name: &str) -> f64;
}

fn best(rounds: usize, mut work: impl FnMut()) -> f64 {
    let time = |work: &mut dyn FnMut()| {
        let from = Instant::now();
        work();
        from.elapsed().as_secs_f64()
    };
    (0..rounds).map(|_| time(&mut work)).fold(f64::MAX, f64::min)
}

fn resident() -> usize {
    std::fs::read_to_string("/proc/self/statm").unwrap().split(' ').nth(1).unwrap().parse::<usize>().unwrap() * 4096
}

fn measure<E: Engine>(name: &str) {
    let mut starts: Vec<f64> = (0..300)
        .map(|_| {
            let from = Instant::now();
            let engine = E::start();
            let took = from.elapsed().as_secs_f64();
            drop(engine);
            took
        })
        .collect();
    starts.sort_by(f64::total_cmp);
    println!("{name:<9} start             {:10.1} us", starts[150] * 1e6);
    let whole = best(100, || drop(black_box(E::start())));
    println!("{name:<9} start and drop    {:10.1} us", whole * 1e6);
    let mut engine = E::start();
    assert_eq!(engine.greet("Ada"), "Good day, Ada! (1)");
    println!("{name:<9} host to plugin    {:10.1} ns", best(20, || { black_box(engine.add(50_000)); }) / 50_000.0 * 1e9);
    println!("{name:<9} text both ways    {:10.1} ns", best(20, || { black_box(engine.echo(50_000)); }) / 50_000.0 * 1e9);
    println!("{name:<9} struct both ways  {:10.1} ns", best(20, || { black_box(engine.touch(10_000)); }) / 10_000.0 * 1e9);
    println!("{name:<9} plugin to host    {:10.1} ns", best(20, || { black_box(engine.named("callHost", 100_000.0)); }) / 100_000.0 * 1e9);
    println!("{name:<9} text to host      {:10.1} ns", best(20, || { black_box(engine.named("textHost", 100_000.0)); }) / 100_000.0 * 1e9);
    for kernel in KERNELS {
        let mut result = 0.0;
        let took = best(15, || result = engine.kernel(kernel));
        println!("{name:<9} code {kernel:<13}{:10.2} ms  = {result}", took * 1e3);
    }
}

fn memory<E: Engine>(name: &str) {
    drop(E::start());
    let before = resident();
    let mut engines: Vec<E> = (0..200).map(|_| E::start()).collect();
    let loaded = resident();
    engines.iter_mut().for_each(|engine| drop(engine.greet("Ada")));
    let used = resident();
    let heap: usize = engines.iter_mut().map(E::heap).sum();
    println!("{name:<9} resident loaded   {:10.1} KB", (loaded - before) as f64 / 200.0 / 1024.0);
    println!("{name:<9} resident used     {:10.1} KB", (used - before) as f64 / 200.0 / 1024.0);
    println!("{name:<9} own count         {:10.1} KB", heap as f64 / 200.0 / 1024.0);
}

#[cfg(feature = "day")]
mod on_day {
    use super::*;
    use day::{FromJs, Ref, Serde, Vm};

    pub struct Day {
        vm: Vm,
        kernels: Ref,
    }

    impl Engine for Day {
        fn start() -> Day {
            let mut vm = Vm::new().unwrap();
            vm.set_memory_limit(MEMORY);
            if limited() {
                vm.set_time_limit(Some(TIME)).unwrap();
            }
            let run = |scope: &mut day::Scope<'_>| -> day::Result<Ref> {
                let host = scope.object()?;
                host.set(scope, "log", scope.function("log", |_, (text,): (String,)| Ok(drop(black_box(text))))?)?;
                host.set(scope, "read", scope.function("read", |_, (_,): (String,)| Ok("Good day"))?)?;
                host.set(scope, "store", scope.function("store", |_, (key, value): (String, f64)| Ok(drop(black_box((key, value)))))?)?;
                host.set(scope, "add", scope.function("add", |_, (a, b): (f64, f64)| Ok(a + b))?)?;
                host.set(scope, "size", scope.function("size", |_, (text,): (String,)| Ok(text.len() as f64))?)?;
                scope.set("host", host)?;
                scope.eval("plugin.js", include_str!("plugin.js"))?;
                Ok(scope.hold(scope.get("kernels")?))
            };
            let kernels = vm.enter(run).unwrap();
            Day { vm, kernels }
        }
        fn greet(&mut self, name: &str) -> String {
            self.vm.enter(|scope| scope.get::<day::Value>("greet")?.call(scope, (name,))?.to(scope)).unwrap()
        }
        fn heap(&mut self) -> usize {
            self.vm.collect();
            self.vm.memory_used()
        }
        fn add(&mut self, count: usize) -> f64 {
            self.vm.enter(|scope| {
                let add: day::Value = scope.get("add").unwrap();
                (0..count).fold(0.0, |sum, _| scope.nested(|scope| f64::from_js(scope, add.call(scope, (sum, 1.0)).unwrap()).unwrap()))
            })
        }
        fn echo(&mut self, count: usize) -> usize {
            self.vm.enter(|scope| {
                let echo: day::Value = scope.get("echo").unwrap();
                (0..count).map(|_| scope.nested(|scope| echo.call(scope, ("some text",)).unwrap().to::<String>(scope).unwrap().len())).sum()
            })
        }
        fn touch(&mut self, count: usize) -> u32 {
            let item = item();
            self.vm.enter(|scope| {
                let touch: day::Value = scope.get("touch").unwrap();
                (0..count).map(|_| scope.nested(|scope| touch.call(scope, (Serde(&item),)).unwrap().to::<Serde<Item>>(scope).unwrap().0.count)).sum()
            })
        }
        fn named(&mut self, name: &str, argument: f64) -> f64 {
            self.vm.enter(|scope| scope.get::<day::Value>(name)?.call(scope, (argument,))?.to(scope)).unwrap()
        }
        fn kernel(&mut self, name: &str) -> f64 {
            let kernels = &self.kernels;
            self.vm.enter(|scope| kernels.get(scope)?.call_method(scope, name, ())?.to(scope)).unwrap()
        }
    }
}

#[cfg(feature = "rquickjs")]
mod on_quickjs {
    use super::*;
    use rquickjs::{Context, Function, Object, Runtime};

    pub struct Quick {
        context: Context,
        runtime: Runtime,
    }

    impl Engine for Quick {
        fn start() -> Quick {
            let runtime = Runtime::new().unwrap();
            runtime.set_memory_limit(MEMORY);
            let deadline = Instant::now() + TIME * 100;
            if limited() {
                runtime.set_interrupt_handler(Some(Box::new(move || Instant::now() > deadline)));
            }
            let context = Context::full(&runtime).unwrap();
            context
                .with(|ctx| -> rquickjs::Result<()> {
                    let host = Object::new(ctx.clone())?;
                    host.set("log", Function::new(ctx.clone(), |text: String| drop(black_box(text)))?)?;
                    host.set("read", Function::new(ctx.clone(), |_: String| "Good day")?)?;
                    host.set("store", Function::new(ctx.clone(), |key: String, value: f64| drop(black_box((key, value))))?)?;
                    host.set("add", Function::new(ctx.clone(), |a: f64, b: f64| a + b)?)?;
                    host.set("size", Function::new(ctx.clone(), |text: String| text.len() as f64)?)?;
                    ctx.globals().set("host", host)?;
                    ctx.eval::<(), _>(include_str!("plugin.js"))
                })
                .unwrap();
            Quick { context, runtime }
        }
        fn greet(&mut self, name: &str) -> String {
            self.context.with(|ctx| ctx.globals().get::<_, Function>("greet").unwrap().call((name,)).unwrap())
        }
        fn heap(&mut self) -> usize {
            self.runtime.run_gc();
            self.runtime.memory_usage().malloc_size as usize
        }
        fn add(&mut self, count: usize) -> f64 {
            self.context.with(|ctx| {
                let add: Function = ctx.globals().get("add").unwrap();
                (0..count).fold(0.0, |sum, _| add.call((sum, 1.0)).unwrap())
            })
        }
        fn echo(&mut self, count: usize) -> usize {
            self.context.with(|ctx| {
                let echo: Function = ctx.globals().get("echo").unwrap();
                (0..count).map(|_| echo.call::<_, String>(("some text",)).unwrap().len()).sum()
            })
        }
        fn touch(&mut self, count: usize) -> u32 {
            let item = item();
            self.context.with(|ctx| {
                let touch: Function = ctx.globals().get("touch").unwrap();
                (0..count)
                    .map(|_| {
                        let given = rquickjs_serde::to_value(ctx.clone(), &item).unwrap();
                        let back: rquickjs::Value = touch.call((given,)).unwrap();
                        rquickjs_serde::from_value::<Item>(back).unwrap().count
                    })
                    .sum()
            })
        }
        fn named(&mut self, name: &str, argument: f64) -> f64 {
            self.context.with(|ctx| ctx.globals().get::<_, Function>(name).unwrap().call((argument,)).unwrap())
        }
        fn kernel(&mut self, name: &str) -> f64 {
            self.context.with(|ctx| ctx.globals().get::<_, Object>("kernels").unwrap().get::<_, Function>(name).unwrap().call(()).unwrap())
        }
    }
}

#[cfg(feature = "mlua")]
mod on_luau {
    use super::*;
    use mlua::{Function, Lua, LuaSerdeExt, Table, VmState};

    pub struct Luau(Lua);

    impl Engine for Luau {
        fn start() -> Luau {
            let lua = Lua::new();
            lua.set_memory_limit(MEMORY).unwrap();
            let deadline = Instant::now() + TIME * 100;
            if limited() {
                lua.set_interrupt(move |_| if Instant::now() > deadline { Err(mlua::Error::runtime("time limit")) } else { Ok(VmState::Continue) });
            }
            let run = || -> mlua::Result<()> {
                let host = lua.create_table()?;
                host.set("log", lua.create_function(|_, text: String| Ok(drop(black_box(text))))?)?;
                host.set("read", lua.create_function(|_, _: String| Ok("Good day"))?)?;
                host.set("store", lua.create_function(|_, (key, value): (String, f64)| Ok(drop(black_box((key, value)))))?)?;
                host.set("add", lua.create_function(|_, (a, b): (f64, f64)| Ok(a + b))?)?;
                host.set("size", lua.create_function(|_, text: String| Ok(text.len() as f64))?)?;
                lua.globals().set("host", host)?;
                lua.load(include_str!("plugin.luau")).exec()
            };
            run().unwrap();
            Luau(lua)
        }
        fn greet(&mut self, name: &str) -> String {
            self.0.globals().get::<Function>("greet").unwrap().call(name).unwrap()
        }
        fn heap(&mut self) -> usize {
            self.0.gc_collect().unwrap();
            self.0.used_memory()
        }
        fn add(&mut self, count: usize) -> f64 {
            let add: Function = self.0.globals().get("add").unwrap();
            (0..count).fold(0.0, |sum, _| add.call((sum, 1.0)).unwrap())
        }
        fn echo(&mut self, count: usize) -> usize {
            let echo: Function = self.0.globals().get("echo").unwrap();
            (0..count).map(|_| echo.call::<String>("some text").unwrap().len()).sum()
        }
        fn touch(&mut self, count: usize) -> u32 {
            let item = item();
            let touch: Function = self.0.globals().get("touch").unwrap();
            (0..count).map(|_| self.0.from_value::<Item>(touch.call(self.0.to_value(&item).unwrap()).unwrap()).unwrap().count).sum()
        }
        fn named(&mut self, name: &str, argument: f64) -> f64 {
            self.0.globals().get::<Function>(name).unwrap().call(argument).unwrap()
        }
        fn kernel(&mut self, name: &str) -> f64 {
            self.0.globals().get::<Table>("kernels").unwrap().get::<Function>(name).unwrap().call(()).unwrap()
        }
    }
}

fn run<E: Engine>(name: &str, what: &str) {
    if what == "memory" { memory::<E>(name) } else { measure::<E>(name) }
}

fn main() {
    let mut arguments = std::env::args().skip(1);
    let engine = arguments.next().unwrap_or_default();
    let what = arguments.next().unwrap_or_default();
    match engine.as_str() {
        #[cfg(feature = "day")]
        "day" => run::<on_day::Day>("day", &what),
        #[cfg(feature = "rquickjs")]
        "rquickjs" => run::<on_quickjs::Quick>("rquickjs", &what),
        #[cfg(feature = "mlua")]
        "mlua" => run::<on_luau::Luau>("mlua", &what),
        _ => {
            let program = std::env::current_exe().unwrap();
            for what in ["memory", "speed"] {
                for engine in ["day", "rquickjs", "mlua"] {
                    std::process::Command::new(&program).args([engine, what]).status().unwrap();
                }
            }
        }
    }
}
