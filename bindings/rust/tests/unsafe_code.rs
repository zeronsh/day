use day::*;
use std::cell::Cell;
use std::collections::BTreeMap;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Arc;
use std::future::Future;
use std::task::{Context, Poll, Waker};

struct Token(Arc<AtomicUsize>);

impl Drop for Token {
    fn drop(&mut self) {
        self.0.fetch_add(1, Ordering::SeqCst);
    }
}

#[test]
fn conversions() {
    let mut vm = Vm::new().unwrap();
    vm.enter(|scope| -> Result<()> {
        for text in ["", "short", &"long\u{e9}".repeat(100)] {
            assert_eq!(scope.value(text)?.to::<String>(scope)?, text);
            assert_eq!(scope.value(text)?.with_str(scope, str::len), Some(text.len()));
        }
        assert_eq!(scope.value(u64::MAX)?.to::<u64>(scope)?, u64::MAX);
        assert_eq!(scope.value(i64::MIN)?.to::<i64>(scope)?, i64::MIN);
        assert_eq!(scope.value(vec![vec![1u8, 2], vec![]])?.to::<Vec<Vec<u8>>>(scope)?, [vec![1, 2], vec![]]);
        let map = BTreeMap::from([("a".to_string(), "x".to_string()), ("b".to_string(), "y".to_string())]);
        assert_eq!(scope.value(map.clone())?.to::<BTreeMap<String, String>>(scope)?, map);
        for size in [0, 3, 64, 1000] {
            let bytes = Bytes((0..size).map(|i| i as u8).collect());
            let buffer = scope.value(bytes.clone())?;
            assert_eq!(buffer.to::<Bytes>(scope)?, bytes);
            for byte in buffer.bytes(scope).unwrap() {
                *byte = byte.wrapping_add(1);
            }
            assert_eq!(buffer.to::<Bytes>(scope)?.0, bytes.0.iter().map(|byte| byte.wrapping_add(1)).collect::<Vec<u8>>());
        }
        assert_eq!(scope.value(1)?.to::<String>(scope).unwrap_err().kind(), ErrorKind::Conversion);
        Ok(())
    })
    .unwrap();
}

#[test]
fn callbacks_and_host_data() {
    let count = Arc::new(AtomicUsize::new(0));
    let mut vm = Vm::new().unwrap();
    let total = vm.enter(|scope| -> Result<f64> {
        let token = Token(count.clone());
        let calls = Cell::new(0.0);
        let add = scope.function("add", move |_, (a, b): (f64, f64)| {
            let _ = &token;
            calls.set(calls.get() + 1.0);
            Ok(a + b + calls.get())
        })?;
        let twice = scope.raw_function("twice", 1, |scope, args| {
            let first = args[0].call(scope, &args[1..])?;
            args[0].call_on(scope, args.this(), (first, 1))
        })?;
        let made = twice.call(scope, (add, 1, 2))?.to::<f64>(scope)?;
        let tokens = count.clone();
        let class = scope
            .class::<(Cell<f64>, Token)>("Pair")
            .constructor(move |_, (start,): (f64,)| Ok((Cell::new(start), Token(tokens.clone()))))
            .constructor({
                let tokens = count.clone();
                move |_, (start,): (f64,)| Ok((Cell::new(start * 2.0), Token(tokens.clone())))
            })
            .method("add", |this, _, (n,): (f64,)| Ok(this.0.replace(this.0.get() + n)))
            .getter("total", |this, _| Ok(this.0.get()))
            .finish()?;
        let pair = class.construct(scope, (5,))?;
        pair.call_method(scope, "add", (1,))?;
        let host: Host<(Cell<f64>, Token)> = pair.to(scope)?;
        host.0.set(host.0.get() + made);
        assert!(pair.to::<Host<u8>>(scope).is_err() && scope.host(1u8)?.to::<Host<u8>>(scope).is_ok_and(|host| *host == 1));
        drop(scope.class::<u8>("Unfinished").constructor(|_, ()| Ok(1)));
        Ok(host.data().0.get())
    });
    assert_eq!(total.unwrap(), 18.0);
    drop(vm);
    assert_eq!(count.load(Ordering::SeqCst), 2);
}

#[test]
fn panics_and_errors() {
    let hook = std::panic::take_hook();
    std::panic::set_hook(Box::new(|_| {}));
    let mut vm = Vm::new().unwrap();
    vm.enter(|scope| -> Result<()> {
        let boom = scope.function("boom", |_, ()| -> Result<()> { std::panic::panic_any(7u8) })?;
        let through = scope.raw_function("through", 1, |scope, args| args[0].call(scope, ()))?;
        let error = through.call(scope, (boom,)).err().unwrap();
        assert_eq!(*error.into_panic().unwrap().downcast::<u8>().unwrap(), 7);
        drop(boom.call(scope, ()).err());
        let object = scope.object()?;
        let fails = scope.raw_function("fails", 1, |scope, args| Err(Error::thrown(scope, args[0])))?;
        let error = through.call(scope, (scope.raw_function("", 0, |_, _| Err(Error::range_error("far")))?,)).err().unwrap();
        assert_eq!((error.name(), error.message()), ("RangeError", "far"));
        assert!(fails.call(scope, (object,)).err().unwrap().value().unwrap().get(scope)?.equals(scope, object));
        Ok(())
    })
    .unwrap();
    assert!(std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| vm.enter(|scope| scope.nested(|_| panic!("outside"))))).is_err());
    vm.enter(|scope| scope.eval("a", "1").map(drop)).unwrap();
    std::panic::set_hook(hook);
}

#[test]
fn references_and_scopes() {
    let mut vm = Vm::new().unwrap();
    let held = vm.enter(|scope| scope.hold(scope.value("kept").unwrap()));
    let copies: Vec<Ref> = (0..4).map(|_| held.clone()).collect();
    std::thread::scope(|threads| copies.into_iter().for_each(|copy| drop(threads.spawn(move || drop(copy)))));
    vm.enter(|scope| -> Result<()> {
        assert_eq!(held.get(scope)?.to::<String>(scope)?, "kept");
        drop(held);
        let list = scope.array(&[])?;
        for i in 0..5 {
            scope.nested(|inner| list.set(inner, i, inner.value("item")?))?;
        }
        let last = scope.nested_value(|inner| list.get(inner, 4))?;
        assert_eq!(last.to::<String>(scope)?, "item");
        drop(scope.hold(last));
        Ok(())
    })
    .unwrap();
    let late = vm.enter(|scope| scope.hold(scope.global()));
    let interrupter = vm.interrupter();
    let vm = std::thread::spawn(move || {
        vm.enter(|scope| scope.set("moved", true)).unwrap();
        vm
    });
    let vm = vm.join().unwrap();
    assert!(interrupter.interrupt());
    drop(vm);
    assert!(!interrupter.interrupt());
    drop(late);
}

#[test]
fn references_dropped_everywhere() {
    let (mut one, mut two) = (Vm::new().unwrap(), Vm::new().unwrap());
    let left = one.enter(|scope| {
        let first = scope.hold(scope.value("first").unwrap());
        let copy = first.clone();
        drop(first);
        assert_eq!(copy.get(scope).unwrap().to::<String>(scope).unwrap(), "first");
        let again = copy.clone();
        std::thread::scope(|threads| drop(threads.spawn(move || drop(copy))));
        assert_eq!(again.get(scope).unwrap().to::<String>(scope).unwrap(), "first");
        let outer = scope.hold(scope.value("outer").unwrap());
        let inner = two.enter(|within| {
            drop(outer);
            let late = scope.hold(scope.value("late").unwrap());
            assert_eq!(late.get(within).err().unwrap().kind(), ErrorKind::Foreign);
            (late, within.hold(within.global()), within.hold(within.global()))
        });
        assert_eq!(inner.0.get(scope).unwrap().to::<String>(scope).unwrap(), "late");
        scope.set("keeper", scope.host((again, scope.hold(scope.global()))).unwrap()).unwrap();
        let kept = scope.function("kept", { let held = inner.0.clone(); move |_, ()| { let _ = &held; Ok(()) } }).unwrap();
        scope.set("kept", kept).unwrap();
        inner
    });
    let copies: Vec<Ref> = [&left.0, &left.1, &left.0].map(Ref::clone).into();
    drop(two);
    let dropping = std::thread::spawn(move || drop(left));
    drop(one);
    let last = copies[0].clone();
    drop(copies);
    dropping.join().unwrap();
    std::thread::spawn(move || drop(last.clone())).join().unwrap();
}

#[test]
fn futures() {
    let mut vm = Vm::new().unwrap();
    let mut polled = false;
    let value = "ready".to_string();
    let promise = vm.enter(|scope| {
        let work = std::future::poll_fn(move |cx| {
            if std::mem::replace(&mut polled, true) {
                return Poll::Ready(());
            }
            let waker = cx.waker().clone();
            std::thread::spawn(move || waker.wake());
            Poll::Pending
        });
        let promise = scope.spawn(async move {
            work.await;
            Ok(value)
        });
        scope.hold(promise.unwrap())
    });
    let mut settle = Box::pin(vm.settle(&promise));
    let value = loop {
        if let Poll::Ready(value) = settle.as_mut().poll(&mut Context::from_waker(Waker::noop())) {
            break value.unwrap();
        }
        std::thread::yield_now();
    };
    drop(settle);
    assert_eq!(vm.enter(|scope| value.get(scope)?.to::<String>(scope)).unwrap(), "ready");
    vm.enter(|scope| drop(scope.spawn(std::future::pending::<Result<()>>())));
}
