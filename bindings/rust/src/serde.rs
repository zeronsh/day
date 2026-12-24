use crate::convert::{array, brief, number, wide, Bytes, FromJs, IntoJs, Owned};
use crate::error::{Error, Result};
use crate::raw;
use crate::scope::{Frame, Scope};
use crate::value::{Type, Value};
use serde::de::{self, DeserializeOwned, DeserializeSeed, IntoDeserializer, Visitor};
use serde::ser::{self, Serialize};
use std::fmt::Display;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Serde<T>(pub T);

const DEPTH: usize = 128;

impl<'s, T: Serialize> IntoJs<'s> for Serde<T> {
    fn into_js(self, scope: &Scope<'s>) -> Result<Value<'s>> {
        self.0.serialize(Writer { scope })
    }
}

impl<'s, T: DeserializeOwned> FromJs<'s> for Serde<T> {
    const OWNED: Owned<Self> = Owned::CLAIMED;
    fn from_js(scope: &Scope<'s>, value: Value<'s>) -> Result<Self> {
        T::deserialize(Reader { scope, value, depth: DEPTH }).map(Serde)
    }
}

impl ser::Error for Error {
    fn custom<T: Display>(message: T) -> Error {
        Error::type_error(message)
    }
}

impl de::Error for Error {
    fn custom<T: Display>(message: T) -> Error {
        Error::type_error(message)
    }
}

#[derive(Clone, Copy)]
struct Writer<'a, 's> {
    scope: &'a Scope<'s>,
}

struct List<'a, 's> {
    writer: Writer<'a, 's>,
    variant: Option<&'static str>,
    list: Value<'s>,
    length: usize,
}

struct Record<'a, 's> {
    writer: Writer<'a, 's>,
    variant: Option<&'static str>,
    object: Value<'s>,
    key: Option<String>,
}

impl<'a, 's> Writer<'a, 's> {
    fn list(self, variant: Option<&'static str>) -> Result<List<'a, 's>> {
        Ok(List { writer: self, variant, list: self.scope.array(&[])?, length: 0 })
    }

    fn record(self, variant: Option<&'static str>) -> Result<Record<'a, 's>> {
        Ok(Record { writer: self, variant, object: self.scope.object()?, key: None })
    }

    fn tagged(self, variant: Option<&'static str>, value: Value<'s>) -> Result<Value<'s>> {
        let Some(variant) = variant else { return Ok(value) };
        let object = self.scope.object()?;
        object.define(self.scope, variant, value)?;
        Ok(object)
    }
}

impl<'s> List<'_, 's> {
    fn push<T: Serialize + ?Sized>(&mut self, item: &T) -> Result<()> {
        let scope = self.writer.scope;
        brief(scope, true, || self.list.define(scope, self.length, item.serialize(self.writer)?))?;
        self.length += 1;
        Ok(())
    }

    fn finish(self) -> Result<Value<'s>> {
        self.writer.tagged(self.variant, self.list)
    }
}

impl<'s> Record<'_, 's> {
    fn put<T: Serialize + ?Sized>(&mut self, key: &str, value: &T) -> Result<()> {
        let scope = self.writer.scope;
        brief(scope, true, || self.object.define(scope, key, value.serialize(self.writer)?))
    }

    fn finish(self) -> Result<Value<'s>> {
        self.writer.tagged(self.variant, self.object)
    }
}

macro_rules! write_plain {
    ($($method:ident $kind:ty;)*) => { $(fn $method(self, value: $kind) -> Result<Value<'s>> {
        value.into_js(self.scope)
    })* };
}

impl<'a, 's> ser::Serializer for Writer<'a, 's> {
    type Ok = Value<'s>;
    type Error = Error;
    type SerializeSeq = List<'a, 's>;
    type SerializeTuple = List<'a, 's>;
    type SerializeTupleStruct = List<'a, 's>;
    type SerializeTupleVariant = List<'a, 's>;
    type SerializeMap = Record<'a, 's>;
    type SerializeStruct = Record<'a, 's>;
    type SerializeStructVariant = Record<'a, 's>;

    write_plain! {
        serialize_bool bool;
        serialize_i8 i8; serialize_i16 i16; serialize_i32 i32; serialize_i64 i64;
        serialize_u8 u8; serialize_u16 u16; serialize_u32 u32; serialize_u64 u64;
        serialize_f32 f32; serialize_f64 f64;
        serialize_str &str;
    }

    fn serialize_i128(self, value: i128) -> Result<Value<'s>> {
        let magnitude = value.unsigned_abs();
        let words = [magnitude as u64, (magnitude >> 64) as u64];
        self.scope.checked(unsafe { raw::day_bigint_words(self.scope.raw(), value < 0, words.as_ptr(), 2) })
    }

    fn serialize_u128(self, value: u128) -> Result<Value<'s>> {
        let words = [value as u64, (value >> 64) as u64];
        self.scope.checked(unsafe { raw::day_bigint_words(self.scope.raw(), false, words.as_ptr(), 2) })
    }

    fn serialize_char(self, value: char) -> Result<Value<'s>> {
        value.encode_utf8(&mut [0; 4]).into_js(self.scope)
    }

    fn serialize_bytes(self, value: &[u8]) -> Result<Value<'s>> {
        Bytes(value.to_vec()).into_js(self.scope)
    }

    fn serialize_none(self) -> Result<Value<'s>> {
        Ok(self.scope.null())
    }

    fn serialize_some<T: Serialize + ?Sized>(self, value: &T) -> Result<Value<'s>> {
        value.serialize(self)
    }

    fn serialize_unit(self) -> Result<Value<'s>> {
        Ok(self.scope.null())
    }

    fn serialize_unit_struct(self, _: &'static str) -> Result<Value<'s>> {
        self.serialize_unit()
    }

    fn serialize_unit_variant(self, _: &'static str, _: u32, variant: &'static str) -> Result<Value<'s>> {
        variant.into_js(self.scope)
    }

    fn serialize_newtype_struct<T: Serialize + ?Sized>(self, _: &'static str, value: &T) -> Result<Value<'s>> {
        value.serialize(self)
    }

    fn serialize_newtype_variant<T: Serialize + ?Sized>(self, _: &'static str, _: u32, variant: &'static str, value: &T) -> Result<Value<'s>> {
        self.tagged(Some(variant), value.serialize(self)?)
    }

    fn serialize_seq(self, _: Option<usize>) -> Result<List<'a, 's>> {
        self.list(None)
    }

    fn serialize_tuple(self, _: usize) -> Result<List<'a, 's>> {
        self.list(None)
    }

    fn serialize_tuple_struct(self, _: &'static str, _: usize) -> Result<List<'a, 's>> {
        self.list(None)
    }

    fn serialize_tuple_variant(self, _: &'static str, _: u32, variant: &'static str, _: usize) -> Result<List<'a, 's>> {
        self.list(Some(variant))
    }

    fn serialize_map(self, _: Option<usize>) -> Result<Record<'a, 's>> {
        self.record(None)
    }

    fn serialize_struct(self, _: &'static str, _: usize) -> Result<Record<'a, 's>> {
        self.record(None)
    }

    fn serialize_struct_variant(self, _: &'static str, _: u32, variant: &'static str, _: usize) -> Result<Record<'a, 's>> {
        self.record(Some(variant))
    }

    fn collect_seq<I>(self, items: I) -> Result<Value<'s>>
    where
        I: IntoIterator,
        I::Item: Serialize,
    {
        let items = items.into_iter();
        let most = items.size_hint().1.unwrap_or(usize::MAX);
        array(self.scope, most, items.map(|item| item.serialize(self)))
    }
}

macro_rules! write_lists {
    ($($kind:ident $method:ident;)*) => { $(impl<'s> ser::$kind for List<'_, 's> {
        type Ok = Value<'s>;
        type Error = Error;
        fn $method<T: Serialize + ?Sized>(&mut self, item: &T) -> Result<()> {
            self.push(item)
        }
        fn end(self) -> Result<Value<'s>> {
            self.finish()
        }
    })* };
}
write_lists! {
    SerializeSeq serialize_element;
    SerializeTuple serialize_element;
    SerializeTupleStruct serialize_field;
    SerializeTupleVariant serialize_field;
}

macro_rules! write_records {
    ($($kind:ident)*) => { $(impl<'s> ser::$kind for Record<'_, 's> {
        type Ok = Value<'s>;
        type Error = Error;
        fn serialize_field<T: Serialize + ?Sized>(&mut self, key: &'static str, value: &T) -> Result<()> {
            self.put(key, value)
        }
        fn end(self) -> Result<Value<'s>> {
            self.finish()
        }
    })* };
}
write_records!(SerializeStruct SerializeStructVariant);

impl<'s> ser::SerializeMap for Record<'_, 's> {
    type Ok = Value<'s>;
    type Error = Error;

    fn serialize_key<T: Serialize + ?Sized>(&mut self, key: &T) -> Result<()> {
        let scope = self.writer.scope;
        self.key = Some(brief(scope, true, || {
            let key = key.serialize(self.writer)?;
            match key.kind(scope) {
                Type::String | Type::Number | Type::Boolean | Type::BigInt => key.to_text(scope),
                _ => Err(Error::conversion(scope, "a key that can be a string", key)),
            }
        })?);
        Ok(())
    }

    fn serialize_value<T: Serialize + ?Sized>(&mut self, value: &T) -> Result<()> {
        let key = self.key.take().ok_or_else(|| Error::type_error("a value came before its key"))?;
        self.put(&key, value)
    }

    fn end(self) -> Result<Value<'s>> {
        self.finish()
    }
}

#[derive(Clone, Copy)]
struct Reader<'a, 's> {
    scope: &'a Scope<'s>,
    value: Value<'s>,
    depth: usize,
}

impl<'a, 's> Reader<'a, 's> {
    fn inside(self, value: Value<'s>) -> Result<Self> {
        let depth = self.depth.checked_sub(1).ok_or_else(|| Error::type_error("the value is nested too deeply or refers to itself"))?;
        Ok(Reader { value, depth, ..self })
    }

    fn wrong(self, expected: &str) -> Error {
        Error::conversion(self.scope, expected, self.value)
    }

    fn items(self) -> Result<Items<'a, 's>> {
        if !self.value.is_array(self.scope) {
            return Err(self.wrong("an array"));
        }
        Ok(Items { length: self.value.length(self.scope)?, from: self, next: 0 })
    }

    fn entries(self) -> Result<Entries<'a, 's>> {
        if self.value.kind(self.scope) != Type::Object {
            return Err(self.wrong("an object"));
        }
        let keys = self.scope.checked(unsafe { raw::day_keys(self.scope.raw(), self.value.raw()) })?;
        Ok(Entries { keys, length: keys.length(self.scope)?, from: self, next: 0, pair: None })
    }
}

struct Items<'a, 's> {
    from: Reader<'a, 's>,
    next: usize,
    length: usize,
}

impl<'de> de::SeqAccess<'de> for Items<'_, '_> {
    type Error = Error;

    fn next_element_seed<T: DeserializeSeed<'de>>(&mut self, seed: T) -> Result<Option<T::Value>> {
        if self.next == self.length {
            return Ok(None);
        }
        let scope = self.from.scope;
        let item = brief(scope, true, || seed.deserialize(self.from.inside(self.from.value.get(scope, self.next)?)?))?;
        self.next += 1;
        Ok(Some(item))
    }

    fn size_hint(&self) -> Option<usize> {
        Some(self.length - self.next)
    }
}

struct Entries<'a, 's> {
    from: Reader<'a, 's>,
    keys: Value<'s>,
    next: usize,
    length: usize,
    pair: Option<(Frame, Value<'s>)>,
}

impl<'de> de::MapAccess<'de> for Entries<'_, '_> {
    type Error = Error;

    fn next_key_seed<K: DeserializeSeed<'de>>(&mut self, seed: K) -> Result<Option<K::Value>> {
        self.pair = None;
        if self.next == self.length {
            return Ok(None);
        }
        let scope = self.from.scope;
        let frame = unsafe { scope.frame() };
        let key = self.keys.get(scope, self.next)?;
        self.next += 1;
        let found = seed.deserialize(Name { scope, key })?;
        self.pair = Some((frame, key));
        Ok(Some(found))
    }

    fn next_value_seed<V: DeserializeSeed<'de>>(&mut self, seed: V) -> Result<V::Value> {
        let Some((_frame, key)) = self.pair.take() else { return Err(Error::type_error("a value came before its key")) };
        let scope = self.from.scope;
        seed.deserialize(self.from.inside(self.from.value.get(scope, key)?)?)
    }

    fn size_hint(&self) -> Option<usize> {
        Some(self.length - self.next)
    }
}

struct Name<'a, 's> {
    scope: &'a Scope<'s>,
    key: Value<'s>,
}

macro_rules! read_numeric_keys {
    ($($method:ident $visit:ident $kind:ty;)*) => { $(fn $method<V: Visitor<'de>>(self, visitor: V) -> Result<V::Value> {
        let key = self.key.string(self.scope).unwrap_or_default();
        match key.parse::<$kind>() {
            Ok(key) => visitor.$visit(key),
            Err(_) => visitor.visit_string(key),
        }
    })* };
}

impl<'de> de::Deserializer<'de> for Name<'_, '_> {
    type Error = Error;

    fn deserialize_any<V: Visitor<'de>>(self, visitor: V) -> Result<V::Value> {
        self.key.with_str(self.scope, |key| visitor.visit_str(key)).unwrap_or_else(|| Err(Error::conversion(self.scope, "a string", self.key)))
    }

    read_numeric_keys! {
        deserialize_bool visit_bool bool;
        deserialize_i8 visit_i8 i8; deserialize_i16 visit_i16 i16; deserialize_i32 visit_i32 i32; deserialize_i64 visit_i64 i64;
        deserialize_u8 visit_u8 u8; deserialize_u16 visit_u16 u16; deserialize_u32 visit_u32 u32; deserialize_u64 visit_u64 u64;
        deserialize_i128 visit_i128 i128; deserialize_u128 visit_u128 u128;
        deserialize_f32 visit_f32 f32; deserialize_f64 visit_f64 f64;
    }

    fn deserialize_newtype_struct<V: Visitor<'de>>(self, _: &'static str, visitor: V) -> Result<V::Value> {
        visitor.visit_newtype_struct(self)
    }

    fn deserialize_option<V: Visitor<'de>>(self, visitor: V) -> Result<V::Value> {
        visitor.visit_some(self)
    }

    fn deserialize_enum<V: Visitor<'de>>(self, _: &'static str, _: &'static [&'static str], visitor: V) -> Result<V::Value> {
        visitor.visit_enum(self.key.string(self.scope).unwrap_or_default().into_deserializer())
    }

    serde::forward_to_deserialize_any! {
        char str string bytes byte_buf unit unit_struct seq tuple tuple_struct map struct identifier ignored_any
    }
}

struct Variant<'a, 's> {
    from: Reader<'a, 's>,
    tag: Value<'s>,
    content: Option<Value<'s>>,
}

impl<'de, 'a, 's> de::EnumAccess<'de> for Variant<'a, 's> {
    type Error = Error;
    type Variant = Self;

    fn variant_seed<V: DeserializeSeed<'de>>(self, seed: V) -> Result<(V::Value, Self)> {
        let tag = seed.deserialize(Name { scope: self.from.scope, key: self.tag })?;
        Ok((tag, self))
    }
}

impl<'a, 's> Variant<'a, 's> {
    fn content(self) -> Result<Reader<'a, 's>> {
        self.from.inside(self.content.unwrap_or(self.from.scope.undefined()))
    }
}

impl<'de> de::VariantAccess<'de> for Variant<'_, '_> {
    type Error = Error;

    fn unit_variant(self) -> Result<()> {
        match self.content {
            Some(content) if !content.is_nullish(self.from.scope) => Err(Error::conversion(self.from.scope, "a variant without content", content)),
            _ => Ok(()),
        }
    }

    fn newtype_variant_seed<T: DeserializeSeed<'de>>(self, seed: T) -> Result<T::Value> {
        seed.deserialize(self.content()?)
    }

    fn tuple_variant<V: Visitor<'de>>(self, _: usize, visitor: V) -> Result<V::Value> {
        visitor.visit_seq(self.content()?.items()?)
    }

    fn struct_variant<V: Visitor<'de>>(self, _: &'static [&'static str], visitor: V) -> Result<V::Value> {
        visitor.visit_map(self.content()?.entries()?)
    }
}

impl<'de> de::Deserializer<'de> for Reader<'_, '_> {
    type Error = Error;

    fn deserialize_any<V: Visitor<'de>>(self, visitor: V) -> Result<V::Value> {
        let scope = self.scope;
        match self.value.kind(scope) {
            Type::Undefined | Type::Null => visitor.visit_unit(),
            Type::Boolean => visitor.visit_bool(self.value.truthy(scope)),
            Type::Number => {
                let found = number(scope, self.value).unwrap_or(f64::NAN);
                let whole = found as i64;
                if whole as f64 == found && whole.unsigned_abs() < 1 << 53 && (whole != 0 || found.is_sign_positive()) {
                    return if whole < 0 { visitor.visit_i64(whole) } else { visitor.visit_u64(whole as u64) };
                }
                visitor.visit_f64(found)
            }
            Type::String => self.value.with_str(scope, |text| visitor.visit_str(text)).unwrap_or_else(|| Err(self.wrong("a string"))),
            Type::BigInt => match wide(scope, self.value) {
                Some(found) => match (i64::try_from(found), u64::try_from(found)) {
                    (Ok(found), _) => visitor.visit_i64(found),
                    (_, Ok(found)) => visitor.visit_u64(found),
                    _ => visitor.visit_i128(found),
                },
                None => Err(self.wrong("a smaller bigint")),
            },
            Type::Object if self.value.is_array(scope) => visitor.visit_seq(self.items()?),
            Type::Object => visitor.visit_map(self.entries()?),
            Type::Symbol | Type::Function => Err(self.wrong("data")),
        }
    }

    fn deserialize_option<V: Visitor<'de>>(self, visitor: V) -> Result<V::Value> {
        if self.value.is_nullish(self.scope) { visitor.visit_none() } else { visitor.visit_some(self) }
    }

    fn deserialize_bytes<V: Visitor<'de>>(self, visitor: V) -> Result<V::Value> {
        self.deserialize_byte_buf(visitor)
    }

    fn deserialize_byte_buf<V: Visitor<'de>>(self, visitor: V) -> Result<V::Value> {
        match self.value.kind(self.scope) {
            Type::Object if !self.value.is_array(self.scope) => visitor.visit_byte_buf(Bytes::from_js(self.scope, self.value)?.0),
            _ => self.deserialize_any(visitor),
        }
    }

    fn deserialize_newtype_struct<V: Visitor<'de>>(self, _: &'static str, visitor: V) -> Result<V::Value> {
        visitor.visit_newtype_struct(self)
    }

    fn deserialize_enum<V: Visitor<'de>>(self, _: &'static str, _: &'static [&'static str], visitor: V) -> Result<V::Value> {
        let scope = self.scope;
        if self.value.kind(scope) == Type::String {
            return visitor.visit_enum(Variant { from: self, tag: self.value, content: None });
        }
        let entries = self.entries()?;
        if entries.length != 1 {
            return Err(self.wrong("a string or an object with one key"));
        }
        let tag = entries.keys.get(scope, 0)?;
        visitor.visit_enum(Variant { from: self, tag, content: Some(self.value.get(scope, tag)?) })
    }

    fn deserialize_ignored_any<V: Visitor<'de>>(self, visitor: V) -> Result<V::Value> {
        visitor.visit_unit()
    }

    serde::forward_to_deserialize_any! {
        bool i8 i16 i32 i64 i128 u8 u16 u32 u64 u128 f32 f64 char str string unit unit_struct seq tuple tuple_struct map struct identifier
    }
}
