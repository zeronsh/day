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
	if !fits { return #must_tail op_arith_slow(i, pc, r, d, vm, k, t, m, acc) }
	c := (^Big_Pair)(alloc_fast(vm, size_of(Big_Pair), .BigInt))
	if intrinsics.expect(c == nil, false) { return #must_tail op_arith_slow(i, pc, r, d, vm, k, t, m, acc) }
	low, high := u64(z), u64(z >> 64)
	c.header = u64(Kind.BigInt) << 32 | (z == 0 ? 0 : negative << 56)
	c.n = u64(z != 0) + u64(high != 0)
	c.low, c.high = low, high
	r[ins_a(i)] = from_cell(c)
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc)
}
