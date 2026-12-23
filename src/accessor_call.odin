package day

import "base:intrinsics"

RESUME_SLOTS :: 7

accessor_at :: #force_inline proc "contextless" (o: ^Object, ic: u64) -> ^Accessor {
	slot := ic >> 32 == 0 ? at_offset(o, int(i32(u32(ic)))) : (^Value)(uintptr(ic))
	return (^Accessor)(uintptr(slot^))
}

link_frame :: #force_inline proc "contextless" (r: [^]Value, above: uintptr, site: Ins, pc: [^]Ins, callee: Value, callee_k: [^]Value) -> [^]Value {
	s := r[above:]
	s[0] = Value(site)
	s[1] = Value(uintptr(pc))
	s[2] = Value(Op.Resume)
	s[3] = callee
	s[4] = Value(uintptr(&s[1]))
	s[5] = Value(uintptr(r))
	s[6] = Value(uintptr(callee_k))
	return s[RESUME_SLOTS:]
}

forward_frame :: #force_inline proc "contextless" (r: [^]Value, pc: [^]Ins, callee: Value, callee_k: [^]Value) -> [^]Value {
	f := r[uintptr(frame_code(r).nregs) + THIS_SLOT:]
	f[F_CALLEE] = callee
	f[F_RET] = Value(uintptr(pc))
	f[F_BASE] = Value(uintptr(r))
	f[-1] = Value(uintptr(callee_k))
	return f
}

resume_frame :: #force_inline proc "contextless" (r: [^]Value, result: Ins, pc: [^]Ins, callee: Value, callee_k: [^]Value) -> [^]Value {
	return link_frame(r, uintptr(frame_code(r).nregs), result, pc, callee, callee_k)
}

resolve_return :: #force_inline proc "contextless" (vm: ^VM, pc: [^]Ins) -> [^]Ins {
	if uintptr(pc) - uintptr(raw_data(vm.stack)) >= STACK_SLOTS * size_of(Value) { return pc }
	return ([^]Ins)(uintptr(pc[0]))
}

op_resume :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	return #must_tail next(i, ([^]Ins)(uintptr(pc[-2])), r, d, vm, k, t, m, acc)
}

op_get_prop_getter :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	v := r[ins_b(i)]
	if intrinsics.expect(u64(v) & m != 0, false) { return #must_tail op_get_prop_mega_miss(i, pc, r, d, vm, k, t, m, acc) }
	o := as_object(v)
	ic := u64(pc[0])
	if intrinsics.expect(o.shape != u32(ic) || vm.proto_epoch != u32(ic >> 32), false) { return #must_tail op_get_prop_mega_miss(i, pc, r, d, vm, k, t, m, acc) }
	getter := accessor_at(o, u64(pc[1])).get
	if u64(getter) & m != 0 { return #must_tail op_get_prop_slow(i, pc, r, d, vm, k, t, m, acc) }
	fn := (^Function)(uintptr(getter))
	if !header_is(header(fn), .Function) { return #must_tail op_native_getter(i, pc, r, d, vm, k, t, m, acc) }
	code := fn.code
	if code.nparams != 0 || uintptr(r[frame_code(r).nregs:]) > uintptr(shared_load(&vm.stack_limit)) { return #must_tail op_get_prop_slow(i, pc, r, d, vm, k, t, m, acc) }
	callee_k := code.k
	f := resume_frame(r, i & 0xffff_0000, pc[2:], getter, callee_k)
	f[0] = v
	vm.argc = 0
	return #must_tail next(i, code.start, f, d, vm, callee_k, t, m, acc)
}

op_native_getter :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	v := r[ins_b(i)]
	fn := (^Native_Function)(uintptr(accessor_at(as_object(v), u64(pc[1])).get))
	if fn.kind != .Native_Function { return #must_tail op_get_prop_slow(i, pc, r, d, vm, k, t, m, 0) }
	sync(vm, pc, r)
	vm.callee = fn
	res, ok := fn.call(vm, v, vm.top, 0)
	if intrinsics.expect(!ok, false) { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0) }
	r[ins_a(i)] = res
	return #must_tail next(i, pc[2:], r, d, vm, k, t, m, 0)
}

op_set_prop_setter :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	v := r[ins_a(i)]
	if intrinsics.expect(u64(v) & m != 0, false) { return #must_tail op_set_prop_slow(i, pc, r, d, vm, k, t, m, acc) }
	o := as_object(v)
	ic := u64(pc[0])
	if intrinsics.expect(o.shape != u32(ic) || vm.proto_epoch != u32(ic >> 32), false) { return #must_tail op_set_prop_slow(i, pc, r, d, vm, k, t, m, acc) }
	setter := accessor_at(o, u64(pc[1])).set
	if u64(setter) & m != 0 { return #must_tail op_set_prop_slow(i, pc, r, d, vm, k, t, m, acc) }
	fn := (^Function)(uintptr(setter))
	if !header_is(header(fn), .Function) { return #must_tail op_set_prop_slow(i, pc, r, d, vm, k, t, m, acc) }
	code := fn.code
	if code.nparams > 1 || uintptr(r[frame_code(r).nregs:]) > uintptr(shared_load(&vm.stack_limit)) { return #must_tail op_set_prop_slow(i, pc, r, d, vm, k, t, m, acc) }
	callee_k := code.k
	x := r[ins_b(i)]
	f := resume_frame(r, Ins(frame_code(r).nregs & 0xffff) << 16, pc[2:], setter, callee_k)
	f[0] = v
	f[1] = x
	vm.argc = 1
	return #must_tail next(i, code.start, f, d, vm, callee_k, t, m, acc)
}
