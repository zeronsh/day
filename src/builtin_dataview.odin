package day

import "base:intrinsics"

@(private="file")
view_receiver :: #force_inline proc "contextless" (vm: ^VM, this: Value) -> (dv: ^Data_View, ok: bool) {
	if !is_kind(this, .Data_View) {
		throw_type(vm, "this is not a DataView")
		return nil, false
	}
	return (^Data_View)(as_cell(this)), true
}

@(private="file")
view_bounds_error :: #force_no_inline proc "contextless" (vm: ^VM) -> (Value, bool) {
	return throw_range(vm, "Offset is outside the bounds of the DataView")
}

data_view_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	v := arg(args, argc, 0)
	if !is_kind(v, .Array_Buffer) && !is_kind(v, .Shared_Array_Buffer) { return throw_type(vm, "First argument to DataView constructor must be an ArrayBuffer") }
	b := (^Array_Buffer)(as_cell(v))
	offset := to_index(vm, arg(args, argc, 1)) or_return
	length := i64(-1)
	buffer_sync(vm, b)
	if .Detached in b.bflags { return throw_type(vm, "Cannot construct a DataView on a detached ArrayBuffer") }
	if offset > i64(b.len) { return throw_range(vm, "Start offset %s is outside the bounds of the buffer", from_i64(offset)) }
	if l := arg(args, argc, 2); l != UNDEFINED {
		limit := i64(b.len)
		length = to_index(vm, l) or_return
		if offset + length > limit { return throw_range(vm, "Invalid DataView length %s", from_i64(length)) }
	}
	proto := proto_from_ctor(vm, this, .Data_View) or_return
	buffer_sync(vm, b)
	if .Detached in b.bflags { return throw_type(vm, "Cannot construct a DataView on a detached ArrayBuffer") }
	if offset + max(length, 0) > i64(b.len) { return throw_range(vm, "Start offset %s is outside the bounds of the buffer", from_i64(offset)) }
	tracking := length < 0 && .Resizable in b.bflags
	dv := (^Data_View)(new_object_kind(vm, .Data_View, size_of(Data_View), proto))
	dv.elem = .Uint8
	dv.offset, dv.tracking = int(offset), tracking
	dv.fixed_len = tracking ? 0 : length < 0 ? b.len - int(offset) : int(length)
	view_attach(vm, b, dv)
	view_refresh(dv)
	return from_cell(dv), true
}

@(private="file")
view_offset :: #force_inline proc "contextless" (vm: ^VM, v: Value) -> (at: int, ok: bool) {
	if is_int(v) && as_int(v) >= 0 { return int(as_int(v)), true }
	i := to_index(vm, v) or_return
	return int(i), true
}

@(private="file")
swap_elem :: #force_inline proc "contextless" ($E: Elem_Type, p: rawptr) {
	when E == .Int16 || E == .Uint16 || E == .Float16 { store(p, intrinsics.byte_swap(load(u16, p))) }
	when E == .Int32 || E == .Uint32 || E == .Float32 { store(p, intrinsics.byte_swap(load(u32, p))) }
	when E == .Float64 || E == .BigInt64 || E == .BigUint64 { store(p, intrinsics.byte_swap(load(u64, p))) }
}

data_view_get :: proc "contextless" ($E: Elem_Type, $SIZE: int) -> Native_Fn {
	return proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
		dv := view_receiver(vm, this) or_return
		at := view_offset(vm, arg(args, argc, 0)) or_return
		little := SIZE > 1 && argc > 1 && to_bool(args[1])
		if dv.tracking || dv.out_of_bounds { typed_in_bounds(vm, dv) or_return }
		if at + SIZE > dv.len { return view_bounds_error(vm) }
		raw: u64
		intrinsics.mem_copy_non_overlapping(&raw, dv.data[at:], SIZE)
		if !little { swap_elem(E, &raw) }
		when E == .BigInt64 { return from_cell(big_from_i64(vm, i64(raw))), true }
		else when E == .BigUint64 { return from_cell(big_from_u64(vm, raw)), true }
		else { return elem_load_as(E, &raw, TAG_INT), true }
	}
}

data_view_set :: proc "contextless" ($E: Elem_Type, $SIZE: int) -> Native_Fn {
	return proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
		dv := view_receiver(vm, this) or_return
		typed_require_mutable(vm, dv) or_return
		at := view_offset(vm, arg(args, argc, 0)) or_return
		v := elem_convert(vm, E, arg(args, argc, 1)) or_return
		little := SIZE > 1 && argc > 2 && to_bool(args[2])
		if dv.tracking || dv.out_of_bounds { typed_in_bounds(vm, dv) or_return }
		if at + SIZE > dv.len { return view_bounds_error(vm) }
		raw: u64
		when E == .BigInt64 || E == .BigUint64 { raw = u64(v) } else { elem_store_as(E, &raw, v, TAG_INT) }
		if !little { swap_elem(E, &raw) }
		intrinsics.mem_copy_non_overlapping(dv.data[at:], &raw, SIZE)
		return UNDEFINED, true
	}
}

data_view_get_buffer :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	dv := view_receiver(vm, this) or_return
	return from_cell(dv.buffer), true
}

data_view_get_byte_length :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	dv := view_receiver(vm, this) or_return
	typed_sync(vm, dv)
	return from_i64(i64(dv.len)), true
}

data_view_get_byte_offset :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	dv := view_receiver(vm, this) or_return
	typed_sync(vm, dv)
	return from_i64(dv.out_of_bounds ? 0 : i64(dv.offset)), true
}

@(private = "file")
build_data_view :: proc "contextless" (vm: ^VM, o: ^Object) {
	proto_open(vm, o, 26)
	def_getter(vm, o, "buffer", data_view_get_buffer)
	def_getter(vm, o, "byteLength", data_view_get_byte_length)
	def_getter(vm, o, "byteOffset", data_view_get_byte_offset)
	def_fn(vm, o, "getInt8", 1, data_view_get(.Int8, 1))
	def_fn(vm, o, "getUint8", 1, data_view_get(.Uint8, 1))
	def_fn(vm, o, "getInt16", 1, data_view_get(.Int16, 2))
	def_fn(vm, o, "getUint16", 1, data_view_get(.Uint16, 2))
	def_fn(vm, o, "getInt32", 1, data_view_get(.Int32, 4))
	def_fn(vm, o, "getUint32", 1, data_view_get(.Uint32, 4))
	def_fn(vm, o, "getFloat16", 1, data_view_get(.Float16, 2))
	def_fn(vm, o, "getFloat32", 1, data_view_get(.Float32, 4))
	def_fn(vm, o, "getFloat64", 1, data_view_get(.Float64, 8))
	def_fn(vm, o, "getBigInt64", 1, data_view_get(.BigInt64, 8))
	def_fn(vm, o, "getBigUint64", 1, data_view_get(.BigUint64, 8))
	def_fn(vm, o, "setInt8", 2, data_view_set(.Int8, 1))
	def_fn(vm, o, "setUint8", 2, data_view_set(.Uint8, 1))
	def_fn(vm, o, "setInt16", 2, data_view_set(.Int16, 2))
	def_fn(vm, o, "setUint16", 2, data_view_set(.Uint16, 2))
	def_fn(vm, o, "setInt32", 2, data_view_set(.Int32, 4))
	def_fn(vm, o, "setUint32", 2, data_view_set(.Uint32, 4))
	def_fn(vm, o, "setFloat16", 2, data_view_set(.Float16, 2))
	def_fn(vm, o, "setFloat32", 2, data_view_set(.Float32, 4))
	def_fn(vm, o, "setFloat64", 2, data_view_set(.Float64, 8))
	def_fn(vm, o, "setBigInt64", 2, data_view_set(.BigInt64, 8))
	def_fn(vm, o, "setBigUint64", 2, data_view_set(.BigUint64, 8))
	def_tag(vm, o, "DataView")
}

init_data_view :: proc(vm: ^VM) {
	object_lazy(vm, vm.protos[.Object], build_data_view, .Data_View)
	ctor_global(vm, .Data_View, "DataView", 1, nil, data_view_construct)
}
