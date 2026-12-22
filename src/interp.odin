package day

import "base:intrinsics"

Op_Handler :: #type proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: ^[256]Op_Handler, vm: ^VM, k: [^]Value, t: u64, m: u64) -> Value
Dispatch :: ^[256]Op_Handler

next :: #force_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64) -> Value {
	n := pc[0]
	return #must_tail d[u8(n)](n, pc[1:], r, d, vm, k, t, m)
}

Arith :: enum u8 { Add, Sub, Mul, Div, Mod, Exp, BitAnd, BitOr, BitXor, Shl, Shr, UShr }
Form :: enum u8 { RR, RI, RK, KR }
Cmp :: enum u8 { Lt, Le, Gt, Ge, Eq, Ne, SEq, SNe }

num :: #force_inline proc "contextless" (v: Value, t: u64) -> f64 {
	return u64(v) >= t ? f64(i32(u32(v))) : transmute(f64)(u64(v) + t)
}

box_num :: #force_inline proc "contextless" (f: f64, t: u64) -> Value { return Value(transmute(u64)f - t) }

box_f64_narrow :: #force_inline proc "contextless" (f: f64, t: u64) -> Value {
	n := i32(f)
	if f64(n) == f && (n != 0 || transmute(u64)f == 0) { return Value(t | u64(u32(n))) }
	return box_num(f, t)
}

op_mov :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64) -> Value {
	r[ins_a(i)] = r[ins_b(i)]
	return #must_tail next(i, pc, r, d, vm, k, t, m)
}

arith :: proc($A: Arith, $F: Form) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64) -> Value {
		when F == .RI {
			a := r[ins_b(i)]
			y := i32(ins_sc(i))
			ints := u64(a) >= t
			numbers := u64(a) & t != 0
		} else {
			when F == .RR { a, b := r[ins_b(i)], r[ins_c(i)] }
			when F == .RK { a, b := r[ins_b(i)], k[ins_c(i)] }
			when F == .KR { a, b := k[ins_c(i)], r[ins_b(i)] }
			y := i32(u32(b))
			ints := u64(a) & u64(b) >= t
			numbers := u64(a) & t != 0 && u64(b) & t != 0
		}
		x := i32(u32(a))
		when A == .Add || A == .Sub || A == .Mul {
			if ints {
				when A == .Add { z, o := intrinsics.overflow_add(x, y) }
				when A == .Sub { z, o := intrinsics.overflow_sub(x, y) }
				when A == .Mul {
					w := i64(x) * i64(y)
					z := i32(w)
					o := i64(z) != w || (z == 0 && x | y < 0)
				}
				if !o {
					r[ins_a(i)] = Value(t | u64(u32(z)))
					return #must_tail next(i, pc, r, d, vm, k, t, m)
				}
			}
		}
		when A == .BitAnd || A == .BitOr || A == .BitXor || A == .Shl || A == .Shr {
			if ints {
				when A == .BitAnd { z := x & y }
				when A == .BitOr { z := x | y }
				when A == .BitXor { z := x ~ y }
				when A == .Shl { z := i32(u32(x) << (u32(y) & 31)) }
				when A == .Shr { z := x >> (u32(y) & 31) }
				r[ins_a(i)] = Value(t | u64(u32(z)))
				return #must_tail next(i, pc, r, d, vm, k, t, m)
			}
		}
		when A == .UShr {
			if ints {
				z := u32(x) >> (u32(y) & 31)
				if i32(z) >= 0 {
					r[ins_a(i)] = Value(t | u64(z))
					return #must_tail next(i, pc, r, d, vm, k, t, m)
				}
			}
		}
		when A == .Mod {
			if ints && x >= 0 && y > 0 {
				r[ins_a(i)] = Value(t | u64(u32(x) % u32(y)))
				return #must_tail next(i, pc, r, d, vm, k, t, m)
			}
		}
		when A == .Add || A == .Sub || A == .Mul || A == .Div {
			if numbers {
				when F == .RI { g := f64(y) } else { g := num(b, t) }
				f := num(a, t)
				when A == .Add { z := f + g }
				when A == .Sub { z := f - g }
				when A == .Mul { z := f * g }
				when A == .Div { z := f / g }
				when A == .Div {
					if ints {
						r[ins_a(i)] = box_f64_narrow(z, t)
						return #must_tail next(i, pc, r, d, vm, k, t, m)
					}
				}
				r[ins_a(i)] = box_num(z, t)
				return #must_tail next(i, pc, r, d, vm, k, t, m)
			}
		}
		return #must_tail op_arith_slow(i, pc, r, d, vm, k, t, m)
	}
}

op_arith_slow :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64) -> Value {
	return #must_tail op_unimplemented(i, pc, r, d, vm, k, t, m)
}

op_nop :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64) -> Value {
	return #must_tail next(i, pc, r, d, vm, k, t, m)
}

register_core_ops :: proc(d: Dispatch) {
	d[Op.Nop] = op_nop
	d[Op.Mov] = op_mov
	d[Op.Add] = arith(.Add, .RR)
	d[Op.AddI] = arith(.Add, .RI)
	d[Op.Exit] = op_exit
}
