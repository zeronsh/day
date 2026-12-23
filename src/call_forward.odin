package day

import "base:intrinsics"

FORWARD_ARGS_MAX :: 1 << 12

@(private = "file")
Forwarded :: struct { args: [^]Value, n: uintptr }

@(private = "file")
forwarded_list :: #force_inline proc "contextless" (vm: ^VM, v: Value, m: u64) -> (list: Forwarded, ok: bool) {
	if v == UNDEFINED || v == NULL { return {}, true }
	if u64(v) & m != 0 { return }
	o := as_object(v)
	if o.kind < .Object || .Slow_Elements in o.flags { return }
	n := elem_hdr(o).len
	#partial switch o.kind {
	case .Array:
	case .Arguments:
		if !arguments_untouched(vm, o) || slot_ptr(o, ARGS_LENGTH)^ != from_int(i32(n)) { return }
	case: return
	}
	if n > FORWARD_ARGS_MAX { return }
	return {o.bf, uintptr(n)}, true
}

@(private = "file")
forward :: proc($SPREAD: bool) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
		site := r[ins_b(i) + THIS_SLOT:]
		argc := uintptr(ins_c(i))
		target := site[0]
		when SPREAD { native :: op_apply_native } else { native :: op_call_native }
		if u64(target) & m != 0 { return #must_tail native(i, pc, r, d, vm, k, t, m, acc) }
		this := argc > 0 ? site[1] : UNDEFINED
		when SPREAD {
			passed := argc > 1 ? site[2] : UNDEFINED
			list, simple := Forwarded{n = uintptr(vm.argc)}, true
			if passed == EMPTY { list.args = kept_arguments(frame_code(r), r, list.n) } else { list, simple = forwarded_list(vm, passed, m) }
			if !simple { return #must_tail native(i, pc, r, d, vm, k, t, m, acc) }
		} else {
			list := Forwarded{site[2:], argc - uintptr(argc > 0)}
		}
		fn := (^Function)(uintptr(target))
		if !header_is(header(fn), .Function) { return #must_tail (SPREAD ? op_apply_native : op_forward_native)(i, pc, r, d, vm, k, t, m, acc) }
		code := fn.code
		if uintptr(r) + 8 * (uintptr(frame_code(r).nregs) + list.n) > uintptr(shared_load(&vm.stack_limit)) { return #must_tail native(i, pc, r, d, vm, k, t, m, acc) }
		callee_k := code.k
		f := forward_frame(r, pc, target, callee_k)
		f[0] = this
		for j: uintptr = 0; intrinsics.expect(j < list.n, true); j += 1 {
			v := list.args[j]
			when SPREAD { if v == EMPTY { return #must_tail native(i, pc, r, d, vm, k, t, m, acc) } }
			f[1 + j] = v
		}
		for j := list.n; j < uintptr(code.nparams); j += 1 { f[1 + j] = UNDEFINED }
		vm.argc = int(list.n)
		return #must_tail next(i, code.start, f, d, vm, callee_k, t, m, acc)
	}
}

@(private = "file")
op_apply_native :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	site := r[ins_b(i) + THIS_SLOT:]
	if ins_c(i) == 2 && site[2] == EMPTY {
		sync(vm, pc, r)
		site[2] = UNDEFINED
		apply_kept(vm, r, site)
	}
	return #must_tail op_call_native(i, pc, r, d, vm, k, t, m, acc)
}

@(private = "file")
op_forward_native :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	site := r[ins_b(i) + THIS_SLOT:]
	argc := int(ins_c(i))
	fn := (^Native_Function)(uintptr(site[0]))
	if fn.kind != .Native_Function || argc == 0 { return #must_tail op_call_native(i, pc, r, d, vm, k, t, m, 0) }
	vm.pc, vm.base, vm.top = pc, r, site[1 + argc:]
	vm.callee = fn
	v, ok := fn.call(vm, site[1], site[2:], argc - 1)
	if intrinsics.expect(!ok, false) { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0) }
	r[ins_a(i)] = v
	return #must_tail next(i, pc[1:], r, d, vm, k, t, m, 0)
}

op_call_bound :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	site := r[ins_b(i) + THIS_SLOT:]
	bound := (^Bound_Function)(uintptr(site[F_CALLEE]))
	argc, given := uintptr(ins_c(i)), uintptr(bound.n_args)
	fn := (^Function)(bound.target)
	if fn.kind == .Native_Function && given == 0 {
		site[F_CALLEE], site[0] = from_cell(fn), bound.this
		return #must_tail op_call_other(i, pc, r, d, vm, k, t, m, acc)
	}
	if fn.kind != .Function || .Class_Ctor in fn.flags || given > FORWARD_ARGS_MAX { return #must_tail op_call_slow(i, pc, r, d, vm, k, t, m, acc) }
	code := fn.code
	n := argc + given
	if uintptr(r) + 8 * (uintptr(frame_code(r).nregs) + n) > uintptr(shared_load(&vm.stack_limit)) { return #must_tail op_call_slow(i, pc, r, d, vm, k, t, m, acc) }
	callee_k := code.k
	f := forward_frame(r, pc, from_cell(fn), callee_k)
	f[0] = bound.this
	first := bound_args(bound)
	for j: uintptr = 0; intrinsics.expect(j < given, false); j += 1 { f[1 + j] = first[j] }
	for j: uintptr = 0; intrinsics.expect(j < argc, true); j += 1 { f[1 + given + j] = site[1 + j] }
	for j := n; j < uintptr(code.nparams); j += 1 { f[1 + j] = UNDEFINED }
	vm.argc = int(n)
	return #must_tail next(i, code.start, f, d, vm, callee_k, t, m, acc)
}

op_pass_arguments :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	kept := r[ins_b(i)]
	site := r[ins_a(i) - FRAME_SLOTS - 1:]
	apply, target, this := site[0], site[THIS_SLOT], site[FRAME_SLOTS]
	if u64(kept) < t || u64(apply) & m != 0 || as_cell(apply).kind != .Native_Function || (^Native_Function)(uintptr(apply)).intrinsic != .Fn_Apply { return #must_tail op_create_args_slow(i, pc, r, d, vm, k, t, m, acc) }
	n := uintptr(u32(kept))
	vm.argc = int(n)
	caller := frame_code(r)
	if u64(target) & m != 0 || !header_is(header(as_cell(target)), .Function) || uintptr(r) + 8 * (uintptr(caller.nregs) + n) > uintptr(shared_load(&vm.stack_limit)) {
		r[ins_a(i)] = EMPTY
		return #must_tail next(i, pc, r, d, vm, k, t, m, acc)
	}
	code := (^Function)(uintptr(target)).code
	callee_k := code.k
	from := kept_arguments(caller, r, n)
	f := forward_frame(r, pc[1:], target, callee_k)
	f[0] = this
	for j: uintptr = 0; intrinsics.expect(j < n, true); j += 1 { f[1 + j] = intrinsics.volatile_load(&from[j]) }
	for j := n; intrinsics.expect(j < uintptr(code.nparams), false); j += 1 { intrinsics.volatile_store(&f[1 + j], UNDEFINED) }
	if Op(u8(code.start[0])) == .ThisSloppy && u64(this) & m == 0 && as_cell(this).kind >= .Object { return #must_tail next(i, code.start[1:], f, d, vm, callee_k, t, m, acc) }
	return #must_tail next(i, code.start, f, d, vm, callee_k, t, m, acc)
}

forward_intrinsics :: proc(h: ^[Intrinsic]Op_Handler) {
	h[.Fn_Call] = forward(false)
	h[.Fn_Apply] = forward(true)
}
