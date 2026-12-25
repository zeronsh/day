package day

import "base:intrinsics"

@(rodata) resume_code := [4]Ins{Ins(Op.Nop), Ins(Op.Nop), Ins(Op.Nop), Ins(Op.Nop)}
GEN_SLOTS :: ENTRY_SLOTS + 1

is_resumed_inline :: #force_inline proc "contextless" (r: [^]Value) -> bool { return uintptr(r[F_RET]) - uintptr(&resume_code) < size_of(resume_code) }

@(private="file")
is_delegate_frame :: #force_inline proc "contextless" (r: [^]Value) -> bool { return uintptr(r[F_RET]) == uintptr(&resume_code[3]) }

@(private="file")
delegate_of :: #force_inline proc "contextless" (vm: ^VM, g: ^Generator) -> ^Generator {
	site := g.pc[-1]
	if ins_op(site) != .Yield || ins_x(site) == 0 { return nil }
	s := gen_regs(g)[ins_c(site):]
	if s[1] != vm.builtins.generator_next || !is_kind(s[0], .Generator) { return nil }
	return (^Generator)(as_object(s[0]))
}

@(private="file")
release_root :: #force_inline proc "contextless" (r: [^]Value) {
	if is_delegate_frame(r) { (^Generator)(uintptr(r[F_ROOT])).state = .Suspended }
}

@(private="file")
delegating_now :: proc "contextless" (vm: ^VM, g: ^Generator) -> bool {
	for link := (Frame_Link{vm.base, vm.pc}); link.base != nil; link = caller_frame(vm, link.base) {
		if !is_resumed_inline(link.base) || !is_delegate_frame(link.base) { continue }
		leaf := (^Generator)(uintptr(link.base[F_OWNER]))
		for n := (^Generator)(uintptr(link.base[F_ROOT])); n != nil && n != leaf; n = delegate_of(vm, n) { if n == g { return true } }
	}
	return false
}

@(private="file")
is_running :: proc "contextless" (vm: ^VM, g: ^Generator) -> bool {
	if g.state == .Running { return true }
	if g.state != .Suspended { return false }
	inner := g
	for inner != nil && inner.state == .Suspended { inner = delegate_of(vm, inner) }
	return inner != nil && inner.state == .Running && delegating_now(vm, g)
}

frame_owner :: #force_inline proc "contextless" (r: [^]Value) -> ^Generator {
	return is_entry_frame(r) || is_resumed_inline(r) ? (^Generator)(uintptr(r[F_OWNER])) : nil
}

COPY_GROUP :: 4

copy_registers :: #force_inline proc "contextless" (to, from: [^]Value, n: u32) {
	Group :: #simd[COPY_GROUP]u64
	#no_bounds_check for i := 0; i < int(n); i += COPY_GROUP {
		intrinsics.unaligned_store((^Group)(&to[i]), intrinsics.unaligned_load((^Group)(&from[i])))
	}
}

@(private="file")
gen_save :: #force_inline proc "contextless" (vm: ^VM, g: ^Generator, r: [^]Value) {
	copy_registers(gen_regs(g), r, g.n_regs)
	g.pc = vm.pc
	barrier(vm, g, from_cell(g))
}

@(private="file")
mem_round :: #force_inline proc "contextless" (n: int) -> int { return (n + COPY_GROUP - 1) &~ (COPY_GROUP - 1) }

@(private="file")
gen_new :: proc "contextless" (vm: ^VM, r: [^]Value, kind: Kind, proto: ^Object) -> ^Generator {
	code := frame_code(r)
	g := (^Generator)(new_object_kind(vm, kind, size_of(Generator) + 8 * mem_round(int(code.nregs)), proto))
	g.callee = frame_callee(r)
	g.n_regs = code.nregs
	return g
}

@(private="file")
gen_trace :: proc "contextless" (vm: ^VM, o: ^Object, weak: bool) {
	g := (^Generator)(o)
	h := &vm.heap
	mark_cell(h, g.callee)
	mark_cell(h, g.next)
	mark_cell(h, g.owner)
	if g.wait >= .Returned { mark_value(h, gen_regs(g)[0]) }
	if g.state == .Done || g.state == .Draining || (g.state == .Running && g.wait == .None) { return }
	regs := uintptr(gen_regs(g))
	mark_range(h, regs, regs + uintptr(8 * g.n_regs))
}

@(private="file")
gen_run :: proc "contextless" (vm: ^VM, g: ^Generator, kind: Gen_Resume, v: Value) -> (res: Value, ok: bool) {
	f := frame_open(vm, g.callee, from_cell(g)) or_return
	copy_registers(f, gen_regs(g), g.n_regs)
	pc := g.pc
	throwing := false
	if g.state != .Start {
		site := pc[-1]
		a := ins_a(site)
		if ins_op(site) == .Yield && ins_x(site) != 0 {
			f[a] = v
			f[a + 1] = from_int(i32(kind))
		} else {
			switch kind {
			case .Next: f[a] = v
			case .Throw:
				vm.exception = v
				throwing = true
			case .Return:
				f[a] = v
				pc = pc[ins_sc(site):]
			}
		}
	}
	g.state = .Running
	g.wait = .None
	g.raw = false
	res, ok = frame_run(vm, f, pc, throwing)
	if !ok { g.state = .Done }
	return
}

gen_step :: proc "contextless" (vm: ^VM, g: ^Generator, kind: Gen_Resume, v: Value) -> (res: Value, done: bool, ok: bool) {
	if is_running(vm, g) {
		throw_type(vm, "Generator is already running")
		return
	}
	if g.wait == .Handed {
		g.wait = .None
		return gen_regs(g)[ins_b(g.pc[-1])], false, true
	}
	if g.state == .Start && kind != .Next { g.state = .Done }
	if g.state == .Done {
		if g.wait >= .Returned {
			settled := gen_regs(g)[0]
			thrown := g.wait == .Thrown
			g.wait = .None
			if thrown {
				throw_value(vm, settled)
				return
			}
			return settled, true, true
		}
		if kind == .Throw {
			throw_value(vm, v)
			return
		}
		return kind == .Return ? v : UNDEFINED, true, true
	}
	res = gen_run(vm, g, kind, v) or_return
	return res, g.state == .Done, true
}

gen_iter_step :: proc "contextless" (vm: ^VM, g: ^Generator) -> (v: Value, done: bool, ok: bool) {
	v, done = gen_step(vm, g, .Next, UNDEFINED) or_return
	if done { return UNDEFINED, true, true }
	if g.raw { return iter_unpack(vm, v) }
	return v, false, true
}

@(private="file")
generator_method :: proc "contextless" ($K: Gen_Resume) -> Native_Fn {
	return proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
		if !is_kind(this, .Generator) { return throw_type(vm, "Generator method called on incompatible receiver %s", this) }
		g := (^Generator)(as_object(this))
		v, done := gen_step(vm, g, K, arg(args, argc, 0)) or_return
		if !done && g.raw { return v, true }
		return iter_result(vm, v, done), true
	}
}

@(private="file")
gen_start :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (res: Value, ok: bool) {
	async := .Async in frame_code(r).cflags
	p := get(vm, r[F_CALLEE], vm.names.prototype) or_return
	proto := is_object(p) ? as_object(p) : vm.protos[async ? .Async_Generator : .Generator]
	g := gen_new(vm, r, async ? .Async_Generator : .Generator, proto)
	gen_save(vm, g, r)
	return from_cell(g), true
}

@(private="file")
return_value :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	ret := ([^]Ins)(uintptr(r[F_RET]))
	site := ret[-1]
	caller := ([^]Value)(uintptr(r[F_BASE]))
	caller[ins_a(site)] = Value(i)
	return #must_tail next(i, ret[1:], caller, d, vm, ([^]Value)(uintptr(caller[-1])), t, m, acc)
}

@(private="file")
op_gen_start :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	if .Generator not_in frame_code(r).cflags { return #must_tail next(i, pc, r, d, vm, k, t, m, 0) }
	sync(vm, pc, r)
	v, ok := gen_start(vm, i, r, k)
	if !ok { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0) }
	return #must_tail return_value(Ins(v), pc, r, d, vm, k, t, m, 0)
}

@(private="file")
async_op :: proc($F: Value_Op) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
		sync(vm, pc, r)
		v, ok := F(vm, i, r, k)
		if !ok { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0) }
		if frame_owner(r) != nil { return v }
		return #must_tail return_value(Ins(v), pc, r, d, vm, k, t, m, 0)
	}
}

@(private="file")
yield_leave :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (res: Value, ok: bool) {
	g := frame_owner(r)
	v := r[ins_b(i)]
	if g.kind == .Async_Generator {
		if ins_x(i) == 0 {
			p := await_target(vm, v) or_return
			gen_save(vm, g, r)
			g.wait = .Yield
			await_on(vm, p, v, g)
			return UNDEFINED, true
		}
		gen_save(vm, g, r)
		g.wait = .Hold
		return v, true
	}
	gen_save(vm, g, r)
	g.state = .Suspended
	g.raw = ins_x(i) != 0
	return v, true
}

@(private="file")
await_leave :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (res: Value, ok: bool) {
	g := frame_owner(r)
	v := r[ins_b(i)]
	p := await_target(vm, v) or_return
	if g == nil {
		g = gen_new(vm, r, .Generator, nil)
		g.state = .Running
		owner := promise_new(vm)
		g.owner = owner
		barrier(vm, g, from_cell(owner))
	}
	gen_save(vm, g, r)
	g.wait = .Await
	await_on(vm, p, v, g)
	return from_cell(g.owner), true
}


@(private="file")
gen_return :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (res: Value, ok: bool) {
	v := r[ins_a(i)]
	if g := frame_owner(r); g != nil {
		g.state = .Done
		return v, true
	}
	p := promise_new(vm)
	promise_resolve(vm, p, v)
	return from_cell(p), true
}


can_resume_inline :: #force_inline proc "contextless" (vm: ^VM, iter, next: Value) -> bool {
	return next == vm.builtins.generator_next && iter != EMPTY && as_cell(iter).kind == .Generator && (^Generator)(as_object(iter)).state <= .Suspended
}

@(private="file")
place_frame :: #force_inline proc "contextless" (g: ^Generator, f: [^]Value, marker: int) -> (consts: [^]Value) {
	callee := g.callee
	consts = callee.code.k
	f[F_OWNER] = from_cell(g)
	f[F_CALLEE] = from_cell(callee)
	f[F_RET] = Value(uintptr(&resume_code[marker]))
	f[-1] = Value(uintptr(consts))
	copy_registers(f, gen_regs(g), g.n_regs)
	return
}

@(private="file")
resume_inline :: #force_inline proc "contextless" (g: ^Generator, f, r: [^]Value, pc: [^]Ins, v: Value) -> (start: [^]Ins, consts: [^]Value) {
	f[F_LINK_BASE] = Value(uintptr(r))
	f[F_LINK_PC] = Value(uintptr(pc))
	consts = place_frame(g, f, 1)
	start = g.pc
	if g.state == .Suspended { f[ins_a(start[-1])] = v }
	g.state = .Running
	return
}

@(private="file")
in_delegation :: #force_inline proc "contextless" (g: ^Generator) -> bool { return g.state == .Suspended && ins_x(g.pc[-1]) != 0 }

op_gen_iterate :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	f := r[frame_code(r).nregs + GEN_SLOTS:]
	g := (^Generator)(uintptr(r[ins_b(i)]))
	if uintptr(f) > uintptr(shared_load(&vm.stack_limit)) { return #must_tail op_iter_next_op_cold(i, pc, r, d, vm, k, t, m, acc) }
	if in_delegation(g) { return #must_tail op_gen_delegate(i, pc, r, d, vm, k, t, m, acc) }
	start, consts := resume_inline(g, f, r, pc, UNDEFINED)
	return #must_tail next(i, start, f, d, vm, consts, t, m, acc)
}

op_gen_call :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	s := r[ins_b(i) + THIS_SLOT:]
	argc := ins_c(i)
	this := s[0]
	if u64(this) & m != 0 || this == EMPTY || as_cell(this).kind != .Generator || (^Generator)(uintptr(this)).state > .Suspended || uintptr(s[argc:]) > uintptr(shared_load(&vm.stack_limit)) {
		return #must_tail op_call_native(i, pc, r, d, vm, k, t, m, acc)
	}
	g := (^Generator)(uintptr(this))
	if in_delegation(g) { return #must_tail op_gen_delegate(i, pc, r, d, vm, k, t, m, acc) }
	start, consts := resume_inline(g, s[1 + argc + GEN_SLOTS:], r, pc, argc > 0 ? s[1] : UNDEFINED)
	return #must_tail next(i, start, s[1 + argc + GEN_SLOTS:], d, vm, consts, t, m, acc)
}

@(private="file")
op_gen_delegate :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	root: ^Generator
	f: [^]Value
	v := UNDEFINED
	if ins_op(i) == .IterNext {
		root = (^Generator)(uintptr(r[ins_b(i)]))
		f = r[frame_code(r).nregs + GEN_SLOTS:]
	} else {
		s := r[ins_b(i) + THIS_SLOT:]
		argc := ins_c(i)
		root = (^Generator)(uintptr(s[0]))
		f = s[1 + argc + GEN_SLOTS:]
		if argc > 0 { v = s[1] }
	}
	if root.wait == .Handed { return #must_tail op_gen_delegate_running(i, pc, r, d, vm, k, t, m, acc) }
	leaf := root
	for {
		inner := delegate_of(vm, leaf)
		if inner == nil || inner.state > .Suspended {
			if inner != nil && inner.state == .Running { return #must_tail op_gen_delegate_running(i, pc, r, d, vm, k, t, m, acc) }
			break
		}
		leaf = inner
		if leaf.state == .Start { break }
	}
	f[F_ROOT] = from_cell(root)
	f[F_LINK_BASE] = Value(uintptr(r))
	f[F_LINK_PC] = Value(uintptr(pc))
	start := leaf.pc
	consts := place_frame(leaf, f, leaf == root ? 1 : 3)
	if leaf.state == .Suspended {
		site := start[-1]
		f[ins_a(site)] = v
		if ins_x(site) != 0 { f[ins_a(site) + 1] = from_int(0) }
	}
	root.wait = leaf == root ? .None : .Hold
	root.state = .Running
	leaf.state = .Running
	leaf.wait = leaf == root ? root.wait : .None
	return #must_tail next(i, start, f, d, vm, consts, t, m, acc)
}

@(private="file")
op_gen_delegate_running :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	if ins_op(i) == .IterNext { return #must_tail op_iter_next_op_cold(i, pc, r, d, vm, k, t, m, acc) }
	return #must_tail op_call_native(i, pc, r, d, vm, k, t, m, acc)
}

@(private="file")
settle_delegate :: proc "contextless" (vm: ^VM, r: [^]Value, v: Value, wait: Gen_Wait) {
	leaf := (^Generator)(uintptr(r[F_OWNER]))
	root := (^Generator)(uintptr(r[F_ROOT]))
	leaf.wait = wait
	if wait != .Handed {
		leaf.state = .Done
		gen_regs(leaf)[0] = v
		barrier(vm, leaf, v)
	}
	parent := root
	for {
		inner := delegate_of(vm, parent)
		if inner == leaf { break }
		parent = inner
	}
	start := parent.pc
	place_frame(parent, r, parent == root ? 1 : 3)
	a := ins_a(start[-1])
	r[a] = UNDEFINED
	r[a + 1] = from_int(0)
	parent.state = .Running
	parent.wait = .None
	vm.pc, vm.base = start, r
}

@(private="file")
op_yield :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	if !is_resumed_inline(r) { return #must_tail op_yield_collect(i, pc, r, d, vm, k, t, m, acc) }
	g := (^Generator)(uintptr(r[F_OWNER]))
	caller := ([^]Value)(uintptr(r[F_LINK_BASE]))
	back := ([^]Ins)(uintptr(r[F_LINK_PC]))
	site := back[-1]
	if is_delegate_frame(r) { return #must_tail op_yield_delegate(i, pc, r, d, vm, k, t, m, acc) }
	if ins_x(i) != 0 || g.gc & GC_BLACK != 0 { return #must_tail op_yield_inline_slow(i, pc, r, d, vm, k, t, m, acc) }
	if ins_op(site) != .IterNext { return #must_tail op_yield_result(i, pc, r, d, vm, k, t, m, acc) }
	copy_registers(gen_regs(g), r, g.n_regs)
	g.pc = pc
	g.state = .Suspended
	caller[ins_a(site)] = r[ins_b(i)]
	caller_k := ([^]Value)(uintptr(caller[-1]))
	if ins_x(site) != 0 { return #must_tail next(i, back, caller, d, vm, caller_k, t, m, acc) }
	return #must_tail next(i, back[ins_sc(site):], caller, d, vm, caller_k, t, m, acc)
}

@(private="file")
op_yield_delegate :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	g := (^Generator)(uintptr(r[F_OWNER]))
	caller := ([^]Value)(uintptr(r[F_LINK_BASE]))
	back := ([^]Ins)(uintptr(r[F_LINK_PC]))
	site := back[-1]
	if ins_x(i) != 0 || g.gc & GC_BLACK != 0 { return #must_tail op_yield_inline_slow(i, pc, r, d, vm, k, t, m, acc) }
	if ins_op(site) != .IterNext { return #must_tail op_yield_result(i, pc, r, d, vm, k, t, m, acc) }
	copy_registers(gen_regs(g), r, g.n_regs)
	g.pc = pc
	g.state = .Suspended
	(^Generator)(uintptr(r[F_ROOT])).state = .Suspended
	caller[ins_a(site)] = r[ins_b(i)]
	offset := ins_x(site) != 0 ? 0 : ins_sc(site)
	return #must_tail next(i, back[offset:], caller, d, vm, ([^]Value)(uintptr(caller[-1])), t, m, acc)
}

@(private="file")
op_yield_result :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	o := (^Iter_Result)(alloc_fast(vm, size_of(Iter_Result), .Object))
	if o == nil { return #must_tail op_yield_inline_slow(i, pc, r, d, vm, k, t, m, acc) }
	template := vm.builtins.iter_result
	(^Cell_Header)(o).bits = (^Cell_Header)(template).bits &~ CELL_GC_BITS
	o.bf = template.bf
	o.value = r[ins_b(i)]
	o.done = FALSE
	g := (^Generator)(uintptr(r[F_OWNER]))
	caller := ([^]Value)(uintptr(r[F_LINK_BASE]))
	back := ([^]Ins)(uintptr(r[F_LINK_PC]))
	copy_registers(gen_regs(g), r, g.n_regs)
	g.pc = pc
	g.state = .Suspended
	release_root(r)
	caller[ins_a(back[-1])] = from_cell(o)
	return #must_tail next(i, back[1:], caller, d, vm, ([^]Value)(uintptr(caller[-1])), t, m, acc)
}

@(private="file")
op_yield_collect :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	g := (^Generator)(uintptr(r[F_OWNER]))
	list := (^Object)(g.owner)
	if g.kind != .Generator || list == nil || ins_x(i) != 0 { return #must_tail op_yield_leave(i, pc, r, d, vm, k, t, m, acc) }
	h := elem_hdr(list)
	n := h.len
	if i32(n) >= i32(h.cap) { return #must_tail op_yield_collect_slow(i, pc, r, d, vm, k, t, m, acc) }
	list.bf[n] = r[ins_b(i)]
	h.len = n + 1
	r[ins_a(i)] = UNDEFINED
	if intrinsics.expect(list.gc & GC_BLACK != 0, false) { return #must_tail op_barrier(Ins(uintptr(list)), pc, r, d, vm, k, t, m, acc) }
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc)
}

@(private="file")
op_yield_collect_slow :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	sync(vm, pc, r)
	array_push(vm, (^Object)((^Generator)(uintptr(r[F_OWNER])).owner), r[ins_b(i)])
	r[ins_a(i)] = UNDEFINED
	if intrinsics.expect(shared_load(&vm.heap.exhausted), false) { return #must_tail op_heap_exhausted(i, pc, r, d, vm, k, t, m, 0) }
	return #must_tail next(i, pc, r, d, vm, k, t, m, 0)
}

gen_collect :: proc "contextless" (vm: ^VM, g: ^Generator, list: ^Object) -> (ok: bool) {
	outer := g.owner
	for {
		g.owner = list
		barrier_cell(vm, g)
		v, done, stepped := gen_iter_step(vm, g)
		g.owner = outer
		barrier_cell(vm, g)
		if !stepped { return false }
		if done { return true }
		array_append(vm, list, v) or_return
	}
}

@(private="file")
op_yield_leave :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	sync(vm, pc, r)
	v, ok := yield_leave(vm, i, r, k)
	if !ok { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0) }
	return v
}

@(private="file")
op_yield_inline_slow :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	sync(vm, pc, r)
	v, _ := yield_leave(vm, i, r, k)
	if is_delegate_frame(r) && ins_x(i) != 0 && (^Object)(as_object(v)).shape != vm.builtins.iter_result.shape {
		settle_delegate(vm, r, v, .Handed)
		return #must_tail next(i, vm.pc, r, d, vm, ([^]Value)(uintptr(r[-1])), t, m, 0)
	}
	release_root(r)
	caller := ([^]Value)(uintptr(r[F_LINK_BASE]))
	back := ([^]Ins)(uintptr(r[F_LINK_PC]))
	sync(vm, back, caller)
	offset, ok := deliver_inline(vm, back[-1], caller, v, false, ins_x(i) != 0)
	if !ok { return #must_tail op_unwind(i, back, caller, d, vm, k, t, m, 0) }
	return #must_tail next(i, back[offset:], caller, d, vm, ([^]Value)(uintptr(caller[-1])), t, m, 0)
}

@(private="file")
deliver_inline :: #force_inline proc "contextless" (vm: ^VM, site: Ins, caller: [^]Value, v: Value, done, raw: bool) -> (offset: int, ok: bool) {
	if ins_op(site) != .IterNext {
		caller[ins_a(site)] = raw ? v : iter_result(vm, v, done)
		return 1, true
	}
	v, done := v, done
	destructuring := ins_x(site) != 0
	if raw {
		v, done, ok = iter_unpack(vm, v)
		if !ok {
			if destructuring { caller[ins_b(site)] = EMPTY }
			return
		}
	}
	if done {
		if destructuring { caller[ins_b(site)] = EMPTY }
		caller[ins_a(site)] = UNDEFINED
		return 0, true
	}
	caller[ins_a(site)] = v
	return destructuring ? 0 : ins_sc(site), true
}

@(private="file")
op_gen_return :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	sync(vm, pc, r)
	v, ok := gen_return(vm, i, r, k)
	if is_resumed_inline(r) {
		if is_delegate_frame(r) {
			settle_delegate(vm, r, v, .Returned)
			return #must_tail next(i, vm.pc, r, d, vm, ([^]Value)(uintptr(r[-1])), t, m, 0)
		}
		caller := ([^]Value)(uintptr(r[F_LINK_BASE]))
		back := ([^]Ins)(uintptr(r[F_LINK_PC]))
		sync(vm, back, caller)
		offset, _ := deliver_inline(vm, back[-1], caller, v, true, false)
		return #must_tail next(i, back[offset:], caller, d, vm, ([^]Value)(uintptr(caller[-1])), t, m, 0)
	}
	if frame_owner(r) != nil { return v }
	return #must_tail return_value(Ins(v), pc, r, d, vm, k, t, m, 0)
}

unwind_inline :: proc "contextless" (vm: ^VM, r: [^]Value) -> bool {
	if is_delegate_frame(r) {
		settle_delegate(vm, r, take_exception(vm), .Thrown)
		return true
	}
	(^Generator)(uintptr(r[F_OWNER])).state = .Done
	site := ([^]Ins)(uintptr(r[F_LINK_PC]))[-1]
	if ins_op(site) == .IterNext && ins_x(site) != 0 { ([^]Value)(uintptr(r[F_LINK_BASE]))[ins_b(site)] = EMPTY }
	return false
}

unwind_async :: proc "contextless" (vm: ^VM, r: [^]Value) -> bool {
	code := frame_code(r)
	if .Async not_in code.cflags || .Generator in code.cflags || frame_owner(r) != nil { return false }
	reason := take_exception(vm)
	p := promise_new(vm)
	promise_reject(vm, p, reason)
	ret := ([^]Ins)(uintptr(r[F_RET]))
	site := ret[-1]
	caller := ([^]Value)(uintptr(r[F_BASE]))
	caller[ins_a(site)] = from_cell(p)
	vm.pc, vm.base = ret[1:], caller
	return true
}

async_resume :: proc "contextless" (vm: ^VM, g: ^Generator, v: Value, rejected: bool) -> bool {
	kind := rejected ? Gen_Resume.Throw : Gen_Resume.Next
	wait := g.wait
	g.wait = .Hold
	if g.kind == .Generator {
		res, ok := gen_run(vm, g, kind, v)
		if g.wait == .Await { return true }
		owner := (^Promise)(g.owner)
		if ok { promise_resolve(vm, owner, res) } else { promise_reject(vm, owner, take_exception(vm)) }
		return true
	}
	switch wait {
	case .Await: async_gen_run(vm, g, kind, v)
	case .Yield: if rejected { async_gen_run(vm, g, .Throw, v) } else { async_gen_yield(vm, g, v) }
	case .Return: async_gen_run(vm, g, rejected ? .Throw : .Return, v)
	case .Drain:
		async_gen_complete(vm, g, v, true, rejected)
		async_gen_drain(vm, g)
	case .None, .Hold, .Returned, .Thrown, .Handed:
	}
	return true
}

@(private="file")
request_first :: #force_inline proc "contextless" (g: ^Generator) -> ^Gen_Request {
	return g.owner == nil ? nil : (^Gen_Request)(g.owner).next
}

@(private="file")
request_push :: proc "contextless" (vm: ^VM, g: ^Generator, kind: Gen_Resume, v: Value) -> ^Promise {
	p := promise_new(vm)
	q := (^Gen_Request)(alloc(vm, size_of(Gen_Request), .Internal))
	q.aux = u8(kind)
	q.value = v
	q.promise = p
	if tail := (^Gen_Request)(g.owner); tail == nil {
		q.next = q
	} else {
		q.next = tail.next
		tail.next = q
		barrier(vm, tail, from_cell(q))
	}
	g.owner = q
	barrier(vm, g, from_cell(q))
	return p
}

@(private="file")
async_gen_complete :: proc "contextless" (vm: ^VM, g: ^Generator, v: Value, done, rejected: bool) {
	q := request_first(g)
	if q == g.owner {
		g.owner = nil
	} else {
		tail := (^Gen_Request)(g.owner)
		tail.next = q.next
		barrier(vm, tail, from_cell(q.next))
	}
	if rejected { promise_reject(vm, q.promise, v) } else { promise_resolve(vm, q.promise, iter_result(vm, v, done)) }
}

@(private="file")
async_gen_yield :: proc "contextless" (vm: ^VM, g: ^Generator, v: Value) {
	async_gen_complete(vm, g, v, false, false)
	if q := request_first(g); q != nil {
		async_gen_resume(vm, g, Gen_Resume(q.aux), q.value)
	} else {
		g.state = .Suspended
	}
}

@(private="file")
async_gen_resume :: proc "contextless" (vm: ^VM, g: ^Generator, kind: Gen_Resume, v: Value) {
	if kind == .Return && g.state != .Start {
		g.state = .Running
		g.wait = .Hold
		p, ok := await_target(vm, v)
		if ok {
			g.wait = .Return
			await_on(vm, p, v, g)
		} else { async_gen_run(vm, g, .Throw, take_exception(vm)) }
		return
	}
	async_gen_run(vm, g, kind, v)
}

@(private="file")
async_gen_run :: proc "contextless" (vm: ^VM, g: ^Generator, kind: Gen_Resume, v: Value) {
	kind, v := kind, v
	for {
		res, ok := gen_run(vm, g, kind, v)
		if !ok || g.state == .Done {
			g.state = .Draining
			async_gen_complete(vm, g, ok ? res : take_exception(vm), true, !ok)
			async_gen_drain(vm, g)
			return
		}
		if g.wait != .Hold { return }
		async_gen_complete(vm, g, res, false, false)
		q := request_first(g)
		if q == nil {
			g.state = .Suspended
			return
		}
		kind, v = Gen_Resume(q.aux), q.value
		if kind == .Return {
			async_gen_resume(vm, g, kind, v)
			return
		}
	}
}

@(private="file")
async_gen_drain :: proc "contextless" (vm: ^VM, g: ^Generator) {
	g.state = .Draining
	for {
		q := request_first(g)
		if q == nil { break }
		switch Gen_Resume(q.aux) {
		case .Next: async_gen_complete(vm, g, UNDEFINED, true, false)
		case .Throw: async_gen_complete(vm, g, q.value, true, true)
		case .Return:
			p, ok := await_target(vm, q.value)
			if ok {
				g.wait = .Drain
				await_on(vm, p, q.value, g)
				return
			}
			async_gen_complete(vm, g, take_exception(vm), true, true)
		}
	}
	g.state = .Done
}

@(private="file")
async_generator_method :: proc "contextless" ($K: Gen_Resume) -> Native_Fn {
	return proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
		if !is_kind(this, .Async_Generator) {
			p := promise_new(vm)
			throw_type(vm, "AsyncGenerator method called on incompatible receiver %s", this)
			promise_reject(vm, p, take_exception(vm))
			return from_cell(p), true
		}
		g := (^Generator)(as_object(this))
		v := arg(args, argc, 0)
		if g.state == .Start && K != .Next { g.state = .Done }
		if g.state == .Done && K != .Return {
			p := promise_new(vm)
			if K == .Throw { promise_reject(vm, p, v) } else { promise_resolve(vm, p, iter_result(vm, UNDEFINED, true)) }
			return from_cell(p), true
		}
		p := request_push(vm, g, K, v)
		#partial switch g.state {
		case .Done: async_gen_drain(vm, g)
		case .Start, .Suspended: async_gen_resume(vm, g, K, v)
		}
		return from_cell(p), true
	}
}

async_from_sync_iterator :: proc "contextless" (vm: ^VM, iter, next: Value) -> (Value, Value, bool) {
	object_ready(vm, vm.protos[.Async_From_Sync_Iterator])
	w := new_builtin_iterator(vm, .Async_From_Sync_Iterator, .Async_From_Sync, iter)
	w.b = next
	return from_cell(w), vm.builtins.async_from_sync_next, true
}

@(private="file")
reject_with_exception :: #force_inline proc "contextless" (vm: ^VM, p: ^Promise) -> (Value, bool) {
	promise_reject(vm, p, take_exception(vm))
	return from_cell(p), true
}

@(private="file")
from_sync_settled :: proc "contextless" (vm: ^VM, r: ^Reaction, v: Value, rejected: bool) -> bool {
	p := (^Promise)(r.target)
	if !rejected {
		promise_resolve(vm, p, iter_result(vm, v, r.b == TRUE))
		return true
	}
	vm.exception = v
	if r.a != UNDEFINED { iterator_close(vm, r.a, true) }
	promise_reject(vm, p, take_exception(vm))
	return true
}

@(private="file")
from_sync_continue :: proc "contextless" (vm: ^VM, p: ^Promise, result, iter: Value, close: bool) -> (ok: bool) {
	if !is_object(result) {
		throw_type(vm, "Iterator result %s is not an object", result)
		return false
	}
	d := get(vm, result, vm.names.done) or_return
	done := to_bool(d)
	v := get(vm, result, vm.names.value) or_return
	close := close && !done
	target, wrapped := await_target(vm, v)
	if !wrapped {
		if close { iterator_close(vm, iter, true) }
		return false
	}
	await_on(vm, target, v, new_reaction(vm, p, from_sync_settled, close ? iter : UNDEFINED, from_bool(done)))
	return true
}

@(private="file")
from_sync_next :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	it := (^Builtin_Iterator)(as_object(this))
	p := promise_new(vm)
	r, ok := call(vm, it.b, it.a, ..args[:min(argc, 1)])
	if !ok || !from_sync_continue(vm, p, r, it.a, true) { return reject_with_exception(vm, p) }
	return from_cell(p), true
}

@(private="file")
from_sync_return :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	it := (^Builtin_Iterator)(as_object(this))
	p := promise_new(vm)
	method, found := get_method(vm, it.a, vm.names.return_)
	if !found { return reject_with_exception(vm, p) }
	if method == UNDEFINED {
		promise_resolve(vm, p, iter_result(vm, arg(args, argc, 0), true))
		return from_cell(p), true
	}
	r, ok := call(vm, method, it.a, ..args[:min(argc, 1)])
	if !ok || !from_sync_continue(vm, p, r, it.a, false) { return reject_with_exception(vm, p) }
	return from_cell(p), true
}

@(private="file")
from_sync_throw :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	it := (^Builtin_Iterator)(as_object(this))
	p := promise_new(vm)
	method, found := get_method(vm, it.a, vm.names.throw)
	if !found { return reject_with_exception(vm, p) }
	if method == UNDEFINED {
		if iterator_close(vm, it.a) { throw_type(vm, "The iterator does not provide a 'throw' method") }
		return reject_with_exception(vm, p)
	}
	r, ok := call(vm, method, it.a, ..args[:min(argc, 1)])
	if !ok || !from_sync_continue(vm, p, r, it.a, true) { return reject_with_exception(vm, p) }
	return from_cell(p), true
}

register_async_ops :: proc(d: Dispatch) {
	d[Op.GenStart] = op_gen_start
	d[Op.Yield] = op_yield
	d[Op.Await] = async_op(await_leave)
	d[Op.GenReturn] = op_gen_return
}

build_generator_proto :: proc "contextless" (vm: ^VM, o: ^Object) {
	build_open(vm, o, 5)
	put(vm, o, vm.names.constructor, from_cell(vm.protos[.Generator_Function]), {.Configurable})
	vm.builtins.generator_next = from_cell(def_fn(vm, o, "next", 1, generator_method(.Next), .Generator_Next))
	def_fn(vm, o, "return", 1, generator_method(.Return))
	def_fn(vm, o, "throw", 1, generator_method(.Throw))
	def_tag(vm, o, "Generator")
}

build_async_generator_proto :: proc "contextless" (vm: ^VM, o: ^Object) {
	build_open(vm, o, 5)
	put(vm, o, vm.names.constructor, from_cell(vm.protos[.Async_Generator_Function]), {.Configurable})
	def_fn(vm, o, "next", 1, async_generator_method(.Next))
	def_fn(vm, o, "return", 1, async_generator_method(.Return))
	def_fn(vm, o, "throw", 1, async_generator_method(.Throw))
	def_tag(vm, o, "AsyncGenerator")
}

build_async_iterator_proto :: proc "contextless" (vm: ^VM, o: ^Object) {
	build_open(vm, o, 2)
	def_fn(vm, o, "@@asyncIterator", 0, return_this)
	def_fn(vm, o, "@@asyncDispose", 0, async_iterator_dispose)
}

@(private="file")
build_async_from_sync :: proc "contextless" (vm: ^VM, o: ^Object) {
	build_open(vm, o, 3)
	vm.builtins.async_from_sync_next = from_cell(def_fn(vm, o, "next", 1, from_sync_next))
	def_fn(vm, o, "return", 1, from_sync_return)
	def_fn(vm, o, "throw", 1, from_sync_throw)
}

init_generator :: proc(vm: ^VM) {
	gc_hooks(vm, .Generator, {trace = gen_trace})
	gc_hooks(vm, .Async_Generator, {trace = gen_trace})
	vm.builtins.generator_next = EXC
	object_lazy(vm, vm.protos[.Async_Iterator], build_async_from_sync, .Async_From_Sync_Iterator)
}
