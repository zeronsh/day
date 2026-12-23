package day

import "base:intrinsics"


op_arith_slow :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	sync(vm, pc, r)
	A, a, b := arith_operands(i, r, k)
	v, ok := arith_generic(vm, A, a, b)
	if !ok { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	r[ins_a(i)] = v
	if heap_spent(vm) { return #must_tail op_heap_exhausted(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	return #must_tail next(i, pc, r, d, vm, k, t, m, 0, EMPTY)
}

FUSED_MULTIPLY :: ODIN_ARCH == .arm64 || intrinsics.has_target_feature("fma")

op_mod_numbers :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	op := ins_op(i)
	f := num(r[ins_b(i)], t)
	g := op == .ModI ? f64(ins_sc(i)) : num(op == .ModK ? k[ins_c(i)] : r[ins_c(i)], t)
	x, y := abs(f), abs(g)
	quotient := x / y
	if !(quotient < f64(1 << 53)) || y > max(f64) { return #must_tail op_arith_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	z := intrinsics.fused_mul_add(-f64(i64(quotient)), y, x)
	if z < 0 { z += y }
	z = f64_copysign(z, f)
	put_narrow(&r[ins_a(i)], z, t)
	return #must_tail next(i, pc, r, d, vm, k, t, m, z, prev)
}

op_unary_slow :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	sync(vm, pc, r)
	v, ok := unary_generic(vm, ins_op(i), r[ins_b(i)])
	if !ok { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	r[ins_a(i)] = v
	return #must_tail next(i, pc, r, d, vm, k, t, m, 0, EMPTY)
}

op_compare_slow :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	sync(vm, pc, r)
	v, ok := compare_generic(vm, Cmp(ins_op(i) - .Lt), r[ins_b(i)], r[ins_c(i)])
	if !ok { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	r[ins_a(i)] = from_bool(v)
	return #must_tail next(i, pc, r, d, vm, k, t, m, 0, EMPTY)
}

op_compare_jump_slow :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	sync(vm, pc, r)
	C, negate, b := compare_operands(i, r, k)
	v, ok := compare_generic(vm, C, r[ins_a(i)], b)
	if !ok { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	if v != negate { return #must_tail next(i, pc[ins_sc(i):], r, d, vm, k, t, m, 0, EMPTY) }
	return #must_tail next(i, pc, r, d, vm, k, t, m, 0, EMPTY)
}

op_new_box_slow :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	sync(vm, pc, r)
	box := (^Box)(alloc(vm, size_of(Box), .Box))
	box.value = r[ins_b(i)]
	r[ins_a(i)] = from_cell(box)
	return #must_tail next(i, pc, r, d, vm, k, t, m, 0, EMPTY)
}

op_this_sloppy_slow :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	sync(vm, pc, r)
	if is_nullish(r[0]) {
		r[0] = from_cell(vm.global)
	} else {
		o, _ := to_object(vm, r[0])
		r[0] = from_cell(o)
	}
	return #must_tail next(i, pc, r, d, vm, k, t, m, 0, EMPTY)
}

op_tdz :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	#partial switch ins_op(i) {
	case .GetBox, .GetUp:
		if ins_x(i) == MAY_BE_EMPTY {
			r[ins_a(i)] = EMPTY
			return #must_tail next(i, pc, r, d, vm, k, t, m, 0, EMPTY)
		}
	}
	sync(vm, pc, r)
	named := (ins_x(i) == 1 || ins_op(i) == .CheckTDZ) && is_string(k[ins_c(i)])
	throw_reference(vm, "Cannot access '%s' before initialization", named ? Key(k[ins_c(i)]) : vm.names.empty)
	return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0, EMPTY)
}

@(private = "file")
arith_operands :: proc "contextless" (i: Ins, r, k: [^]Value) -> (A: Arith, a, b: Value) {
	op := ins_op(i)
	a, b = r[ins_b(i)], r[ins_c(i)]
	#partial switch op {
	case .Add ..= .UShr: return Arith(op - .Add), a, b
	case .AddI: A = .Add
	case .SubI: A = .Sub
	case .MulI: A = .Mul
	case .ModI: A = .Mod
	case .BitAndI: A = .BitAnd
	case .BitOrI: A = .BitOr
	case .BitXorI: A = .BitXor
	case .ShlI: A = .Shl
	case .ShrI: A = .Shr
	case .UShrI: A = .UShr
	case .AddK: return .Add, a, k[ins_c(i)]
	case .SubK: return .Sub, a, k[ins_c(i)]
	case .MulK, .ScaleK: return .Mul, a, k[ins_c(i)]
	case .DivK: return .Div, a, k[ins_c(i)]
	case .ModK: return .Mod, a, k[ins_c(i)]
	case .BitAndK: return .BitAnd, a, k[ins_c(i)]
	case .KSub: return .Sub, k[ins_c(i)], a
	case .KDiv: return .Div, k[ins_c(i)], a
	}
	return A, a, from_int(i32(ins_sc(i)))
}

compare_operands :: #force_inline proc "contextless" (i: Ins, r, k: [^]Value) -> (C: Cmp, negate: bool, b: Value) {
	op := ins_op(i)
	#partial switch op {
	case .JLt ..= .JNGe:
		n := u8(op - .JLt)
		return Cmp(n & 3), n >= 4, r[ins_b(i)]
	case .JEq ..= .JSNe: return Cmp(u8(Cmp.Eq) + u8(op - .JEq)), false, r[ins_b(i)]
	case .JLtI ..= .JNGeI:
		n := u8(op - .JLtI)
		return Cmp(n & 3), n >= 4, from_int(i32(ins_sb(i)))
	case .JLtK ..= .JNGeK:
		n := u8(op - .JLtK)
		return Cmp(n & 3), n >= 4, k[ins_b(i)]
	}
	return op == .JSEqK ? .SEq : .SNe, false, k[ins_b(i)]
}

add_generic :: proc "contextless" (vm: ^VM, a, b: Value) -> (res: Value, ok: bool) {
	if is_string(a) {
		if is_string(b) { return from_cell(str_concat(vm, as_string(a), as_string(b)) or_return), true }
		if is_int(b) {
			text: [16]u8 = ---
			return from_cell(str_concat_latin1(vm, as_string(a), text[:i32_write(raw_data(&text), as_int(b))], true) or_return), true
		}
	} else if is_int(a) && is_string(b) {
		text: [16]u8 = ---
		return from_cell(str_concat_latin1(vm, as_string(b), text[:i32_write(raw_data(&text), as_int(a))], false) or_return), true
	}
	x := to_primitive(vm, a) or_return
	y := to_primitive(vm, b) or_return
	if is_string(x) || is_string(y) {
		s := to_str(vm, x) or_return
		u := to_str(vm, y) or_return
		return from_cell(str_concat(vm, s, u) or_return), true
	}
	return numeric_generic(vm, .Add, x, y)
}

arith_generic :: proc "contextless" (vm: ^VM, A: Arith, a, b: Value) -> (Value, bool) {
	if A == .Add && !(is_number(a) && is_number(b)) { return add_generic(vm, a, b) }
	return numeric_generic(vm, A, a, b)
}

@(private = "file")
numeric_generic :: proc "contextless" (vm: ^VM, A: Arith, a, b: Value) -> (res: Value, ok: bool) {
	x := to_numeric(vm, a) or_return
	y := to_numeric(vm, b) or_return
	if is_number(x) && is_number(y) { return from_f64(arith_f64(A, as_num(x), as_num(y))), true }
	if is_number(x) || is_number(y) { return throw_type(vm, "Cannot mix BigInt and other types, use explicit conversions") }
	if A == .UShr { return throw_type(vm, "BigInts have no unsigned right shift, use >> instead") }
	return from_cell(big_binary(vm, Big_Op(A), as_bigint(x), as_bigint(y)) or_return), true
}

arith_f64 :: proc "contextless" (A: Arith, f, g: f64) -> f64 {
	switch A {
	case .Add: return f + g
	case .Sub: return f - g
	case .Mul: return f * g
	case .Div: return f / g
	case .Mod: return c_fmod(f, g)
	case .Exp: return js_pow(f, g)
	case .BitAnd: return f64(f64_to_int32(f) & f64_to_int32(g))
	case .BitOr: return f64(f64_to_int32(f) | f64_to_int32(g))
	case .BitXor: return f64(f64_to_int32(f) ~ f64_to_int32(g))
	case .Shl: return f64(i32(u32(f64_to_int32(f)) << (u32(f64_to_int32(g)) & 31)))
	case .Shr: return f64(f64_to_int32(f) >> (u32(f64_to_int32(g)) & 31))
	case .UShr: return f64(u32(f64_to_int32(f)) >> (u32(f64_to_int32(g)) & 31))
	}
	return 0
}

unary_generic :: proc "contextless" (vm: ^VM, op: Op, a: Value) -> (res: Value, ok: bool) {
	if op == .Plus { return from_f64(to_number(vm, a) or_return), true }
	v := to_numeric(vm, a) or_return
	if is_bigint(v) {
		b := as_bigint(v)
		if !big_room(vm, int(b.n) + 1) { return throw_stack_overflow(vm) }
		#partial switch op {
		case .Neg: return from_cell(big_neg(vm, b)), true
		case .BitNot: return from_cell(big_not(vm, b)), true
		case .Inc: return from_cell(big_step(vm, b, 1)), true
		case .Dec: return from_cell(big_step(vm, b, -1)), true
		}
		return v, true
	}
	f := as_num(v)
	#partial switch op {
	case .Neg: f = -f
	case .BitNot: f = f64(~f64_to_int32(f))
	case .Inc: f += 1
	case .Dec: f -= 1
	}
	return from_f64(f), true
}

compare_generic :: proc "contextless" (vm: ^VM, C: Cmp, a, b: Value) -> (res: bool, ok: bool) {
	switch C {
	case .Eq: return loose_eq(vm, a, b)
	case .Ne: return !(loose_eq(vm, a, b) or_return), true
	case .SEq: return strict_eq(vm, a, b), true
	case .SNe: return !strict_eq(vm, a, b), true
	case .Lt, .Le, .Gt, .Ge:
	}
	if is_bigint(a) && is_bigint(b) { return ordered(C, big_cmp(as_bigint(a), as_bigint(b))), true }
	x := to_primitive(vm, a, .Number) or_return
	y := to_primitive(vm, b, .Number) or_return
	order: int
	if is_string(x) && is_string(y) {
		order = str_cmp(vm, as_string(x), as_string(y))
	} else {
		if is_bigint(x) && is_string(y) {
			n, valid := str_to_big(vm, as_string(y))
			if !valid { return false, vm.exception == EMPTY }
			y = from_cell(n)
		} else if is_string(x) && is_bigint(y) {
			n, valid := str_to_big(vm, as_string(x))
			if !valid { return false, vm.exception == EMPTY }
			x = from_cell(n)
		} else {
			x = to_numeric(vm, x) or_return
			y = to_numeric(vm, y) or_return
		}
		unordered: bool
		switch {
		case is_bigint(x) && is_bigint(y): order = big_cmp(as_bigint(x), as_bigint(y))
		case is_bigint(x): order, unordered = big_cmp_f64(as_bigint(x), as_num(y))
		case is_bigint(y):
			order, unordered = big_cmp_f64(as_bigint(y), as_num(x))
			order = -order
		case:
			f, g := as_num(x), as_num(y)
			unordered = f != f || g != g
			order = f < g ? -1 : f > g ? 1 : 0
		}
		if unordered { return false, true }
	}
	return ordered(C, order), true
}

@(private = "file")
ordered :: #force_inline proc "contextless" (C: Cmp, order: int) -> bool {
	#partial switch C {
	case .Lt: return order < 0
	case .Le: return order <= 0
	case .Gt: return order > 0
	}
	return order >= 0
}

op_post_step_slow :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	sync(vm, pc, r)
	if !post_step(vm, i, r) { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	return #must_tail next(i, pc, r, d, vm, k, t, m, 0, EMPTY)
}

@(private = "file")
post_step :: proc "contextless" (vm: ^VM, i: Ins, r: [^]Value) -> bool {
	v := to_numeric(vm, r[ins_b(i)]) or_return
	r[ins_a(i)] = v
	r[ins_c(i)] = unary_generic(vm, ins_x(i) == 1 ? .Inc : .Dec, v) or_return
	return true
}

op_to_key :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	v := r[ins_b(i)]
	if !is_int(v) || as_int(v) < 0 { v = key_to_property_value(vm, to_key(vm, v) or_return) }
	r[ins_a(i)] = v
	return true
}

key_to_property_value :: #force_inline proc "contextless" (vm: ^VM, key: Key) -> Value {
	if key_is_index(key) && key_index(key) <= u32(max(i32)) { return from_int(i32(key_index(key))) }
	return key_to_value(vm, key)
}

op_to_str :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	v := r[ins_b(i)]
	if !is_int(v) && !is_string(v) { return #must_tail op_to_str_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	r[ins_a(i)] = v
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
}

@(private = "file")
op_to_str_slow :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	sync(vm, pc, r)
	s, ok := to_str(vm, r[ins_b(i)])
	if !ok { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	r[ins_a(i)] = from_cell(s)
	if heap_spent(vm) { return #must_tail op_heap_exhausted(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	return #must_tail next(i, pc, r, d, vm, k, t, m, 0, EMPTY)
}

op_concat :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	r[ins_a(i)] = from_cell(str_concat_all(vm, r[ins_b(i):][:ins_c(i)]) or_return)
	return true
}
