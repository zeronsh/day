package quickjs

import day "../../src"

Error_Kind :: enum i32 { Plain, Type, Range, Syntax, Reference, Internal, DOM }

thrown :: proc "contextless" (ctx: ^Context, v: Value, ok: bool) -> JSValue { return JS_EXCEPTION }

errors_init :: proc "contextless" (rt: ^Runtime) {
	vm := rt.vm
	proto := day.new_object(vm, vm.protos[.Error])
	ctor := day.native_alloc(vm, (^day.String)(uintptr(day.atom(vm, "InternalError"))), 1, internal_error_new)
	ctor.construct = internal_error_new
	ctor.flags += {.Constructor}
	day.fn_materialize(vm, ctor)
	day.set_proto_raw(vm, ctor, vm.ctors[.Error])
	day.put(vm, ctor, vm.names.prototype, day.from_cell(proto), {})
	day.put(vm, proto, vm.names.constructor, day.from_cell(ctor), day.ATTR_HIDDEN)
	day.put(vm, proto, vm.names.name, day.key_to_value(vm, day.atom(vm, "InternalError")), day.ATTR_HIDDEN)
	day.put(vm, proto, vm.names.message, day.from_cell(day.str_empty(vm)), day.ATTR_HIDDEN)
	day.put(vm, vm.global, day.atom(vm, "InternalError"), day.from_cell(ctor), day.ATTR_HIDDEN)
	rt.internal_error = proto
	retain_cell(rt, uintptr(proto))
}

internal_error_new :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	message := day.UNDEFINED
	if argc > 0 && args[0] != day.UNDEFINED { message = day.from_cell(day.to_str(vm, args[0]) or_return) }
	return day.from_cell(day.new_error(vm, runtime_of(vm).internal_error, message)), true
}

UNCATCHABLE :: day.Flag.Class_Ctor

is_uncatchable :: proc "contextless" (v: Value) -> bool { return day.is_kind(v, .Error) && UNCATCHABLE in day.as_cell(v).flags }

uncatchable_new :: proc "contextless" (rt: ^Runtime, message: string) -> ^Object {
	e := day.new_error(rt.vm, rt.internal_error, day.from_cell(day.str_from_utf8(rt.vm, message)))
	e.flags += {UNCATCHABLE}
	return e
}

error_of :: proc "contextless" (ctx: ^Context, kind: Error_Kind, message: Value) -> ^Object {
	vm := ctx.vm
	proto: ^Object
	switch kind {
	case .Plain, .DOM: proto = vm.protos[.Error]
	case .Type: proto = vm.protos[.Type_Error]
	case .Range: proto = vm.protos[.Range_Error]
	case .Syntax: proto = vm.protos[.Syntax_Error]
	case .Reference: proto = vm.protos[.Reference_Error]
	case .Internal: proto = ctx.rt.internal_error
	}
	return day.new_error(vm, proto, message)
}

@(export, link_name = "day_quickjs_error")
quickjs_error :: proc "c" (ctx: ^Context, kind: Error_Kind, name, text: cstring, throws: bool) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	vm := ctx.vm
	e := day.from_cell(error_of(ctx, kind, day.from_cell(day.str_from_utf8(vm, string(text)))))
	if kind == .DOM {
		class := day.get(vm, day.from_cell(vm.global), day.atom(vm, "DOMException")) or_else day.UNDEFINED
		message := day.get(vm, e, vm.names.message) or_else day.UNDEFINED
		if made, ok := day.construct(vm, class, class, message, day.from_cell(day.str_from_utf8(vm, string(name)))); ok { e = made }
	}
	if !throws { return own(ctx, e) }
	vm.exception = e
	return JS_EXCEPTION
}

@(export, link_name = "JS_NewError")
new_error :: proc "c" (ctx: ^Context) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	return own(ctx, day.from_cell(day.new_error(ctx.vm, ctx.vm.protos[.Error], day.UNDEFINED)))
}

@(export, link_name = "JS_ThrowOutOfMemory")
throw_out_of_memory :: proc "c" (ctx: ^Context) -> JSValue { return quickjs_error(ctx, .Internal, nil, "out of memory", true) }

@(export, link_name = "JS_Throw")
throw :: proc "c" (ctx: ^Context, v: JSValue) -> JSValue {
	ctx.vm.exception = take(ctx, v)
	return JS_EXCEPTION
}

@(export, link_name = "JS_GetException")
get_exception :: proc "c" (ctx: ^Context) -> JSValue {
	vm := ctx.vm
	if vm.exception == day.EMPTY { return JS_UNINITIALIZED }
	v := day.take_exception(vm)
	if vm.embed.stopping && v == vm.embed.stopped { day.interrupt_end(vm) }
	return own(ctx, v)
}

@(export, link_name = "JS_HasException") has_exception :: proc "c" (ctx: ^Context) -> bool { return ctx.vm.exception != day.EMPTY }
@(export, link_name = "JS_IsUncatchableError") is_uncatchable_error :: proc "c" (v: JSValue) -> bool { return is_error(v) && UNCATCHABLE in object_of(v).flags }
@(export, link_name = "JS_SetUncatchableError") set_uncatchable_error :: proc "c" (ctx: ^Context, v: JSValue) { if is_error(v) { object_of(v).flags += {UNCATCHABLE} } }
@(export, link_name = "JS_ClearUncatchableError") clear_uncatchable_error :: proc "c" (ctx: ^Context, v: JSValue) { if is_error(v) { object_of(v).flags -= {UNCATCHABLE} } }
@(export, link_name = "JS_ResetUncatchableError")
reset_uncatchable_error :: proc "c" (ctx: ^Context) {
	if is_uncatchable(ctx.vm.exception) { day.as_cell(ctx.vm.exception).flags -= {UNCATCHABLE} }
	if ctx.vm.embed.stopping { day.interrupt_end(ctx.vm) }
}
