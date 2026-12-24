use crate::convert::IntoJs;
use crate::error::{contain, Error, ErrorKind, Result};
use crate::reference::{lock, Ref, Resolver};
use crate::scope::Scope;
use crate::value::{PromiseState, Value};
use crate::vm::Vm;
use std::cell::{Cell, RefCell};
use std::collections::{HashMap, VecDeque};
use std::future::Future;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::pin::Pin;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::task::{Context, Poll, Wake, Waker};

type Settled = Box<dyn for<'s> FnOnce(&Scope<'s>) -> Result<Value<'s>> + Send>;
type Work = Pin<Box<dyn Future<Output = Settled> + Send>>;

fn settled(settle: impl for<'s> FnOnce(&Scope<'s>) -> Result<Value<'s>> + Send + 'static) -> Settled {
    Box::new(settle)
}

#[derive(Default)]
struct Ready {
    tasks: Vec<u64>,
    waker: Option<Waker>,
}

struct Bell {
    task: u64,
    rung: AtomicBool,
    ready: Arc<Mutex<Ready>>,
}

impl Wake for Bell {
    fn wake(self: Arc<Self>) {
        let waker = {
            let mut ready = lock(&self.ready);
            if !self.rung.swap(true, Ordering::Relaxed) {
                ready.tasks.push(self.task);
            }
            ready.waker.take()
        };
        if let Some(waker) = waker {
            waker.wake();
        }
    }
}

struct Task {
    work: Work,
    bell: Arc<Bell>,
    resolver: Resolver,
}

#[derive(Default)]
pub(crate) struct Tasks {
    all: RefCell<HashMap<u64, Task>>,
    next: Cell<u64>,
    ready: Arc<Mutex<Ready>>,
    done: RefCell<VecDeque<(Resolver, Settled)>>,
}

const ROUNDS: usize = 64;

impl Tasks {
    pub fn add<P, R>(&self, future: P, resolver: Resolver)
    where
        P: Future<Output = Result<R>> + Send + 'static,
        R: for<'c> IntoJs<'c> + Send + 'static,
    {
        let work = async move {
            let result = future.await;
            settled(move |scope| result?.into_js(scope))
        };
        let task = self.next.get();
        self.next.set(task + 1);
        let bell = Arc::new(Bell { task, rung: AtomicBool::new(true), ready: self.ready.clone() });
        self.all.borrow_mut().insert(task, Task { work: Box::pin(work), bell, resolver });
        lock(&self.ready).tasks.push(task);
    }

    pub fn clear(&self) {
        for (_, task) in self.all.take() {
            contain(|| drop(task));
        }
        for done in self.done.take() {
            contain(|| drop(done));
        }
    }

    fn listen(&self, waker: &Waker) {
        lock(&self.ready).waker = Some(waker.clone());
    }

    fn next(&self) -> Option<(Resolver, Settled)> {
        self.done.borrow_mut().pop_front()
    }

    fn poll(&self) -> bool {
        let ready = std::mem::take(&mut lock(&self.ready).tasks);
        for id in ready {
            let Some(mut task) = self.all.borrow_mut().remove(&id) else { continue };
            task.bell.rung.store(false, Ordering::Relaxed);
            let waker = Waker::from(task.bell.clone());
            match catch_unwind(AssertUnwindSafe(|| task.work.as_mut().poll(&mut Context::from_waker(&waker)))) {
                Ok(Poll::Pending) => drop(self.all.borrow_mut().insert(id, task)),
                Ok(Poll::Ready(result)) => self.done.borrow_mut().push_back((task.resolver, result)),
                Err(payload) => self.done.borrow_mut().push_back((task.resolver, settled(move |_| Err(Error::panicked(payload))))),
            }
        }
        !self.done.borrow().is_empty()
    }
}

impl Vm {
    fn turn(&mut self, cx: &Context<'_>) -> Result<Poll<()>> {
        self.core().tasks.listen(cx.waker());
        for _ in 0..ROUNDS {
            let idle = !self.core().tasks.poll();
            self.enter(|scope| {
                while let Some((resolver, value)) = scope.core().tasks.next() {
                    match value(scope) {
                        Ok(value) => resolver.resolve(scope, value)?,
                        Err(error) => resolver.reject(scope, error)?,
                    }
                }
                if scope.has_jobs() { scope.run_jobs() } else { Ok(()) }
            })?;
            let tasks = &self.core().tasks;
            if idle && lock(&tasks.ready).tasks.is_empty() {
                return Ok(if tasks.all.borrow().is_empty() { Poll::Ready(()) } else { Poll::Pending });
            }
        }
        cx.waker().wake_by_ref();
        Ok(Poll::Pending)
    }

    pub fn drive(&mut self) -> Drive<'_> {
        Drive(self)
    }

    pub fn settle<'a>(&'a mut self, promise: &Ref) -> Settle<'a> {
        Settle { vm: self, promise: promise.clone() }
    }
}

pub struct Drive<'a>(&'a mut Vm);

impl Future for Drive<'_> {
    type Output = Result<()>;
    fn poll(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Result<()>> {
        match self.get_mut().0.turn(cx) {
            Ok(poll) => poll.map(Ok),
            Err(error) => Poll::Ready(Err(error)),
        }
    }
}

pub struct Settle<'a> {
    vm: &'a mut Vm,
    promise: Ref,
}

impl Future for Settle<'_> {
    type Output = Result<Ref>;
    fn poll(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Result<Ref>> {
        let this = self.get_mut();
        let turn = match this.vm.turn(cx) {
            Ok(turn) => turn,
            Err(error) => return Poll::Ready(Err(error)),
        };
        let promise = &this.promise;
        let state = this.vm.enter(|scope| {
            let value = promise.get(scope)?;
            match value.promise_state(scope) {
                PromiseState::Fulfilled(value) => Ok(Some(scope.hold(value))),
                PromiseState::Rejected(reason) => Err(Error::caught(scope, reason)),
                PromiseState::NotAPromise => Ok(Some(scope.hold(value))),
                PromiseState::Pending => Ok(None),
            }
        });
        match (state, turn) {
            (Ok(Some(value)), _) => Poll::Ready(Ok(value)),
            (Ok(None), Poll::Pending) => Poll::Pending,
            (Ok(None), Poll::Ready(())) => Poll::Ready(Err(Error::new(ErrorKind::Stalled, "Error", "the promise is pending and nothing is left to run"))),
            (Err(error), _) => Poll::Ready(Err(error)),
        }
    }
}
