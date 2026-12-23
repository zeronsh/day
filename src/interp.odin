package day

import "base:intrinsics"
import "core:simd"

Op_Handler :: #type proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: ^[HANDLERS]Op_Handler, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value
Dispatch :: ^[HANDLERS]Op_Handler

handler :: #force_inline proc "contextless" (d: Dispatch, op: $T) -> Op_Handler {
	when TSAN { return intrinsics.atomic_load_explicit(&d[op], .Acquire) } else { return d[op] }
}

next :: #force_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	n := pc[0]
	op_record(u8(n))
	when BOUNDARY { return #must_tail op_boundary(n, pc[1:], r, d, vm, k, t, m, acc, prev) }
	return #must_tail handler(d, u16(n) & (HANDLERS - 1))(n, pc[1:], r, d, vm, k, t, m, acc, prev)
}

Arith :: enum u8 { Add, Sub, Mul, Div, Mod, Exp, BitAnd, BitOr, BitXor, Shl, Shr, UShr }
Form :: enum u8 { RR, RI, RK, KR }
Cmp :: enum u8 { Lt, Le, Gt, Ge, Eq, Ne, SEq, SNe }

num :: #force_inline proc "contextless" (v: Value, t: u64) -> f64 {
	return u64(v) >= t ? f64(i32(u32(v))) : transmute(f64)(u64(v) + t)
}

as_f64 :: #force_inline proc "contextless" (v: Value, t: u64) -> f64 { return transmute(f64)(u64(v) + t) }

both_double :: #force_inline proc "contextless" (a, b: Value, t: u64) -> bool { return u64(a) + t < t + t && u64(b) + t < t + t }

when ODIN_ARCH == .arm64 {
	@(private = "file") Lanes :: #simd[2]u64
	@(private = "file") Doubles :: #simd[2]f64
	double_at :: #force_inline proc "contextless" (p: ^Value, t: u64) -> f64 {
		return simd.extract(transmute(Doubles)(transmute(Lanes)Doubles{intrinsics.volatile_load((^f64)(p)), 0} + Lanes{t, 0}), 0)
	}
	double_put :: #force_inline proc "contextless" (p: ^Value, f: f64, t: u64) {
		intrinsics.volatile_store((^f64)(p), simd.extract(transmute(Doubles)(transmute(Lanes)Doubles{f, 0} - Lanes{t, 0}), 0))
	}
} else {
	double_at :: #force_inline proc "contextless" (p: ^Value, t: u64) -> f64 { return as_f64(p^, t) }
	double_put :: #force_inline proc "contextless" (p: ^Value, f: f64, t: u64) { p^ = box_num(f, t) }
}

both_ints :: #force_inline proc "contextless" (a, b: Value, t: u64) -> bool {
	when ODIN_ARCH == .amd64 { return intrinsics.expect(u64(a) >= t, true) && intrinsics.expect(u64(b) >= t, true) } else { return u64(a) & u64(b) >= t }
}

box_num :: #force_inline proc "contextless" (f: f64, t: u64) -> Value { return Value(transmute(u64)f - t) }

put_narrow :: #force_inline proc "contextless" (p: ^Value, f: f64, t: u64) {
	n := i32(f)
	if f64(n) == f && (n != 0 || transmute(u64)f == 0) { p^ = Value(t | u64(u32(n))) } else { double_put(p, f, t) }
}


truthy :: #force_inline proc "contextless" (v: Value, t, m: u64) -> bool {
	if u64(v) <= u64(UNDEFINED) { return v == TRUE }
	if u64(v) & m == 0 {
		c := (^BigInt)(uintptr(v))
		return c.kind >= .Object || c.kind == .Symbol || c.n != 0
	}
	if u64(v) >= t { return u32(v) != 0 }
	f := transmute(f64)(u64(v) + t)
	return f < 0 || f > 0
}

op_nop :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
}

move :: proc($COPY: int) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
		v := r[at_b(i, pc)]
		r[ins_a(i)] = v
		return #must_tail next(i, pc, r, d, vm, k, t, m, acc, v)
	}
}

load_k :: proc($COPY: int) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
		r[ins_a(i)] = k[at_bc(i, pc)]
		return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
	}
}

load_int :: proc($COPY: int) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
		r[ins_a(i)] = Value(t | at_bc(i, pc))
		return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
	}
}

op_load_prim :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	r[ins_a(i)] = Value(at_b(i, pc))
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_load_callee :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	r[ins_a(i)] = r[F_CALLEE]
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_this_sloppy :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	v := r[0]
	if u64(v) & m != 0 || as_cell(v).kind < .Object { return #must_tail op_this_sloppy_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_barrier :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	gc_remember(vm, (^Cell)(uintptr(i)))
	return #must_tail next(i, pc, r, d, vm, ([^]Value)(uintptr(r[-1])), t, m, acc, prev)
}

op_barrier_at :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	gc_remember_at(vm, (^Cell)(uintptr(i)), &k[0])
	return #must_tail next(i, pc, r, d, vm, ([^]Value)(uintptr(r[-1])), t, m, acc, prev)
}

op_new_box :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	box := (^Box)(alloc_fast(vm, size_of(Box), .Box))
	if box == nil { return #must_tail op_new_box_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	box.value = r[ins_b(i)]
	r[ins_a(i)] = from_cell(box)
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_get_box :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	v := (^Box)(uintptr(r[at_b(i, pc)])).value
	if intrinsics.expect(v == EMPTY, false) { return #must_tail op_tdz(i, pc, r, d, vm, k, t, m, acc, prev) }
	r[ins_a(i)] = v
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, v)
}

op_get_up :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	v := (^Box)(uintptr(fn_upvals(frame_callee(r))[at_b(i, pc)])).value
	if intrinsics.expect(v == EMPTY, false) { return #must_tail op_tdz(i, pc, r, d, vm, k, t, m, acc, prev) }
	r[ins_a(i)] = v
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, v)
}

op_get_up_val :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	v := fn_upvals(frame_callee(r))[at_b(i, pc)]
	r[ins_a(i)] = v
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, v)
}

store_box :: proc "contextless" ($UPVAL, $CHECK: bool, $COPY: int) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
		when UPVAL { box := (^Box)(uintptr(fn_upvals(frame_callee(r))[at_a(i, pc)])) } else { box := (^Box)(uintptr(r[at_a(i, pc)])) }
		when CHECK {
			if intrinsics.expect(ins_x(i) & 1 != 0 && box.value == EMPTY, false) { return #must_tail op_tdz(i, pc, r, d, vm, k, t, m, acc, prev) }
		}
		v := r[at_b(i, pc)]
		when COPY == HELD {
			if intrinsics.expect(v != prev, false) { return #must_tail store_box(UPVAL, CHECK, 0)(i, pc, r, d, vm, k, t, m, acc, prev) }
			v = prev
		}
		box.value = v
		if intrinsics.expect(box.gc & GC_BLACK != 0, false) { return #must_tail op_barrier(Ins(uintptr(box)), pc, r, d, vm, k, t, m, acc, prev) }
		return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
	}
}

op_check_tdz :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	if intrinsics.expect(r[ins_a(i)] == EMPTY, false) { return #must_tail op_tdz(i, pc, r, d, vm, k, t, m, acc, prev) }
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_get_global_const :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	r[ins_a(i)] = Value(pc[0])
	return #must_tail next(i, pc[1:], r, d, vm, k, t, m, acc, prev)
}

op_get_global_box :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	v := (^Box)(uintptr(pc[0])).value
	if intrinsics.expect(v == EMPTY, false) { return #must_tail op_get_global(i, pc, r, d, vm, k, t, m, acc, prev) }
	r[ins_a(i)] = v
	return #must_tail next(i, pc[1:], r, d, vm, k, t, m, acc, v)
}

op_set_global_box :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	box := (^Box)(uintptr(pc[0]))
	if intrinsics.expect(box.value == EMPTY, false) { return #must_tail op_set_global(i, pc, r, d, vm, k, t, m, acc, prev) }
	box.value = r[ins_a(i)]
	if intrinsics.expect(box.gc & GC_BLACK != 0, false) { return #must_tail op_barrier(Ins(uintptr(box)), pc[1:], r, d, vm, k, t, m, acc, prev) }
	return #must_tail next(i, pc[1:], r, d, vm, k, t, m, acc, prev)
}

@(private = "file")
arith_mixed :: proc "contextless" ($A: Arith, $F: Form) -> Op_Handler {
	return #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
		when F == .RR { a, b := r[at_b(i, pc)], r[at_c(i, pc)] }
		when F == .RK { a, b := r[at_b(i, pc)], k[at_c(i, pc)] }
		when F == .KR { a, b := k[at_c(i, pc)], r[at_b(i, pc)] }
		if u64(a) & t != 0 && u64(b) & t != 0 {
			z := calculate(A, num(a, t), num(b, t))
			double_put(&r[ins_a(i)], z, t)
			return #must_tail next(i, pc, r, d, vm, k, t, m, z, prev)
		}
		when F == .RR { return #must_tail op_arith_cells(i, pc, r, d, vm, k, t, m, acc, prev) }
		return #must_tail op_arith_slow(i, pc, r, d, vm, k, t, m, acc, prev)
	}
}

arith :: proc "contextless" ($A: Arith, $F: Form) -> Op_Handler { return arith_copy(A, F, 0) }

arith_copy :: proc "contextless" ($A: Arith, $F: Form, $COPY: int) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
		when F == .RI {
			a := r[at_b(i, pc)]
			when COPY == HELD {
				if intrinsics.expect(a != prev, false) { return #must_tail arith(A, F)(i, pc, r, d, vm, k, t, m, acc, prev) }
				a = prev
			}
			y := i32(at_sc(i, pc))
			ints := u64(a) >= t
		} else {
			when F == .RR { a, b := r[at_b(i, pc)], r[at_c(i, pc)] }
			when F == .RK { a, b := r[at_b(i, pc)], k[at_c(i, pc)] }
			when F == .KR { a, b := k[at_c(i, pc)], r[at_b(i, pc)] }
			y := i32(u32(b))
			ints := both_ints(a, b, t)
		}
		x := i32(u32(a))
		when A == .Add || A == .Sub || A == .Mul {
			if intrinsics.expect(ints, true) {
				when A == .Add { z, o := intrinsics.overflow_add(x, y) }
				when A == .Sub { z, o := intrinsics.overflow_sub(x, y) }
				when A == .Mul {
					w := i64(x) * i64(y)
					z := i32(w)
					o := i64(z) != w || (z == 0 && x | y < 0)
				}
				if intrinsics.expect(!o, true) {
					w := Value(t | u64(u32(z)))
					r[ins_a(i)] = w
					return #must_tail next(i, pc, r, d, vm, k, t, m, acc, w)
				}
			}
		}
		when A == .BitAnd || A == .BitOr || A == .BitXor || A == .Shl || A == .Shr {
			if intrinsics.expect(ints, true) {
				when A == .BitAnd { z := x & y }
				when A == .BitOr { z := x | y }
				when A == .BitXor { z := x ~ y }
				when A == .Shl { z := i32(u32(x) << (u32(y) & 31)) }
				when A == .Shr { z := x >> (u32(y) & 31) }
				w := Value(t | u64(u32(z)))
				r[ins_a(i)] = w
				return #must_tail next(i, pc, r, d, vm, k, t, m, acc, w)
			}
		}
		when A == .UShr {
			if intrinsics.expect(ints, true) {
				z := u32(x) >> (u32(y) & 31)
				if i32(z) >= 0 {
					r[ins_a(i)] = Value(t | u64(z))
					return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
				}
			}
		}
		when A == .Mod {
			if intrinsics.expect(ints && x >= 0 && y > 0, true) {
				r[ins_a(i)] = Value(t | u64(u32(x) % u32(y)))
				return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
			}
			when FUSED_MULTIPLY {
				when F == .RI { numbers := u64(a) & t != 0 } else { numbers := u64(a) & t != 0 && u64(b) & t != 0 }
				if numbers { return #must_tail op_mod_numbers(i, pc, r, d, vm, k, t, m, acc, prev) }
			}
		}
		when A == .Add || A == .Sub || A == .Mul || A == .Div {
			when F == .RI && A != .Div {
				if !ints && transmute(u64)acc == u64(a) + t {
					z := calculate(A, acc, f64(y))
					double_put(&r[ins_a(i)], z, t)
					return #must_tail next(i, pc, r, d, vm, k, t, m, z, prev)
				}
			}
			when A == .Div {
				if ints {
					z := f64(x) / f64(y)
					put_narrow(&r[ins_a(i)], z, t)
					return #must_tail next(i, pc, r, d, vm, k, t, m, z, prev)
				}
			}
			when F != .RI {
				if both_double(a, b, t) {
					when F == .RR { f, g := double_at(&r[at_b(i, pc)], t), double_at(&r[at_c(i, pc)], t) }
					when F == .RK { f, g := double_at(&r[at_b(i, pc)], t), double_at(&k[at_c(i, pc)], t) }
					when F == .KR { f, g := double_at(&k[at_c(i, pc)], t), double_at(&r[at_b(i, pc)], t) }
					when A == .Add { z := f + g }
					when A == .Sub { z := f - g }
					when A == .Mul { z := f * g }
					when A == .Div { z := f / g }
					double_put(&r[ins_a(i)], z, t)
					return #must_tail next(i, pc, r, d, vm, k, t, m, z, prev)
				}
			}
			when F != .RI { return #must_tail arith_mixed(A, F)(i, pc, r, d, vm, k, t, m, acc, prev) }
			if u64(a) & t != 0 {
				z := calculate(A, num(a, t), f64(y))
				double_put(&r[ins_a(i)], z, t)
				return #must_tail next(i, pc, r, d, vm, k, t, m, z, prev)
			}
		}
		when A == .BitAnd || A == .BitOr || A == .BitXor || A == .Shl || A == .Shr || A == .UShr {
			when F == .RI { numbers := u64(a) & t != 0 } else { numbers := u64(a) & t != 0 && u64(b) & t != 0 }
			if numbers {
				when F == .RI { g := f64(0) } else { g := num(b, t) }
				f := num(a, t)
				if abs(f) < TWO_62 && abs(g) < TWO_62 {
					p := i32(u32(u64(i64(f))))
					when F == .RI { q := y } else { q := i32(u32(u64(i64(g)))) }
					when A == .BitAnd { z := p & q }
					when A == .BitOr { z := p | q }
					when A == .BitXor { z := p ~ q }
					when A == .Shl { z := i32(u32(p) << (u32(q) & 31)) }
					when A == .Shr { z := p >> (u32(q) & 31) }
					when A == .UShr {
						s := u32(p) >> (u32(q) & 31)
						z := i32(s)
						if z < 0 {
							r[ins_a(i)] = box_num(f64(s), t)
							return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
						}
					}
					w := Value(t | u64(u32(z)))
					r[ins_a(i)] = w
					return #must_tail next(i, pc, r, d, vm, k, t, m, acc, w)
				}
			}
		}
		when F == .RR && A != .Exp && A != .UShr { return #must_tail op_arith_cells(i, pc, r, d, vm, k, t, m, acc, prev) }
		return #must_tail op_arith_slow(i, pc, r, d, vm, k, t, m, acc, prev)
	}
}

op_scale :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	a := r[at_b(i, pc)]
	if u64(a) >= t {
		x, shift := i32(u32(a)), u32(at_x(i, pc))
		if shift != 0 && x & (i32(1) << (shift & 31) - 1) == 0 {
			r[ins_a(i)] = Value(t | u64(u32(x >> (shift & 31))))
			return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
		}
		z := f64(x) * as_f64(k[at_c(i, pc)], t)
		if shift != 0 {
			double_put(&r[ins_a(i)], z, t)
			return #must_tail next(i, pc, r, d, vm, k, t, m, z, prev)
		}
		put_narrow(&r[ins_a(i)], z, t)
		return #must_tail next(i, pc, r, d, vm, k, t, m, z, prev)
	}
	if intrinsics.expect(u64(a) & t == 0, false) { return #must_tail op_arith_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	z := double_at(&r[at_b(i, pc)], t) * double_at(&k[at_c(i, pc)], t)
	double_put(&r[ins_a(i)], z, t)
	return #must_tail next(i, pc, r, d, vm, k, t, m, z, prev)
}

calculate :: #force_inline proc "contextless" ($A: Arith, f, g: f64) -> f64 {
	when A == .Add { return f + g } else when A == .Sub { return f - g } else when A == .Mul { return f * g } else { return f / g }
}

arith_held :: proc($A: Arith, $F: Form, $HELD_RIGHT: bool, $BASE: Op) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
		when F == .RR { a, b := r[at_b(i, pc)], r[at_c(i, pc)] }
		when F == .RK { a, b := r[at_b(i, pc)], k[at_c(i, pc)] }
		when F == .KR { a, b := k[at_c(i, pc)], r[at_b(i, pc)] }
		when HELD_RIGHT { held, other := b, a } else { held, other := a, b }
		when F == .RR && A != .Div {
			if intrinsics.expect(both_ints(a, b, t), true) {
				x, y := i32(u32(a)), i32(u32(b))
				when A == .Add { z, o := intrinsics.overflow_add(x, y) }
				when A == .Sub { z, o := intrinsics.overflow_sub(x, y) }
				when A == .Mul {
					w := i64(x) * i64(y)
					z := i32(w)
					o := i64(z) != w || (z == 0 && x | y < 0)
				}
				if intrinsics.expect(!o, true) {
					w := Value(t | u64(u32(z)))
					r[ins_a(i)] = w
					return #must_tail next(i, pc, r, d, vm, k, t, m, acc, w)
				}
			}
		}
		if intrinsics.expect(transmute(u64)acc == u64(held) + t, true) {
			if u64(other) >= t {
				g := f64(i32(u32(other)))
				when HELD_RIGHT { z := calculate(A, g, acc) } else { z := calculate(A, acc, g) }
				double_put(&r[ins_a(i)], z, t)
				return #must_tail next(i, pc, r, d, vm, k, t, m, z, prev)
			}
			when F == .RR {
				if intrinsics.expect(u64(other) & t == 0, false) { return #must_tail op_arith_cells(i &~ 0xff | Ins(BASE), pc, r, d, vm, k, t, m, acc, prev) }
			}
			when F == .RR { at := &r[HELD_RIGHT ? at_b(i, pc) : at_c(i, pc)] } else { at := &k[at_c(i, pc)] }
			when HELD_RIGHT { z := calculate(A, double_at(at, t), acc) } else { z := calculate(A, acc, double_at(at, t)) }
			double_put(&r[ins_a(i)], z, t)
			return #must_tail next(i, pc, r, d, vm, k, t, m, z, prev)
		}
		when F != .RR {
			if u64(held) >= t && (A == .Div || u64(other) < t) {
				when HELD_RIGHT { z := calculate(A, num(other, t), f64(i32(u32(held)))) } else { z := calculate(A, f64(i32(u32(held))), num(other, t)) }
				when A == .Div {
					if u64(other) >= t {
						put_narrow(&r[ins_a(i)], z, t)
						return #must_tail next(i, pc, r, d, vm, k, t, m, z, prev)
					}
				}
				double_put(&r[ins_a(i)], z, t)
				return #must_tail next(i, pc, r, d, vm, k, t, m, z, prev)
			}
		}
		when F == .RR {
			if (u64(a) | u64(b)) & m == 0 { return #must_tail op_arith_cells(i &~ 0xff | Ins(BASE), pc, r, d, vm, k, t, m, acc, prev) }
		}
		return #must_tail arith(A, F)(i &~ 0xff | Ins(BASE), pc, r, d, vm, k, t, m, acc, prev)
	}
}


Unary :: enum u8 { Neg, Plus, BitNot, Inc, Dec }

unary :: proc "contextless" ($U: Unary) -> Op_Handler { return unary_copy(U, 0) }

@(private = "file")
unary_copy :: proc "contextless" ($U: Unary, $COPY: int) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
		a := r[at_b(i, pc)]
		when COPY == HELD {
			if intrinsics.expect(a != prev, false) { return #must_tail unary(U)(i, pc, r, d, vm, k, t, m, acc, prev) }
			a = prev
		}
		x := i32(u32(a))
		when U == .Plus {
			if u64(a) & t != 0 {
				r[ins_a(i)] = a
				return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
			}
		}
		if intrinsics.expect(u64(a) >= t, true) {
			when U == .Neg { z, o := intrinsics.overflow_sub(i32(0), x); o |= x == 0 }
			when U == .Inc { z, o := intrinsics.overflow_add(x, i32(1)) }
			when U == .Dec { z, o := intrinsics.overflow_sub(x, i32(1)) }
			when U == .BitNot { z, o := ~x, false }
			when U == .Plus { z, o := x, false }
			if intrinsics.expect(!o, true) {
				w := Value(t | u64(u32(z)))
				r[ins_a(i)] = w
				return #must_tail next(i, pc, r, d, vm, k, t, m, acc, w)
			}
		}
		when U != .BitNot {
			if u64(a) & t != 0 {
				f := u64(a) < t ? double_at(&r[at_b(i, pc)], t) : f64(x)
				when U == .Neg { f = -f }
				when U == .Inc { f += 1 }
				when U == .Dec { f -= 1 }
				double_put(&r[ins_a(i)], f, t)
				return #must_tail next(i, pc, r, d, vm, k, t, m, f, prev)
			}
		}
		return #must_tail op_unary_cells(i, pc, r, d, vm, k, t, m, acc, prev)
	}
}

op_not :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	r[ins_a(i)] = from_bool(!truthy(r[at_b(i, pc)], t, m))
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
}

compare :: #force_inline proc "contextless" ($C: Cmp, a, b: $T) -> bool {
	when C == .Lt { return a < b } else when C == .Le { return a <= b } else when C == .Gt { return a > b } else when C == .Ge { return a >= b } else when C == .Eq || C == .SEq { return a == b } else { return a != b }
}

Verdict :: enum u8 { No, Yes, Unknown }

test :: #force_inline proc "contextless" ($C: Cmp, a, b: Value, t, m: u64) -> Verdict {
	if intrinsics.expect(both_ints(a, b, t), true) { return Verdict(compare(C, i32(u32(a)), i32(u32(b)))) }
	when C < .Eq { if both_double(a, b, t) { return Verdict(compare(C, as_f64(a, t), as_f64(b, t))) } }
	if u64(a) & t != 0 && u64(b) & t != 0 { return Verdict(compare(C, num(a, t), num(b, t))) }
	when C >= .Eq {
		NEGATED :: C == .Ne || C == .SNe
		if a == b { return Verdict(!NEGATED) }
		when C == .SEq || C == .SNe {
			if (u64(a) | u64(b)) & m != 0 { return Verdict(NEGATED) }
			ka, kb := as_cell(a).kind, as_cell(b).kind
			if ka != kb || (ka != .String && ka != .BigInt) { return Verdict(NEGATED) }
		} else {
			if is_nullish(a) {
				if is_nullish(b) { return Verdict(!NEGATED) }
				return Verdict(NEGATED)
			}
			if is_nullish(b) { return Verdict(NEGATED) }
			if (u64(a) | u64(b)) & m != 0 { return .Unknown }
			ka, kb := as_cell(a).kind, as_cell(b).kind
			if ka >= .Object && kb >= .Object { return Verdict(NEGATED) }
			if ka != .String || kb != .String { return .Unknown }
		}
		if as_cell(a).flags >= STRING_ATOM_FLAG && as_cell(b).flags >= STRING_ATOM_FLAG { return Verdict(NEGATED) }
	}
	return .Unknown
}
STRING_ATOM_FLAG :: transmute(bit_set[Flag; u8])STR_ATOM

compare_value :: proc($C: Cmp) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
		v := test(C, r[at_b(i, pc)], r[at_c(i, pc)], t, m)
		if intrinsics.expect(v == .Unknown, false) { return #must_tail op_compare_cells(i, pc, r, d, vm, k, t, m, acc, prev) }
		r[ins_a(i)] = Value(6 | u64(v))
		return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
	}
}

compare_jump :: proc($C: Cmp, $NEGATE: bool, $F: Form) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
		a := r[at_a(i, pc)]
		when F == .RI {
			y := i32(at_sb(i, pc))
			taken: bool
			if intrinsics.expect(u64(a) >= t, true) {
				taken = compare(C, i32(u32(a)), y)
			} else if u64(a) & t != 0 {
				taken = compare(C, transmute(f64)(u64(a) + t), f64(y))
			} else {
				when C == .SEq || C == .SNe { taken = C == .SNe } else {
					return #must_tail op_compare_jump_slow(i, pc, r, d, vm, k, t, m, acc, prev)
				}
			}
		} else {
			when F == .RR { b := r[at_b(i, pc)] } else { b := k[at_b(i, pc)] }
			v := test(C, a, b, t, m)
			if intrinsics.expect(v == .Unknown, false) { return #must_tail op_compare_jump_cells(i, pc, r, d, vm, k, t, m, acc, prev) }
			taken := v == .Yes
		}
		if taken != NEGATE { return #must_tail next(i, pc[ins_sc(i):], r, d, vm, k, t, m, acc, prev) }
		return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
	}
}

op_jmp :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	return #must_tail next(i, pc[ins_bc(i):], r, d, vm, k, t, m, acc, prev)
}

op_post_step :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	v := r[at_b(i, pc)]
	step := i32(i8(at_x(i, pc)))
	if intrinsics.expect(u64(v) >= t, true) {
		z, o := intrinsics.overflow_add(i32(u32(v)), step)
		if intrinsics.expect(!o, true) {
			r[ins_a(i)] = v
			w := Value(t | u64(u32(z)))
			r[at_c(i, pc)] = w
			return #must_tail next(i, pc, r, d, vm, k, t, m, acc, w)
		}
	}
	if u64(v) & t == 0 { return #must_tail op_post_step_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	f := num(v, t)
	r[ins_a(i)] = v
	double_put(&r[at_c(i, pc)], f + f64(step), t)
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
}

Test :: enum u8 { True, False, Nullish, Not_Nullish, Is, Is_Not }

test_jump :: proc($T: Test) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
		v := r[at_a(i, pc)]
		when T == .True { taken := truthy(v, t, m) }
		when T == .False { taken := !truthy(v, t, m) }
		when T == .Nullish { taken := is_nullish(v) }
		when T == .Not_Nullish { taken := !is_nullish(v) }
		when T == .Is { taken := v == Value(ins_x(i)) }
		when T == .Is_Not { taken := v != Value(ins_x(i)) }
		if taken { return #must_tail next(i, pc[ins_bc(i):], r, d, vm, k, t, m, acc, prev) }
		return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
	}
}

type_code :: #force_inline proc "contextless" (v: Value, t, m: u64) -> Type_Code {
	if u64(v) & t != 0 { return .Number }
	if u64(v) & m == 0 {
		c := as_cell(v)
		if c.kind >= .Object { return .Callable in c.flags ? .Function : .Object }
		return c.kind == .String ? .String : c.kind == .Symbol ? .Symbol : .BigInt
	}
	return v == UNDEFINED ? .Undefined : v == NULL ? .Object : .Boolean
}

typeof_jump :: proc($NEGATE: bool) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
		if (u64(type_code(r[at_a(i, pc)], t, m)) == ins_b(i)) != NEGATE { return #must_tail next(i, pc[ins_sc(i):], r, d, vm, k, t, m, acc, prev) }
		return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
	}
}

op_return :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	ret := ([^]Ins)(uintptr(r[F_RET]))
	v := r[ins_a(i)]
	site := ret[-1]
	caller := ([^]Value)(uintptr(r[F_BASE]))
	caller[ins_a(site)] = v
	return #must_tail next(i, ret[1:], caller, d, vm, ([^]Value)(uintptr(caller[-1])), t, m, acc, prev)
}

op_return_undef :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	ret := ([^]Ins)(uintptr(r[F_RET]))
	site := ret[-1]
	caller := ([^]Value)(uintptr(r[F_BASE]))
	caller[ins_a(site)] = UNDEFINED
	return #must_tail next(i, ret[1:], caller, d, vm, ([^]Value)(uintptr(caller[-1])), t, m, acc, prev)
}

op_throw :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	vm.exception = r[ins_a(i)]
	sync(vm, pc, r)
	return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_catch :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	r[ins_a(i)] = vm.exception
	vm.exception = EMPTY
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_new_result :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	v := r[ins_a(i)]
	if u64(v) & m != 0 || as_cell(v).kind < .Object { r[ins_a(i)] = r[ins_b(i) + THIS_SLOT] }
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
}

register_core_ops :: proc(d: Dispatch) {
	register_image_ops(d)
	d[Op.Nop] = op_nop
	d[Op.Mov] = move(0)
	d[Op.LoadK] = load_k(0)
	d[Op.LoadInt] = load_int(0)
	d[Op.LoadPrim] = op_load_prim
	d[Op.LoadCallee] = op_load_callee
	d[Op.ThisSloppy] = op_this_sloppy
	d[Op.NewBox] = op_new_box
	d[Op.GetBox] = op_get_box
	d[Op.SetBox] = store_box(false, true, 0)
	d[Op.GetUp] = op_get_up
	d[Op.SetUp] = store_box(true, true, 0)
	d[Op.GetUpVal] = op_get_up_val
	d[Op.CheckTDZ] = op_check_tdz
	d[Op.GetGlobal] = op_get_global
	d[Op.GetGlobalConst] = op_get_global_const
	d[Op.AddL] = arith_held(.Add, .RR, false, .Add)
	d[Op.SubL] = arith_held(.Sub, .RR, false, .Sub)
	d[Op.MulL] = arith_held(.Mul, .RR, false, .Mul)
	d[Op.DivL] = arith_held(.Div, .RR, false, .Div)
	d[Op.AddR] = arith_held(.Add, .RR, true, .Add)
	d[Op.SubR] = arith_held(.Sub, .RR, true, .Sub)
	d[Op.MulR] = arith_held(.Mul, .RR, true, .Mul)
	d[Op.DivR] = arith_held(.Div, .RR, true, .Div)
	d[Op.AddLK] = arith_held(.Add, .RK, false, .AddK)
	d[Op.SubLK] = arith_held(.Sub, .RK, false, .SubK)
	d[Op.MulLK] = arith_held(.Mul, .RK, false, .MulK)
	d[Op.DivLK] = arith_held(.Div, .RK, false, .DivK)
	d[Op.KSubR] = arith_held(.Sub, .KR, true, .KSub)
	d[Op.KDivR] = arith_held(.Div, .KR, true, .KDiv)
	d[Op.GetGlobalBox] = op_get_global_box
	d[Op.SetGlobal] = op_set_global
	d[Op.SetGlobalBox] = op_set_global_box
	d[Op.Add] = arith(.Add, .RR)
	d[Op.AddI] = arith(.Add, .RI)
	d[Op.AddK] = arith(.Add, .RK)
	d[Op.Sub] = arith(.Sub, .RR)
	d[Op.SubI] = arith(.Sub, .RI)
	d[Op.SubK] = arith(.Sub, .RK)
	d[Op.Mul] = arith(.Mul, .RR)
	d[Op.MulI] = arith(.Mul, .RI)
	d[Op.MulK] = arith(.Mul, .RK)
	d[Op.Div] = arith(.Div, .RR)
	d[Op.ScaleK] = op_scale
	d[Op.DivK] = arith(.Div, .RK)
	d[Op.Mod] = arith(.Mod, .RR)
	d[Op.ModI] = arith(.Mod, .RI)
	d[Op.ModK] = arith(.Mod, .RK)
	d[Op.Exp] = arith(.Exp, .RR)
	d[Op.BitAnd] = arith(.BitAnd, .RR)
	d[Op.BitAndI] = arith(.BitAnd, .RI)
	d[Op.BitAndK] = arith(.BitAnd, .RK)
	d[Op.BitOr] = arith(.BitOr, .RR)
	d[Op.BitOrI] = arith(.BitOr, .RI)
	d[Op.BitXor] = arith(.BitXor, .RR)
	d[Op.BitXorI] = arith(.BitXor, .RI)
	d[Op.Shl] = arith(.Shl, .RR)
	d[Op.ShlI] = arith(.Shl, .RI)
	d[Op.Shr] = arith(.Shr, .RR)
	d[Op.ShrI] = arith(.Shr, .RI)
	d[Op.UShr] = arith(.UShr, .RR)
	d[Op.UShrI] = arith(.UShr, .RI)
	d[Op.KSub] = arith(.Sub, .KR)
	d[Op.KDiv] = arith(.Div, .KR)
	d[Op.Neg] = unary(.Neg)
	d[Op.Plus] = unary(.Plus)
	d[Op.BitNot] = unary(.BitNot)
	d[Op.Inc] = unary(.Inc)
	d[Op.Dec] = unary(.Dec)
	d[Op.PostStep] = op_post_step
	d[Op.ToKey] = slow(op_to_key, 0)
	d[Op.ToStr] = op_to_str
	d[Op.Concat] = slow(op_concat, 0)
	d[Op.Not] = op_not
	d[Op.Lt] = compare_value(.Lt)
	d[Op.JLt] = compare_jump(.Lt, false, .RR)
	d[Op.Le] = compare_value(.Le)
	d[Op.JLe] = compare_jump(.Le, false, .RR)
	d[Op.Gt] = compare_value(.Gt)
	d[Op.JGt] = compare_jump(.Gt, false, .RR)
	d[Op.Ge] = compare_value(.Ge)
	d[Op.JGe] = compare_jump(.Ge, false, .RR)
	d[Op.Eq] = compare_value(.Eq)
	d[Op.JEq] = compare_jump(.Eq, false, .RR)
	d[Op.Ne] = compare_value(.Ne)
	d[Op.JNe] = compare_jump(.Ne, false, .RR)
	d[Op.SEq] = compare_value(.SEq)
	d[Op.JSEq] = compare_jump(.SEq, false, .RR)
	d[Op.SNe] = compare_value(.SNe)
	d[Op.JSNe] = compare_jump(.SNe, false, .RR)
	d[Op.JNLt] = compare_jump(.Lt, true, .RR)
	d[Op.JLtI] = compare_jump(.Lt, false, .RI)
	d[Op.JNLtI] = compare_jump(.Lt, true, .RI)
	d[Op.JLtK] = compare_jump(.Lt, false, .RK)
	d[Op.JNLtK] = compare_jump(.Lt, true, .RK)
	d[Op.JNLe] = compare_jump(.Le, true, .RR)
	d[Op.JLeI] = compare_jump(.Le, false, .RI)
	d[Op.JNLeI] = compare_jump(.Le, true, .RI)
	d[Op.JLeK] = compare_jump(.Le, false, .RK)
	d[Op.JNLeK] = compare_jump(.Le, true, .RK)
	d[Op.JNGt] = compare_jump(.Gt, true, .RR)
	d[Op.JGtI] = compare_jump(.Gt, false, .RI)
	d[Op.JNGtI] = compare_jump(.Gt, true, .RI)
	d[Op.JGtK] = compare_jump(.Gt, false, .RK)
	d[Op.JNGtK] = compare_jump(.Gt, true, .RK)
	d[Op.JNGe] = compare_jump(.Ge, true, .RR)
	d[Op.JGeI] = compare_jump(.Ge, false, .RI)
	d[Op.JNGeI] = compare_jump(.Ge, true, .RI)
	d[Op.JGeK] = compare_jump(.Ge, false, .RK)
	d[Op.JNGeK] = compare_jump(.Ge, true, .RK)
	d[Op.JSEqI] = compare_jump(.SEq, false, .RI)
	d[Op.JSEqK] = compare_jump(.SEq, false, .RK)
	d[Op.JSNeI] = compare_jump(.SNe, false, .RI)
	d[Op.JSNeK] = compare_jump(.SNe, false, .RK)
	d[Op.Jmp] = op_jmp
	d[Op.JTrue] = test_jump(.True)
	d[Op.JFalse] = test_jump(.False)
	d[Op.JNullish] = test_jump(.Nullish)
	d[Op.JNotNullish] = test_jump(.Not_Nullish)
	d[Op.JIs] = test_jump(.Is)
	d[Op.JIsNot] = test_jump(.Is_Not)
	d[Op.JTypeof] = typeof_jump(false)
	d[Op.JNTypeof] = typeof_jump(true)
	d[Op.GetProp] = op_get_prop_slow
	d[Op.GetPropInline] = get_prop_inline(0)
	d[Op.GetPropOOL] = op_get_prop_ool
	d[Op.GetPropProto] = op_get_prop_proto
	d[Op.GetPropPrim] = op_get_prop_prim
	d[Op.GetPropPoly] = op_get_prop_poly
	d[Op.GetPropGetter] = op_get_prop_getter
	d[Op.SetPropSetter] = op_set_prop_setter
	d[Op.Resume] = op_resume
	register_fused_ops(d)
	d[Op.GetPropMega] = op_get_prop_mega
	d[Op.GetLength] = op_get_length
	d[Op.SetProp] = op_set_prop_slow
	d[Op.SetPropInline] = op_set_prop_inline
	d[Op.SetPropOOL] = op_set_prop_ool
	d[Op.SetPropAdd] = op_set_prop_add
	d[Op.SetPropPoly] = op_set_prop_poly
	d[Op.DefField] = op_def_field
	d[Op.GetElem] = get_elem(0)
	d[Op.GetElemI] = op_get_elem_i
	d[Op.SetElem] = set_elem(false)
	d[Op.SetElemI] = set_elem(true)
	register_typed_ops(d)
	d[Op.NewObject] = op_new_object
	d[Op.NewObjectLit] = op_new_object_lit
	d[Op.NewArray] = op_new_array
	d[Op.NewArrayK] = op_new_array_k
	d[Op.ArrayPush] = op_array_push
	d[Op.Closure] = op_closure
	d[Op.Call] = op_call(false, false)
	d[Op.CallThis] = op_call(true, false)
	d[Op.CallSpread] = op_call_slow
	d[Op.CallEval] = op_call_eval
	d[Op.New] = op_new
	d[Op.NewSpread] = op_new_slow
	d[Op.SuperCall] = op_super_call
	d[Op.SuperForward] = op_super_forward
	d[Op.SuperCallSpread] = op_new_slow
	d[Op.NewResult] = op_new_result
	d[Op.SuperCtor] = op_super_ctor
	d[Op.NewTarget] = op_new_target
	d[Op.CtorReturn] = op_ctor_return
	d[Op.Return] = op_return
	d[Op.ReturnUndef] = op_return_undef
	d[Op.Throw] = op_throw
	d[Op.Catch] = op_catch
	d[Op.Exit] = op_exit
}

@(private = "file")
copy_handlers :: proc(d: Dispatch, $COPY: int) {
	at :: 256 * COPY
	d[at + int(Op.Mov)] = move(COPY)
	d[at + int(Op.LoadK)] = load_k(COPY)
	d[at + int(Op.LoadInt)] = load_int(COPY)
	d[at + int(Op.Add)] = arith_copy(.Add, .RR, COPY)
	d[at + int(Op.Sub)] = arith_copy(.Sub, .RR, COPY)
	d[at + int(Op.Mul)] = arith_copy(.Mul, .RR, COPY)
	d[at + int(Op.AddI)] = arith_copy(.Add, .RI, COPY)
	d[at + int(Op.SubI)] = arith_copy(.Sub, .RI, COPY)
	d[at + int(Op.BitAndI)] = arith_copy(.BitAnd, .RI, COPY)
	d[at + int(Op.GetElem)] = get_elem(COPY)
}

register_copies :: proc(d: Dispatch) {
	when COPIES > 1 {
		for i in 256 ..< HANDLERS { d[i] = d[i & 255] }
		copy_handlers(d, 1)
		copy_handlers(d, 2)
		copy_handlers(d, 3)
		held :: 256 * HELD
		d[held + int(Op.Inc)] = unary_copy(.Inc, HELD)
		d[held + int(Op.Dec)] = unary_copy(.Dec, HELD)
		d[held + int(Op.BitOrI)] = arith_copy(.BitOr, .RI, HELD)
		d[held + int(Op.BitXorI)] = arith_copy(.BitXor, .RI, HELD)
		d[held + int(Op.ShlI)] = arith_copy(.Shl, .RI, HELD)
		d[held + int(Op.ShrI)] = arith_copy(.Shr, .RI, HELD)
		d[held + int(Op.UShrI)] = arith_copy(.UShr, .RI, HELD)
		d[held + int(Op.SetUp)] = store_box(true, true, HELD)
		d[held + int(Op.SetBox)] = store_box(false, true, HELD)
		d[held + int(Op.GetPropInline)] = get_prop_inline(HELD)
	}
}
