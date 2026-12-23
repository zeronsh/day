package day

import "base:intrinsics"

fused_op :: proc "contextless" (code: []Ins, at: int, op: Op) -> Op {
	if at + 1 >= len(code) { return op }
	i, n := code[at], code[at + 1]
	#partial switch op {
	case .Mov:
		#partial switch ins_op(n) {
		case .Call: return .MovCall
		case .CallThis: return .MovCallThis
		case .GetProp: if ins_b(n) == ins_a(i) { return .MovGetProp }
		}
	case .Mul:
		#partial switch ins_op(n) {
		case .AddL: if ins_b(n) == ins_a(i) && ins_c(n) != ins_a(i) { return .MulAdd }
		case .AddR: if ins_c(n) == ins_a(i) && ins_b(n) != ins_a(i) { return .MulAdd }
		}
	case .Inc:
		if ins_op(n) == .GetLength && at + 4 < len(code) {
			j := code[at + 4]
			if ins_op(j) == .JLt && ins_a(j) == ins_a(i) && ins_b(j) == ins_a(n) && ins_a(n) != ins_a(i) && ins_b(n) != ins_a(i) { return .IncLengthJLt }
			break
		}
		if ins_a(n) != ins_a(i) { break }
		#partial switch ins_op(n) {
		case .JLt: if ins_b(n) != ins_a(i) { return .IncJLt }
		case .JLe: if ins_b(n) != ins_a(i) { return .IncJLe }
		case .JLtI: return .IncJLtI
		case .JLeI: return .IncJLeI
		case .JLtK: return .IncJLtK
		case .JLeK: return .IncJLeK
		}
	}
	return op
}

@(private = "file")
holds :: proc(op: Op) -> bool {
	#partial switch op { case .Inc, .Dec, .AddI, .SubI, .BitAndI ..= .UShrI, .SetUp, .SetBox, .GetProp: return true }
	return false
}

fuse_pairs :: proc(code: []Ins) {
	sites: [Op]u8
	last := -1
	for at := 0; at < len(code); at += 1 + op_words(ins_op(code[at])) {
		op := fused_op(code, at, ins_op(code[at]))
		code[at] = code[at] &~ 0xff | Ins(op)
		when COPIES > 1 {
			if holds(op) && ins_x(code[at]) == 0 && int(ins_b(code[at])) == last {
				code[at] |= Ins(HELD) << 8
			} else if copied(op) {
				copy := sites[op] % COPIES
				if copy == HELD && holds(op) { sites[op] += 1; copy = 3 }
				code[at] |= Ins(copy) << 8
				sites[op] += 1
			}
			last = -1
			#partial switch op {
			case .Mov, .GetBox, .GetUp, .GetUpVal, .GetGlobal, .GetProp, .GetElem, .Add ..= .UShr, .AddI ..= .UShrI, .Inc, .Dec, .AddL ..= .DivR, .MovGetProp: last = int(ins_a(code[at]))
			case .PostStep: last = int(ins_c(code[at]))
			}
		}
	}
}

op_mov_get_prop :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	v := r[at_b(i, pc)]
	r[ins_a(i)] = v
	n := pc[0]
	if intrinsics.expect(Op(u8(n)) == .GetPropProto && u64(v) & m == 0, true) {
		ic := u64(pc[1])
		if intrinsics.expect(as_cell(v).shape == u32(ic) && vm.proto_epoch == u32(ic >> 32), true) {
			w := (^Value)(uintptr(pc[2]))^
			r[ins_a(n)] = w
			return #must_tail next(i, pc[3:], r, d, vm, k, t, m, acc, w)
		}
	}
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, v)
}

inc_jump :: proc($C: Cmp, $F: Form) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
		a := r[at_b(i, pc)]
		n := pc[0]
		when F == .RR { b := r[at_b(n, pc[1:])]; ints := both_ints(a, b, t) }
		when F == .RK { b := k[at_b(n, pc[1:])]; ints := both_ints(a, b, t) }
		when F == .RI { b := at_sb(n, pc[1:]); ints := u64(a) >= t }
		z, o := intrinsics.overflow_add(i32(u32(a)), i32(1))
		if intrinsics.expect(!ints || o, false) { return #must_tail unary(.Inc)(i &~ 0xff | Ins(Op.Inc), pc, r, d, vm, k, t, m, acc, prev) }
		r[ins_a(i)] = Value(t | u64(u32(z)))
		if compare(C, z, i32(u32(b))) { return #must_tail next(i, pc[1 + at_sc(n, pc[1:]):], r, d, vm, k, t, m, acc, prev) }
		return #must_tail next(i, pc[1:], r, d, vm, k, t, m, acc, prev)
	}
}

op_inc_length_jump :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	a := r[at_b(i, pc)]
	n := pc[0]
	v := r[at_b(n, pc[1:])]
	z, o := intrinsics.overflow_add(i32(u32(a)), i32(1))
	if intrinsics.expect(u64(a) < t || o || u64(v) & m != 0, false) { return #must_tail op_unfuse(i, pc, r, d, vm, k, t, m, acc, prev) }
	kind := as_cell(v).kind
	length: u32
	if intrinsics.expect(kind == .Array, true) {
		length = elem_hdr(as_object(v)).len
	} else if kind == .String {
		length = as_string(v).len
	} else { return #must_tail op_unfuse(i, pc, r, d, vm, k, t, m, acc, prev) }
	if intrinsics.expect(i32(length) < 0, false) { return #must_tail op_unfuse(i, pc, r, d, vm, k, t, m, acc, prev) }
	r[ins_a(i)] = Value(t | u64(u32(z)))
	r[ins_a(n)] = Value(t | u64(length))
	if z < i32(length) { return #must_tail next(i, pc[4 + at_sc(pc[3], pc[4:]):], r, d, vm, k, t, m, acc, prev) }
	return #must_tail next(i, pc[4:], r, d, vm, k, t, m, acc, prev)
}

op_mul_add :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	a, b := r[at_b(i, pc)], r[at_c(i, pc)]
	if intrinsics.expect(!both_double(a, b, t), false) { return #must_tail op_unfuse(i, pc, r, d, vm, k, t, m, acc, prev) }
	p := double_at(&r[at_b(i, pc)], t) * double_at(&r[at_c(i, pc)], t)
	double_put(&r[ins_a(i)], p, t)
	n := pc[0]
	c := r[at_b(n, pc[1:]) ~ at_c(n, pc[1:]) ~ ins_a(i)]
	if intrinsics.expect(u64(c) + t >= t + t, false) { return #must_tail next(i, pc, r, d, vm, k, t, m, p, prev) }
	z := double_at(&r[at_b(n, pc[1:]) ~ at_c(n, pc[1:]) ~ ins_a(i)], t) + p
	double_put(&r[ins_a(n)], z, t)
	return #must_tail next(i, pc[1:], r, d, vm, k, t, m, z, prev)
}

FUSED_MISSES :: 32

op_unfuse :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	plain := ins_op(i) == .MulAdd ? Op.Mul : Op.Inc
	missed := ins_x(i) + 1
	pc[-1] = missed < FUSED_MISSES ? i &~ 0xff00 | Ins(missed) << 8 : i &~ 0xffff | Ins(plain)
	if plain == .Mul { return #must_tail arith(.Mul, .RR)(i &~ 0xffff | Ins(plain), pc, r, d, vm, k, t, m, acc, prev) }
	return #must_tail unary(.Inc)(i &~ 0xffff | Ins(plain), pc, r, d, vm, k, t, m, acc, prev)
}

register_fused_ops :: proc(d: Dispatch) {
	d[Op.IncLengthJLt] = op_inc_length_jump
	d[Op.MulAdd] = op_mul_add
	d[Op.MovGetProp] = op_mov_get_prop
	d[Op.MovCall] = op_call(false, true)
	d[Op.MovCallThis] = op_call(true, true)
	d[Op.IncJLt] = inc_jump(.Lt, .RR)
	d[Op.IncJLe] = inc_jump(.Le, .RR)
	d[Op.IncJLtI] = inc_jump(.Lt, .RI)
	d[Op.IncJLeI] = inc_jump(.Le, .RI)
	d[Op.IncJLtK] = inc_jump(.Lt, .RK)
	d[Op.IncJLeK] = inc_jump(.Le, .RK)
}
