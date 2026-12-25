use day::*;
use std::collections::HashMap;
use std::future::Future;
use std::pin::Pin;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::task::{Context, Poll, Wake, Waker};
use std::time::Duration;

#[derive(Default)]
struct Park {
    woken: Mutex<bool>,
    bell: Condvar,
}

impl Wake for Park {
    fn wake(self: Arc<Self>) {
        *self.woken.lock().unwrap() = true;
        self.bell.notify_one();
    }
}

fn block_on<F: Future>(future: F) -> F::Output {
    let park = Arc::new(Park::default());
    let waker = Waker::from(park.clone());
    let mut future = std::pin::pin!(future);
    loop {
        if let Poll::Ready(output) = future.as_mut().poll(&mut Context::from_waker(&waker)) {
            return output;
        }
        let mut woken = park.woken.lock().unwrap();
        while !*woken {
            woken = park.bell.wait(woken).unwrap();
        }
        *woken = false;
    }
}

#[derive(Default)]
struct Timer {
    state: Arc<Mutex<(bool, Option<Waker>)>>,
    started: bool,
    delay: u64,
}

impl Future for Timer {
    type Output = ();
    fn poll(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<()> {
        if !self.started {
            self.started = true;
            let (state, delay) = (self.state.clone(), self.delay);
            std::thread::spawn(move || {
                std::thread::sleep(Duration::from_millis(delay));
                let mut state = state.lock().unwrap();
                state.0 = true;
                if let Some(waker) = state.1.take() {
                    waker.wake();
                }
            });
        }
        let mut state = self.state.lock().unwrap();
        if state.0 {
            return Poll::Ready(());
        }
        state.1 = Some(cx.waker().clone());
        Poll::Pending
    }
}

fn sleep(delay: u64) -> Timer {
    Timer { delay, ..Timer::default() }
}

fn prepared() -> Vm {
    let mut vm = Vm::new().unwrap();
    vm.enter(|scope| -> Result<()> {
        let wait = scope.async_function("wait", |_, (delay, value): (u64, String)| {
            if delay > 1000 {
                return Err(Error::range_error("too long"));
            }
            Ok(async move {
                sleep(delay).await;
                if value == "fail" { Err(Error::type_error("asked to")) } else { Ok(value) }
            })
        })?;
        scope.set("wait", wait)?;
        scope.set("boom", scope.async_function("boom", |_, ()| Ok(async { if true { panic!("in a future") } Ok(()) }))?)
    })
    .unwrap();
    vm
}

fn run(vm: &mut Vm, source: &str) -> Result<String> {
    let promise = vm.enter(|scope| scope.eval("test.js", source).map(|promise| scope.hold(promise)))?;
    let value = block_on(vm.settle(&promise))?;
    vm.enter(|scope| value.get(scope)?.to_text(scope))
}

#[test]
fn settles() {
    let mut vm = prepared();
    assert_eq!(run(&mut vm, "(async () => (await Promise.all([wait(20, 'a'), wait(1, 'b'), wait(10, 'c')])).join(''))()").unwrap(), "abc");
    assert_eq!(run(&mut vm, "(async () => { const order = []; await Promise.all([[300, 'x'], [1, 'y']].map(async ([t, v]) => order.push(await wait(t, v)))); return order })()").unwrap(), "y,x");
    assert_eq!(run(&mut vm, "(async () => { try { await wait(1, 'fail') } catch (e) { return e.name } })()").unwrap(), "TypeError");
    assert_eq!(run(&mut vm, "wait(1, 'fail')").unwrap_err().to_string(), "TypeError: asked to");
    assert_eq!(run(&mut vm, "wait(5000, '')").unwrap_err().to_string(), "RangeError: too long");
    assert_eq!(run(&mut vm, "7").unwrap(), "7");
    assert_eq!(run(&mut vm, "new Promise(() => {})").unwrap_err().kind(), ErrorKind::Stalled);
    let hook = std::panic::take_hook();
    std::panic::set_hook(Box::new(|_| {}));
    assert_eq!(run(&mut vm, "boom()").unwrap_err().kind(), ErrorKind::Panic);
    std::panic::set_hook(hook);
}

#[test]
fn a_busy_future_lets_others_run() {
    let mut vm = Vm::new().unwrap();
    let ready = Arc::new(AtomicUsize::new(0));
    let seen = ready.clone();
    let busy = std::future::poll_fn(move |cx| {
        if seen.load(Ordering::SeqCst) == 1 {
            return Poll::Ready(Ok(1));
        }
        cx.waker().wake_by_ref();
        Poll::Pending
    });
    vm.enter(|scope| scope.spawn(busy).map(drop)).unwrap();
    let mut turns = 0;
    block_on(std::future::poll_fn(|cx| {
        turns += 1;
        if turns == 3 {
            ready.store(1, Ordering::SeqCst);
        }
        Pin::new(&mut vm.drive()).poll(cx)
    }))
    .unwrap();
    assert_eq!(turns, 3);
}

#[test]
fn a_stop_loses_no_other_result() {
    let mut vm = Vm::new().unwrap();
    vm.enter(|scope| -> Result<()> {
        for name in ["first", "second", "third"] {
            scope.set(name, scope.spawn(async move { Ok(HashMap::from([("name", name)])) })?)?;
        }
        scope.eval(
            "a",
            "Object.defineProperty(Object.prototype, 'then', { get() { if (this.name === 'first') for (;;); } }); \
             var seen = []; for (const promise of [first, second, third]) promise.then(value => seen.push(value.name))",
        )?;
        Ok(())
    })
    .unwrap();
    vm.set_time_limit(Some(Duration::from_millis(20))).unwrap();
    assert_eq!(block_on(vm.drive()).unwrap_err().kind(), ErrorKind::TimeLimit);
    vm.set_time_limit(None).unwrap();
    block_on(vm.drive()).unwrap();
    assert_eq!(run(&mut vm, "seen.join()").unwrap(), "second,third");
}

#[test]
fn drives() {
    let mut vm = prepared();
    vm.enter(|scope| scope.eval("a", "globalThis.done = 0; for (let i = 0; i < 20; i++) wait(i % 5, '').then(() => done++); wait(1, 'fail')").map(drop)).unwrap();
    block_on(vm.drive()).unwrap();
    vm.enter(|scope| {
        assert_eq!(scope.get::<u32>("done").unwrap(), 20);
        assert_eq!(scope.next_rejection().unwrap().message(), "asked to");
        assert!(scope.next_rejection().is_none());
        scope.eval("a", "queueMicrotask(() => { throw 'job' }); queueMicrotask(() => done++)").unwrap();
    });
    assert_eq!(block_on(vm.drive()).unwrap_err().to_string(), "job");
    block_on(vm.drive()).unwrap();
    vm.enter(|scope| assert_eq!(scope.get::<u32>("done").unwrap(), 21));
}

#[test]
fn stops_inside_jobs() {
    let mut vm = prepared();
    vm.set_time_limit(Some(Duration::from_millis(100))).unwrap();
    let mut stopped = run(&mut vm, "globalThis.begun = 0; wait(1, '').then(() => { begun++; for (;;); })").map(drop);
    while vm.enter(|scope| scope.get::<u32>("begun")).unwrap() == 0 {
        assert_eq!(stopped.unwrap_err().kind(), ErrorKind::TimeLimit);
        stopped = block_on(vm.drive());
    }
    assert_eq!(stopped.unwrap_err().kind(), ErrorKind::TimeLimit);
    assert_eq!(run(&mut vm, "wait(200, 'after' + begun)").unwrap(), "after1");
}

#[test]
fn unfinished_work_is_dropped() {
    struct Guard(Arc<AtomicUsize>);
    impl Drop for Guard {
        fn drop(&mut self) {
            self.0.fetch_add(1, Ordering::SeqCst);
        }
    }
    let count = Arc::new(AtomicUsize::new(0));
    let mut vm = Vm::new().unwrap();
    vm.enter(|scope| {
        for _ in 0..3 {
            let (guard, kept) = (Guard(count.clone()), scope.hold(scope.global()));
            scope.spawn(async move {
                std::future::pending::<()>().await;
                drop((guard, kept));
                Ok(())
            })
            .unwrap();
        }
    });
    assert!(Pin::new(&mut vm.drive()).poll(&mut Context::from_waker(Waker::noop())).is_pending());
    drop(vm);
    assert_eq!(count.load(Ordering::SeqCst), 3);
}

#[test]
fn moves_between_threads_while_waiting() {
    let mut vm = prepared();
    let promise = vm.enter(|scope| scope.hold(scope.eval("a", "(async () => { let s = ''; for (let i = 0; i < 5; i++) s += await wait(1, 'z'); return s })()").unwrap()));
    let mut future = Box::pin(async move {
        let value = vm.settle(&promise).await?;
        vm.enter(|scope| value.get(scope)?.to_text(scope))
    });
    let output = loop {
        let (step, back) = std::thread::spawn(move || {
            let poll = future.as_mut().poll(&mut Context::from_waker(Waker::noop()));
            (poll, future)
        })
        .join()
        .unwrap();
        future = back;
        if let Poll::Ready(output) = step {
            break output;
        }
        std::thread::sleep(Duration::from_millis(1));
    };
    assert_eq!(output.unwrap(), "zzzzz");
}

#[test]
fn resolvers() {
    let mut vm = Vm::new().unwrap();
    let (promise, resolver) = vm.enter(|scope| scope.promise().map(|(promise, resolver)| (scope.hold(promise), resolver))).unwrap();
    vm.enter(|scope| resolver.resolve(scope, vec![1, 2])).unwrap();
    let value = block_on(vm.settle(&promise)).unwrap();
    assert_eq!(vm.enter(|scope| value.get(scope)?.to::<Vec<u8>>(scope)).unwrap(), [1, 2]);
}
