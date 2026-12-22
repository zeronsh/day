package quickjs

import day "../../src"

text_new :: proc "contextless" (ctx: ^Context, s: ^day.String, size: ^uint) -> cstring {
	v := day.str_view(ctx.vm, s)
	n := v.len
	plain := v.l1 != nil && day.ascii_prefix(v.l1, v.len) == v.len
	if !plain { n = day.view_utf8_len(v) }
	out := ([^]u8)(ctx.rt.functions.malloc(ctx.rt.alloc_opaque, uint(n + 1)))
	if out == nil {
		throw_out_of_memory(ctx)
		return nil
	}
	if plain { day.copy_bytes(out, v.l1, n) } else { day.view_utf8_fill(v, out) }
	out[n] = 0
	if size != nil { size^ = uint(n) }
	return cstring(out)
}

@(export, link_name = "JS_ToCStringLen2")
to_cstring :: proc "c" (ctx: ^Context, size: ^uint, v: JSValue, cesu8: bool) -> cstring {
	enter(ctx.rt); defer leave(ctx.rt)
	s, ok := day.to_str(ctx.vm, from_js(ctx.vm, v))
	if !ok {
		if size != nil { size^ = 0 }
		return nil
	}
	return text_new(ctx, s, size)
}

@(export, link_name = "JS_FreeCStringRT") free_cstring_rt :: proc "c" (rt: ^Runtime, text: rawptr) { if text != nil { free_rt(rt, text) } }
@(export, link_name = "JS_FreeCString") free_cstring :: proc "c" (ctx: ^Context, text: rawptr) { free_cstring_rt(ctx.rt, text) }
@(export, link_name = "JS_FreeCStringRT_UTF16") free_utf16_rt :: proc "c" (rt: ^Runtime, text: rawptr) { free_cstring_rt(rt, text) }
@(export, link_name = "JS_FreeCStringUTF16") free_utf16 :: proc "c" (ctx: ^Context, text: rawptr) { free_cstring_rt(ctx.rt, text) }

@(export, link_name = "JS_ToCStringLenUTF16")
to_utf16 :: proc "c" (ctx: ^Context, size: ^uint, v: JSValue) -> [^]u16 {
	enter(ctx.rt); defer leave(ctx.rt)
	s, ok := day.to_str(ctx.vm, from_js(ctx.vm, v))
	if !ok { return nil }
	view := day.str_view(ctx.vm, s)
	out := ([^]u16)(js_malloc(ctx, uint(view.len + 1) * 2))
	if out == nil { return nil }
	for i in 0 ..< view.len { out[i] = day.view_at(view, i) }
	out[view.len] = 0
	if size != nil { size^ = uint(view.len) }
	return out
}

@(export, link_name = "JS_NewStringLen")
new_string_len :: proc "c" (ctx: ^Context, text: [^]u8, n: uint) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	if n > uint(max(i32)) || !day.heap_require(ctx.vm, int(n)) { return n > uint(max(i32)) ? thrown(ctx, day.throw_range(ctx.vm, "Invalid string length")) : JS_EXCEPTION }
	return own(ctx, day.from_cell(day.str_from_utf8(ctx.vm, string(text[:n]))))
}

@(export, link_name = "JS_NewStringUTF16")
new_string_utf16 :: proc "c" (ctx: ^Context, text: [^]u16, n: uint) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	return own(ctx, day.from_cell(day.str_from_utf16(ctx.vm, text[:n])))
}

@(export, link_name = "JS_NewAtomString")
new_atom_string :: proc "c" (ctx: ^Context, text: cstring) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	return own(ctx, day.key_to_value(ctx.vm, day.atom(ctx.vm, string(text))))
}

@(export, link_name = "JS_ToString")
to_string :: proc "c" (ctx: ^Context, v: JSValue) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	s, ok := day.to_str(ctx.vm, from_js(ctx.vm, v))
	return own_result(ctx, day.from_cell(s), ok)
}

@(export, link_name = "JS_ToObjectString")
to_object_string :: proc "c" (ctx: ^Context, v: JSValue) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	return own_result(ctx, day.call(ctx.vm, day.from_cell(ctx.vm.builtins.object_to_string), from_js(ctx.vm, v)))
}

@(export, link_name = "JS_ToObject")
to_object :: proc "c" (ctx: ^Context, v: JSValue) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	o, ok := day.to_object(ctx.vm, from_js(ctx.vm, v))
	return own_result(ctx, day.from_cell(o), ok)
}

@(export, link_name = "JS_ToBool")
to_bool :: proc "c" (ctx: ^Context, v: JSValue) -> i32 { return tag_of(v) == TAG_EXCEPTION ? -1 : i32(day.to_bool(from_js(ctx.vm, v))) }

@(export, link_name = "JS_ToNumber")
to_number :: proc "c" (ctx: ^Context, v: JSValue) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	f, ok := day.to_number(ctx.vm, from_js(ctx.vm, v))
	return own_result(ctx, day.from_f64(f), ok)
}

number_of :: proc "contextless" (ctx: ^Context, v: JSValue) -> (f: f64, ok: bool) {
	switch tag_of(v) {
	case TAG_FLOAT64: return transmute(f64)v.u, true
	case TAG_INT, TAG_BOOL: return f64(i32(u32(v.u))), true
	}
	enter(ctx.rt); defer leave(ctx.rt)
	return day.to_number(ctx.vm, from_js(ctx.vm, v))
}

@(export, link_name = "JS_ToFloat64")
to_float64 :: proc "c" (ctx: ^Context, out: ^f64, v: JSValue) -> i32 {
	f, ok := number_of(ctx, v)
	out^ = ok ? f : transmute(f64)u64(0x7ff8_0000_0000_0000)
	return ok ? 0 : -1
}

@(export, link_name = "JS_ToInt32")
to_int32 :: proc "c" (ctx: ^Context, out: ^i32, v: JSValue) -> i32 {
	f, ok := number_of(ctx, v)
	out^ = ok ? day.f64_to_int32(f) : 0
	return ok ? 0 : -1
}

@(export, link_name = "JS_ToInt64")
to_int64 :: proc "c" (ctx: ^Context, out: ^i64, v: JSValue) -> i32 {
	f, ok := number_of(ctx, v)
	out^ = ok ? i64(day.f64_wrap_u64(f)) : 0
	return ok ? 0 : -1
}

@(export, link_name = "JS_ToInt64Ext")
to_int64_ext :: proc "c" (ctx: ^Context, out: ^i64, v: JSValue) -> i32 {
	if t := tag_of(v); t == TAG_BIG_INT || t == TAG_SHORT_BIG_INT { return to_bigint64(ctx, out, v) }
	return to_int64(ctx, out, v)
}

@(export, link_name = "JS_ToIndex")
to_index :: proc "c" (ctx: ^Context, out: ^u64, v: JSValue) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	i, ok := day.to_index(ctx.vm, from_js(ctx.vm, v))
	out^ = u64(i)
	return ok ? 0 : -1
}

@(export, link_name = "JS_ToBigInt64")
to_bigint64 :: proc "c" (ctx: ^Context, out: ^i64, v: JSValue) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	b, ok := day.to_bigint(ctx.vm, from_js(ctx.vm, v))
	out^ = ok ? i64(day.big_to_u64(b)) : 0
	return ok ? 0 : -1
}

@(export, link_name = "JS_ToBigUint64") to_biguint64 :: proc "c" (ctx: ^Context, out: ^i64, v: JSValue) -> i32 { return to_bigint64(ctx, out, v) }

@(export, link_name = "JS_NewNumber") new_number :: proc "c" (ctx: ^Context, f: f64) -> JSValue { return to_js(day.from_f64(f)) }

@(export, link_name = "JS_NewBigInt64")
new_bigint64 :: proc "c" (ctx: ^Context, i: i64) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	return own(ctx, day.from_cell(day.big_from_i64(ctx.vm, i)))
}

@(export, link_name = "JS_NewBigUint64")
new_biguint64 :: proc "c" (ctx: ^Context, i: u64) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	return own(ctx, day.from_cell(day.big_from_u64(ctx.vm, i)))
}

@(export, link_name = "JS_NewSymbol")
new_symbol :: proc "c" (ctx: ^Context, text: cstring, global: bool) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	vm := ctx.vm
	desc := text == nil ? day.UNDEFINED : day.from_cell(day.str_from_utf8(vm, string(text)))
	if !global { return own(ctx, day.from_cell(day.new_symbol(vm, desc))) }
	symbol := day.get(vm, day.from_cell(vm.global), vm.names.Symbol) or_else day.UNDEFINED
	find := day.get(vm, symbol, day.atom(vm, "for")) or_else day.UNDEFINED
	return own_result(ctx, day.call(vm, find, symbol, desc))
}

@(export, link_name = "JS_NewPrivateSymbol")
new_private_symbol :: proc "c" (ctx: ^Context, text: cstring) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	s := day.new_symbol(ctx.vm, day.from_cell(day.str_from_utf8(ctx.vm, string(text))))
	s.aux = day.PRIVATE_SYMBOL
	return own(ctx, day.from_cell(s))
}

@(export, link_name = "JS_NewDate")
new_date :: proc "c" (ctx: ^Context, ms: f64) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	ctor := day.from_cell(ctx.vm.ctors[.Date])
	return own_result(ctx, day.construct(ctx.vm, ctor, ctor, day.from_f64(ms)))
}

@(export, link_name = "JS_IsEqual")
is_equal :: proc "c" (ctx: ^Context, a, b: JSValue) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	r, ok := day.loose_eq(ctx.vm, from_js(ctx.vm, a), from_js(ctx.vm, b))
	return ok ? i32(r) : -1
}
vm_of :: proc "contextless" (ctx: ^Context) -> ^VM { return ctx != nil ? ctx.vm : current.vm }

@(export, link_name = "JS_IsStrictEqual") is_strict_equal :: proc "c" (ctx: ^Context, a, b: JSValue) -> bool {
	vm := vm_of(ctx)
	return day.strict_eq(vm, from_js(vm, a), from_js(vm, b))
}
@(export, link_name = "JS_IsSameValue") is_same_value :: proc "c" (ctx: ^Context, a, b: JSValue) -> bool {
	vm := vm_of(ctx)
	return day.same_value(vm, from_js(vm, a), from_js(vm, b))
}
@(export, link_name = "JS_IsSameValueZero") is_same_value_zero :: proc "c" (ctx: ^Context, a, b: JSValue) -> bool {
	vm := vm_of(ctx)
	return day.same_value_zero(vm, from_js(vm, a), from_js(vm, b))
}

is_kind :: #force_inline proc "contextless" (v: JSValue, kind: day.Kind) -> bool {
	o := object_of(v)
	return o != nil && o.kind == kind
}

@(export, link_name = "JS_IsFunction")
is_function :: proc "c" (ctx: ^Context, v: JSValue) -> bool {
	o := object_of(v)
	return o != nil && .Callable in o.flags
}
@(export, link_name = "JS_IsConstructor")
is_constructor :: proc "c" (ctx: ^Context, v: JSValue) -> bool {
	o := object_of(v)
	return o != nil && day.is_constructor(day.from_cell(o))
}
@(export, link_name = "JS_SetConstructorBit")
set_constructor_bit :: proc "c" (ctx: ^Context, v: JSValue, on: bool) -> bool {
	o := object_of(v)
	if o == nil || .Callable not_in o.flags { return false }
	if on { o.flags += {.Constructor} } else { o.flags -= {.Constructor} }
	if on && o.kind == .Native_Function && (^day.Native_Function)(o).construct == nil { (^day.Native_Function)(o).construct = (^day.Native_Function)(o).call }
	return true
}
@(export, link_name = "JS_IsAsyncFunction")
is_async_function :: proc "c" (v: JSValue) -> bool {
	o := object_of(v)
	return o != nil && o.kind == .Function && .Async in (^day.Function)(o).code.cflags
}
@(export, link_name = "JS_IsError") is_error :: proc "c" (v: JSValue) -> bool { return is_kind(v, .Error) }
@(export, link_name = "JS_IsArray") is_array :: proc "c" (v: JSValue) -> bool { return is_kind(v, .Array) }
@(export, link_name = "JS_IsRegExp") is_regexp :: proc "c" (v: JSValue) -> bool { return is_kind(v, .RegExp) }
@(export, link_name = "JS_IsMap") is_map :: proc "c" (v: JSValue) -> bool { return is_kind(v, .Map) }
@(export, link_name = "JS_IsSet") is_set :: proc "c" (v: JSValue) -> bool { return is_kind(v, .Set) }
@(export, link_name = "JS_IsWeakRef") is_weak_ref :: proc "c" (v: JSValue) -> bool { return is_kind(v, .Weak_Ref) }
@(export, link_name = "JS_IsWeakSet") is_weak_set :: proc "c" (v: JSValue) -> bool { return is_kind(v, .Weak_Set) }
@(export, link_name = "JS_IsWeakMap") is_weak_map :: proc "c" (v: JSValue) -> bool { return is_kind(v, .Weak_Map) }
@(export, link_name = "JS_IsDataView") is_data_view :: proc "c" (v: JSValue) -> bool { return is_kind(v, .Data_View) }
@(export, link_name = "JS_IsDate") is_date :: proc "c" (v: JSValue) -> bool { return is_kind(v, .Date) }
@(export, link_name = "JS_IsPromise") is_promise :: proc "c" (v: JSValue) -> bool { return is_kind(v, .Promise) }
@(export, link_name = "JS_IsProxy") is_proxy :: proc "c" (v: JSValue) -> bool { return is_kind(v, .Proxy) && class_of(object_of(v)) == nil }

@(export, link_name = "JS_NewProxy")
new_proxy :: proc "c" (ctx: ^Context, target, handler: JSValue) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	p, ok := day.proxy_create(ctx.vm, from_js(ctx.vm, target), from_js(ctx.vm, handler))
	return own_result(ctx, day.from_cell(p), ok)
}

proxy_part :: proc "contextless" (ctx: ^Context, v: JSValue, handler: bool) -> JSValue {
	if !is_proxy(v) { return thrown(ctx, day.throw_type(ctx.vm, "not a proxy")) }
	p := (^day.Proxy)(object_of(v))
	o := handler ? p.handler : p.target
	if o != nil { return own(ctx, day.from_cell(o)) }
	enter(ctx.rt); defer leave(ctx.rt)
	return thrown(ctx, day.throw_type(ctx.vm, "revoked proxy"))
}
@(export, link_name = "JS_GetProxyTarget") get_proxy_target :: proc "c" (ctx: ^Context, v: JSValue) -> JSValue { return proxy_part(ctx, v, false) }
@(export, link_name = "JS_GetProxyHandler") get_proxy_handler :: proc "c" (ctx: ^Context, v: JSValue) -> JSValue { return proxy_part(ctx, v, true) }

@(export, link_name = "JS_ParseJSON")
parse_json :: proc "c" (ctx: ^Context, text: [^]u8, n: uint, name: cstring) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	return own_result(ctx, day.json_parse_source(ctx.vm, day.str_from_utf8(ctx.vm, string(text[:n]))))
}

@(export, link_name = "JS_JSONStringify")
json_stringify :: proc "c" (ctx: ^Context, v, replacer, space: JSValue) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	args := [3]Value{from_js(ctx.vm, v), from_js(ctx.vm, replacer), from_js(ctx.vm, space)}
	return own_result(ctx, day.json_stringify(ctx.vm, day.UNDEFINED, &args[0], 3))
}
