use crate::convert::IntoJs;
use crate::error::{Error, Result};
use crate::raw;
use crate::scope::Scope;
use crate::value::Value;
use crate::vm::Core;
use std::collections::HashMap;
use std::ffi::{c_char, c_void, CStr};
use std::panic::{catch_unwind, AssertUnwindSafe};

pub trait Loader: Send {
    fn resolve(&self, specifier: &str, referrer: &str) -> Result<String> {
        Ok(relative(specifier, referrer))
    }

    fn load(&self, name: &str, kind: &str) -> Result<Option<String>>;
}

fn relative(specifier: &str, referrer: &str) -> String {
    if !specifier.starts_with("./") && !specifier.starts_with("../") {
        return specifier.into();
    }
    let mut parts: Vec<&str> = referrer.split('/').collect();
    parts.pop();
    for part in specifier.split('/') {
        match part {
            "." | "" => {}
            ".." if parts.last().is_some_and(|last| !matches!(*last, "" | "..")) => drop(parts.pop()),
            part => parts.push(part),
        }
    }
    parts.join("/")
}

impl<S: AsRef<str> + Send> Loader for HashMap<String, S> {
    fn load(&self, name: &str, _: &str) -> Result<Option<String>> {
        Ok(self.get(name).map(|source| source.as_ref().into()))
    }
}

unsafe fn answer(data: *mut c_void, first: *const c_char, second: *const c_char, ask: impl FnOnce(&dyn Loader, &str, &str) -> Result<Option<String>>) -> raw::day_value {
    let core = unsafe { &*data.cast::<Core>() };
    let scope = unsafe { Scope::new(core) };
    let [first, second] = [first, second].map(|text| unsafe { CStr::from_ptr(text) }.to_string_lossy());
    let result = catch_unwind(AssertUnwindSafe(|| match &*core.loader.borrow() {
        Some(loader) => ask(&**loader, &first, &second)?.into_js(&scope).map(Value::raw),
        None => Ok(scope.undefined().raw()),
    }));
    match result {
        Ok(Ok(value)) => value,
        Ok(Err(error)) => error.throw(&scope),
        Err(payload) => Error::panicked(payload).throw(&scope),
    }
}

pub(crate) unsafe extern "C" fn resolve(_: *mut raw::day_vm, data: *mut c_void, specifier: *const c_char, referrer: *const c_char) -> raw::day_value {
    unsafe { answer(data, specifier, referrer, |loader, specifier, referrer| loader.resolve(specifier, referrer).map(Some)) }
}

pub(crate) unsafe extern "C" fn load(_: *mut raw::day_vm, data: *mut c_void, name: *const c_char, kind: *const c_char) -> raw::day_value {
    unsafe { answer(data, name, kind, |loader, name, kind| loader.load(name, kind)) }
}
