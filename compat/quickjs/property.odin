package quickjs

import day "../../src"

PROP_CONFIGURABLE :: i32(1)
PROP_WRITABLE :: i32(2)
PROP_ENUMERABLE :: i32(4)
PROP_ATTRIBUTES :: i32(7)
PROP_GETSET :: i32(1 << 4)
PROP_HAS_SHIFT :: 8
PROP_HAS_GET :: i32(1 << 11)
PROP_HAS_SET :: i32(1 << 12)
PROP_HAS_VALUE :: i32(1 << 13)
PROP_THROW :: i32(1 << 14)
PROP_THROW_STRICT :: i32(1 << 15)

GPN_STRINGS :: i32(1)
GPN_SYMBOLS :: i32(2)
GPN_ENUM_ONLY :: i32(1 << 4)
GPN_SET_ENUM :: i32(1 << 5)

Property_Enum :: struct { enumerable: bool, atom: JSAtom }
Property_Descriptor :: struct { flags: i32, value, getter, setter: JSValue }

attributes_of :: proc "contextless" (flags: i32) -> (a: day.Prop_Attrs) {
	if flags & PROP_CONFIGURABLE != 0 { a += {.Configurable} }
	if flags & PROP_WRITABLE != 0 { a += {.Writable} }
	if flags & PROP_ENUMERABLE != 0 { a += {.Enumerable} }
	return
}

flags_of :: proc "contextless" (a: day.Prop_Attrs) -> (flags: i32) {
	if .Configurable in a { flags |= PROP_CONFIGURABLE }
	if .Writable in a && .Accessor not_in a { flags |= PROP_WRITABLE }
	if .Enumerable in a { flags |= PROP_ENUMERABLE }
	if .Accessor in a { flags |= PROP_GETSET }
	return
}

get_key :: #force_inline proc "contextless" (ctx: ^Context, v: JSValue, key: Key) -> JSValue {
	r, ok := day.get(ctx.vm, from_js(ctx.vm, v), key)
	return own_result(ctx, r, ok)
}

@(export, link_name = "JS_GetProperty")
get_property :: proc "c" (ctx: ^Context, v: JSValue, a: JSAtom) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	return get_key(ctx, v, atom_key(ctx.rt, a))
}

@(export, link_name = "JS_GetPropertyStr")
get_property_str :: proc "c" (ctx: ^Context, v: JSValue, name: cstring) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	return get_key(ctx, v, day.atom(ctx.vm, string(name)))
}

@(export, link_name = "JS_GetPropertyInt64")
get_property_int64 :: proc "c" (ctx: ^Context, v: JSValue, i: i64) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	return own_result(ctx, day.get_index(ctx.vm, from_js(ctx.vm, v), i))
}

@(export, link_name = "JS_GetPropertyUint32") get_property_uint32 :: proc "c" (ctx: ^Context, v: JSValue, i: u32) -> JSValue { return get_property_int64(ctx, v, i64(i)) }

@(export, link_name = "JS_GetPropertyValue")
get_property_value :: proc "c" (ctx: ^Context, v, name: JSValue) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	key, ok := day.to_key(ctx.vm, take(ctx, name))
	return ok ? get_key(ctx, v, key) : JS_EXCEPTION
}

set_key :: #force_inline proc "contextless" (ctx: ^Context, v: JSValue, key: Key, x: JSValue) -> i32 { return day.set(ctx.vm, from_js(ctx.vm, v), key, take(ctx, x)) ? 1 : -1 }

@(export, link_name = "JS_SetProperty")
set_property :: proc "c" (ctx: ^Context, v: JSValue, a: JSAtom, x: JSValue) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	return set_key(ctx, v, atom_key(ctx.rt, a), x)
}

@(export, link_name = "JS_SetPropertyStr")
set_property_str :: proc "c" (ctx: ^Context, v: JSValue, name: cstring, x: JSValue) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	value := take(ctx, x)
	return day.set(ctx.vm, from_js(ctx.vm, v), day.atom(ctx.vm, string(name)), value) ? 1 : -1
}

@(export, link_name = "JS_SetPropertyInt64")
set_property_int64 :: proc "c" (ctx: ^Context, v: JSValue, i: i64, x: JSValue) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	return day.set_index(ctx.vm, from_js(ctx.vm, v), i, take(ctx, x)) ? 1 : -1
}

@(export, link_name = "JS_SetPropertyUint32") set_property_uint32 :: proc "c" (ctx: ^Context, v: JSValue, i: u32, x: JSValue) -> i32 { return set_property_int64(ctx, v, i64(i), x) }

@(export, link_name = "JS_SetPropertyValue")
set_property_value :: proc "c" (ctx: ^Context, v, name, x: JSValue, flags: i32) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	value := take(ctx, x)
	key, ok := day.to_key(ctx.vm, take(ctx, name))
	return ok && day.set(ctx.vm, from_js(ctx.vm, v), key, value, flags & PROP_THROW != 0) ? 1 : -1
}

object_required :: proc "contextless" (ctx: ^Context, v: JSValue) -> ^Object {
	o := object_of(v)
	if o == nil { day.throw_type(ctx.vm, "not an object") }
	return o
}

tristate :: proc "contextless" (yes, ok: bool) -> i32 { return ok ? i32(yes) : -1 }

@(export, link_name = "JS_HasProperty")
has_property :: proc "c" (ctx: ^Context, v: JSValue, a: JSAtom) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	o := object_of(v)
	return o == nil ? 0 : tristate(day.has_prop(ctx.vm, o, atom_key(ctx.rt, a)))
}

@(export, link_name = "JS_DeleteProperty")
delete_property :: proc "c" (ctx: ^Context, v: JSValue, a: JSAtom, flags: i32) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	o, valid := day.to_object(ctx.vm, from_js(ctx.vm, v))
	if !valid { return -1 }
	key := atom_key(ctx.rt, a)
	deleted, ok := day.delete_prop(ctx.vm, o, key)
	if ok && !deleted && flags & (PROP_THROW | PROP_THROW_STRICT) != 0 {
		day.throw_type(ctx.vm, "could not delete property '%s'", key)
		return -1
	}
	return tristate(deleted, ok)
}

@(export, link_name = "JS_IsExtensible")
is_extensible :: proc "c" (ctx: ^Context, v: JSValue) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	o := object_of(v)
	return o == nil ? 0 : tristate(day.is_extensible(ctx.vm, o))
}

@(export, link_name = "JS_PreventExtensions")
prevent_extensions :: proc "c" (ctx: ^Context, v: JSValue) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	o := object_of(v)
	return o == nil ? 0 : tristate(day.prevent_extensions(ctx.vm, o))
}

integrity :: proc "contextless" (ctx: ^Context, v: JSValue, name: string) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	vm := ctx.vm
	ctor := day.get(vm, day.from_cell(vm.global), vm.names.Object) or_else day.UNDEFINED
	fn := day.get(vm, ctor, day.atom(vm, name)) or_else day.UNDEFINED
	_, ok := day.call(vm, fn, ctor, from_js(vm, v))
	return ok ? 1 : -1
}
@(export, link_name = "JS_SealObject") seal_object :: proc "c" (ctx: ^Context, v: JSValue) -> i32 { return integrity(ctx, v, "seal") }
@(export, link_name = "JS_FreezeObject") freeze_object :: proc "c" (ctx: ^Context, v: JSValue) -> i32 { return integrity(ctx, v, "freeze") }

@(export, link_name = "JS_SetPrototype")
set_prototype :: proc "c" (ctx: ^Context, v, proto: JSValue) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	o := object_required(ctx, v)
	if o == nil { return -1 }
	p := object_of(proto)
	if p == nil && tag_of(proto) != TAG_NULL {
		object_required(ctx, proto)
		return -1
	}
	changed, ok := day.set_prototype_of(ctx.vm, o, p)
	if ok && !changed {
		day.throw_type(ctx.vm, "circular prototype chain or object is not extensible")
		return -1
	}
	return tristate(changed, ok)
}

@(export, link_name = "JS_GetPrototype")
get_prototype :: proc "c" (ctx: ^Context, v: JSValue) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	o := object_of(v)
	if o == nil {
		x := from_js(ctx.vm, v)
		p := day.is_nullish(x) ? nil : day.proto_of_primitive(ctx.vm, x)
		return p == nil ? JS_NULL : own(ctx, day.from_cell(p))
	}
	p, ok := day.get_prototype_of(ctx.vm, o)
	return p == nil && ok ? JS_NULL : own_result(ctx, day.from_cell(p), ok)
}

@(export, link_name = "JS_GetLength")
get_length :: proc "c" (ctx: ^Context, v: JSValue, out: ^i64) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	o, valid := day.to_object(ctx.vm, from_js(ctx.vm, v))
	n, ok := i64(0), false
	if valid { n, ok = day.length_of(ctx.vm, o) }
	out^ = n
	return ok ? 0 : -1
}

@(export, link_name = "JS_SetLength")
set_length :: proc "c" (ctx: ^Context, v: JSValue, n: i64) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	o := object_required(ctx, v)
	return o != nil && day.set_length(ctx.vm, o, n) ? 0 : -1
}

define_key :: proc "contextless" (ctx: ^Context, v: JSValue, key: Key, value, getter, setter: Value, flags: i32) -> i32 {
	o := object_required(ctx, v)
	if o == nil { return -1 }
	d := day.Prop_Desc{mask = attributes_of(flags >> PROP_HAS_SHIFT), attrs = attributes_of(flags), value = day.EMPTY, get = day.EMPTY, set = day.EMPTY}
	if flags & PROP_HAS_VALUE != 0 { d.value = value }
	if flags & PROP_HAS_GET != 0 { d.get = getter }
	if flags & PROP_HAS_SET != 0 { d.set = setter }
	if flags & (PROP_HAS_GET | PROP_HAS_SET) != 0 { d.mask -= {.Writable} }
	return tristate(day.define_own(ctx.vm, o, key, d, flags & (PROP_THROW | PROP_THROW_STRICT) != 0))
}

HAS_ALL :: PROP_ATTRIBUTES << PROP_HAS_SHIFT

@(export, link_name = "JS_DefineProperty")
define_property :: proc "c" (ctx: ^Context, v: JSValue, a: JSAtom, value, getter, setter: JSValue, flags: i32) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	return define_key(ctx, v, atom_key(ctx.rt, a), from_js(ctx.vm, value), from_js(ctx.vm, getter), from_js(ctx.vm, setter), flags)
}

@(export, link_name = "JS_DefinePropertyValue")
define_property_value :: proc "c" (ctx: ^Context, v: JSValue, a: JSAtom, value: JSValue, flags: i32) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	return define_key(ctx, v, atom_key(ctx.rt, a), take(ctx, value), day.UNDEFINED, day.UNDEFINED, flags | PROP_HAS_VALUE | HAS_ALL)
}

@(export, link_name = "JS_DefinePropertyValueUint32")
define_property_value_uint32 :: proc "c" (ctx: ^Context, v: JSValue, i: u32, value: JSValue, flags: i32) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	x := take(ctx, value)
	return define_key(ctx, v, day.key_from_i64(ctx.vm, i64(i)), x, day.UNDEFINED, day.UNDEFINED, flags | PROP_HAS_VALUE | HAS_ALL)
}

@(export, link_name = "JS_DefinePropertyValueStr")
define_property_value_str :: proc "c" (ctx: ^Context, v: JSValue, name: cstring, value: JSValue, flags: i32) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	x := take(ctx, value)
	return define_key(ctx, v, day.atom(ctx.vm, string(name)), x, day.UNDEFINED, day.UNDEFINED, flags | PROP_HAS_VALUE | HAS_ALL)
}

@(export, link_name = "JS_DefinePropertyGetSet")
define_property_get_set :: proc "c" (ctx: ^Context, v: JSValue, a: JSAtom, getter, setter: JSValue, flags: i32) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	g, s := take(ctx, getter), take(ctx, setter)
	return define_key(ctx, v, atom_key(ctx.rt, a), day.UNDEFINED, g, s, flags | PROP_HAS_GET | PROP_HAS_SET | (PROP_CONFIGURABLE | PROP_ENUMERABLE) << PROP_HAS_SHIFT)
}

@(export, link_name = "JS_GetOwnPropertyNames")
get_own_property_names :: proc "c" (ctx: ^Context, table: ^[^]Property_Enum, count: ^u32, v: JSValue, flags: i32) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	table^, count^ = nil, 0
	vm := ctx.vm
	o := object_required(ctx, v)
	if o == nil { return -1 }
	filter: day.Keys_Filter = flags & GPN_SYMBOLS == 0 ? .Strings : flags & GPN_STRINGS == 0 ? .Symbols : .All
	if flags & (GPN_SYMBOLS | GPN_STRINGS) == 0 { return 0 }
	keys, ok := day.own_keys(vm, o, filter)
	if !ok { return -1 }
	n := int(day.elem_hdr(keys).len)
	out := ([^]Property_Enum)(js_malloc(ctx, uint(max(n, 1)) * size_of(Property_Enum)))
	if out == nil { return -1 }
	used := 0
	for i in 0 ..< n {
		key := day.to_key(vm, keys.bf[i]) or_else vm.names.empty
		enumerable := true
		if flags & (GPN_ENUM_ONLY | GPN_SET_ENUM) != 0 {
			p, read := day.get_own(vm, o, key)
			if !read {
				free_property_enum(ctx, out, u32(used))
				return -1
			}
			enumerable = p.found && .Enumerable in p.attrs
			if flags & GPN_ENUM_ONLY != 0 && !enumerable { continue }
		}
		out[used] = {enumerable, atom_own(ctx.rt, key)}
		used += 1
	}
	table^, count^ = out, u32(used)
	return 0
}

@(export, link_name = "JS_FreePropertyEnum")
free_property_enum :: proc "c" (ctx: ^Context, table: [^]Property_Enum, count: u32) {
	if table == nil { return }
	for i in 0 ..< count { free_atom(ctx, table[i].atom) }
	js_free(ctx, table)
}

@(export, link_name = "JS_GetOwnProperty")
get_own_property :: proc "c" (ctx: ^Context, out: ^Property_Descriptor, v: JSValue, a: JSAtom) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	o := object_required(ctx, v)
	if o == nil { return -1 }
	p, ok := day.get_own(ctx.vm, o, atom_key(ctx.rt, a))
	if ok && p.found && out != nil {
		out^ = {flags_of(p.attrs), JS_UNDEFINED, JS_UNDEFINED, JS_UNDEFINED}
		if .Accessor in p.attrs {
			pair := day.as_accessor(p.value)
			if pair.get != day.EMPTY { out.getter = own(ctx, pair.get) }
			if pair.set != day.EMPTY { out.setter = own(ctx, pair.set) }
		} else { out.value = own(ctx, p.value) }
	}
	return tristate(p.found, ok)
}

@(export, link_name = "JS_IsInstanceOf")
is_instance_of :: proc "c" (ctx: ^Context, v, c: JSValue) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	return tristate(day.instance_of(ctx.vm, from_js(ctx.vm, v), from_js(ctx.vm, c)))
}

@(export, link_name = "JS_NewObject")
new_object :: proc "c" (ctx: ^Context) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	return own(ctx, day.from_cell(day.new_object(ctx.vm, ctx.vm.protos[.Object])))
}

@(export, link_name = "JS_NewObjectProto")
new_object_proto :: proc "c" (ctx: ^Context, proto: JSValue) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	return own(ctx, day.from_cell(day.new_object(ctx.vm, object_of(proto))))
}

@(export, link_name = "JS_NewObjectFrom")
new_object_from :: proc "c" (ctx: ^Context, count: i32, names: [^]JSAtom, values: [^]JSValue) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	o := day.new_object(ctx.vm, ctx.vm.protos[.Object], int(count))
	for i in 0 ..< count { day.create_data(ctx.vm, o, atom_key(ctx.rt, names[i]), take(ctx, values[i])) }
	return own(ctx, day.from_cell(o))
}

@(export, link_name = "JS_NewObjectFromStr")
new_object_from_str :: proc "c" (ctx: ^Context, count: i32, names: [^]cstring, values: [^]JSValue) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	o := day.new_object(ctx.vm, ctx.vm.protos[.Object], int(count))
	for i in 0 ..< count {
		key := day.atom(ctx.vm, string(names[i]))
		day.create_data(ctx.vm, o, key, take(ctx, values[i]))
	}
	return own(ctx, day.from_cell(o))
}

@(export, link_name = "JS_NewArray")
new_array :: proc "c" (ctx: ^Context) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	return own(ctx, day.from_cell(day.new_array(ctx.vm, 0)))
}

@(export, link_name = "JS_NewArrayFrom")
new_array_from :: proc "c" (ctx: ^Context, count: i32, values: [^]JSValue) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	a, ok := day.new_array_dense(ctx.vm, int(count))
	if !ok { return JS_EXCEPTION }
	for i in 0 ..< count { a.bf[i] = take(ctx, values[i]) }
	day.barrier_cell(ctx.vm, a)
	return own(ctx, day.from_cell(a))
}
