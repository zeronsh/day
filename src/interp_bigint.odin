package day

import "base:intrinsics"

Big_Pair :: struct { header, n, low, high: u64 }

op_arith_cells :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	a, b := r[ins_b(i)], r[ins_c(i)]
	if (u64(a) | u64(b)) & m != 0 { return #must_tail op_arith_slow(i, pc, r, d, vm, k, t, m, acc) }
	p, q := (^Big_Pair)(uintptr(a)), (^Big_Pair)(uintptr(b))
	if as_cell(a).kind != .BigInt || as_cell(b).kind != .BigInt { return #must_tail op_arith_slow(i, pc, r, d, vm, k, t, m, acc) }
	op := ins_op(i)
	pn, qn := as_bigint(a).n, as_bigint(b).n
	p_neg, q_neg := p.header >> 56, q.header >> 56
	x, y := p.low, q.low
	z: u128
	negative: u64
	fits := pn <= 1 && qn <= 1
	#partial switch op {
	case .Add, .Sub:
		q_neg ~= u64(op == .Sub)
		if p_neg == q_neg {
			z = u128(x) + u128(y)
			negative = p_neg
		} else {
			diff, borrow := intrinsics.overflow_sub(x, y)
			z = u128(borrow ? -diff : diff)
			negative = borrow ? q_neg : p_neg
		}
	case .Mul:
		z = u128(x) * u128(y)
		negative = p_neg ~ q_neg
	case .Div:
		fits &&= y != 0
		z = u128(x / (y | u64(y == 0)))
		negative = p_neg ~ q_neg
	case .Mod:
		fits &&= y != 0
		z = u128(x % (y | u64(y == 0)))
		negative = p_neg
	case .BitAnd:
		fits = (pn <= 1 || qn <= 1) && p_neg | q_neg == 0
		z = u128(x & y)
	case .BitOr:
		fits &&= p_neg | q_neg == 0
		z = u128(x | y)
	case .BitXor:
		fits &&= p_neg | q_neg == 0
		z = u128(x ~ y)
	case .Shl:
		fits &&= q_neg == 0 && y < 64
		z = u128(x) << (y & 63)
		negative = p_neg
	case .Shr:
		fits &&= p_neg | q_neg == 0
		z = u128(y < 64 ? x >> (y & 63) : 0)
	case:
		fits = false
	}
	if !fits { return #must_tail op_arith_big(i, pc, r, d, vm, k, t, m, acc) }
	c := (^Big_Pair)(alloc_fast(vm, size_of(Big_Pair), .BigInt))
	if intrinsics.expect(c == nil, false) { return #must_tail op_arith_big(i, pc, r, d, vm, k, t, m, acc) }
	low, high := u64(z), u64(z >> 64)
	c.header = u64(Kind.BigInt) << 32 | (z == 0 ? 0 : negative << 56)
	c.n = u64(z != 0) + u64(high != 0)
	c.low, c.high = low, high
	r[ins_a(i)] = from_cell(c)
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc)
}

op_arith_big :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	op := ins_op(i)
	if op == .UShr { return #must_tail op_arith_slow(i, pc, r, d, vm, k, t, m, acc) }
	sync(vm, pc, r)
	v, ok := big_binary(vm, Big_Op(op - .Add), as_bigint(r[ins_b(i)]), as_bigint(r[ins_c(i)]))
	if !ok { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0) }
	r[ins_a(i)] = from_cell(v)
	if heap_spent(vm) { return #must_tail op_heap_exhausted(i, pc, r, d, vm, k, t, m, 0) }
	return #must_tail next(i, pc, r, d, vm, k, t, m, 0)
}

op_unary_cells :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	a := r[ins_b(i)]
	op := ins_op(i)
	if u64(a) & m != 0 || as_cell(a).kind != .BigInt || op == .Plus { return #must_tail op_unary_slow(i, pc, r, d, vm, k, t, m, acc) }
	p := (^Big_Pair)(uintptr(a))
	negative := p.header >> 56
	if as_bigint(a).n > 1 || p.low == max(u64) { return #must_tail op_unary_slow(i, pc, r, d, vm, k, t, m, acc) }
	c := (^Big_Pair)(alloc_fast(vm, size_of(Big_Pair), .BigInt))
	if intrinsics.expect(c == nil, false) { return #must_tail op_unary_slow(i, pc, r, d, vm, k, t, m, acc) }
	z := p.low
	#partial switch op {
	case .Neg: negative ~= 1
	case .Inc: z = negative != 0 ? z - 1 : z + 1
	case .Dec: if z == 0 || negative != 0 { z, negative = z + 1, 1 } else { z -= 1 }
	case .BitNot: if negative != 0 { z, negative = z - 1, 0 } else { z, negative = z + 1, 1 }
	}
	c.header = u64(Kind.BigInt) << 32 | (z == 0 ? 0 : negative << 56)
	c.n = u64(z != 0)
	c.low, c.high = z, 0
	r[ins_a(i)] = from_cell(c)
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc)
}

ORDERS_OF_CMP := [Cmp]u8{.Lt = 1, .Le = 3, .Gt = 4, .Ge = 6, .Eq = 2, .Ne = 5, .SEq = 2, .SNe = 5}

test_cells :: #force_inline proc "contextless" (C: Cmp, a, b: Value, m: u64) -> Verdict {
	if (u64(a) | u64(b)) & m != 0 { return .Unknown }
	x, y := as_cell(a), as_cell(b)
	if x.kind != y.kind { return .Unknown }
	order: uint
	#partial switch x.kind {
	case .BigInt:
		if as_bigint(a).n > 1 || as_bigint(b).n > 1 { return .Unknown }
		p, q := i128((^Big_Pair)(x).low), i128((^Big_Pair)(y).low)
		if (^Big_Pair)(x).header >> 56 != 0 { p = -p }
		if (^Big_Pair)(y).header >> 56 != 0 { q = -q }
		order = uint(p >= q) + uint(p > q)
	case .String:
		p, q := (^String)(x), (^String)(y)
		if C >= .Eq && p.len != q.len { return Verdict(ORDERS_OF_CMP[C] & 1) }
		flags := str_flags(p) & str_flags(q) & STR_LATIN1 | (str_flags(p) | str_flags(q)) & (STR_ROPE | STR_SLICE)
		n := min(p.len, q.len)
		if flags != STR_LATIN1 || n == 0 { return .Unknown }
		first, second := u64(str_bytes(p)[0]), u64(str_bytes(q)[0])
		if first == second {
			beyond := 64 - 8 * uint(min(n, 8))
			first = intrinsics.byte_swap(load_u64_past_end(str_bytes(p))) >> beyond
			second = intrinsics.byte_swap(load_u64_past_end(str_bytes(q))) >> beyond
			if first == second {
				if n >= 8 { return .Unknown }
				first, second = u64(p.len), u64(q.len)
			}
		}
		order = uint(first >= second) + uint(first > second)
	case: return .Unknown
	}
	return Verdict(ORDERS_OF_CMP[C] >> order & 1)
}

op_compare_cells :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	v := test_cells(Cmp(ins_op(i) - .Lt), r[ins_b(i)], r[ins_c(i)], m)
	if v == .Unknown { return #must_tail op_compare_slow(i, pc, r, d, vm, k, t, m, acc) }
	r[ins_a(i)] = Value(6 | u64(v))
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc)
}

op_compare_jump_cells :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	C, negate, b := compare_operands(i, r, k)
	v := test_cells(C, r[ins_a(i)], b, m)
	if v == .Unknown { return #must_tail op_compare_jump_slow(i, pc, r, d, vm, k, t, m, acc) }
	if (v == .Yes) != negate { return #must_tail next(i, pc[ins_sc(i):], r, d, vm, k, t, m, acc) }
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc)
}

op_to_numeric :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	v := r[ins_b(i)]
	if intrinsics.expect(u64(v) & t == 0, false) {
		if u64(v) & m != 0 || as_cell(v).kind != .BigInt { return #must_tail op_to_numeric_slow(i, pc, r, d, vm, k, t, m, acc) }
	}
	r[ins_a(i)] = v
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc)
}
