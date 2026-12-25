use crate::convert::{FromJs, IntoJs};
use crate::error::Result;
use crate::function::IntoArgs;
use crate::raw;
use crate::scope::Scope;
use std::borrow::Cow;
use std::ffi::{c_char, c_int, CString};
use std::marker::PhantomData;

#[derive(Clone, Copy)]
#[repr(transparent)]
pub struct Value<'s> {
    raw: raw::day_value,
    scope: PhantomData<(&'s (), *mut ())>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Type {
    Undefined,
    Null,
    Boolean,
    Number,
    String,
    Symbol,
    BigInt,
    Object,
    Function,
}

impl Type {
    pub fn name(self) -> &'static str {
        match self {
            Type::Undefined => "undefined",
            Type::Null => "null",
            Type::Boolean => "a boolean",
            Type::Number => "a number",
            Type::String => "a string",
            Type::Symbol => "a symbol",
            Type::BigInt => "a bigint",
            Type::Object => "an object",
            Type::Function => "a function",
        }
    }
}

#[derive(Clone, Copy)]
pub enum PromiseState<'s> {
    NotAPromise,
    Pending,
    Fulfilled(Value<'s>),
    Rejected(Value<'s>),
}

#[inline]
pub(crate) unsafe fn slice<'a>(data: *const u8, length: usize) -> &'a [u8] {
    if data.is_null() || length == 0 {
        return &[];
    }
    unsafe { std::slice::from_raw_parts(data, length) }
}

pub(crate) fn cstring(text: &str) -> CString {
    CString::new(text).unwrap_or_else(|_| CString::new(text.replace('\0', "\u{fffd}")).unwrap_or_default())
}

pub(crate) fn text(bytes: Vec<u8>) -> String {
    String::from_utf8(bytes).unwrap_or_else(|error| mended(error.into_bytes()))
}

#[cold]
fn mended(mut bytes: Vec<u8>) -> String {
    for i in 2..bytes.len() {
        if bytes[i - 2] == 0xed && bytes[i - 1] >= 0xa0 {
            bytes[i - 2..=i].copy_from_slice("\u{fffd}".as_bytes());
        }
    }
    String::from_utf8(bytes).unwrap_or_else(|error| String::from_utf8_lossy(error.as_bytes()).into_owned())
}

const SURROGATE_LEAD: u8 = 0xed;
const BLOCK: usize = 16;
const SHORT: usize = 256;

#[inline(always)]
fn holds_lead(block: &[u8]) -> bool {
    block.iter().fold(false, |found, &byte| found | (byte == SURROGATE_LEAD))
}

#[inline(always)]
fn may_hold_surrogates(bytes: &[u8]) -> bool {
    let wide = bytes.chunks_exact(BLOCK * 8);
    let rest = wide.remainder();
    match bytes.last_chunk::<BLOCK>() {
        Some(last) => holds_lead(last) || rest.chunks_exact(BLOCK).any(holds_lead) || { wide }.any(holds_lead),
        None => holds_lead(bytes),
    }
}

#[cfg(target_arch = "x86_64")]
#[target_feature(enable = "avx2")]
unsafe fn may_hold_surrogates_avx2(bytes: &[u8]) -> bool {
    may_hold_surrogates(bytes)
}

fn long_may_hold_surrogates(bytes: &[u8]) -> bool {
    #[cfg(target_arch = "x86_64")]
    if std::arch::is_x86_feature_detected!("avx2") {
        return unsafe { may_hold_surrogates_avx2(bytes) };
    }
    may_hold_surrogates(bytes)
}

unsafe fn text_of_engine(bytes: Vec<u8>) -> String {
    if long_may_hold_surrogates(&bytes) {
        return text(bytes);
    }
    debug_assert!(std::str::from_utf8(&bytes).is_ok());
    unsafe { String::from_utf8_unchecked(bytes) }
}

const NAME_INLINE: usize = 64;

#[inline(always)]
fn holds_zero(bytes: &[u8]) -> bool {
    bytes.iter().fold(false, |found, &byte| found | (byte == 0))
}

#[inline(always)]
fn with_name<R>(name: &str, found: impl FnOnce(*const c_char) -> R) -> Option<R> {
    let bytes = name.as_bytes();
    if holds_zero(bytes) {
        return None;
    }
    if bytes.len() >= NAME_INLINE {
        return Some(found(cstring(name).as_ptr()));
    }
    let mut buffer = [0u8; NAME_INLINE];
    buffer[..bytes.len()].copy_from_slice(bytes);
    Some(found(buffer.as_ptr().cast()))
}

pub(crate) fn with_cstr<R>(text: &str, found: impl Fn(*const c_char) -> R) -> R {
    with_name(text, &found).unwrap_or_else(|| found(cstring(text).as_ptr()))
}

pub trait Key<'s> {
    fn to_value(&self, scope: &Scope<'s>) -> Result<Value<'s>>;
    #[inline(always)]
    fn as_name(&self) -> Option<&str> {
        None
    }
}

impl<'s> Key<'s> for str {
    #[inline]
    fn to_value(&self, scope: &Scope<'s>) -> Result<Value<'s>> {
        self.into_js(scope)
    }
    #[inline(always)]
    fn as_name(&self) -> Option<&str> {
        Some(self)
    }
}

impl<'s> Key<'s> for String {
    #[inline]
    fn to_value(&self, scope: &Scope<'s>) -> Result<Value<'s>> {
        self.as_str().into_js(scope)
    }
    #[inline(always)]
    fn as_name(&self) -> Option<&str> {
        Some(self)
    }
}

impl<'s> Key<'s> for Value<'s> {
    #[inline]
    fn to_value(&self, _: &Scope<'s>) -> Result<Value<'s>> {
        Ok(*self)
    }
}

impl<'s, K: Key<'s> + ?Sized> Key<'s> for &K {
    #[inline]
    fn to_value(&self, scope: &Scope<'s>) -> Result<Value<'s>> {
        (**self).to_value(scope)
    }
    #[inline(always)]
    fn as_name(&self) -> Option<&str> {
        (**self).as_name()
    }
}

macro_rules! number_keys {
    ($($number:ty)*) => { $(impl<'s> Key<'s> for $number {
        #[inline]
        fn to_value(&self, scope: &Scope<'s>) -> Result<Value<'s>> {
            (*self as f64).into_js(scope)
        }
    })* };
}
number_keys!(i32 u32 usize f64);

impl<'s> Value<'s> {
    #[inline]
    pub(crate) unsafe fn new(raw: raw::day_value) -> Value<'s> {
        Value { raw, scope: PhantomData }
    }

    #[inline]
    pub(crate) fn raw(self) -> raw::day_value {
        self.raw
    }

    #[inline]
    pub fn kind(self, scope: &Scope<'s>) -> Type {
        match unsafe { raw::day_typeof(scope.raw(), self.raw) } {
            raw::DAY_NULL => Type::Null,
            raw::DAY_BOOLEAN => Type::Boolean,
            raw::DAY_NUMBER => Type::Number,
            raw::DAY_STRING => Type::String,
            raw::DAY_SYMBOL => Type::Symbol,
            raw::DAY_BIGINT => Type::BigInt,
            raw::DAY_OBJECT => Type::Object,
            raw::DAY_FUNCTION => Type::Function,
            _ => Type::Undefined,
        }
    }

    #[inline]
    pub fn is_nullish(self, scope: &Scope<'s>) -> bool {
        matches!(self.kind(scope), Type::Undefined | Type::Null)
    }

    #[inline]
    pub fn is_object(self, scope: &Scope<'s>) -> bool {
        matches!(self.kind(scope), Type::Object | Type::Function)
    }

    #[inline]
    pub fn is_function(self, scope: &Scope<'s>) -> bool {
        self.kind(scope) == Type::Function
    }

    #[inline]
    pub fn is_array(self, scope: &Scope<'s>) -> bool {
        unsafe { raw::day_is_array(scope.raw(), self.raw) }
    }

    #[inline]
    pub fn equals(self, scope: &Scope<'s>, other: Value<'s>) -> bool {
        unsafe { raw::day_equal(scope.raw(), self.raw, other.raw) }
    }

    #[inline]
    pub fn truthy(self, scope: &Scope<'s>) -> bool {
        unsafe { raw::day_to_boolean(scope.raw(), self.raw) }
    }

    #[inline]
    pub fn to<T: FromJs<'s>>(self, scope: &Scope<'s>) -> Result<T> {
        T::from_js(scope, self)
    }

    #[inline]
    pub fn to_number(self, scope: &Scope<'s>) -> Result<f64> {
        let mut number = 0.0;
        scope.done(unsafe { raw::day_to_number(scope.raw(), self.raw, &mut number) })?;
        Ok(number)
    }

    pub fn to_text(self, scope: &Scope<'s>) -> Result<String> {
        if let Some(text) = self.string(scope) {
            return Ok(text);
        }
        let frame = unsafe { scope.frame() };
        let mut length = 0;
        let data = unsafe { raw::day_to_string(scope.raw(), self.raw, &mut length) };
        let copied = (!data.is_null()).then(|| text(unsafe { slice(data.cast(), length) }.to_vec()));
        drop(frame);
        copied.ok_or_else(|| scope.take_error())
    }

    pub fn inspect(self, scope: &Scope<'s>) -> String {
        let frame = unsafe { scope.frame() };
        let mut length = 0;
        let data = unsafe { raw::day_inspect(scope.raw(), self.raw, &mut length) };
        let copied = text(unsafe { slice(data.cast(), length) }.to_vec());
        drop(frame);
        copied
    }

    #[inline]
    pub(crate) fn string(self, scope: &Scope<'s>) -> Option<String> {
        self.read(scope, |text| text.into_owned())
    }

    #[inline]
    pub fn with_str<R>(self, scope: &Scope<'s>, visit: impl FnOnce(&str) -> R) -> Option<R> {
        self.read(scope, |text| visit(&text))
    }

    #[inline]
    fn read<R>(self, scope: &Scope<'s>, visit: impl FnOnce(Cow<'_, str>) -> R) -> Option<R> {
        let mut small = [std::mem::MaybeUninit::<u8>::uninit(); SHORT];
        small[..BLOCK].fill(std::mem::MaybeUninit::new(0));
        let length = unsafe { raw::day_utf8(scope.raw(), self.raw, small.as_mut_ptr().cast(), SHORT) };
        if length == usize::MAX {
            return None;
        }
        if length > SHORT {
            return Some(visit(Cow::Owned(self.long(scope, length))));
        }
        let looked_at = unsafe { std::slice::from_raw_parts(small.as_ptr().cast::<u8>(), length.max(BLOCK)) };
        let bytes = &looked_at[..length];
        let suspect = if length <= BLOCK { holds_lead(&looked_at[..BLOCK]) } else { may_hold_surrogates(bytes) };
        if suspect {
            return Some(visit(Cow::Owned(text(bytes.to_vec()))));
        }
        debug_assert!(std::str::from_utf8(bytes).is_ok());
        Some(visit(Cow::Borrowed(unsafe { std::str::from_utf8_unchecked(bytes) })))
    }

    fn long(self, scope: &Scope<'s>, length: usize) -> String {
        let mut bytes: Vec<u8> = Vec::with_capacity(length);
        let filled = unsafe { raw::day_utf8(scope.raw(), self.raw, bytes.as_mut_ptr().cast(), length) };
        unsafe {
            bytes.set_len(filled.min(length));
            text_of_engine(bytes)
        }
    }

    #[inline(always)]
    pub fn get(self, scope: &Scope<'s>, key: impl Key<'s>) -> Result<Value<'s>> {
        if let Some(value) = key.as_name().and_then(|name| with_name(name, |name| unsafe { raw::day_get(scope.raw(), self.raw, name) })) {
            return scope.checked(value);
        }
        let key = key.to_value(scope)?;
        scope.checked(unsafe { raw::day_get_key(scope.raw(), self.raw, key.raw) })
    }

    #[inline(always)]
    pub fn set(self, scope: &Scope<'s>, key: impl Key<'s>, value: impl IntoJs<'s>) -> Result<()> {
        let value = value.into_js(scope)?;
        if let Some(ok) = key.as_name().and_then(|name| with_name(name, |name| unsafe { raw::day_set(scope.raw(), self.raw, name, value.raw) })) {
            return scope.done(ok);
        }
        let key = key.to_value(scope)?;
        scope.done(unsafe { raw::day_set_key(scope.raw(), self.raw, key.raw, value.raw) })
    }

    #[inline]
    pub fn remove(self, scope: &Scope<'s>, key: impl Key<'s>) -> Result<()> {
        let key = key.to_value(scope)?;
        scope.done(unsafe { raw::day_delete(scope.raw(), self.raw, key.raw) })
    }

    #[inline]
    pub fn define(self, scope: &Scope<'s>, key: impl Key<'s>, value: impl IntoJs<'s>) -> Result<()> {
        self.define_with(scope, key, value, raw::DAY_WRITABLE | raw::DAY_ENUMERABLE | raw::DAY_CONFIGURABLE)
    }

    pub fn define_constant(self, scope: &Scope<'s>, key: impl Key<'s>, value: impl IntoJs<'s>) -> Result<()> {
        self.define_with(scope, key, value, raw::DAY_ENUMERABLE)
    }

    pub(crate) fn define_with(self, scope: &Scope<'s>, key: impl Key<'s>, value: impl IntoJs<'s>, flags: c_int) -> Result<()> {
        let (key, value) = (key.to_value(scope)?, value.into_js(scope)?);
        scope.done(unsafe { raw::day_define(scope.raw(), self.raw, key.raw, value.raw, flags) })
    }

    pub fn define_accessor(self, scope: &Scope<'s>, key: impl Key<'s>, getter: Option<Value<'s>>, setter: Option<Value<'s>>) -> Result<()> {
        let key = key.to_value(scope)?;
        let [getter, setter] = [getter, setter].map(|function| function.unwrap_or(scope.undefined()).raw);
        scope.done(unsafe { raw::day_define_accessor(scope.raw(), self.raw, key.raw, getter, setter, raw::DAY_CONFIGURABLE) })
    }

    pub fn keys(self, scope: &Scope<'s>) -> Result<Vec<String>> {
        let frame = unsafe { scope.frame() };
        let keys = scope.checked(unsafe { raw::day_keys(scope.raw(), self.raw) }).and_then(|keys| keys.to(scope));
        drop(frame);
        keys
    }

    pub fn length(self, scope: &Scope<'s>) -> Result<usize> {
        self.get(scope, "length")?.to(scope)
    }

    #[inline]
    pub fn call(self, scope: &Scope<'s>, args: impl IntoArgs<'s>) -> Result<Value<'s>> {
        self.call_on(scope, scope.undefined(), args)
    }

    #[inline]
    pub fn call_on(self, scope: &Scope<'s>, this: Value<'s>, args: impl IntoArgs<'s>) -> Result<Value<'s>> {
        let result = args.with_args(scope, |args| unsafe { raw::day_call(scope.raw(), self.raw, this.raw, args.as_ptr().cast(), args.len()) })?;
        scope.checked(result)
    }

    #[inline(always)]
    pub fn call_method(self, scope: &Scope<'s>, name: impl Key<'s>, args: impl IntoArgs<'s>) -> Result<Value<'s>> {
        self.get(scope, name)?.call_on(scope, self, args)
    }

    #[inline]
    pub fn construct(self, scope: &Scope<'s>, args: impl IntoArgs<'s>) -> Result<Value<'s>> {
        let result = args.with_args(scope, |args| unsafe { raw::day_construct(scope.raw(), self.raw, args.as_ptr().cast(), args.len()) })?;
        scope.checked(result)
    }

    pub fn promise_state(self, scope: &Scope<'s>) -> PromiseState<'s> {
        let result = || unsafe { Value::new(raw::day_promise_result(scope.raw(), self.raw)) };
        match unsafe { raw::day_promise_status(scope.raw(), self.raw) } {
            raw::DAY_PENDING => PromiseState::Pending,
            raw::DAY_FULFILLED => PromiseState::Fulfilled(result()),
            raw::DAY_REJECTED => PromiseState::Rejected(result()),
            _ => PromiseState::NotAPromise,
        }
    }

    pub fn bytes<'a>(self, scope: &'a mut Scope<'s>) -> Option<&'a mut [u8]> {
        let mut length = 0;
        let data = unsafe { raw::day_bytes(scope.raw(), self.raw, &mut length) };
        if data.is_null() || length == 0 {
            return if self.is_object(scope) && self.holds_bytes(scope) { Some(&mut []) } else { None };
        }
        Some(unsafe { std::slice::from_raw_parts_mut(data.cast(), length) })
    }

    fn holds_bytes(self, scope: &Scope<'s>) -> bool {
        self.get(scope, "byteLength").is_ok_and(|length| length.kind(scope) == Type::Number)
    }

    pub fn detach(self, scope: &mut Scope<'s>) -> Result<()> {
        scope.done(unsafe { raw::day_detach(scope.raw(), self.raw) })
    }
}
