use crate::convert::{FromJs, IntoJs};
use crate::error::{contain, Error, Result};
use crate::raw;
use crate::reference::Entry;
use crate::scope::Scope;
use crate::value::{with_cstr, Value};
use crate::vm::Core;
use std::ffi::{c_int, c_void};
use std::ops::Deref;
use std::panic::{catch_unwind, AssertUnwindSafe};

#[derive(Clone, Copy)]
pub struct Args<'c> {
    this: Value<'c>,
    target: Value<'c>,
    values: &'c [Value<'c>],
}

impl<'c> Args<'c> {
    #[inline]
    unsafe fn new(from: &'c raw::day_arguments) -> Args<'c> {
        let values = if from.count == 0 { &[][..] } else { unsafe { std::slice::from_raw_parts(from.values.cast(), from.count) } };
        unsafe { Args { this: Value::new(from.this), target: Value::new(from.target), values } }
    }

    #[inline]
    pub fn this(&self) -> Value<'c> {
        self.this
    }

    #[inline]
    pub fn new_target(&self) -> Value<'c> {
        self.target
    }

    #[inline]
    pub fn arg(&self, scope: &Scope<'c>, index: usize) -> Value<'c> {
        self.values.get(index).copied().unwrap_or_else(|| scope.undefined())
    }

    #[inline]
    pub fn to<T: FromJs<'c>>(&self, scope: &Scope<'c>, index: usize) -> Result<T> {
        self.arg(scope, index).to(scope).map_err(|error| error.context(format_args!("argument {}", index + 1)))
    }
}

impl<'c> Deref for Args<'c> {
    type Target = [Value<'c>];
    #[inline]
    fn deref(&self) -> &[Value<'c>] {
        self.values
    }
}

pub trait FromArgs<'c>: Sized {
    const COUNT: usize;
    fn from_args(scope: &Scope<'c>, args: Args<'c>) -> Result<Self>;
}

pub trait IntoArgs<'s> {
    fn with_args<R>(self, scope: &Scope<'s>, call: impl FnOnce(&[Value<'s>]) -> R) -> Result<R>;
}

impl<'s> IntoArgs<'s> for &[Value<'s>] {
    #[inline]
    fn with_args<R>(self, _: &Scope<'s>, call: impl FnOnce(&[Value<'s>]) -> R) -> Result<R> {
        Ok(call(self))
    }
}

macro_rules! tuples {
    ($($count:literal: $($name:ident $index:tt)*;)*) => { $(
        impl<'c, $($name: FromJs<'c>),*> FromArgs<'c> for ($($name,)*) {
            const COUNT: usize = $count;
            #[allow(unused_variables, clippy::unused_unit)]
            #[inline]
            fn from_args(scope: &Scope<'c>, args: Args<'c>) -> Result<Self> {
                Ok(($(args.to::<$name>(scope, $index)?,)*))
            }
        }

        impl<'s, $($name: IntoJs<'s>),*> IntoArgs<'s> for ($($name,)*) {
            #[allow(unused_variables)]
            #[inline]
            fn with_args<R0>(self, scope: &Scope<'s>, call: impl FnOnce(&[Value<'s>]) -> R0) -> Result<R0> {
                Ok(call(&[$(self.$index.into_js(scope)?),*]))
            }
        }
    )* };
}

tuples! {
    0: ;
    1: A 0;
    2: A 0 B 1;
    3: A 0 B 1 C 2;
    4: A 0 B 1 C 2 D 3;
    5: A 0 B 1 C 2 D 3 E 4;
    6: A 0 B 1 C 2 D 3 E 4 F 5;
    7: A 0 B 1 C 2 D 3 E 4 F 5 G 6;
    8: A 0 B 1 C 2 D 3 E 4 F 5 G 6 H 7;
}

struct Closure<F> {
    core: *const Core,
    function: F,
}

unsafe extern "C" fn invoke<F>(_: *mut raw::day_vm, arguments: *const raw::day_arguments) -> raw::day_value
where
    F: for<'c> Fn(&mut Scope<'c>, Args<'c>) -> Result<Value<'c>>,
{
    let arguments = unsafe { &*arguments };
    let closure = unsafe { &*arguments.data.cast::<Closure<F>>() };
    let mut scope = unsafe { Scope::new(&*closure.core) };
    let result = catch_unwind(AssertUnwindSafe(|| (closure.function)(&mut scope, unsafe { Args::new(arguments) }).map(Value::raw)));
    match result {
        Ok(Ok(value)) => value,
        Ok(Err(error)) => error.throw(&scope),
        Err(payload) => Error::panicked(payload).throw(&scope),
    }
}

unsafe extern "C" fn release<F>(data: *mut c_void) {
    let _entry = Entry::nowhere();
    contain(|| drop(unsafe { Box::from_raw(data.cast::<Closure<F>>()) }));
}

pub(crate) struct Callback {
    pub invoke: raw::day_callback,
    pub release: raw::day_release,
    pub data: *mut c_void,
}

pub(crate) fn callback<F>(scope: &Scope<'_>, function: F) -> Callback
where
    F: for<'c> Fn(&mut Scope<'c>, Args<'c>) -> Result<Value<'c>> + Send + 'static,
{
    let data = Box::into_raw(Box::new(Closure { core: scope.core(), function }));
    Callback { invoke: invoke::<F>, release: release::<F>, data: data.cast() }
}

pub(crate) fn create<'s, F>(scope: &Scope<'s>, name: &str, length: usize, function: F) -> Result<Value<'s>>
where
    F: for<'c> Fn(&mut Scope<'c>, Args<'c>) -> Result<Value<'c>> + Send + 'static,
{
    let callback = callback(scope, function);
    scope.checked(with_cstr(name, |name| unsafe {
        raw::day_function(scope.raw(), name, length.min(c_int::MAX as usize) as c_int, callback.invoke, callback.data, Some(callback.release))
    }))
}
