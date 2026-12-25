use crate::error::{contain, Error, ErrorKind, Result};
use crate::module::{self, Loader};
use crate::raw;
use crate::reference::{Entry, Shared};
use crate::scope::Scope;
use crate::task::Tasks;
use std::any::{Any, TypeId};
use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::ffi::{c_char, c_void, CStr};
use std::hash::{BuildHasherDefault, Hasher};
use std::ptr::NonNull;
use std::sync::Arc;
use std::time::Duration;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Level {
    Info,
    Error,
}

type Console = Box<dyn Fn(Level, &str) + Send>;

#[derive(Default)]
pub(crate) struct Hashed(u64);

impl Hasher for Hashed {
    fn finish(&self) -> u64 {
        self.0
    }

    fn write(&mut self, bytes: &[u8]) {
        for &byte in bytes {
            self.0 = self.0.rotate_left(8) ^ u64::from(byte);
        }
    }

    fn write_u64(&mut self, hash: u64) {
        self.0 = hash;
    }
}

pub(crate) struct Core {
    pub raw: *mut raw::day_vm,
    pub shared: Arc<Shared>,
    pub panic: Cell<Option<(raw::day_ref, Box<dyn Any + Send>)>>,
    pub loader: RefCell<Option<Box<dyn Loader>>>,
    pub console: RefCell<Option<Console>>,
    pub classes: RefCell<HashMap<TypeId, raw::day_ref, BuildHasherDefault<Hashed>>>,
    pub tasks: Tasks,
    pub timed: Cell<bool>,
}

pub struct Vm {
    core: NonNull<Core>,
}

unsafe impl Send for Vm {}

#[derive(Clone)]
pub struct Interrupter(Arc<Shared>);

impl Interrupter {
    pub fn interrupt(&self) -> bool {
        self.0.interrupt()
    }
}

struct Visit<'a> {
    core: &'a Core,
    outer: *mut raw::day_vm,
    scope: raw::day_scope,
    _entry: Entry,
}

impl Drop for Visit<'_> {
    fn drop(&mut self) {
        unsafe {
            raw::day_close_scope(self.core.raw, self.scope, raw::day_undefined());
            raw::day_leave(self.core.raw, self.outer);
        }
    }
}

unsafe extern "C" fn write_console(data: *mut c_void, error: bool, text: *const c_char, length: usize) {
    let core = unsafe { &*data.cast::<Core>() };
    let bytes = unsafe { crate::value::slice(text.cast(), length) };
    contain(|| {
        if let Some(console) = &*core.console.borrow() {
            console(if error { Level::Error } else { Level::Info }, &String::from_utf8_lossy(bytes));
        }
    });
}

impl Vm {
    pub fn new() -> Result<Vm> {
        let raw = unsafe { raw::day_new() };
        if raw.is_null() {
            let why = unsafe { CStr::from_ptr(raw::day_new_error()) };
            return Err(Error::new(ErrorKind::Create, "Error", why.to_string_lossy()));
        }
        let core = Core {
            raw,
            shared: Shared::new(raw),
            panic: Cell::new(None),
            loader: RefCell::new(None),
            console: RefCell::new(None),
            classes: RefCell::default(),
            tasks: Tasks::default(),
            timed: Cell::new(false),
        };
        Ok(Vm { core: NonNull::from(Box::leak(Box::new(core))) })
    }

    pub(crate) fn core(&self) -> &Core {
        unsafe { self.core.as_ref() }
    }

    fn data(&self) -> *mut c_void {
        self.core.as_ptr().cast()
    }

    pub fn enter<R>(&mut self, visit: impl for<'s> FnOnce(&mut Scope<'s>) -> R) -> R {
        let core = self.core();
        core.shared.flush();
        let outer = unsafe { raw::day_enter(core.raw) };
        let guard = Visit { core, outer, scope: unsafe { raw::day_open_scope(core.raw) }, _entry: Entry::new(&core.shared, core.raw) };
        let result = visit(&mut unsafe { Scope::new(core) });
        drop(guard);
        result
    }

    pub fn set_memory_limit(&mut self, bytes: usize) {
        unsafe { raw::day_set_heap_limit(self.core().raw, bytes) }
    }

    pub fn set_time_limit(&mut self, limit: Option<Duration>) -> Result<()> {
        set_time_limit(self.core(), limit)
    }

    pub fn memory_used(&self) -> usize {
        unsafe { raw::day_heap_size(self.core().raw) }
    }

    pub fn collect(&mut self) {
        self.core().shared.flush();
        unsafe { raw::day_collect(self.core().raw) }
    }

    pub fn idle(&mut self, budget: Duration) -> bool {
        self.core().shared.flush();
        unsafe { raw::day_idle(self.core().raw, budget.as_micros().min(u64::MAX.into()) as u64) }
    }

    pub fn set_eval(&mut self, allowed: bool) {
        unsafe { raw::day_set_eval(self.core().raw, allowed) }
    }

    pub fn set_console(&mut self, console: impl Fn(Level, &str) + Send + 'static) {
        *self.core().console.borrow_mut() = Some(Box::new(console));
        unsafe { raw::day_set_console(self.core().raw, Some(write_console), self.data()) }
    }

    pub fn set_loader(&mut self, loader: impl Loader + 'static) {
        *self.core().loader.borrow_mut() = Some(Box::new(loader));
        unsafe { raw::day_set_modules(self.core().raw, Some(module::resolve), Some(module::load), self.data()) }
    }

    pub fn interrupter(&self) -> Interrupter {
        Interrupter(self.core().shared.clone())
    }
}

pub(crate) fn set_time_limit(core: &Core, limit: Option<Duration>) -> Result<()> {
    let milliseconds = limit.map_or(0, |limit| (limit.as_micros().div_ceil(1000)).clamp(1, u64::MAX as u128) as u64);
    if unsafe { raw::day_set_time_limit(core.raw, milliseconds) } {
        core.timed.set(limit.is_some());
        return Ok(());
    }
    Err(Error::new(ErrorKind::Create, "Error", "the thread that watches the time limit could not be started"))
}

impl Drop for Vm {
    fn drop(&mut self) {
        let core = self.core();
        core.shared.close();
        core.tasks.clear();
        unsafe {
            raw::day_free(core.raw);
            drop(Box::from_raw(self.core.as_ptr()));
        }
    }
}
