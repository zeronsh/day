package day

import "base:intrinsics"

fuse_pairs :: proc(code: []Ins) {
	for at := 0; at + 1 < len(code); at += 1 + op_words(ins_op(code[at])) {
		i, n := code[at], code[at + 1]
		fused := Op.Nop
		#partial switch ins_op(i) {
		case .Mov:
			#partial switch ins_op(n) {
			case .Call: fused = .MovCall
			case .CallThis: fused = .MovCallThis
			case .GetProp: if ins_b(n) == ins_a(i) { fused = .MovGetProp }
			}
		case .Inc:
			if ins_a(n) != ins_a(i) { continue }
			#partial switch ins_op(n) {
			case .JLt: fused = .IncJLt
			case .JLe: fused = .IncJLe
			case .JLtI: fused = .IncJLtI
			case .JLeI: fused = .IncJLeI
			case .JLtK: fused = .IncJLtK
			case .JLeK: fused = .IncJLeK
			}
			if fused == .IncJLt || fused == .IncJLe { if ins_b(n) == ins_a(i) { fused = .Nop } }
		}
		if fused != .Nop { code[at] = i &~ 0xff | Ins(fused) }
	}
}

op_mov_get_prop :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	v := r[ins_b(i)]
	r[ins_a(i)] = v
	n := pc[0]
	if intrinsics.expect(Op(u8(n)) == .GetPropProto && u64(v) & m == 0, true) {
		ic := u64(pc[1])
		if intrinsics.expect(as_cell(v).shape == u32(ic) && vm.proto_epoch == u32(ic >> 32), true) {
			r[ins_a(n)] = (^Value)(uintptr(pc[2]))^
			return #must_tail next(i, pc[3:], r, d, vm, k, t, m, acc)
		}
	}
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc)
}

inc_jump :: proc($C: Cmp, $F: Form) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
		a := r[ins_b(i)]
		n := pc[0]
		when F == .RR { b := r[ins_b(n)]; ints := u64(a) & u64(b) >= t }
		when F == .RK { b := k[ins_b(n)]; ints := u64(a) & u64(b) >= t }
		when F == .RI { b := ins_sb(n); ints := u64(a) >= t }
		z, o := intrinsics.overflow_add(i32(u32(a)), i32(1))
		if intrinsics.expect(!ints || o, false) { return #must_tail d[u8(Op.Inc)](i &~ 0xff | Ins(Op.Inc), pc, r, d, vm, k, t, m, acc) }
		r[ins_a(i)] = Value(t | u64(u32(z)))
		if compare(C, z, i32(u32(b))) { return #must_tail next(i, pc[1 + ins_sc(n):], r, d, vm, k, t, m, acc) }
		return #must_tail next(i, pc[1:], r, d, vm, k, t, m, acc)
	}
}

register_fused_ops :: proc(d: ^[256]Op_Handler) {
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
