use crate::convert::{FromJs, IntoJs};
use crate::error::{contain, Error, Result};
use crate::function::{self, Args, FromArgs};
use crate::raw;
use crate::reference::Entry;
use crate::scope::Scope;
use crate::value::{cstring, Value};
use std::any::TypeId;
use std::ffi::{c_int, c_void};
use std::marker::PhantomData;
use std::ops::Deref;

#[repr(C)]
struct Header {
    kind: TypeId,
    release: unsafe fn(*mut Header),
}

#[repr(C)]
struct Boxed<T> {
    header: Header,
    value: T,
}

static HOST: raw::day_class = raw::day_class { finalize: Some(finalize) };

unsafe extern "C" fn finalize(data: *mut c_void) {
    let header = data.cast::<Header>();
    let _entry = Entry::nowhere();
    contain(|| unsafe { ((*header).release)(header) });
}

unsafe fn release<T>(header: *mut Header) {
    drop(unsafe { Box::from_raw(header.cast::<Boxed<T>>()) });
}

#[inline]
pub(crate) fn create<'s, T: Send + 'static>(scope: &Scope<'s>, value: T, prototype: Value<'s>) -> Result<Value<'s>> {
    let boxed = Box::new(Boxed { header: Header { kind: TypeId::of::<T>(), release: release::<T> }, value });
    scope.checked(unsafe { raw::day_host_object(scope.raw(), &HOST, Box::into_raw(boxed).cast(), prototype.raw()) })
}

#[inline]
pub(crate) fn prototype<'s, T: 'static>(scope: &Scope<'s>) -> Result<Value<'s>> {
    match scope.core().classes.borrow().get(&TypeId::of::<T>()) {
        Some(held) => scope.checked(unsafe { raw::day_held(scope.raw(), *held) }),
        None => Ok(scope.undefined()),
    }
}

#[inline]
fn data<'s, T: 'static>(scope: &Scope<'s>, value: Value<'s>) -> Option<&'s T> {
    let header = unsafe { raw::day_host_data(scope.raw(), value.raw(), &HOST) }.cast::<Header>();
    if header.is_null() || unsafe { (*header).kind } != TypeId::of::<T>() {
        return None;
    }
    Some(unsafe { &(*header.cast::<Boxed<T>>()).value })
}

pub struct Host<'s, T> {
    object: Value<'s>,
    data: &'s T,
}

impl<T> Clone for Host<'_, T> {
    fn clone(&self) -> Self {
        *self
    }
}

impl<T> Copy for Host<'_, T> {}

impl<'s, T> Host<'s, T> {
    #[inline]
    pub fn object(self) -> Value<'s> {
        self.object
    }

    #[inline]
    pub fn data(self) -> &'s T {
        self.data
    }
}

impl<T> Deref for Host<'_, T> {
    type Target = T;
    #[inline]
    fn deref(&self) -> &T {
        self.data
    }
}

impl<'s, T: 'static> FromJs<'s> for Host<'s, T> {
    #[inline]
    fn from_js(scope: &Scope<'s>, value: Value<'s>) -> Result<Self> {
        data(scope, value).map(|data| Host { object: value, data }).ok_or_else(|| {
            let short = std::any::type_name::<T>().rsplit("::").next().unwrap_or_default();
            Error::conversion(scope, short, value)
        })
    }
}

impl<'s, T> IntoJs<'s> for Host<'s, T> {
    #[inline]
    fn into_js(self, _: &Scope<'s>) -> Result<Value<'s>> {
        Ok(self.object)
    }
}

pub struct Class<'a, 's, T> {
    scope: &'a Scope<'s>,
    name: String,
    length: usize,
    prototype: Result<Value<'s>>,
    constructor: Option<function::Callback>,
    kind: PhantomData<fn() -> T>,
}

impl<T> Drop for Class<'_, '_, T> {
    fn drop(&mut self) {
        if let Some(callback) = self.constructor.take() {
            unsafe { (callback.release)(callback.data) };
        }
    }
}

impl<'a, 's, T: Send + 'static> Class<'a, 's, T> {
    pub(crate) fn new(scope: &'a Scope<'s>, name: &str) -> Class<'a, 's, T> {
        Class { scope, name: name.into(), length: 0, prototype: scope.object(), constructor: None, kind: PhantomData }
    }

    fn extend(mut self, add: impl FnOnce(&Scope<'s>, Value<'s>) -> Result<()>) -> Self {
        if let Ok(prototype) = self.prototype {
            if let Err(error) = add(self.scope, prototype) {
                self.prototype = Err(error);
            }
        }
        self
    }

    pub fn constructor<F, A>(mut self, construct: F) -> Self
    where
        F: for<'c> Fn(&mut Scope<'c>, A) -> Result<T> + Send + 'static,
        A: for<'c> FromArgs<'c> + 'static,
    {
        let name = self.name.clone();
        let next = function::callback(self.scope, move |scope: &mut Scope<'_>, args: Args<'_>| {
            let target = args.new_target();
            if !target.is_object(scope) {
                return Err(Error::type_error(format_args!("Class constructor {name} cannot be invoked without 'new'")));
            }
            let args = A::from_args(scope, args)?;
            let value = construct(scope, args)?;
            create(scope, value, target.get(scope, "prototype")?)
        });
        if let Some(last) = self.constructor.replace(next) {
            unsafe { (last.release)(last.data) };
        }
        self.length = A::COUNT;
        self
    }

    pub fn method<F, A, R>(self, name: &str, method: F) -> Self
    where
        F: for<'c> Fn(&T, &mut Scope<'c>, A) -> Result<R> + Send + 'static,
        A: for<'c> FromArgs<'c> + 'static,
        R: for<'c> IntoJs<'c> + 'static,
    {
        self.extend(|scope, prototype| {
            let function = function::create(scope, name, A::COUNT, move |scope: &mut Scope<'_>, args: Args<'_>| {
                let this: Host<T> = args.this().to(scope)?;
                let args = A::from_args(scope, args)?;
                method(this.data(), scope, args)?.into_js(scope)
            })?;
            prototype.define_with(scope, name, function, raw::DAY_WRITABLE | raw::DAY_CONFIGURABLE)
        })
    }

    pub fn getter<F, R>(self, name: &str, get: F) -> Self
    where
        F: for<'c> Fn(&T, &mut Scope<'c>) -> Result<R> + Send + 'static,
        R: for<'c> IntoJs<'c> + 'static,
    {
        self.accessor(name, get, None::<fn(&T, &mut Scope<'_>, ()) -> Result<()>>)
    }

    pub fn accessor<F, R, G, V>(self, name: &str, get: F, set: Option<G>) -> Self
    where
        F: for<'c> Fn(&T, &mut Scope<'c>) -> Result<R> + Send + 'static,
        R: for<'c> IntoJs<'c> + 'static,
        G: for<'c> Fn(&T, &mut Scope<'c>, V) -> Result<()> + Send + 'static,
        V: for<'c> FromJs<'c> + 'static,
    {
        self.extend(|scope, prototype| {
            let getter = function::create(scope, name, 0, move |scope: &mut Scope<'_>, args: Args<'_>| {
                let this: Host<T> = args.this().to(scope)?;
                get(this.data(), scope)?.into_js(scope)
            })?;
            let setter = match set {
                Some(set) => Some(function::create(scope, name, 1, move |scope: &mut Scope<'_>, args: Args<'_>| {
                    let this: Host<T> = args.this().to(scope)?;
                    let value = args.to(scope, 0)?;
                    set(this.data(), scope, value)?;
                    Ok(scope.undefined())
                })?),
                None => None,
            };
            prototype.define_accessor(scope, name, Some(getter), setter)
        })
    }

    pub fn finish(mut self) -> Result<Value<'s>> {
        let scope = self.scope;
        let prototype = std::mem::replace(&mut self.prototype, Ok(scope.undefined()))?;
        let name = self.name.clone();
        let callback = self.constructor.take().unwrap_or_else(|| {
            function::callback(scope, move |_: &mut Scope<'_>, _: Args<'_>| Err(Error::type_error(format_args!("{name} cannot be constructed"))))
        });
        let name = cstring(&self.name);
        let constructor = scope.checked(unsafe {
            raw::day_constructor(scope.raw(), name.as_ptr(), self.length as c_int, callback.invoke, callback.data, Some(callback.release), prototype.raw())
        })?;
        let held = unsafe { raw::day_hold(scope.raw(), prototype.raw()) };
        if let Some(last) = scope.core().classes.borrow_mut().insert(TypeId::of::<T>(), held) {
            unsafe { raw::day_drop(scope.raw(), last) };
        }
        Ok(constructor)
    }
}
