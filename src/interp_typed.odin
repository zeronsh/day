package day

import "base:intrinsics"

POLY_ELEM :: Ins(0x8000)

@(rodata, private="file")
get_ops := [Elem_Type]Op{
	.Int8 = .GetElemI8, .Uint8 = .GetElemU8, .Uint8_Clamped = .GetElemU8, .Int16 = .GetElemI16, .Uint16 = .GetElemU16,
	.Int32 = .GetElemI32, .Uint32 = .GetElemU32, .Float16 = .GetElemF16, .Float32 = .GetElemF32, .Float64 = .GetElemF64,
	.BigInt64 = .Nop, .BigUint64 = .Nop,
}

@(rodata, private="file")
set_ops := [Elem_Type]Op{
	.Int8 = .SetElemU8, .Uint8 = .SetElemU8, .Uint8_Clamped = .SetElemU8C, .Int16 = .SetElemU16, .Uint16 = .SetElemU16,
	.Int32 = .SetElemU32, .Uint32 = .SetElemU32, .Float16 = .SetElemF16, .Float32 = .SetElemF32, .Float64 = .SetElemF64,
	.BigInt64 = .Nop, .BigUint64 = .Nop,
}

@(private="file")
same_store :: #force_inline proc "contextless" ($E: Elem_Type, e: Elem_Type) -> bool {
	when E == .Uint8 { return e <= .Uint8 }
	else when E == .Uint16 { return u8(e) - u8(Elem_Type.Int16) <= 1 }
	else when E == .Uint32 { return u8(e) - u8(Elem_Type.Int32) <= 1 }
	else { return e == E }
}

@(private="file")
same_load :: #force_inline proc "contextless" ($E: Elem_Type, e: Elem_Type) -> bool {
	when E == .Uint8 { return u8(e) - u8(Elem_Type.Uint8) <= 1 } else { return e == E }
}

@(private="file")
get_typed :: proc($E: Elem_Type) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
		v := r[at_b(i, pc)]
		if u64(v) & m != 0 { return #must_tail op_get_typed_miss(i, pc, r, d, vm, k, t, m, acc, prev) }
		ta := (^Typed_Array)(as_object(v))
		if ta.kind != .Typed_Array { return #must_tail op_get_typed_miss(i, pc, r, d, vm, k, t, m, acc, prev) }
		n := u64(r[at_c(i, pc)]) - t
		if !same_load(E, ta.get_elem) || n >= u64(ta.len) { return #must_tail op_get_typed_miss(i, pc, r, d, vm, k, t, m, acc, prev) }
		r[ins_a(i)] = elem_load_as(E, ta.data[n << elem_log(E):], t)
		return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
	}
}

@(private="file")
set_typed :: proc($E: Elem_Type) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
		o, v := r[ins_a(i)], r[at_c(i, pc)]
		if u64(o) & m != 0 || u64(v) & t == 0 { return #must_tail op_set_typed_miss(i, pc, r, d, vm, k, t, m, acc, prev) }
		ta := (^Typed_Array)(as_object(o))
		if ta.kind != .Typed_Array { return #must_tail op_set_typed_miss(i, pc, r, d, vm, k, t, m, acc, prev) }
		n := u64(r[at_b(i, pc)]) - t
		if !same_store(E, ta.set_elem) || n >= u64(ta.len) { return #must_tail op_set_typed_miss(i, pc, r, d, vm, k, t, m, acc, prev) }
		p := ta.data[n << elem_log(E):]
		when E == .Uint8 || E == .Uint16 || E == .Uint32 {
			x := u32(v)
			if u64(v) < t {
				f := transmute(f64)(u64(v) + t)
				if !(abs(f) < 9223372036854775808.0) { return #must_tail op_set_typed_huge(i, pc, r, d, vm, k, t, m, acc, prev) }
				x = u32(i64(f))
			}
			when E == .Uint8 { p[0] = u8(x) }
			when E == .Uint16 { (^u16)(p)^ = u16(x) }
			when E == .Uint32 { (^u32)(p)^ = x }
		} else { elem_store_as(E, p, v, t) }
		return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
	}
}

@(private="file")
op_set_typed_huge :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	ta := (^Typed_Array)(as_object(r[ins_a(i)]))
	n := ins_op(i) == .SetElemI ? ins_b(i) : u64(r[ins_b(i)]) - t
	elem_store_num(ta.data[n << ta.shift:], ta.elem, r[ins_c(i)])
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
}

@(private="file")
op_get_typed_miss :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	v := r[ins_b(i)]
	if u64(v) & m == 0 && as_cell(v).kind == .Typed_Array {
		e := (^Typed_Array)(as_object(v)).elem
		if get_ops[e] == ins_op(i) { return #must_tail op_get_elem_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	}
	pc[-1] = i &~ 0xff | POLY_ELEM | Ins(Op.GetElem)
	return #must_tail get_elem(0)(i, pc, r, d, vm, k, t, m, acc, prev)
}

@(private="file")
op_set_typed_miss :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	v := r[ins_a(i)]
	if u64(v) & m == 0 && as_cell(v).kind == .Typed_Array {
		e := (^Typed_Array)(as_object(v)).elem
		if set_ops[e] == ins_op(i) { return #must_tail op_set_elem_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	}
	pc[-1] = i &~ 0xff | POLY_ELEM | Ins(Op.SetElem)
	return #must_tail set_elem(false)(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_get_elem_typed :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	ta := (^Typed_Array)(as_object(r[ins_b(i)]))
	immediate := ins_op(i) == .GetElemI
	n := immediate ? ins_c(i) : u64(r[ins_c(i)]) - t
	e := ta.get_elem
	if n >= u64(ta.len) || e >= .BigInt64 { return #must_tail op_get_elem_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	if !immediate && i & POLY_ELEM == 0 { pc[-1] = i &~ 0xff | Ins(get_ops[e]) }
	r[ins_a(i)] = elem_load_num(ta.data[n << ta.shift:], e)
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_set_elem_typed :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	ta := (^Typed_Array)(as_object(r[ins_a(i)]))
	immediate := ins_op(i) == .SetElemI
	n := immediate ? ins_b(i) : u64(r[ins_b(i)]) - t
	v := r[ins_c(i)]
	e := ta.set_elem
	if n >= u64(ta.len) || e >= .BigInt64 || u64(v) & t == 0 { return #must_tail op_set_elem_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	if !immediate && i & POLY_ELEM == 0 { pc[-1] = i &~ 0xff | Ins(set_ops[e]) }
	p := ta.data[n << ta.shift:]
	if e == .Uint8_Clamped || e >= .Float16 {
		#partial switch e {
		case .Uint8_Clamped: elem_store_as(.Uint8_Clamped, p, v, t)
		case .Float16:       elem_store_as(.Float16, p, v, t)
		case .Float32:       elem_store_as(.Float32, p, v, t)
		case:                elem_store_as(.Float64, p, v, t)
		}
		return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
	}
	x := u32(v)
	if u64(v) < t {
		f := transmute(f64)(u64(v) + t)
		if !(abs(f) < 9223372036854775808.0) { return #must_tail op_set_typed_huge(i, pc, r, d, vm, k, t, m, acc, prev) }
		x = u32(i64(f))
	}
	switch ta.shift {
	case 0: p[0] = u8(x)
	case 1: (^u16)(p)^ = u16(x)
	case:   (^u32)(p)^ = x
	}
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
}

register_typed_ops :: proc(d: Dispatch) {
	d[Op.GetElemI8] = get_typed(.Int8)
	d[Op.GetElemU8] = get_typed(.Uint8)
	d[Op.GetElemI16] = get_typed(.Int16)
	d[Op.GetElemU16] = get_typed(.Uint16)
	d[Op.GetElemI32] = get_typed(.Int32)
	d[Op.GetElemU32] = get_typed(.Uint32)
	d[Op.GetElemF16] = get_typed(.Float16)
	d[Op.GetElemF32] = get_typed(.Float32)
	d[Op.GetElemF64] = get_typed(.Float64)
	d[Op.SetElemU8] = set_typed(.Uint8)
	d[Op.SetElemU8C] = set_typed(.Uint8_Clamped)
	d[Op.SetElemU16] = set_typed(.Uint16)
	d[Op.SetElemU32] = set_typed(.Uint32)
	d[Op.SetElemF16] = set_typed(.Float16)
	d[Op.SetElemF32] = set_typed(.Float32)
	d[Op.SetElemF64] = set_typed(.Float64)
}
