use crate::error::{Error, Result};
use crate::raw;
use crate::scope::Scope;
use crate::value::{Type, Value};
use std::collections::{BTreeMap, HashMap};
use std::ffi::c_void;
use std::hash::{BuildHasher, Hash};
use std::marker::PhantomData;

#[derive(Clone, Copy)]
pub struct Owned<T>(bool, PhantomData<fn(T) -> T>);

impl<T> Owned<T> {
    pub const NO: Owned<T> = Owned(false, PhantomData);

    pub(crate) const fn like<U>(other: Owned<U>) -> Owned<T> {
        Owned(other.0, PhantomData)
    }

    #[cfg(feature = "serde")]
    pub(crate) const CLAIMED: Owned<T> = Owned(true, PhantomData);

    pub(crate) const fn is(self) -> bool {
        self.0
    }
}

impl<T: 'static> Owned<T> {
    pub const YES: Owned<T> = Owned(true, PhantomData);
}

pub trait FromJs<'s>: Sized {
    const OWNED: Owned<Self> = Owned::NO;
    fn from_js(scope: &Scope<'s>, value: Value<'s>) -> Result<Self>;
}

pub trait IntoJs<'s> {
    fn into_js(self, scope: &Scope<'s>) -> Result<Value<'s>>;
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Bytes(pub Vec<u8>);

const SAFE_INTEGER: f64 = 9007199254740991.0;
const ARRAY_AT_ONCE: usize = 4096;

impl Type {
    pub(crate) fn of(scope: &Scope<'_>, value: Value<'_>) -> Type {
        unsafe { Value::new(value.raw()) }.kind(scope)
    }
}

impl<'s> FromJs<'s> for Value<'s> {
    fn from_js(_: &Scope<'s>, value: Value<'s>) -> Result<Self> {
        Ok(value)
    }
}

impl<'s> IntoJs<'s> for Value<'s> {
    fn into_js(self, _: &Scope<'s>) -> Result<Value<'s>> {
        Ok(self)
    }
}

impl<'s> FromJs<'s> for () {
    const OWNED: Owned<Self> = Owned::YES;
    fn from_js(_: &Scope<'s>, _: Value<'s>) -> Result<Self> {
        Ok(())
    }
}

impl<'s> IntoJs<'s> for () {
    fn into_js(self, scope: &Scope<'s>) -> Result<Value<'s>> {
        Ok(scope.undefined())
    }
}

impl<'s> FromJs<'s> for bool {
    const OWNED: Owned<Self> = Owned::YES;
    fn from_js(scope: &Scope<'s>, value: Value<'s>) -> Result<Self> {
        match value.kind(scope) {
            Type::Boolean => Ok(value.truthy(scope)),
            _ => Err(Error::conversion(scope, "a boolean", value)),
        }
    }
}

impl<'s> IntoJs<'s> for bool {
    fn into_js(self, _: &Scope<'s>) -> Result<Value<'s>> {
        Ok(unsafe { Value::new(raw::day_boolean(self)) })
    }
}

pub(crate) fn number(scope: &Scope<'_>, value: Value<'_>) -> Option<f64> {
    let mut number = 0.0;
    (Type::of(scope, value) == Type::Number && unsafe { raw::day_to_number(scope.raw(), value.raw(), &mut number) }).then_some(number)
}

pub(crate) fn wide(scope: &Scope<'_>, value: Value<'_>) -> Option<i128> {
    let (mut negative, mut words) = (false, [0u64; 2]);
    let count = unsafe { raw::day_bigint_read(scope.raw(), value.raw(), &mut negative, words.as_mut_ptr(), 2) };
    let magnitude = i128::try_from(u128::from(words[1]) << 64 | u128::from(words[0])).ok()?;
    (count <= 2).then_some(if negative { -magnitude } else { magnitude })
}

impl<'s> FromJs<'s> for f64 {
    const OWNED: Owned<Self> = Owned::YES;
    fn from_js(scope: &Scope<'s>, value: Value<'s>) -> Result<Self> {
        number(scope, value).ok_or_else(|| Error::conversion(scope, "a number", value))
    }
}

impl<'s> IntoJs<'s> for f64 {
    fn into_js(self, _: &Scope<'s>) -> Result<Value<'s>> {
        Ok(unsafe { Value::new(raw::day_number(self)) })
    }
}

impl<'s> FromJs<'s> for f32 {
    const OWNED: Owned<Self> = Owned::YES;
    fn from_js(scope: &Scope<'s>, value: Value<'s>) -> Result<Self> {
        f64::from_js(scope, value).map(|number| number as f32)
    }
}

impl<'s> IntoJs<'s> for f32 {
    fn into_js(self, scope: &Scope<'s>) -> Result<Value<'s>> {
        f64::from(self).into_js(scope)
    }
}

macro_rules! integers {
    ($($integer:ty: $name:literal;)*) => { $(
        impl<'s> FromJs<'s> for $integer {
            const OWNED: Owned<Self> = Owned::YES;
            fn from_js(scope: &Scope<'s>, value: Value<'s>) -> Result<Self> {
                let integer = match number(scope, value) {
                    Some(number) if number.fract() == 0.0 && number.abs() <= SAFE_INTEGER => Some(number as i128),
                    Some(_) => None,
                    None => wide(scope, value),
                };
                integer.and_then(|integer| <$integer>::try_from(integer).ok()).ok_or_else(|| Error::conversion(scope, $name, value))
            }
        }

        impl<'s> IntoJs<'s> for $integer {
            fn into_js(self, scope: &Scope<'s>) -> Result<Value<'s>> {
                if (self as f64).abs() <= SAFE_INTEGER {
                    return (self as f64).into_js(scope);
                }
                let wide = self as i128;
                let magnitude = wide.unsigned_abs();
                let words = [magnitude as u64, (magnitude >> 64) as u64];
                scope.checked(unsafe { raw::day_bigint_words(scope.raw(), wide < 0, words.as_ptr(), 2) })
            }
        }
    )* };
}

integers! {
    i8: "an 8-bit integer";
    u8: "an unsigned 8-bit integer";
    i16: "a 16-bit integer";
    u16: "an unsigned 16-bit integer";
    i32: "a 32-bit integer";
    u32: "an unsigned 32-bit integer";
    i64: "a 64-bit integer";
    u64: "an unsigned 64-bit integer";
    isize: "a 64-bit integer";
    usize: "an unsigned 64-bit integer";
}

impl<'s> FromJs<'s> for String {
    const OWNED: Owned<Self> = Owned::YES;
    fn from_js(scope: &Scope<'s>, value: Value<'s>) -> Result<Self> {
        value.string(scope).ok_or_else(|| Error::conversion(scope, "a string", value))
    }
}

impl<'s> IntoJs<'s> for &str {
    fn into_js(self, scope: &Scope<'s>) -> Result<Value<'s>> {
        scope.checked(unsafe { raw::day_string(scope.raw(), self.as_ptr().cast(), self.len()) })
    }
}

impl<'s> IntoJs<'s> for String {
    fn into_js(self, scope: &Scope<'s>) -> Result<Value<'s>> {
        self.as_str().into_js(scope)
    }
}

impl<'s> IntoJs<'s> for &String {
    fn into_js(self, scope: &Scope<'s>) -> Result<Value<'s>> {
        self.as_str().into_js(scope)
    }
}

impl<'s, T: FromJs<'s>> FromJs<'s> for Option<T> {
    const OWNED: Owned<Self> = Owned::like(T::OWNED);
    fn from_js(scope: &Scope<'s>, value: Value<'s>) -> Result<Self> {
        if value.is_nullish(scope) { Ok(None) } else { T::from_js(scope, value).map(Some) }
    }
}

impl<'s, T: IntoJs<'s>> IntoJs<'s> for Option<T> {
    fn into_js(self, scope: &Scope<'s>) -> Result<Value<'s>> {
        self.map_or_else(|| Ok(scope.undefined()), |value| value.into_js(scope))
    }
}

pub(crate) fn brief<'s, R>(scope: &Scope<'s>, owned: bool, visit: impl FnOnce() -> R) -> R {
    let frame = owned.then(|| unsafe { scope.frame() });
    let result = visit();
    drop(frame);
    result
}

impl<'s, T: FromJs<'s>> FromJs<'s> for Vec<T> {
    const OWNED: Owned<Self> = Owned::like(T::OWNED);
    fn from_js(scope: &Scope<'s>, value: Value<'s>) -> Result<Self> {
        if !value.is_array(scope) {
            return Err(Error::conversion(scope, "an array", value));
        }
        let length = value.length(scope)?;
        let mut items = Vec::with_capacity(length.min(ARRAY_AT_ONCE));
        for index in 0..length {
            items.push(brief(scope, T::OWNED.is(), || value.get(scope, index)?.to(scope)).map_err(|error: Error| error.context(format_args!("item {index}")))?);
        }
        Ok(items)
    }
}

pub(crate) fn array<'s>(scope: &Scope<'s>, length: usize, mut items: impl Iterator<Item = Result<Value<'s>>>) -> Result<Value<'s>> {
    if length <= ARRAY_AT_ONCE {
        let frame = unsafe { scope.frame() };
        let values = items.collect::<Result<Vec<_>>>()?;
        let list = scope.array(&values)?;
        return Ok(unsafe { Value::new(frame.close(list.raw())) });
    }
    let list = scope.array(&[])?;
    let mut index = 0;
    loop {
        let more = brief(scope, true, || match items.next() {
            Some(item) => list.set(scope, index, item?).map(|()| true),
            None => Ok(false),
        })?;
        if !more {
            return Ok(list);
        }
        index += 1;
    }
}

impl<'s, T: IntoJs<'s>> IntoJs<'s> for Vec<T> {
    fn into_js(self, scope: &Scope<'s>) -> Result<Value<'s>> {
        array(scope, self.len(), self.into_iter().map(|item| item.into_js(scope)))
    }
}

fn from_entries<'s, V: FromJs<'s>, M: Default>(scope: &Scope<'s>, value: Value<'s>, mut insert: impl FnMut(&mut M, String, V)) -> Result<M> {
    if !value.is_object(scope) {
        return Err(Error::conversion(scope, "an object", value));
    }
    let mut map = M::default();
    for key in value.keys(scope)? {
        let item = brief(scope, V::OWNED.is(), || value.get(scope, &key)?.to(scope)).map_err(|error: Error| error.context(&key))?;
        insert(&mut map, key, item);
    }
    Ok(map)
}

fn into_entries<'s, K: AsRef<str>, V: IntoJs<'s>>(scope: &Scope<'s>, entries: impl Iterator<Item = (K, V)>) -> Result<Value<'s>> {
    let object = scope.object()?;
    for (key, item) in entries {
        brief(scope, true, || object.define(scope, key.as_ref(), item))?;
    }
    Ok(object)
}

impl<'s, V: FromJs<'s>, H: BuildHasher + Default> FromJs<'s> for HashMap<String, V, H> {
    const OWNED: Owned<Self> = Owned::like(V::OWNED);
    fn from_js(scope: &Scope<'s>, value: Value<'s>) -> Result<Self> {
        from_entries(scope, value, |map: &mut Self, key, item| drop(map.insert(key, item)))
    }
}

impl<'s, V: FromJs<'s>> FromJs<'s> for BTreeMap<String, V> {
    const OWNED: Owned<Self> = Owned::like(V::OWNED);
    fn from_js(scope: &Scope<'s>, value: Value<'s>) -> Result<Self> {
        from_entries(scope, value, |map: &mut Self, key, item| drop(map.insert(key, item)))
    }
}

impl<'s, K: AsRef<str> + Eq + Hash, V: IntoJs<'s>, H: BuildHasher> IntoJs<'s> for HashMap<K, V, H> {
    fn into_js(self, scope: &Scope<'s>) -> Result<Value<'s>> {
        into_entries(scope, self.into_iter())
    }
}

impl<'s, K: AsRef<str> + Ord, V: IntoJs<'s>> IntoJs<'s> for BTreeMap<K, V> {
    fn into_js(self, scope: &Scope<'s>) -> Result<Value<'s>> {
        into_entries(scope, self.into_iter())
    }
}

unsafe extern "C" fn release_bytes(data: *mut c_void) {
    drop(unsafe { Box::from_raw(data.cast::<Vec<u8>>()) });
}

impl<'s> IntoJs<'s> for Bytes {
    fn into_js(self, scope: &Scope<'s>) -> Result<Value<'s>> {
        let mut bytes = self.0;
        let (data, length) = (bytes.as_mut_ptr(), bytes.len());
        if length == 0 || data as usize & 7 != 0 {
            let buffer = scope.checked(unsafe { raw::day_array_buffer(scope.raw(), std::ptr::null_mut(), length, None, std::ptr::null_mut()) })?;
            let to = unsafe { raw::day_bytes(scope.raw(), buffer.raw(), &mut 0) };
            if length > 0 && !to.is_null() {
                unsafe { std::ptr::copy_nonoverlapping(data, to.cast(), length) };
            }
            return Ok(buffer);
        }
        let owner = Box::into_raw(Box::new(bytes));
        scope.checked(unsafe { raw::day_array_buffer(scope.raw(), data.cast(), length, Some(release_bytes), owner.cast()) }).inspect_err(|_| unsafe { release_bytes(owner.cast()) })
    }
}

impl<'s> FromJs<'s> for Bytes {
    const OWNED: Owned<Self> = Owned::YES;
    fn from_js(scope: &Scope<'s>, value: Value<'s>) -> Result<Self> {
        let mut length = 0;
        let data = unsafe { raw::day_bytes(scope.raw(), value.raw(), &mut length) };
        if data.is_null() && !value.get(scope, "byteLength").is_ok_and(|length| number(scope, length) == Some(0.0)) {
            return Err(Error::conversion(scope, "an ArrayBuffer or a view of one", value));
        }
        Ok(Bytes(unsafe { crate::value::slice(data.cast(), length) }.to_vec()))
    }
}
