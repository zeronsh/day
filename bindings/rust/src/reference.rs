use crate::convert::IntoJs;
use crate::error::{Error, ErrorKind, Result};
use crate::raw;
use crate::scope::Scope;
use crate::value::Value;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

struct Pointer(*mut raw::day_vm);
unsafe impl Send for Pointer {}

pub(crate) struct Shared {
    vm: Mutex<Pointer>,
    dropped: Mutex<Vec<raw::day_ref>>,
    stale: AtomicBool,
}

pub(crate) fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(PoisonError::into_inner)
}

impl Shared {
    pub fn new(vm: *mut raw::day_vm) -> Arc<Shared> {
        Arc::new(Shared { vm: Mutex::new(Pointer(vm)), dropped: Mutex::default(), stale: AtomicBool::new(false) })
    }

    pub fn interrupt(&self) -> bool {
        let vm = lock(&self.vm);
        if vm.0.is_null() {
            return false;
        }
        unsafe { raw::day_interrupt(vm.0) };
        true
    }

    pub fn close(&self) {
        lock(&self.vm).0 = std::ptr::null_mut();
    }

    pub fn flush(&self) {
        if !self.stale.load(Ordering::Relaxed) {
            return;
        }
        let refs = {
            let mut dropped = lock(&self.dropped);
            self.stale.store(false, Ordering::Relaxed);
            std::mem::take(&mut *dropped)
        };
        let vm = lock(&self.vm).0;
        for held in refs {
            unsafe { raw::day_drop(vm, held) };
        }
    }

    fn discard(&self, held: raw::day_ref) {
        lock(&self.dropped).push(held);
        self.stale.store(true, Ordering::Relaxed);
    }
}

struct Held {
    shared: Arc<Shared>,
    held: raw::day_ref,
}

impl Drop for Held {
    fn drop(&mut self) {
        self.shared.discard(self.held);
    }
}

#[derive(Clone)]
pub struct Ref(Arc<Held>);

impl Ref {
    pub(crate) fn new(scope: &Scope<'_>, value: Value<'_>) -> Ref {
        let shared = &scope.core().shared;
        shared.flush();
        let held = unsafe { raw::day_hold(scope.raw(), value.raw()) };
        Ref(Arc::new(Held { shared: shared.clone(), held }))
    }

    pub(crate) fn belongs_to(&self, scope: &Scope<'_>) -> bool {
        Arc::ptr_eq(&self.0.shared, &scope.core().shared)
    }

    pub fn get<'s>(&self, scope: &Scope<'s>) -> Result<Value<'s>> {
        if !self.belongs_to(scope) {
            return Err(Error::new(ErrorKind::Foreign, "Error", "a reference was used in another VM"));
        }
        scope.checked(unsafe { raw::day_held(scope.raw(), self.0.held) })
    }
}

impl<'s> IntoJs<'s> for &Ref {
    fn into_js(self, scope: &Scope<'s>) -> Result<Value<'s>> {
        self.get(scope)
    }
}

impl<'s> IntoJs<'s> for Ref {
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
