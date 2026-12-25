use day::*;
use std::cell::{Cell, RefCell};
use std::collections::{BTreeMap, HashMap};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};

const SLOW: u32 = if cfg!(debug_assertions) || cfg!(miri) { 10 } else { 1 };

fn number(vm: &mut Vm, source: &str) -> f64 {
    vm.enter(|scope| scope.eval("test.js", source)?.to_number(scope)).unwrap()
}

fn fails(vm: &mut Vm, source: &str) -> Error {
    vm.enter(|scope| scope.eval("test.js", source).map(drop)).unwrap_err()
}

#[derive(Clone)]
struct Count(Arc<AtomicUsize>);

impl Count {
    fn new() -> Count {
        Count(Arc::default())
    }
    fn get(&self) -> usize {
        self.0.load(Ordering::SeqCst)
    }
    fn token(&self) -> Token {
        Token(self.clone())
    }
}

struct Token(Count);

impl Drop for Token {
    fn drop(&mut self) {
        self.0 .0.fetch_add(1, Ordering::SeqCst);
    }
}

#[test]
fn values() {
    let mut vm = Vm::new().unwrap();
    vm.enter(|scope| -> Result<()> {
        assert_eq!(scope.eval("a", "1 + 1")?.to::<i32>(scope)?, 2);
        assert_eq!(scope.eval("a", "'h\\u00e9\\ud83d\\ude00'")?.to::<String>(scope)?, "h\u{e9}\u{1f600}");
        assert_eq!(scope.eval("a", "'a\\ud800b'")?.to::<String>(scope)?, "a\u{fffd}b");
        assert_eq!(scope.eval("a", "'\\0x'.repeat(1000)")?.to::<String>(scope)?, "\0x".repeat(1000));
        assert_eq!(scope.eval("a", "[1, 2.5, -3]")?.to::<Vec<f64>>(scope)?, [1.0, 2.5, -3.0]);
        assert_eq!(scope.eval("a", "[1, null, undefined]")?.to::<Vec<Option<u8>>>(scope)?, [Some(1), None, None]);
        assert_eq!(scope.eval("a", "({ b: true, a: false })")?.to::<BTreeMap<String, bool>>(scope)?, BTreeMap::from([("a".into(), false), ("b".into(), true)]));
        assert_eq!(scope.eval("a", "2n ** 64n - 1n")?.to::<u64>(scope)?, u64::MAX);
        assert_eq!(scope.eval("a", "-(2n ** 63n)")?.to::<i64>(scope)?, i64::MIN);
        for wrong in ["300", "-1", "1.5", "'1'", "NaN", "2n ** 200n", "null"] {
            assert_eq!(scope.eval("a", wrong)?.to::<u8>(scope).unwrap_err().kind(), ErrorKind::Conversion, "{wrong}");
        }
        let echo = scope.eval("a", "(x => typeof x + ':' + String(x))")?;
        let show = |value| Ok::<String, Error>(Value::inspect(value, scope));
        assert_eq!(echo.call(scope, (u64::MAX,))?.to::<String>(scope)?, "bigint:18446744073709551615");
        assert_eq!(echo.call(scope, (i64::MIN,))?.to::<String>(scope)?, "bigint:-9223372036854775808");
        assert_eq!(echo.call(scope, (1u64 << 53,))?.to::<String>(scope)?, "bigint:9007199254740992");
        assert_eq!(echo.call(scope, ("a\0b",))?.to::<String>(scope)?, "string:a\0b");
        assert_eq!(echo.call(scope, ((),))?.to::<String>(scope)?, "undefined:undefined");
        assert_eq!(show(vec!["x", "y"].into_js(scope)?)?, "[ 'x', 'y' ]");
        assert_eq!(show(BTreeMap::from([("k", vec![Some(1), None])]).into_js(scope)?)?, "{ k: [ 1, undefined ] }");
        let long: Vec<String> = (0..10_000).map(|i| i.to_string()).collect();
        assert_eq!(long.clone().into_js(scope)?.to::<Vec<String>>(scope)?, long);
        Ok(())
    })
    .unwrap();
}

#[test]
fn objects() {
    let mut vm = Vm::new().unwrap();
    vm.enter(|scope| -> Result<()> {
        let object = scope.object()?;
        object.set(scope, "a", 1)?;
        object.set(scope, 7, "seven")?;
        object.set(scope, "with\0nul", true)?;
        object.set(scope, "n".repeat(300), 3)?;
        object.define_constant(scope, "fixed", 5)?;
        let symbol = scope.eval("a", "Symbol('s')")?;
        object.set(scope, symbol, 9)?;
        assert_eq!(object.get(scope, symbol)?.to::<u8>(scope)?, 9);
        assert_eq!(object.keys(scope)?, ["7", "a", "with\0nul", &"n".repeat(300), "fixed"]);
        assert_eq!(object.get(scope, "n".repeat(300))?.to::<u8>(scope)?, 3);
        assert_eq!(object.set(scope, "fixed", 6).unwrap_err().name(), "TypeError");
        assert_eq!(object.remove(scope, "fixed").unwrap_err().name(), "TypeError");
        object.remove(scope, "a")?;
        assert!(object.get(scope, "a")?.is_nullish(scope));
        object.define(scope, "__proto__", 1)?;
        assert_eq!(object.get(scope, "__proto__")?.to::<u8>(scope)?, 1);
        let date = scope.get::<Value>("Date")?.construct(scope, (86_400_000,))?;
        assert_eq!(date.call_method(scope, "toISOString", ())?.to::<String>(scope)?, "1970-01-02T00:00:00.000Z");
        let list = scope.array(&[scope.null(), date])?;
        assert!(list.is_array(scope) && list.length(scope)? == 2 && list.get(scope, 1)?.equals(scope, date));
        assert!(!scope.null().truthy(scope) && date.is_object(scope) && !date.is_function(scope));
        Ok(())
    })
    .unwrap();
}

#[test]
fn scopes() {
    let mut vm = Vm::new().unwrap();
    vm.enter(|scope| -> Result<()> {
        let list = scope.array(&[])?;
        for i in 0..1000 / SLOW {
            scope.nested(|scope| {
                let item = scope.object()?;
                item.set(scope, "i", i)?;
                list.set(scope, i, item)
            })?;
        }
        let last = scope.nested_value(|scope| {
            let inner = scope.nested_value(|scope| list.get(scope, 9))?;
            Ok(inner)
        })?;
        assert_eq!(last.get(scope, "i")?.to::<u32>(scope)?, 9);
        assert_eq!(scope.nested_value(|_| Err(Error::msg("no"))).err().unwrap().message(), "no");
        let kept: Vec<u32> = scope.nested(|scope| list.get(scope, 3)?.get(scope, "i")?.to(scope).map(|i| vec![i]))?;
        assert_eq!(kept, [3]);
        Ok(())
    })
    .unwrap();
}

#[test]
fn references() {
    let mut vm = Vm::new().unwrap();
    let mut other = Vm::new().unwrap();
    let held = vm.enter(|scope| Ok::<_, Error>(scope.hold(scope.eval("a", "({ n: 42 })")?))).unwrap();
    vm.collect();
    let copy = held.clone();
    drop(held);
    vm.enter(|scope| assert_eq!(copy.get(scope).unwrap().get(scope, "n").unwrap().to::<u8>(scope).unwrap(), 42));
    other.enter(|scope| {
        assert_eq!(copy.get(scope).err().unwrap().kind(), ErrorKind::Foreign);
        assert!(scope.set("x", &copy).is_err());
    });
    std::thread::spawn(move || drop(copy)).join().unwrap();
    let late = vm.enter(|scope| scope.hold(scope.global()));
    vm.enter(|scope| {
        for _ in 0..100 {
            drop(scope.hold(scope.global()));
        }
    });
    drop(vm);
    drop(late);
}

#[test]
fn references_kept_by_host_objects() {
    let mut vm = Vm::new().unwrap();
    vm.set_memory_limit(64 << 20);
    vm.enter(|scope| -> Result<()> {
        scope.set("keep", scope.raw_function("keep", 1, |scope, args| scope.host((scope.hold(args[0]), vec![0u8; 100])))?)?;
        for _ in 0..20 {
            scope.eval("a", "for (let i = 0; i < 5000; i++) keep({ i, text: 'x'.repeat(50) + i })")?;
        }
        Ok(())
    })
    .unwrap();
    vm.collect();
    vm.collect();
    vm.enter(|scope| drop(scope.hold(scope.global())));
    vm.collect();
    assert!(vm.memory_used() < 2 << 20, "{}", vm.memory_used());
}

#[test]
fn texts_of_every_length() {
    let mut vm = Vm::new().unwrap();
    vm.enter(|scope| -> Result<()> {
        let make = scope.eval("a", "(before, middle, after) => 'x'.repeat(before) + middle + 'y'.repeat(after)")?;
        for (middle, told) in [("a", "a"), ("\u{d55c}", "\u{d55c}"), ("\u{1f600}", "\u{1f600}"), ("\u{e9}", "\u{e9}")] {
            for (before, after) in lengths() {
                let text = make.call(scope, (before, middle, after))?;
                let wanted = "x".repeat(before) + told + &"y".repeat(after);
                assert_eq!(text.to::<String>(scope)?, wanted);
                assert_eq!(text.with_str(scope, str::to_owned), Some(wanted));
            }
        }
        for half in ["'\\ud800'", "'\\udfff'", "'\\udc00\\ud800'"] {
            let half = scope.eval("a", half)?;
            let told = "\u{fffd}".repeat(half.length(scope)?);
            for (before, after) in lengths() {
                let text = make.call(scope, (before, half, after))?;
                let wanted = "x".repeat(before) + &told + &"y".repeat(after);
                assert_eq!(text.to::<String>(scope)?, wanted);
                assert_eq!(text.with_str(scope, str::to_owned), Some(wanted));
            }
        }
        Ok(())
    })
    .unwrap();
}

fn lengths() -> impl Iterator<Item = (usize, usize)> {
    let sizes = [0, 1, 7, 12, 13, 14, 15, 16, 17, 31, 32, 47, 100, 125, 128, 129, 240, 253, 254, 256, 300, 600];
    sizes.into_iter().flat_map(move |before| sizes.into_iter().map(move |after| (before, after)))
}

#[test]
fn whole_numbers() {
    let mut vm = Vm::new().unwrap();
    vm.enter(|scope| -> Result<()> {
        let number = |number: f64| scope.value(number);
        assert_eq!(number(-0.0)?.to::<i32>(scope)?, 0);
        assert_eq!(number(-2147483648.0)?.to::<i32>(scope)?, i32::MIN);
        assert_eq!(number(4294967295.0)?.to::<u32>(scope)?, u32::MAX);
        assert_eq!(number(9007199254740991.0)?.to::<i64>(scope)?, 9007199254740991);
        assert_eq!(number(-9007199254740991.0)?.to::<isize>(scope)?, -9007199254740991);
        for wrong in [0.5, f64::NAN, f64::INFINITY, f64::NEG_INFINITY, 9007199254740992.0, 9.3e18, -9.3e18, 1e300] {
            assert!(number(wrong)?.to::<i64>(scope).is_err() && number(wrong)?.to::<u64>(scope).is_err(), "{wrong}");
            assert!(number(wrong)?.to::<i32>(scope).is_err() && number(wrong)?.to::<u8>(scope).is_err(), "{wrong}");
        }
        assert!(number(-1.0)?.to::<u64>(scope).is_err() && number(256.0)?.to::<u8>(scope).is_err());
        assert_eq!(number(f64::from(i32::MAX))?.to::<i32>(scope)?, i32::MAX);
        for wide in [i64::MIN, i64::MAX, -1, 0] {
            assert_eq!(scope.value(wide)?.to::<i64>(scope)?, wide);
        }
        let map: BTreeMap<String, usize> = (0..100).map(|i| (format!("key{i}"), i)).collect();
        assert_eq!(scope.value(map.clone())?.to::<BTreeMap<String, usize>>(scope)?, map);
        let list: Vec<usize> = (0..5000).collect();
        assert_eq!(scope.value(list.clone())?.to::<Vec<usize>>(scope)?, list);
        Ok(())
    })
    .unwrap();
}

#[test]
fn functions() {
    let dropped = Count::new();
    let mut vm = Vm::new().unwrap();
    vm.enter(|scope| -> Result<()> {
        let token = dropped.token();
        let add = scope.function("add", move |_, (a, b): (f64, Option<f64>)| {
            let _ = &token;
            Ok(a + b.unwrap_or(0.5))
        })?;
        scope.set("add", add)?;
        scope.set("join", scope.function("join", |_, (parts, by): (Vec<String>, String)| Ok(parts.join(&by)))?)?;
        scope.set(
            "each",
            scope.raw_function("each", 1, |scope, args| {
                let mut last = scope.undefined();
                for value in &args[1..] {
                    last = args[0].call_on(scope, args.this(), (*value,))?;
                }
                Ok(last)
            })?,
        )?;
        Ok(())
    })
    .unwrap();
    assert_eq!(number(&mut vm, "add(1, 2) + add(1) + add.length + (add.name === 'add')"), 7.5);
    assert_eq!(number(&mut vm, "join(['a', 'b'], '--').length"), 4.0);
    assert_eq!(number(&mut vm, "each.call({ k: 2 }, function (x) { return x * this.k }, 1, 2, 3)"), 6.0);
    assert_eq!(number(&mut vm, "try { each(() => { throw 5 }, 1) } catch (e) { e }"), 5.0);
    assert_eq!(fails(&mut vm, "add('1')").to_string(), "TypeError: argument 1: expected a number, got a string");
    assert_eq!(fails(&mut vm, "join(['a', 1], '')").to_string(), "TypeError: argument 1: item 1: expected a string, got a number");
    assert_eq!(fails(&mut vm, "new add(1)").name(), "TypeError");
    assert_eq!(fails(&mut vm, "(function f() { return each(f, 1) + 1 })()").name(), "RangeError");
    assert_eq!(dropped.get(), 0);
    number(&mut vm, "delete globalThis.add; 0");
    for _ in 0..3 {
        vm.collect();
    }
    drop(vm);
    assert_eq!(dropped.get(), 1);
}

#[test]
fn errors() {
    let mut vm = Vm::new().unwrap();
    let error = fails(&mut vm, "\nfunction deep() { throw new RangeError('no') }\ndeep()");
    assert_eq!((error.kind(), error.name(), error.message()), (ErrorKind::Exception, "RangeError", "no"));
    assert_eq!(error.stack().trim_start(), "at deep (test.js:2:25)\n    at test.js:3:1");
    assert_eq!(fails(&mut vm, "throw 'text'").to_string(), "text");
    assert_eq!(fails(&mut vm, "throw { a: 1 }").to_string(), "{ a: 1 }");
    assert_eq!(fails(&mut vm, "throw undefined").to_string(), "undefined");
    assert_eq!(fails(&mut vm, "throw { get message() { throw 1 }, get name() { throw 2 }, a: 1 }").kind(), ErrorKind::Exception);
    assert_eq!(fails(&mut vm, "class E { get message() { throw this } get name() { throw new E } } throw new E").kind(), ErrorKind::Exception);
    assert_eq!(fails(&mut vm, "let 1").name(), "SyntaxError");
    vm.enter(|scope| -> Result<()> {
        scope.set("fail", scope.function("fail", |_, ()| Err::<(), _>(Error::host("7x".parse::<u8>().unwrap_err())))?)?;
        scope.set("range", scope.function("range", |_, ()| Err::<(), _>(Error::range_error("far\0out")))?)?;
        scope.set("again", scope.raw_function("again", 1, |scope, args| args[0].call(scope, ()))?)?;
        Ok(())
    })
    .unwrap();
    assert_eq!(fails(&mut vm, "fail()").to_string(), "Error: invalid digit found in string");
    assert_eq!(number(&mut vm, "try { range() } catch (e) { e instanceof RangeError && e.message.length }"), 7.0);
    assert_eq!(number(&mut vm, "const o = {}; try { again(() => { throw o }) } catch (e) { e === o ? 1 : 0 }"), 1.0);
    let thrown = vm.enter(|scope| Error::thrown(scope, 5));
    vm.enter(|scope| assert_eq!(thrown.value().unwrap().get(scope).unwrap().to::<u8>(scope).unwrap(), 5));
    fn portable<T: Send + Sync + 'static>(_: &T) {}
    portable(&thrown);
}

#[test]
fn panics() {
    let hook = std::panic::take_hook();
    std::panic::set_hook(Box::new(|_| {}));
    let mut vm = Vm::new().unwrap();
    vm.enter(|scope| -> Result<()> {
        scope.set("boom", scope.function("boom", |_, (n,): (u8,)| -> Result<()> { std::panic::panic_any(n) })?)?;
        scope.set("through", scope.raw_function("through", 1, |scope, args| args[0].call(scope, ()))?)?;
        Ok(())
    })
    .unwrap();
    assert_eq!(number(&mut vm, "try { boom(1) } catch (e) { e.message.startsWith('a host function panicked') ? 1 : 0 }"), 1.0);
    let error = fails(&mut vm, "through(() => boom(2))");
    assert_eq!(error.kind(), ErrorKind::Panic);
    assert_eq!(*error.into_panic().unwrap().downcast::<u8>().unwrap(), 2);
    assert_eq!(fails(&mut vm, "try { boom(3) } catch {} throw 4").to_string(), "4");
    let outside = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| vm.enter(|scope| scope.nested(|_| panic!("outside")))));
    assert!(outside.is_err());
    struct Bad;
    impl Drop for Bad {
        fn drop(&mut self) {
            panic!("in drop")
        }
    }
    vm.enter(|scope| scope.host(Bad).map(drop)).unwrap();
    let bad = Bad;
    vm.enter(|scope| scope.function("", move |_, ()| Ok(std::ptr::from_ref(&bad) as usize as f64)).map(drop)).unwrap();
    vm.collect();
    assert_eq!(number(&mut vm, "1"), 1.0);
    drop(vm);
    std::panic::set_hook(hook);
}

struct Counter {
    total: Cell<f64>,
    log: RefCell<Vec<f64>>,
    _token: Token,
}

#[test]
fn classes() {
    let dropped = Count::new();
    let mut vm = Vm::new().unwrap();
    vm.enter(|scope| -> Result<()> {
        assert!(!scope.host(5u8)?.is_nullish(scope));
        let tokens = dropped.clone();
        let class = scope
            .class::<Counter>("Counter")
            .constructor(move |_, (start,): (Option<f64>,)| Ok(Counter { total: Cell::new(start.unwrap_or(0.0)), log: RefCell::default(), _token: tokens.token() }))
            .method("add", |this, _, (n,): (f64,)| {
                this.total.set(this.total.get() + n);
                this.log.borrow_mut().push(n);
                Ok(this.total.get())
            })
            .method("visit", |this, scope, (list,): (Vec<f64>,)| {
                let function = scope.get::<Value>("visitor")?;
                list.iter().try_for_each(|n| function.call(scope, (*n + this.total.get(),)).map(drop))
            })
            .getter("log", |this, _| Ok(this.log.borrow().clone()))
            .accessor("total", |this, _| Ok(this.total.get()), Some(|this: &Counter, _: &mut Scope<'_>, n: f64| {
                this.total.set(n);
                Ok(())
            }))
            .finish()?;
        scope.set("Counter", class)?;
        let made = scope.host(Counter { total: Cell::new(7.0), log: RefCell::default(), _token: dropped.token() })?;
        scope.set("made", made)?;
        let host: Host<Counter> = made.to(scope)?;
        host.total.set(8.0);
        assert!(host.object().equals(scope, made));
        assert!(scope.global().to::<Host<Counter>>(scope).is_err() && made.to::<Host<u8>>(scope).is_err());
        let nothing = scope.class::<Count>("Nothing").finish()?;
        assert_eq!(nothing.construct(scope, ()).err().unwrap().to_string(), "TypeError: Nothing cannot be constructed");
        Ok(())
    })
    .unwrap();
    assert_eq!(number(&mut vm, "const c = new Counter(1); c.add(2); c.total = c.total * 10; c.add(3) + c.log.length"), 35.0);
    assert_eq!(number(&mut vm, "class Loud extends Counter { add(n) { return super.add(n) * 2 } } const l = new Loud; l.add(4) + (l instanceof Counter)"), 9.0);
    assert_eq!(number(&mut vm, "made instanceof Counter && made.add(1)"), 9.0);
    assert_eq!(number(&mut vm, "var seen = 0; var visitor = n => { seen += n; made.add(1) }; made.visit([1, 2]); seen"), 22.0);
    assert_eq!(fails(&mut vm, "Counter()").to_string(), "TypeError: Class constructor Counter cannot be invoked without 'new'");
    assert_eq!(fails(&mut vm, "c.add.call({}, 1)").to_string(), "TypeError: expected Counter, got an object");
    drop(vm);
    assert_eq!(dropped.get(), 3);
}

#[test]
fn freed_in_the_middle_of_a_collection() {
    struct Slow(Count, u32);
    impl Drop for Slow {
        fn drop(&mut self) {
            self.0 .0.fetch_add(1, Ordering::SeqCst);
            for _ in 0..self.1 {
                std::hint::spin_loop();
            }
        }
    }
    for turn in 0..40 {
        let count = Count::new();
        let seen = count.clone();
        let mut vm = Vm::new().unwrap();
        vm.enter(|scope| scope.set("Slow", scope.class::<Slow>("Slow").constructor(move |_, ()| Ok(Slow(seen.clone(), 200))).finish()?)).unwrap();
        number(&mut vm, "globalThis.kept = []; for (let i = 0; i < 6000; i++) { const made = new Slow; if (i % 3 === 0) kept.push(made) } 0");
        for _ in 0..turn {
            vm.idle(Duration::from_micros(50));
        }
        drop(vm);
        assert_eq!(count.get(), 6000);
    }
}

#[test]
fn bytes() {
    let mut vm = Vm::new().unwrap();
    vm.enter(|scope| -> Result<()> {
        for size in [0usize, 1, 100, 100_000 / SLOW as usize] {
            let data: Vec<u8> = (0..size).map(|i| i as u8).collect();
            let buffer = Bytes(data.clone()).into_js(scope)?;
            assert_eq!(buffer.to::<Bytes>(scope)?.0, data);
            assert_eq!(buffer.bytes(scope).unwrap(), &data[..]);
        }
        let view = scope.eval("a", "new Uint8Array([1, 2, 3, 4]).subarray(1, 3)")?;
        view.bytes(scope).unwrap()[0] = 9;
        assert_eq!(view.to::<Bytes>(scope)?.0, [9, 3]);
        assert_eq!(view.to::<String>(scope).err().unwrap().kind(), ErrorKind::Conversion);
        assert!(scope.object()?.bytes(scope).is_none() && scope.object()?.to::<Bytes>(scope).is_err() && scope.null().bytes(scope).is_none());
        let buffer = Bytes(vec![1; 64]).into_js(scope)?;
        buffer.detach(scope)?;
        assert_eq!(buffer.get(scope, "byteLength")?.to::<u8>(scope)?, 0);
        Ok(())
    })
    .unwrap();
}

#[test]
fn limits() {
    let mut vm = Vm::new().unwrap();
    vm.set_memory_limit(16 << 20);
    let told = (0..8).map(|doubled| Duration::from_millis(30 << doubled)).any(|time| {
        vm.set_time_limit(Some(time)).unwrap();
        let started = Instant::now();
        let error = fails(&mut vm, "for (;;);");
        assert!(started.elapsed() < time + Duration::from_secs(5));
        assert_eq!((error.kind(), error.message(), error.is_stop()), (ErrorKind::TimeLimit, "Time limit exceeded", true));
        error.stack().contains("test.js:1:")
    });
    assert!(told);
    vm.set_time_limit(Some(Duration::from_millis(250))).unwrap();
    assert_eq!(number(&mut vm, "2 + 2"), 4.0);
    vm.enter(|scope| {
        assert!(scope.eval("a", "try { for (;;); } catch { 1 }").is_err());
        assert_eq!(scope.eval("a", "1").err().unwrap().kind(), ErrorKind::TimeLimit);
        scope.set_time_limit(None).unwrap();
        assert!(scope.eval("a", "1").is_ok());
    });
    assert_eq!(fails(&mut vm, "{ const keep = []; for (;;) keep.push(new Array(1000).fill(1.5)) }").name(), "RangeError");
    assert!(vm.memory_used() < 32 << 20);
    vm.collect();
    assert_eq!(number(&mut vm, "2 + 2"), 4.0);
    let interrupter = vm.interrupter();
    let other = interrupter.clone();
    let thread = std::thread::spawn(move || {
        std::thread::sleep(Duration::from_millis(20));
        other.interrupt()
    });
    assert_eq!(fails(&mut vm, "for (;;);").kind(), ErrorKind::Interrupted);
    assert!(thread.join().unwrap());
    drop(vm);
    assert!(!interrupter.interrupt());
}

#[test]
fn an_error_is_told_when_the_time_ends_with_it() {
    let mut vm = Vm::new().unwrap();
    vm.set_time_limit(Some(Duration::from_millis(100))).unwrap();
    for part in ["name", "message", "stack"] {
        let source = format!("{{ const late = new RangeError('late'); Object.defineProperty(late, '{part}', {{ get() {{ for (;;); }} }}); throw late }}");
        let error = fails(&mut vm, &source);
        assert_eq!(error.kind(), ErrorKind::Exception);
        assert!(error.message().contains("late") || part == "message", "{error:?}");
        assert!(error.name().ends_with("Error") && !error.message().contains('\n'), "{error:?}");
    }
    assert_eq!(fails(&mut vm, "throw new Proxy({}, { get() { for (;;); } })").message(), "[Proxy]");
}

#[test]
fn numbers_out_of_all_measure() {
    let mut vm = Vm::new().unwrap();
    vm.enter(|scope| {
        for bytes in [isize::MIN, isize::MAX, isize::MAX, isize::MIN, -1, isize::MAX, isize::MIN] {
            scope.adjust_memory(bytes);
            let made = scope.eval("a", "({}) + ''").and_then(|text| text.to::<String>(scope));
            assert!(bytes == isize::MAX || made.unwrap() == "[object Object]");
        }
        for (length, shown) in [(3, 3), (65535, 65535), (1 << 16, 65535), (usize::MAX, 65535)] {
            assert_eq!(scope.raw_function("f", length, |scope, _| Ok(scope.null())).unwrap().length(scope).unwrap(), shown);
        }
    });
    for bytes in [0, usize::MAX, 1 << 63] {
        vm.set_memory_limit(bytes);
        assert_eq!(number(&mut vm, "1 + 1"), 2.0);
    }
    for limit in [Duration::MAX, Duration::ZERO] {
        vm.set_time_limit(Some(limit)).unwrap();
    }
    assert_eq!(fails(&mut vm, "for (;;);").kind(), ErrorKind::TimeLimit);
}

#[test]
fn sandbox() {
    let mut vm = Vm::new().unwrap();
    vm.enter(|scope| -> Result<()> {
        scope.remove_globals(&["SharedArrayBuffer", "not there"])?;
        scope.keep_globals(&["globalThis", "Math", "JSON", "Array", "eval", "Function"])?;
        scope.set("log", scope.function("log", |_, ()| Ok(1))?)?;
        scope.freeze_globals()?;
        scope.set_eval(false);
        Ok(())
    })
    .unwrap();
    assert_eq!(number(&mut vm, "[typeof Date, typeof Atomics, typeof SharedArrayBuffer].every(x => x === 'undefined') ? 1 : 0"), 1.0);
    assert_eq!(fails(&mut vm, "eval('1')").name(), "EvalError");
    assert_eq!(fails(&mut vm, "(() => {}).constructor('1')").name(), "EvalError");
    for change in ["Math.max = 1", "log.call = 1", "log = 1", "JSON = 1", "({}).__proto__.x = 1", "Array.prototype.map = 1"] {
        assert_eq!(fails(&mut vm, &format!("'use strict'; {change}")).name(), "TypeError", "{change}");
    }
    assert_eq!(number(&mut vm, "var own = [1, 2, 3].map(x => x * 2); own.push(log()); own.length"), 4.0);
}

struct Slow;

impl Loader for Slow {
    fn resolve(&self, specifier: &str, referrer: &str) -> Result<String> {
        if specifier == "denied" { Err(Error::msg(format_args!("{referrer} may not"))) } else { Ok(specifier.into()) }
    }
    fn load(&self, name: &str, kind: &str) -> Result<Option<String>> {
        assert_ne!(name, "panics");
        Ok(match (name, kind) {
            ("data", "json") => Some("{ \"n\": 5 }".into()),
            ("late", _) => Some("await null; export default 3".into()),
            _ => None,
        })
    }
}

#[test]
fn modules() {
    let mut vm = Vm::new().unwrap();
    assert_eq!(vm.enter(|scope| scope.import("x").map(drop)).unwrap_err().name(), "TypeError");
    vm.set_loader(HashMap::from([
        ("lib/a.js".to_string(), "import { b } from './sub/b.js'; export const a = b + 1"),
        ("lib/sub/b.js".to_string(), "import { c } from '../../c.js'; export const b = c * 10"),
        ("c.js".to_string(), "export const c = 4"),
    ]));
    let run = |vm: &mut Vm, source: &str| {
        vm.enter(|scope| {
            let promise = scope.eval_module("main.js", source)?;
            scope.run_jobs()?;
            match promise.promise_state(scope) {
                PromiseState::Fulfilled(space) => space.get(scope, "default")?.to::<f64>(scope),
                PromiseState::Rejected(reason) => Err(Error::thrown(scope, reason)),
                _ => Err(Error::msg("pending")),
            }
        })
    };
    assert_eq!(run(&mut vm, "import { a } from './lib/a.js'; export default a").unwrap(), 41.0);
    assert!(run(&mut vm, "import './none.js'").unwrap_err().message().contains("none.js"));
    vm.set_loader(Slow);
    assert_eq!(run(&mut vm, "import late from 'late'; import data from 'data' with { type: 'json' }; export default late + data.n").unwrap(), 8.0);
    assert_eq!(run(&mut vm, "import 'denied'").unwrap_err().message(), "main.js may not");
    let hook = std::panic::take_hook();
    std::panic::set_hook(Box::new(|_| {}));
    assert_eq!(run(&mut vm, "import 'panics'").unwrap_err().kind(), ErrorKind::Panic);
    std::panic::set_hook(hook);
}

#[test]
fn console() {
    let mut vm = Vm::new().unwrap();
    let heard: Arc<std::sync::Mutex<Vec<(Level, String)>>> = Arc::default();
    let log = heard.clone();
    vm.set_console(move |level, text| log.lock().unwrap().push((level, text.into())));
    number(&mut vm, "console.log('a', 1); console.error([2]); 0");
    assert_eq!(*heard.lock().unwrap(), [(Level::Info, "a 1\n".to_string()), (Level::Error, "[ 2 ]\n".to_string())]);
}

#[test]
fn many_threads() {
    let work = "{ const m = new Map; for (let i = 0; i < 2000; i++) m.set('k' + i % 50, { i }); let s = 0; for (const v of m.values()) s += v.i; s + call(2) }";
    let vms: Vec<Vm> = (0..8).map(|_| Vm::new().unwrap()).collect();
    let threads: Vec<_> = vms
        .into_iter()
        .map(|mut vm| {
            std::thread::spawn(move || {
                let calls = Arc::new(AtomicUsize::new(0));
                let seen = calls.clone();
                vm.enter(|scope| scope.set("call", scope.function("call", move |_, (n,): (f64,)| Ok(n + seen.fetch_add(1, Ordering::Relaxed) as f64))?)).unwrap();
                let first = number(&mut vm, work);
                for i in 1..50 / SLOW {
                    assert_eq!(number(&mut vm, work), first + f64::from(i));
                }
                vm
            })
        })
        .collect();
    for (index, thread) in threads.into_iter().enumerate() {
        let mut vm = thread.join().unwrap();
        assert!(number(&mut vm, "call(0)") > index as f64 * 0.0);
    }
}

#[test]
fn nested_vms() {
    let mut outer = Vm::new().unwrap();
    let inner = std::sync::Mutex::new(Vm::new().unwrap());
    outer
        .enter(|scope| {
            let run = move |_: &mut Scope<'_>, (source,): (String,)| inner.lock().unwrap().enter(|scope| scope.eval("inner", &source)?.to_number(scope));
            scope.set("run", scope.function("run", run)?)
        })
        .unwrap();
    assert_eq!(number(&mut outer, "run('6 * 7') + 1"), 43.0);
    assert_eq!(fails(&mut outer, "run('null.x')").name(), "TypeError");
    let mut other = Vm::new().unwrap();
    let sum = outer.enter(|a| other.enter(|b| a.eval("a", "1").unwrap().to_number(a).unwrap() + b.eval("b", "2").unwrap().to_number(b).unwrap()));
    assert_eq!(sum, 3.0);
}

#[test]
fn hostile_arguments() {
    let mut vm = Vm::new().unwrap();
    vm.enter(|scope| -> Result<()> {
        scope.set("strings", scope.function("strings", |_, (list,): (Vec<String>,)| Ok(list.len()))?)?;
        scope.set("values", scope.raw_function("values", 1, |scope, args| args.to::<Vec<Value>>(scope, 0)?.len().into_js(scope))?)?;
        Ok(())
    })
    .unwrap();
    assert_eq!(number(&mut vm, "strings(Array(100000).fill('x'))"), 100_000.0);
    if !cfg!(debug_assertions) {
        assert_eq!(number(&mut vm, "strings(Array(2e7).fill('x'))"), 2e7);
        assert_eq!(fails(&mut vm, "values(Array(2e7).fill({}))").name(), "RangeError");
    }
    assert_eq!(fails(&mut vm, "strings(new Proxy([], {}))").kind(), ErrorKind::Exception);
    assert_eq!(number(&mut vm, "strings(['a'])"), 1.0);
}

#[test]
fn deep_recursion_through_the_host() {
    for size in [256, 512, 2048, 8192] {
        let run = || {
            let mut vm = Vm::new().unwrap();
            vm.enter(|scope| scope.set("call", scope.raw_function("call", 1, |scope, args| args[0].call(scope, &args[1..]))?)).unwrap();
            assert!(number(&mut vm, "let n = 0; try { (function f() { n++; return call(f) + 1 })() } catch (e) { e instanceof RangeError ? n : 0 }") > 1.0);
            assert_eq!(fails(&mut vm, "(function f() { return call(f) + 1 })()").name(), "RangeError");
        };
        std::thread::Builder::new().stack_size(size << 10).spawn(run).unwrap().join().unwrap();
    }
}

struct Point(f64, f64);

impl<'s> FromJs<'s> for Point {
    const OWNED: bool = true;
    fn from_js(scope: &Scope<'s>, value: Value<'s>) -> Result<Self> {
        Ok(Point(value.get(scope, "x")?.to(scope)?, value.get(scope, "y")?.to(scope)?))
    }
}

struct Pair<T>(T, T);

impl<'s, T: FromJs<'s>> FromJs<'s> for Pair<T> {
    const OWNED: bool = T::OWNED;
    fn from_js(scope: &Scope<'s>, value: Value<'s>) -> Result<Self> {
        Ok(Pair(value.get(scope, 0)?.to(scope)?, value.get(scope, 1)?.to(scope)?))
    }
}

#[test]
fn conversions_written_for_the_first_release() {
    let mut vm = Vm::new().unwrap();
    vm.enter(|scope| {
        let points: Vec<Pair<Point>> = scope.eval("points.js", "Array.from({ length: 1000 }, (_, x) => [{ x, y: 1 }, { x: 2, y: 3 }])")?.to(scope)?;
        assert_eq!(points.iter().map(|Pair(a, b)| a.0 * a.1 + b.0 * b.1).sum::<f64>(), 499500.0 + 6000.0);
        Ok::<(), Error>(())
    })
    .unwrap();
}
