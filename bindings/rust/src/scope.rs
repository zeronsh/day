use crate::class::{self, Class};
use crate::convert::{FromJs, IntoJs};
use crate::error::{Error, Result};
use crate::function::{self, Args, FromArgs};
use crate::raw;
use crate::reference::{Ref, Resolver};
use crate::value::{with_cstr, Value};
use crate::vm::{set_time_limit, Core};
use std::ffi::c_char;
use std::marker::PhantomData;
use std::ops::{Deref, DerefMut};
use std::time::Duration;

pub struct Scope<'s> {
    core: *const Core,
    raw: *mut raw::day_vm,
    brand: PhantomData<fn(&'s ()) -> &'s ()>,
}

pub struct Nested<'i, 's: 'i> {
    scope: Scope<'i>,
    outer: PhantomData<&'i &'s ()>,
}

impl<'i> Deref for Nested<'i, '_> {
    type Target = Scope<'i>;
    #[inline]
    fn deref(&self) -> &Scope<'i> {
        &self.scope
    }
}

impl<'i> DerefMut for Nested<'i, '_> {
    #[inline]
    fn deref_mut(&mut self) -> &mut Scope<'i> {
        &mut self.scope
    }
}

pub(crate) struct Frame {
    vm: *mut raw::day_vm,
    scope: raw::day_scope,
}

impl Frame {
    #[inline]
    pub fn close(self, keep: raw::day_value) -> raw::day_value {
        let kept = unsafe { raw::day_close_scope(self.vm, self.scope, keep) };
        std::mem::forget(self);
        kept
    }
}

impl Drop for Frame {
    #[inline]
    fn drop(&mut self) {
        unsafe { raw::day_close_scope(self.vm, self.scope, raw::day_undefined()) };
    }
}

impl<'s> Scope<'s> {
    #[inline]
    pub(crate) unsafe fn new(core: &Core) -> Scope<'s> {
        Scope { core, raw: core.raw, brand: PhantomData }
    }

    #[inline]
    pub(crate) fn core(&self) -> &Core {
        unsafe { &*self.core }
    }

    #[inline]
    pub(crate) fn raw(&self) -> *mut raw::day_vm {
        self.raw
    }

    #[inline]
    pub(crate) unsafe fn frame(&self) -> Frame {
        Frame { vm: self.raw, scope: unsafe { raw::day_open_scope(self.raw) } }
    }

    #[inline]
    pub(crate) fn checked(&self, value: raw::day_value) -> Result<Value<'s>> {
        if unsafe { raw::day_typeof(self.raw, value) } == raw::DAY_EXCEPTION {
            return Err(self.take_error());
        }
        Ok(unsafe { Value::new(value) })
    }

    #[inline]
    pub(crate) fn done(&self, ok: bool) -> Result<()> {
        if ok { Ok(()) } else { Err(self.take_error()) }
    }

    #[cold]
    pub(crate) fn take_error(&self) -> Error {
        Error::caught(self, unsafe { Value::new(raw::day_take_exception(self.raw)) })
    }

    #[inline]
    pub fn nested<R>(&mut self, visit: impl for<'i> FnOnce(&mut Nested<'i, 's>) -> R) -> R {
        let frame = unsafe { self.frame() };
        let result = visit(&mut Nested { scope: unsafe { Scope::new(self.core()) }, outer: PhantomData });
        drop(frame);
        result
    }

    #[inline]
    pub fn nested_value(&mut self, visit: impl for<'i> FnOnce(&mut Nested<'i, 's>) -> Result<Value<'i>>) -> Result<Value<'s>> {
        let frame = unsafe { self.frame() };
        let kept = visit(&mut Nested { scope: unsafe { Scope::new(self.core()) }, outer: PhantomData })?.raw();
        Ok(unsafe { Value::new(frame.close(kept)) })
    }

    pub fn eval(&self, name: &str, source: &str) -> Result<Value<'s>> {
        self.checked(with_cstr(name, |name| unsafe { raw::day_eval(self.raw, name, source.as_ptr().cast::<c_char>(), source.len()) }))
    }

    pub fn compile(&self, name: &str, source: &str) -> Result<Value<'s>> {
        self.checked(with_cstr(name, |name| unsafe { raw::day_compile(self.raw, name, source.as_ptr().cast::<c_char>(), source.len()) }))
    }

    pub fn eval_module(&self, name: &str, source: &str) -> Result<Value<'s>> {
        self.checked(with_cstr(name, |name| unsafe { raw::day_eval_module(self.raw, name, source.as_ptr().cast::<c_char>(), source.len()) }))
    }

    pub fn import(&self, specifier: &str) -> Result<Value<'s>> {
        self.checked(with_cstr(specifier, |specifier| unsafe { raw::day_import(self.raw, specifier) }))
    }

    #[inline]
    pub fn global(&self) -> Value<'s> {
        unsafe { Value::new(raw::day_global(self.raw)) }
    }

    #[inline]
    pub fn undefined(&self) -> Value<'s> {
        unsafe { Value::new(raw::day_undefined()) }
    }

    #[inline]
    pub fn null(&self) -> Value<'s> {
        unsafe { Value::new(raw::day_null()) }
    }

    #[inline]
    pub fn object(&self) -> Result<Value<'s>> {
        self.checked(unsafe { raw::day_object(self.raw) })
    }

    #[inline]
    pub fn array(&self, values: &[Value<'s>]) -> Result<Value<'s>> {
        self.checked(unsafe { raw::day_array(self.raw, values.as_ptr().cast(), values.len()) })
    }

    #[inline]
    pub fn value(&self, value: impl IntoJs<'s>) -> Result<Value<'s>> {
        value.into_js(self)
    }

    #[inline]
    pub fn hold(&self, value: Value<'s>) -> Ref {
        Ref::new(self, value)
    }

    pub fn function<F, A, R>(&self, name: &str, function: F) -> Result<Value<'s>>
    where
        F: for<'c> Fn(&mut Scope<'c>, A) -> Result<R> + Send + 'static,
        A: for<'c> FromArgs<'c> + 'static,
        R: for<'c> IntoJs<'c> + 'static,
    {
        function::create(self, name, A::COUNT, move |scope: &mut Scope<'_>, args: Args<'_>| {
            let args = A::from_args(scope, args)?;
            function(scope, args)?.into_js(scope)
        })
    }

    pub fn raw_function<F>(&self, name: &str, length: usize, function: F) -> Result<Value<'s>>
    where
        F: for<'c> Fn(&mut Scope<'c>, Args<'c>) -> Result<Value<'c>> + Send + 'static,
    {
        function::create(self, name, length, function)
    }

    pub fn async_function<F, A, P, R>(&self, name: &str, function: F) -> Result<Value<'s>>
    where
        F: for<'c> Fn(&mut Scope<'c>, A) -> Result<P> + Send + 'static,
        A: for<'c> FromArgs<'c> + 'static,
        P: std::future::Future<Output = Result<R>> + Send + 'static,
        R: for<'c> IntoJs<'c> + Send + 'static,
    {
        function::create(self, name, A::COUNT, move |scope: &mut Scope<'_>, args: Args<'_>| {
            let args = A::from_args(scope, args)?;
            let future = function(scope, args)?;
            scope.spawn(future)
        })
    }

    pub fn spawn<P, R>(&self, future: P) -> Result<Value<'s>>
    where
        P: std::future::Future<Output = Result<R>> + Send + 'static,
        R: for<'c> IntoJs<'c> + Send + 'static,
    {
        let (promise, resolver) = self.promise()?;
        self.core().tasks.add(future, resolver);
        Ok(promise)
    }

    pub fn class<T: Send + 'static>(&self, name: &str) -> Class<'_, 's, T> {
        Class::new(self, name)
    }

    pub fn host<T: Send + 'static>(&self, value: T) -> Result<Value<'s>> {
        class::create(self, value, class::prototype::<T>(self)?)
    }

    pub fn promise(&self) -> Result<(Value<'s>, Resolver)> {
        let (mut resolve, mut reject) = unsafe { (raw::day_undefined(), raw::day_undefined()) };
        let promise = self.checked(unsafe { raw::day_promise(self.raw, &mut resolve, &mut reject) })?;
        let resolver = Resolver { resolve: self.hold(self.checked(resolve)?), reject: self.hold(self.checked(reject)?) };
        Ok((promise, resolver))
    }

    pub fn run_jobs(&self) -> Result<()> {
        self.done(unsafe { raw::day_run_jobs(self.raw) })
    }

    pub fn has_jobs(&self) -> bool {
        unsafe { raw::day_has_jobs(self.raw) }
    }

    pub fn next_rejection(&self) -> Option<Error> {
        let mut reason = unsafe { raw::day_undefined() };
        unsafe { raw::day_next_rejection(self.raw, &mut reason) }.then(|| Error::caught(self, unsafe { Value::new(reason) }))
    }

    pub fn get<T: FromJs<'s>>(&self, name: &str) -> Result<T> {
        self.global().get(self, name)?.to(self)
    }

    pub fn set(&self, name: &str, value: impl IntoJs<'s>) -> Result<()> {
        self.global().set(self, name, value)
    }

    pub fn set_time_limit(&self, limit: Option<Duration>) -> Result<()> {
        set_time_limit(self.core(), limit)
    }

    pub fn adjust_memory(&self, bytes: isize) {
        unsafe { raw::day_adjust_memory(self.raw, bytes) }
    }

    pub fn memory_used(&self) -> usize {
        unsafe { raw::day_heap_size(self.raw) }
    }
}
