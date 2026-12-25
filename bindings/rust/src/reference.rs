use crate::convert::IntoJs;
use crate::error::{Error, ErrorKind, Result};
use crate::raw;
use crate::scope::Scope;
use crate::value::Value;
use std::cell::Cell;
use std::collections::HashMap;
use std::mem::ManuallyDrop;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

struct Pointer(*mut raw::day_vm);
unsafe impl Send for Pointer {}

pub(crate) struct Shared {
    vm: Mutex<Pointer>,
    held: AtomicUsize,
    away: Mutex<Away>,
    stale: AtomicBool,
}

#[derive(Default)]
struct Away {
    dropped: Vec<raw::day_ref>,
    copies: HashMap<u64, usize>,
    closed: bool,
}

#[derive(Clone, Copy)]
struct Entered {
    shared: *const Shared,
    vm: *mut raw::day_vm,
}

thread_local! {
    static ENTERED: Cell<Entered> = const { Cell::new(NOWHERE) };
}

const NOWHERE: Entered = Entered { shared: std::ptr::null(), vm: std::ptr::null_mut() };

pub(crate) struct Entry(Entered);

impl Entry {
    #[inline]
    pub fn new(shared: &Arc<Shared>, vm: *mut raw::day_vm) -> Entry {
        Entry(ENTERED.replace(Entered { shared: Arc::as_ptr(shared), vm }))
    }

    #[inline]
    pub fn nowhere() -> Entry {
        Entry(ENTERED.replace(NOWHERE))
    }
}

impl Drop for Entry {
    #[inline]
    fn drop(&mut self) {
        ENTERED.set(self.0);
    }
}

pub(crate) fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(PoisonError::into_inner)
}

impl Shared {
    #[inline]
    pub fn new(vm: *mut raw::day_vm) -> Arc<Shared> {
        Arc::new(Shared { vm: Mutex::new(Pointer(vm)), held: AtomicUsize::new(0), away: Mutex::default(), stale: AtomicBool::new(false) })
    }

    pub fn interrupt(&self) -> bool {
        let vm = lock(&self.vm);
        if vm.0.is_null() {
            return false;
        }
        unsafe { raw::day_interrupt(vm.0) };
        true
    }

    pub fn close(self: &Arc<Self>) {
        lock(&self.vm).0 = std::ptr::null_mut();
        let mut away = lock(&self.away);
        away.closed = true;
        for _ in away.dropped.len()..self.held.load(Ordering::Relaxed) + away.copies.values().sum::<usize>() {
            std::mem::forget(self.clone());
        }
    }

    #[inline]
    pub fn flush(&self) {
        if self.stale.load(Ordering::Relaxed) {
            self.drop_stale();
        }
    }

    #[cold]
    fn drop_stale(&self) {
        let refs = {
            let mut away = lock(&self.away);
            self.stale.store(false, Ordering::Relaxed);
            std::mem::take(&mut away.dropped)
        };
        let vm = lock(&self.vm).0;
        self.count(self.held.load(Ordering::Relaxed) - refs.len());
        for held in refs {
            unsafe { raw::day_drop(vm, held) };
        }
    }

    #[inline]
    fn borrowed(self: &Arc<Self>) -> ManuallyDrop<Arc<Shared>> {
        ManuallyDrop::new(unsafe { Arc::from_raw(Arc::as_ptr(self)) })
    }

    #[inline]
    fn count(&self, held: usize) {
        self.held.store(held, Ordering::Relaxed);
    }
}

pub struct Ref {
    shared: ManuallyDrop<Arc<Shared>>,
    held: raw::day_ref,
    copied: AtomicBool,
}

impl Drop for Ref {
    #[inline]
    fn drop(&mut self) {
        let entered = ENTERED.get();
        if !*self.copied.get_mut() && entered.shared == Arc::as_ptr(&self.shared) {
            self.shared.count(self.shared.held.load(Ordering::Relaxed) - 1);
            return unsafe { raw::day_drop(entered.vm, self.held) };
        }
        self.drop_away();
    }
}

impl Clone for Ref {
    fn clone(&self) -> Ref {
        let mut away = lock(&self.shared.away);
        if away.closed {
            std::mem::forget(Arc::clone(&self.shared));
        } else {
            *away.copies.entry(self.held.bits).or_default() += 1;
        }
        self.copied.store(true, Ordering::Relaxed);
        Ref { shared: self.shared.borrowed(), held: self.held, copied: AtomicBool::new(true) }
    }
}

impl Ref {
    #[inline]
    pub(crate) fn new(scope: &Scope<'_>, value: Value<'_>) -> Ref {
        let shared = &scope.core().shared;
        shared.flush();
        let held = unsafe { raw::day_hold(scope.raw(), value.raw()) };
        shared.count(shared.held.load(Ordering::Relaxed) + 1);
        Ref { shared: shared.borrowed(), held, copied: AtomicBool::new(false) }
    }

    #[cold]
    fn drop_away(&mut self) {
        let shared = Arc::clone(&self.shared);
        let mut away = lock(&shared.away);
        if away.closed {
            return unsafe { ManuallyDrop::drop(&mut self.shared) };
        }
        if let Some(copies) = away.copies.get_mut(&self.held.bits) {
            *copies -= 1;
            if *copies == 0 {
                away.copies.remove(&self.held.bits);
            }
            return;
        }
        away.dropped.push(self.held);
        shared.stale.store(true, Ordering::Relaxed);
    }

    #[inline]
    pub(crate) fn belongs_to(&self, scope: &Scope<'_>) -> bool {
        Arc::ptr_eq(&self.shared, &scope.core().shared)
    }

    #[inline]
    pub fn get<'s>(&self, scope: &Scope<'s>) -> Result<Value<'s>> {
        if !self.belongs_to(scope) {
            return Err(Error::new(ErrorKind::Foreign, "Error", "a reference was used in another VM"));
        }
        scope.checked(unsafe { raw::day_held(scope.raw(), self.held) })
    }
}

impl<'s> IntoJs<'s> for &Ref {
    #[inline]
    fn into_js(self, scope: &Scope<'s>) -> Result<Value<'s>> {
        self.get(scope)
    }
}

impl<'s> IntoJs<'s> for Ref {
    #[inline]
    fn into_js(self, scope: &Scope<'s>) -> Result<Value<'s>> {
        self.get(scope)
    }
}

pub struct Resolver {
    pub(crate) resolve: Ref,
    pub(crate) reject: Ref,
}

impl Resolver {
    pub fn resolve<'s>(self, scope: &Scope<'s>, value: impl IntoJs<'s>) -> Result<()> {
        let value = value.into_js(scope)?;
        self.resolve.get(scope)?.call(scope, (value,)).map(drop)
    }

    pub fn reject<'s>(self, scope: &Scope<'s>, error: Error) -> Result<()> {
        let error = error.into_js(scope)?;
        self.reject.get(scope)?.call(scope, (error,)).map(drop)
    }
}
