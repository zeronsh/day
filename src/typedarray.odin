package day

import "base:intrinsics"

Elem_Type :: enum u8 {
	Int8, Uint8, Uint8_Clamped, Int16, Uint16, Int32, Uint32, Float16, Float32, Float64, BigInt64, BigUint64,
}

@(rodata) elem_shift := [Elem_Type]u8{
	.Int8 = 0, .Uint8 = 0, .Uint8_Clamped = 0, .Int16 = 1, .Uint16 = 1, .Int32 = 2, .Uint32 = 2,
	.Float16 = 1, .Float32 = 2, .Float64 = 3, .BigInt64 = 3, .BigUint64 = 3,
}

Buffer_Flag :: enum u8 { Detached, Resizable, Shared, Many_Views }

Array_Buffer :: struct {
	using obj: Object,
	data:      [^]u8,
	len:       int,
	max_len:   int,
	cap:       int,
	store:     ^Cell,
	views:     ^Typed_Array,
	n_views:   u8,
	bflags:    bit_set[Buffer_Flag; u8],
}

Typed_Array :: struct {
	using obj:     Object,
	data:          [^]u8,
	len:           int,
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
#assert(offset_of(Typed_Array, elem) == 32)

Data_View :: Typed_Array

elem_is_big :: #force_inline proc "contextless" (e: Elem_Type) -> bool { return e >= .BigInt64 }

f64_wrap_u64 :: #force_inline proc "contextless" (f: f64) -> u64 {
	if abs(f) < 9223372036854775808.0 { return u64(i64(f)) }
	return f64_wrap_u64_slow(f)
}

f64_wrap_u64_slow :: proc "contextless" (f: f64) -> u64 {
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
	low := u32(f)
	rest := f - f64(low)
	return u8(low + u32(rest > 0.5 || (rest == 0.5 && low & 1 == 1)))
}

elem_load_num :: #force_inline proc "contextless" (p: [^]u8, e: Elem_Type) -> Value {
	#partial switch e {
	case .Int8:                  return from_int(i32((^i8)(p)^))
	case .Uint8, .Uint8_Clamped: return from_int(i32(p[0]))
	case .Int16:                 return from_int(i32(intrinsics.unaligned_load((^i16)(p))))
	case .Uint16:                return from_int(i32(intrinsics.unaligned_load((^u16)(p))))
	case .Int32:                 return from_int(intrinsics.unaligned_load((^i32)(p)))
	case .Uint32:                return from_i64(i64(intrinsics.unaligned_load((^u32)(p))))
	case .Float16:               return from_f64(f64(intrinsics.unaligned_load((^f16)(p))))
	case .Float32:               return from_f64(f64(intrinsics.unaligned_load((^f32)(p))))
	}
	return from_f64(intrinsics.unaligned_load((^f64)(p)))
}

elem_store_num :: #force_inline proc "contextless" (p: [^]u8, e: Elem_Type, f: f64) {
	#partial switch e {
	case .Int8, .Uint8:    p[0] = u8(f64_wrap_u64(f))
	case .Uint8_Clamped:   p[0] = f64_clamp_u8(f)
	case .Int16, .Uint16:  intrinsics.unaligned_store((^u16)(p), u16(f64_wrap_u64(f)))
	case .Int32, .Uint32:  intrinsics.unaligned_store((^u32)(p), u32(f64_wrap_u64(f)))
	case .Float16:         intrinsics.unaligned_store((^f16)(p), f16(f))
	case .Float32:         intrinsics.unaligned_store((^f32)(p), f32(f))
	case .Float64:         intrinsics.unaligned_store((^f64)(p), f)
	}
}

elem_load :: proc "contextless" (vm: ^VM, p: [^]u8, e: Elem_Type) -> Value {
	#partial switch e {
	case .BigInt64:  return from_cell(big_from_i64(vm, intrinsics.unaligned_load((^i64)(p))))
	case .BigUint64: return from_cell(big_from_u64(vm, intrinsics.unaligned_load((^u64)(p))))
	}
	return elem_load_num(p, e)
}

typed_array_get :: #force_inline proc "contextless" (vm: ^VM, ta: ^Typed_Array, i: int) -> Value {
	if uint(i) >= uint(ta.len) { return EMPTY }
	return elem_load(vm, ta.data[i << ta.shift:], ta.elem)
}

typed_array_set :: proc "contextless" (vm: ^VM, ta: ^Typed_Array, i: int, v: Value) -> bool {
	if elem_is_big(ta.elem) {
		b := to_bigint(vm, v) or_return
		if uint(i) < uint(ta.len) { intrinsics.unaligned_store((^u64)(ta.data[i << 3:]), big_to_u64(b)) }
		return true
	}
	f := is_number(v) ? as_num(v) : to_number(vm, v) or_return
	if uint(i) < uint(ta.len) { elem_store_num(ta.data[i << ta.shift:], ta.elem, f) }
	return true
}
