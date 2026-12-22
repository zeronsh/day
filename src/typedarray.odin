package day

import "base:intrinsics"

Elem_Type :: enum u8 {
	Int8, Uint8, Uint8_Clamped, Int16, Uint16, Int32, Uint32, Float16, Float32, Float64, BigInt64, BigUint64,
}
ELEM_SLOW :: Elem_Type(0xff)

@(rodata) elem_shift := [Elem_Type]u8{
	.Int8 = 0, .Uint8 = 0, .Uint8_Clamped = 0, .Int16 = 1, .Uint16 = 1, .Int32 = 2, .Uint32 = 2,
	.Float16 = 1, .Float32 = 2, .Float64 = 3, .BigInt64 = 3, .BigUint64 = 3,
}

@(rodata) elem_names := [Elem_Type]string{
	.Int8 = "Int8Array", .Uint8 = "Uint8Array", .Uint8_Clamped = "Uint8ClampedArray", .Int16 = "Int16Array", .Uint16 = "Uint16Array",
	.Int32 = "Int32Array", .Uint32 = "Uint32Array", .Float16 = "Float16Array", .Float32 = "Float32Array", .Float64 = "Float64Array",
	.BigInt64 = "BigInt64Array", .BigUint64 = "BigUint64Array",
}

MAX_BUFFER_BYTES :: 1 << 32 - 1
INLINE_BUFFER_MAX :: 512
MAX_TRACKED_VIEWS :: 8

Buffer_Flag :: enum u8 { Detached, Resizable, Shared, Many_Views, Immutable }

Shared_Block :: struct {
	refs:    int,
	len:     int,
	max_len: int,
	data:    [^]u8,
}

Array_Buffer :: struct {
	using obj: Object,
	data:      [^]u8,
	len:       int,
	max_len:   int,
	cap:       int,
	store:     ^Cell,
	shared:    ^Shared_Block,
	views:     ^Typed_Array,
	n_views:   u8,
	bflags:    bit_set[Buffer_Flag; u8],
}
#assert(size_of(Array_Buffer) == 80)

Typed_Array :: struct {
	using obj:     Object,
	data:          [^]u8,
	len:           int,
	get_elem:      Elem_Type,
	set_elem:      Elem_Type,
	elem:          Elem_Type,
	shift:         u8,
	tracking:      bool,
	out_of_bounds: bool,
	fixed_len:     int,
	offset:        int,
	buffer:        ^Array_Buffer,
	store:         ^Cell,
	next_view:     ^Typed_Array,
}
#assert(offset_of(Typed_Array, data) == 16)
#assert(offset_of(Typed_Array, len) == 24)
#assert(offset_of(Typed_Array, get_elem) == 32)
#assert(offset_of(Typed_Array, set_elem) == 33)
#assert(size_of(Typed_Array) == 80)

Data_View :: Typed_Array

elem_log :: proc "contextless" ($E: Elem_Type) -> uint {
	when E <= .Uint8_Clamped { return 0 }
	else when E == .Int16 || E == .Uint16 || E == .Float16 { return 1 }
	else when E == .Int32 || E == .Uint32 || E == .Float32 { return 2 }
	else { return 3 }
}
elem_is_big :: #force_inline proc "contextless" (e: Elem_Type) -> bool { return e >= .BigInt64 }
elem_is_float :: #force_inline proc "contextless" (e: Elem_Type) -> bool { return e >= .Float16 && e <= .Float64 }
elem_proto :: #force_inline proc "contextless" (e: Elem_Type) -> Proto { return Proto(int(Proto.Int8) + int(e)) }

f64_wrap_u64 :: #force_inline proc "contextless" (f: f64) -> u64 {
	if abs(f) < 9223372036854775808.0 { return u64(i64(f)) }
	return f64_wrap_u64_slow(f)
}

f64_wrap_u64_slow :: #force_no_inline proc "contextless" (f: f64) -> u64 {
	bits := transmute(u64)f
	exp := int(bits >> 52 & 0x7ff)
	if exp == 0x7ff { return 0 }
	shift := exp - 1075
	if shift >= 64 { return 0 }
	mag := (bits & (1 << 52 - 1) | 1 << 52) << uint(shift)
	return bits >> 63 != 0 ? -mag : mag
}

f64_clamp_u8 :: #force_inline proc "contextless" (f: f64) -> u8 {
	if !(f > 0) { return 0 }
	if f >= 255 { return 255 }
	return u8(transmute(u64)(f + 4503599627370496.0))
}

elem_load_as :: #force_inline proc "contextless" ($E: Elem_Type, p: rawptr, t: u64) -> Value {
	when E == .Int8 {
		return Value(t | u64(u32(i32((^i8)(p)^))))
	} else when E == .Uint8 || E == .Uint8_Clamped {
		return Value(t | u64((^u8)(p)^))
	} else when E == .Int16 {
		return Value(t | u64(u32(i32(load(i16, p)))))
	} else when E == .Uint16 {
		return Value(t | u64(load(u16, p)))
	} else when E == .Int32 {
		return Value(t | u64(load(u32, p)))
	} else when E == .Uint32 {
		x := load(u32, p)
		if i32(x) >= 0 { return Value(t | u64(x)) }
		return Value(transmute(u64)f64(x) - t)
	} else when E == .Float64 {
		bits := load(u64, p)
		if intrinsics.expect(bits << 1 > 0xffe0_0000_0000_0000, false) { return NAN_VALUE }
		return Value(bits - t)
	} else {
		when E == .Float16 { f := f64(load(f16, p)) } else { f := f64(load(f32, p)) }
		if intrinsics.expect(f != f, false) { return NAN_VALUE }
		return Value(transmute(u64)f - t)
	}
}

elem_store_as :: #force_inline proc "contextless" ($E: Elem_Type, p: rawptr, v: Value, t: u64) {
	when E == .Float16 || E == .Float32 || E == .Float64 {
		f := u64(v) >= t ? f64(i32(u32(v))) : transmute(f64)(u64(v) + t)
		when E == .Float16 { store(p, f16(f)) }
		when E == .Float32 { store(p, f32(f)) }
		when E == .Float64 { store(p, f) }
	} else when E == .Uint8_Clamped {
		if u64(v) >= t { (^u8)(p)^ = u8(clamp(i32(u32(v)), 0, 255)) } else { (^u8)(p)^ = f64_clamp_u8(transmute(f64)(u64(v) + t)) }
	} else {
		x: u32 = ---
		if u64(v) >= t { x = u32(v) } else { x = u32(f64_wrap_u64(transmute(f64)(u64(v) + t))) }
		when E == .Int8 || E == .Uint8 { (^u8)(p)^ = u8(x) }
		when E == .Int16 || E == .Uint16 { store(p, u16(x)) }
		when E == .Int32 || E == .Uint32 { store(p, x) }
	}
}

elem_load_num :: #force_inline proc "contextless" (p: [^]u8, e: Elem_Type) -> Value {
	#partial switch e {
	case .Int8:                  return elem_load_as(.Int8, p, TAG_INT)
	case .Uint8, .Uint8_Clamped: return elem_load_as(.Uint8, p, TAG_INT)
	case .Int16:                 return elem_load_as(.Int16, p, TAG_INT)
	case .Uint16:                return elem_load_as(.Uint16, p, TAG_INT)
	case .Int32:                 return elem_load_as(.Int32, p, TAG_INT)
	case .Uint32:                return elem_load_as(.Uint32, p, TAG_INT)
	case .Float16:               return elem_load_as(.Float16, p, TAG_INT)
	case .Float32:               return elem_load_as(.Float32, p, TAG_INT)
	}
	return elem_load_as(.Float64, p, TAG_INT)
}

elem_store_num :: #force_inline proc "contextless" (p: [^]u8, e: Elem_Type, v: Value) {
	#partial switch e {
	case .Int8, .Uint8:    elem_store_as(.Uint8, p, v, TAG_INT)
	case .Uint8_Clamped:   elem_store_as(.Uint8_Clamped, p, v, TAG_INT)
	case .Int16, .Uint16:  elem_store_as(.Uint16, p, v, TAG_INT)
	case .Int32, .Uint32:  elem_store_as(.Uint32, p, v, TAG_INT)
	case .Float16:         elem_store_as(.Float16, p, v, TAG_INT)
	case .Float32:         elem_store_as(.Float32, p, v, TAG_INT)
	case .Float64:         elem_store_as(.Float64, p, v, TAG_INT)
	}
}

elem_load :: proc "contextless" (vm: ^VM, p: [^]u8, e: Elem_Type) -> Value {
	#partial switch e {
	case .BigInt64:  return from_cell(big_from_i64(vm, load(i64, p)))
	case .BigUint64: return from_cell(big_from_u64(vm, load(u64, p)))
	}
	return elem_load_num(p, e)
}

elem_convert :: proc "contextless" (vm: ^VM, e: Elem_Type, v: Value) -> (raw: Value, ok: bool) {
	if elem_is_big(e) {
		b := to_bigint(vm, v) or_return
		return Value(big_to_u64(b)), true
	}
	if is_number(v) { return v, true }
	f := to_number(vm, v) or_return
	return from_f64(f), true
}

elem_store_raw :: #force_inline proc "contextless" (p: [^]u8, e: Elem_Type, raw: Value) {
	if elem_is_big(e) { store(p, u64(raw)) } else { elem_store_num(p, e, raw) }
}

elem_raw_bits :: proc "contextless" (e: Elem_Type, raw: Value) -> (bits: u64) {
	elem_store_raw(([^]u8)(&bits), e, raw)
	return
}

typed_array_get :: #force_inline proc "contextless" (vm: ^VM, ta: ^Typed_Array, i: int) -> Value {
	if uint(i) >= uint(ta.len) { return EMPTY }
	return elem_load(vm, ta.data[i << ta.shift:], ta.elem)
}

typed_is_immutable :: #force_inline proc "contextless" (ta: ^Typed_Array) -> bool { return ta.buffer != nil && .Immutable in ta.buffer.bflags }

typed_array_set :: proc "contextless" (vm: ^VM, ta: ^Typed_Array, i: int, v: Value) -> bool {
	raw := elem_convert(vm, ta.elem, v) or_return
	if uint(i) < uint(ta.len) && !typed_is_immutable(ta) { elem_store_raw(ta.data[i << ta.shift:], ta.elem, raw) }
	return true
}

typed_get_own :: proc "contextless" (vm: ^VM, ta: ^Typed_Array, index: int) -> Own_Prop {
	v := typed_array_get(vm, ta, index)
	if v == EMPTY { return {} }
	return {attrs = typed_is_immutable(ta) ? {.Enumerable} : ATTR_DEFAULT, value = v, found = true}
}

typed_define_own :: proc "contextless" (vm: ^VM, ta: ^Typed_Array, index: int, d: Prop_Desc) -> (done: bool, ok: bool) {
	if uint(index) >= uint(ta.len) || is_accessor_desc(d) { return false, true }
	want := typed_is_immutable(ta) ? Prop_Attrs{.Enumerable} : ATTR_DEFAULT
	if d.mask & d.attrs != d.mask & want { return false, true }
	if d.value == EMPTY { return true, true }
	if typed_is_immutable(ta) { return same_value(vm, d.value, typed_array_get(vm, ta, index)), true }
	typed_array_set(vm, ta, index, d.value) or_return
	return true, true
}

typed_set_on :: proc "contextless" (vm: ^VM, ta: ^Typed_Array, index: int, v: Value, receiver: Value) -> (done, handled: bool, ok: bool) {
	if typed_is_immutable(ta) { return false, true, true }
	if receiver == from_cell(ta) {
		typed_array_set(vm, ta, index, v) or_return
		return true, true, true
	}
	return true, uint(index) >= uint(ta.len), true
}

bytes_new :: proc "contextless" (vm: ^VM, n: int, zeroed := true) -> (cell: ^Cell, data: [^]u8) {
	size := size_of(Cell) * 2 + n
	cell = zeroed ? alloc(vm, size, .Bytes) : alloc_data(vm, size, .Bytes)
	vm.heap.young_bytes += size
	return cell, ([^]u8)(uintptr(cell) + size_of(Cell) * 2)
}

view_set_paths :: #force_inline proc "contextless" (ta: ^Typed_Array) {
	ta.get_elem = ta.len > int(max(i32)) ? ELEM_SLOW : ta.elem
	ta.set_elem = typed_is_immutable(ta) ? ELEM_SLOW : ta.get_elem
}

view_refresh :: proc "contextless" (ta: ^Typed_Array) {
	b := ta.buffer
	end := ta.tracking ? ta.offset : ta.offset + ta.fixed_len << ta.shift
	if .Detached in b.bflags || end > b.len {
		ta.out_of_bounds = true
		ta.len = 0
		ta.data = nil
		return
	}
	ta.out_of_bounds = false
	ta.data = b.data[ta.offset:]
	ta.len = ta.tracking ? (b.len - ta.offset) >> ta.shift : ta.fixed_len
	view_set_paths(ta)
}

views_refresh :: proc "contextless" (vm: ^VM, b: ^Array_Buffer) {
	if .Many_Views in b.bflags {
		heap_each_view(vm, b, view_refresh)
		return
	}
	for v := b.views; v != nil; v = v.next_view { view_refresh(v) }
}

view_attach :: proc "contextless" (vm: ^VM, b: ^Array_Buffer, ta: ^Typed_Array) {
	ta.buffer = b
	barrier(vm, ta, from_cell(b))
	if .Shared in b.bflags && .Resizable not_in b.bflags { return }
	if b.n_views == MAX_TRACKED_VIEWS {
		b.bflags += {.Many_Views}
		return
	}
	b.n_views += 1
	ta.next_view = b.views
	b.views = ta
	if ta.next_view != nil { barrier(vm, ta, from_cell(ta.next_view)) }
	barrier(vm, b, from_cell(ta))
}

view_trace :: proc "contextless" (vm: ^VM, o: ^Object, weak: bool) {
	ta := (^Typed_Array)(o)
	mark_cell(&vm.heap, ta.store)
	mark_cell(&vm.heap, ta.buffer)
	mark_cell(&vm.heap, ta.next_view)
}

buffer_trace :: proc "contextless" (vm: ^VM, o: ^Object, weak: bool) {
	b := (^Array_Buffer)(o)
	mark_cell(&vm.heap, b.store)
	mark_cell(&vm.heap, b.views)
}

VIEW_UNITS :: size_of(Typed_Array) >> GRANULE_SHIFT

@(no_sanitize_address)
heap_each_view :: proc "contextless" (vm: ^VM, b: ^Array_Buffer, visit: proc "contextless" (ta: ^Typed_Array)) {
	h := &vm.heap
	for i in 1 ..< h.n_blocks {
		units := int(h.blocks[i].units)
		if h.blocks[i].state != .Small || units < VIEW_UNITS { continue }
		cells := h.base + uintptr(i) << BLOCK_SHIFT
		for g := 0; g + units <= BLOCK_GRANULES; g += units {
			ta := (^Typed_Array)(cells + uintptr(g) << GRANULE_SHIFT)
			if (ta.kind == .Typed_Array || ta.kind == .Data_View) && ta.buffer == b { visit(ta) }
		}
	}
	for v := b.views; v != nil; v = v.next_view { visit(v) }
}

buffer_new_empty :: proc "contextless" (vm: ^VM, proto: ^Object, extra := 0) -> ^Array_Buffer {
	return (^Array_Buffer)(new_object_kind(vm, .Array_Buffer, size_of(Array_Buffer) + extra, proto))
}

buffer_new :: proc "contextless" (vm: ^VM, proto: ^Object, len: int, max_len := -1, zeroed := true) -> (b: ^Array_Buffer, ok: bool) {
	if len > MAX_BUFFER_BYTES || max_len > MAX_BUFFER_BYTES || !heap_admits(vm, len) {
		throw_range(vm, "Array buffer allocation failed")
		return nil, false
	}
	if len <= INLINE_BUFFER_MAX {
		b = buffer_new_empty(vm, proto, len)
		b.data = ([^]u8)(uintptr(b) + size_of(Array_Buffer))
		b.store = b
	} else {
		b = buffer_new_empty(vm, proto)
		cell, data := bytes_new(vm, len, zeroed)
		b.store, b.data = cell, data
		barrier(vm, b, from_cell(cell))
	}
	b.len, b.cap, b.max_len = len, len, len
	if max_len >= 0 {
		b.max_len = max_len
		b.bflags += {.Resizable}
	}
	return b, true
}

buffer_detach :: proc "contextless" (vm: ^VM, b: ^Array_Buffer) {
	b.bflags += {.Detached}
	b.data, b.store = nil, nil
	b.len, b.cap, b.max_len = 0, 0, 0
	views_refresh(vm, b)
}

buffer_resize :: proc "contextless" (vm: ^VM, b: ^Array_Buffer, len: int) -> bool {
	if len > b.cap {
		cap := min(b.max_len, max(len, b.cap * 2))
		if !heap_admits(vm, cap) {
			cap = len
			if !heap_admits(vm, cap) {
				throw_range(vm, "Array buffer allocation failed")
				return false
			}
		}
		cell, data := bytes_new(vm, cap, false)
		intrinsics.mem_copy_non_overlapping(data, b.data, b.len)
		intrinsics.mem_zero(data[b.len:], cap - b.len)
		b.store, b.data, b.cap = cell, data, cap
		barrier(vm, b, from_cell(cell))
	}
	if len < b.len { intrinsics.mem_zero(b.data[len:], b.len - len) }
	b.len = len
	views_refresh(vm, b)
	return true
}

buffer_sync :: proc "contextless" (vm: ^VM, b: ^Array_Buffer) {
	if .Shared not_in b.bflags || .Resizable not_in b.bflags { return }
	len := intrinsics.atomic_load(&b.shared.len)
	if len == b.len { return }
	gc_external(vm, len - b.cap)
	b.len, b.cap = len, len
	views_refresh(vm, b)
}

view_alloc :: #force_inline proc "contextless" (vm: ^VM, elem: Elem_Type, proto: ^Object, extra := 0) -> ^Typed_Array {
	ta := (^Typed_Array)(new_object_kind(vm, .Typed_Array, size_of(Typed_Array) + extra, proto == nil ? vm.protos[elem_proto(elem)] : proto))
	ta.flags += {.Slow_Elements, .Exotic}
	ta.elem, ta.shift = elem, elem_shift[elem]
	return ta
}

typed_new :: proc "contextless" (vm: ^VM, elem: Elem_Type, n: int, proto: ^Object = nil, zeroed := true) -> (ta: ^Typed_Array, ok: bool) {
	if uint(n) > MAX_BUFFER_BYTES >> elem_shift[elem] {
		throw_range(vm, "Invalid typed array length: %s", from_f64(f64(n)))
		return nil, false
	}
	bytes := n << elem_shift[elem]
	if bytes <= INLINE_BUFFER_MAX {
		ta = view_alloc(vm, elem, proto, bytes)
		ta.data = ([^]u8)(uintptr(ta) + size_of(Typed_Array))
		ta.store = ta
	} else {
		if !heap_admits(vm, bytes) {
			throw_range(vm, "Array buffer allocation failed")
			return nil, false
		}
		ta = view_alloc(vm, elem, proto)
		cell, data := bytes_new(vm, bytes, zeroed)
		ta.store, ta.data = cell, data
		barrier(vm, ta, from_cell(cell))
	}
	ta.len, ta.fixed_len = n, n
	view_set_paths(ta)
	return ta, true
}

typed_view :: proc "contextless" (vm: ^VM, elem: Elem_Type, b: ^Array_Buffer, offset, n: int, tracking: bool, proto: ^Object = nil) -> ^Typed_Array {
	ta := view_alloc(vm, elem, proto)
	ta.offset, ta.fixed_len, ta.tracking = offset, n, tracking
	view_attach(vm, b, ta)
	view_refresh(ta)
	return ta
}

typed_buffer :: proc "contextless" (vm: ^VM, ta: ^Typed_Array) -> ^Array_Buffer {
	if ta.buffer != nil { return ta.buffer }
	b := buffer_new_empty(vm, vm.protos[.Array_Buffer])
	b.data, b.store = ta.data, ta.store
	b.len = ta.len << ta.shift
	b.cap, b.max_len = b.len, b.len
	barrier(vm, b, from_cell(b.store))
	view_attach(vm, b, ta)
	return b
}

typed_sync :: #force_inline proc "contextless" (vm: ^VM, ta: ^Typed_Array) {
	if ta.tracking { buffer_sync(vm, ta.buffer) }
}
