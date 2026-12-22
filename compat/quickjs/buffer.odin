package quickjs

import "base:intrinsics"
import day "../../src"

Buffer_Realloc :: #type proc "c" (rt: ^Runtime, opaque, p: rawptr, size: uint) -> rawptr
Buffer_Cell :: struct { using cell: Cell, realloc: Buffer_Realloc, opaque: rawptr, data: rawptr, size: int }
Shared_Functions :: struct {
	alloc:  proc "c" (opaque: rawptr, size: uint) -> rawptr,
	free:   proc "c" (opaque, p: rawptr),
	dup:    proc "c" (opaque, p: rawptr),
	opaque: rawptr,
}

@(rodata) elements := [12]day.Elem_Type{.Uint8_Clamped, .Int8, .Uint8, .Int16, .Uint16, .Int32, .Uint32, .BigInt64, .BigUint64, .Float16, .Float32, .Float64}

buffer_release :: proc "contextless" (vm: ^VM, cell: ^Cell) {
	m := (^Buffer_Cell)(cell)
	if m.realloc == nil { return }
	release := m.realloc
	m.realloc = nil
	day.gc_external(vm, -m.size)
	release(runtime_of(vm), m.opaque, m.data, 0)
}

buffer_over :: proc "contextless" (ctx: ^Context, data: [^]u8, size: int, release: Buffer_Realloc, opaque: rawptr) -> ^day.Array_Buffer {
	vm := ctx.vm
	m := (^Buffer_Cell)(day.alloc(vm, size_of(Buffer_Cell), .Bytes))
	m.realloc, m.opaque, m.data, m.size = release, opaque, data, size
	b := day.buffer_new_empty(vm, vm.protos[.Array_Buffer])
	b.data, b.store = data, m
	b.len, b.cap, b.max_len = size, size, size
	day.barrier(vm, b, day.from_cell(m))
	if release != nil {
		day.gc_external(vm, size)
		day.gc_finalizer(vm, m, buffer_release)
	}
	return b
}

@(export, link_name = "JS_NewArrayBuffer")
new_array_buffer :: proc "c" (ctx: ^Context, data: [^]u8, size, max_size: uint, release: Buffer_Realloc, opaque: rawptr, shared: bool) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	if size > day.MAX_BUFFER_BYTES { return thrown(ctx, day.throw_range(ctx.vm, "invalid array buffer length")) }
	if data == nil {
		b, ok := day.buffer_new(ctx.vm, ctx.vm.protos[.Array_Buffer], int(size))
		return own_result(ctx, day.from_cell(b), ok)
	}
	return own(ctx, day.from_cell(buffer_over(ctx, data, int(size), release, opaque)))
}

buffer_copy :: proc "contextless" (ctx: ^Context, data: rawptr, size: uint) -> (b: ^day.Array_Buffer, ok: bool) {
	b = day.buffer_new(ctx.vm, ctx.vm.protos[.Array_Buffer], int(min(size, uint(max(int)))), -1, false) or_return
	if data == nil { intrinsics.mem_zero(b.data, int(size)) } else if size > 0 { day.copy_bytes(b.data, data, int(size)) }
	return b, true
}

@(export, link_name = "JS_NewArrayBufferCopy")
new_array_buffer_copy :: proc "c" (ctx: ^Context, data: rawptr, size: uint) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	b, ok := buffer_copy(ctx, data, size)
	return own_result(ctx, day.from_cell(b), ok)
}

buffer_in :: proc "contextless" (v: JSValue) -> ^day.Array_Buffer { return is_array_buffer(v) ? (^day.Array_Buffer)(object_of(v)) : nil }

@(export, link_name = "JS_IsArrayBuffer") is_array_buffer :: proc "c" (v: JSValue) -> bool { return is_kind(v, .Array_Buffer) || is_kind(v, .Shared_Array_Buffer) }

@(export, link_name = "JS_DetachArrayBuffer")
detach_array_buffer :: proc "c" (ctx: ^Context, v: JSValue) {
	b := buffer_in(v)
	if b == nil || b.kind != .Array_Buffer || .Detached in b.bflags { return }
	enter(ctx.rt); defer leave(ctx.rt)
	store := b.store
	day.buffer_detach(ctx.vm, b)
	if store == nil || store.kind != .Bytes { return }
	h := &ctx.vm.heap
	#reverse for e, i in h.finals.p[:h.finals.n] {
		if e.cell != store || e.fn != buffer_release { continue }
		buffer_release(ctx.vm, store)
		break
	}
}

@(export, link_name = "JS_GetArrayBuffer")
get_array_buffer :: proc "c" (ctx: ^Context, size: ^uint, v: JSValue) -> [^]u8 {
	b := buffer_in(v)
	if size != nil { size^ = b == nil ? 0 : uint(b.len) }
	if b != nil && .Detached not_in b.bflags { return b.data }
	enter(ctx.rt); defer leave(ctx.rt)
	day.throw_type(ctx.vm, b == nil ? "ArrayBuffer object expected" : "ArrayBuffer is detached")
	return nil
}

@(export, link_name = "JS_IsImmutableArrayBuffer")
is_immutable :: proc "c" (v: JSValue) -> i32 {
	b := buffer_in(v)
	return b == nil ? -1 : i32(.Immutable in b.bflags)
}

@(export, link_name = "JS_SetImmutableArrayBuffer")
set_immutable :: proc "c" (v: JSValue, on: bool) -> i32 {
	b := buffer_in(v)
	if b == nil { return -1 }
	if on { b.bflags += {.Immutable} } else { b.bflags -= {.Immutable} }
	return 0
}

typed_in :: proc "contextless" (v: JSValue) -> ^day.Typed_Array { return is_kind(v, .Typed_Array) ? (^day.Typed_Array)(object_of(v)) : nil }

@(export, link_name = "JS_GetTypedArrayType")
get_typed_array_type :: proc "c" (v: JSValue) -> i32 {
	t := typed_in(v)
	if t == nil { return -1 }
	for e, i in elements { if e == t.elem { return i32(i) } }
	return -1
}

@(export, link_name = "JS_GetUint8Array")
get_uint8_array :: proc "c" (ctx: ^Context, size: ^uint, v: JSValue) -> [^]u8 {
	t := typed_in(v)
	if t == nil || t.elem != .Uint8 && t.elem != .Uint8_Clamped {
		enter(ctx.rt); defer leave(ctx.rt)
		if size != nil { size^ = 0 }
		day.throw_type(ctx.vm, "Uint8Array object expected")
		return nil
	}
	if size != nil { size^ = uint(t.len) }
	return t.data
}

@(export, link_name = "JS_GetTypedArrayBuffer")
get_typed_array_buffer :: proc "c" (ctx: ^Context, v: JSValue, offset, size, element: ^uint) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	t := typed_in(v)
	if t == nil { return thrown(ctx, day.throw_type(ctx.vm, "not a TypedArray")) }
	b := day.typed_buffer(ctx.vm, t)
	if offset != nil { offset^ = uint(t.offset) }
	if size != nil { size^ = uint(t.len) << t.shift }
	if element != nil { element^ = uint(1) << t.shift }
	return own(ctx, day.from_cell(b))
}

@(export, link_name = "JS_NewTypedArray")
new_typed_array :: proc "c" (ctx: ^Context, argc: i32, argv: [^]JSValue, kind: i32) -> JSValue {
	if kind < 0 || int(kind) >= len(elements) { return quickjs_error(ctx, .Range, nil, "invalid typed array type", true) }
	ctor := JSValue{u64(uintptr(ctx.vm.ctors[day.elem_proto(elements[kind])])), TAG_OBJECT}
	return call_constructor(ctx, ctor, argc, argv)
}

@(export, link_name = "JS_NewUint8Array")
new_uint8_array :: proc "c" (ctx: ^Context, data: [^]u8, size: uint, release: Buffer_Realloc, opaque: rawptr, shared: bool) -> JSValue {
	b := new_array_buffer(ctx, data, size, 0, release, opaque, shared)
	if tag_of(b) == TAG_EXCEPTION { return b }
	defer free_value(ctx, b)
	return new_typed_array(ctx, 1, &b, 2)
}

@(export, link_name = "JS_NewUint8ArrayCopy")
new_uint8_array_copy :: proc "c" (ctx: ^Context, data: rawptr, size: uint) -> JSValue {
	b := new_array_buffer_copy(ctx, data, size)
	if tag_of(b) == TAG_EXCEPTION { return b }
	defer free_value(ctx, b)
	return new_typed_array(ctx, 1, &b, 2)
}

@(export, link_name = "JS_SetSharedArrayBufferFunctions") set_shared_functions :: proc "c" (rt: ^Runtime, functions: ^Shared_Functions) {}
