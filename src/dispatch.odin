package day

import "base:intrinsics"

NOT_CELL :: u64(NOT_CELL_MASK)
STACK_SLOTS :: 1 << 19
STACK_SLACK :: 1 << 16 + 1 << 12
STACK_STEPS :: #config(DAY_STACK_STEPS, ODIN_OS == .Windows || ASAN)
STACK_FIRST :: STACK_SLACK + 12 << 10 when STACK_STEPS else STACK_SLOTS
NATIVE_STACK_RESERVE :: 256 << 10
ENTRY_SLOTS :: 7

Interp_State :: struct {
	lexicals:       ^Object,
	gets, sets:     [^]Mega_Entry,
	cached:         u64,
	empty_shapes:   [MAX_CACHED_CAP + 1]u32,
	array_header: u64,
	iter:           Iter_Guard,
	result_shapes:  [RESULT_SHAPES]Result_Shape,
	args:           [2]^Object,
	instances:      [INSTANCE_ENTRIES]Instance_Entry,
	enum_cache:     [ENUM_CACHE_SIZE]Enum_Cache_Entry,
}

Slow_Op :: #type proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> bool
Jump_Op :: #type proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (offset: int, ok: bool)
Value_Op :: #type proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (Value, bool)

frame_code :: #force_inline proc "contextless" (r: [^]Value) -> ^Code { return (^Function)(uintptr(r[F_CALLEE])).code }
frame_callee :: #force_inline proc "contextless" (r: [^]Value) -> ^Function { return (^Function)(uintptr(r[F_CALLEE])) }

is_forwarded_frame :: #force_inline proc "contextless" (r: [^]Value, site: Ins) -> bool {
	return ([^]Value)(uintptr(r[F_BASE]))[ins_b(site) + THIS_SLOT:] != r && !is_builtin_frame(r)
}

frame_argc :: #force_inline proc "contextless" (vm: ^VM, r: [^]Value) -> int {
	if is_entry_frame(r) { return vm.argc }
	site := ([^]Ins)(uintptr(r[F_RET]))[-1]
	#partial switch ins_op(site) {
	case .Call, .CallThis: if !is_forwarded_frame(r, site) { return int(ins_c(site)) }
	case .New, .SuperCall: return int(ins_c(site))
	case .CallEval: if ins_x(site) & 1 == 0 { return int(ins_c(site)) }
	}
	return vm.argc
}

sync :: #force_inline proc "contextless" (vm: ^VM, pc: [^]Ins, r: [^]Value) {
	vm.pc = pc
	vm.base = r
	vm.top = r[frame_code(r).nregs:]
}

slow :: proc "contextless" ($F: Slow_Op, $WORDS: int) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
		sync(vm, pc, r)
		if !F(vm, i, r, k) { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0) }
		if heap_spent(vm) { return #must_tail op_heap_exhausted(i, pc, r, d, vm, k, t, m, 0) }
		return #must_tail next(i, pc[WORDS:], r, d, vm, k, t, m, 0)
	}
}

slow_jump :: proc($F: Jump_Op, $WORDS: int) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
		sync(vm, pc, r)
		offset, ok := F(vm, i, r, k)
		if !ok { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0) }
		return #must_tail next(i, pc[WORDS + offset:], r, d, vm, k, t, m, 0)
	}
}

slow_return :: proc($F: Value_Op) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
		sync(vm, pc, r)
		v, ok := F(vm, i, r, k)
		if !ok { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0) }
		ret := ([^]Ins)(uintptr(r[F_RET]))
		site := ret[-1]
		caller := ([^]Value)(uintptr(r[F_BASE]))
		caller[ins_a(site)] = v
		return #must_tail next(i, ret[1:], caller, d, vm, ([^]Value)(uintptr(caller[-1])), t, m, 0)
	}
}

slow_leave :: proc($F: Value_Op) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
		sync(vm, pc, r)
		v, ok := F(vm, i, r, k)
		if !ok { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0) }
		return v
	}
}

op_unwind :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	if !unwind(vm) { return EXC }
	if vm.heap.scrub_from != nil { return #must_tail op_scrub(i, vm.pc, vm.base, d, vm, k, t, m, acc) }
	return #must_tail next(i, vm.pc, vm.base, d, vm, ([^]Value)(uintptr(vm.base[-1])), t, m, acc)
}

op_exit :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	return r[0]
}

op_unimplemented :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	context = vm.ctx
	panic("opcode not implemented")
}

@(rodata) exit_code := [6]Ins{Ins(Op.Nop), Ins(Op.Nop), Ins(Op.Exit), Ins(Op.New), Ins(Op.Nop), Ins(Op.Exit)}

is_entry_frame :: #force_inline proc "contextless" (r: [^]Value) -> bool { return uintptr(r[F_RET]) - uintptr(&exit_code) < size_of(exit_code) }

@(private = "file")
op_scrub :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	CHUNK :: 4096
	native: [CHUNK]u8 = ---
	intrinsics.mem_zero_volatile(&native, CHUNK)
	stack_scrub(vm)
	return #must_tail next(i, vm.pc, vm.base, d, vm, ([^]Value)(uintptr(vm.base[-1])), t, m, acc)
}

@(private = "file")
stack_scrub :: #force_no_inline proc "contextless" (vm: ^VM) {
	CHUNK :: 4096
	at, end := vm.heap.scrub_from, raw_data(vm.stack)[len(vm.stack):]
	vm.heap.scrub, vm.heap.scrub_from = false, nil
	for uintptr(at) < uintptr(end) {
		words := at[:min(CHUNK, (int(uintptr(end)) - int(uintptr(at))) / size_of(Value))]
		used := Value(0)
		for w in words { used |= w }
		if used == Value(0) { return }
		intrinsics.mem_zero(raw_data(words), len(words) * size_of(Value))
		at = at[len(words):]
	}
}

unwind :: proc "contextless" (vm: ^VM) -> bool {
	r, pc := vm.base, vm.pc
	for {
		code := frame_code(r)
		at := u32((uintptr(pc) - uintptr(code.ins)) / size_of(Ins)) - 1
		handlers := code.handlers
		when EMBED { if vm.embed.stopping { handlers = nil } }
		for h in handlers {
			if at >= h.start && at < h.end {
				vm.pc, vm.base = code.ins[h.target:], r
				if vm.heap.scrub { vm.heap.scrub_from = r[h.live:] }
				return true
			}
		}
		if unwind_async(vm, r) { return true }
		if is_entry_frame(r) { return false }
		if is_resumed_inline(r) {
			if unwind_inline(vm, r) { return true }
			pc, r = ([^]Ins)(uintptr(r[F_LINK_PC])), ([^]Value)(uintptr(r[F_LINK_BASE]))
			continue
		}
		if is_builtin_frame(r) {
			link, iterating := builtin_frame_link(r), is_iterate_frame(r)
			r, pc = link.base, link.pc
			if iterating { iterate_abandon(r, pc[-1]) }
			continue
		}
		pc = ([^]Ins)(uintptr(r[F_RET]))
		r = ([^]Value)(uintptr(r[F_BASE]))
		pc = resolve_return(vm, pc)
	}
}

Frame_Link :: struct { base: [^]Value, pc: [^]Ins }
caller_frame :: #force_inline proc "contextless" (vm: ^VM, r: [^]Value) -> Frame_Link {
	if is_builtin_frame(r) { return builtin_frame_link(r) }
	if is_entry_frame(r) || is_resumed_inline(r) { return {([^]Value)(uintptr(r[F_LINK_BASE])), ([^]Ins)(uintptr(r[F_LINK_PC]))} }
	pc := ([^]Ins)(uintptr(r[F_RET]))
	return {([^]Value)(uintptr(r[F_BASE])), resolve_return(vm, pc)}
}

frame_open :: #force_inline proc "contextless" (vm: ^VM, callee: ^Function, owner: Value) -> (f: [^]Value, ok: bool) {
	f = vm.top[ENTRY_SLOTS:]
	if stack_low(vm, f) || native_stack_low(vm) {
		throw_stack_overflow(vm)
		return nil, false
	}
	f[F_LINK_BASE] = Value(uintptr(vm.base))
	f[F_LINK_PC] = Value(uintptr(vm.pc))
	f[F_OWNER] = owner
	f[F_CALLEE] = from_cell(callee)
	f[F_RET] = Value(uintptr(&exit_code[1]))
	f[F_BASE] = Value(uintptr(&f[F_CALLEE]))
	f[-1] = Value(uintptr(callee.code.k))
	return f, true
}

@(no_sanitize_address)
frame_run :: #force_inline proc "contextless" (vm: ^VM, f: [^]Value, pc: [^]Ins, throwing := false) -> (Value, bool) {
	base, saved_pc, top := vm.base, vm.pc, vm.top
	v: Value
	k := ([^]Value)(uintptr(f[-1]))
	if throwing {
		vm.base, vm.pc = f, pc
		v = op_unwind(0, pc, f, vm.disp, vm, k, TAG_INT, NOT_CELL, 0)
	} else {
		v = next(0, pc, f, vm.disp, vm, k, TAG_INT, NOT_CELL, 0)
	}
	vm.base, vm.pc, vm.top = base, saved_pc, top
	return v, v != EXC
}

native_stack_low :: #force_inline proc "contextless" (vm: ^VM) -> bool {
	probe: u8 = ---
	return intrinsics.expect(uintptr(&probe) < shared_load(&vm.native_limit), false) && native_stack_spent(vm)
}

@(private = "file")
native_stack_spent :: #force_no_inline proc "contextless" (vm: ^VM) -> bool {
	probe: u8 = ---
	return !shared_load(&vm.heap.exhausted) || heap_over(vm) || uintptr(&probe) < shared_load(&vm.native_limit)
}

@(private = "file")
stack_spent :: #force_no_inline proc "contextless" (vm: ^VM, top: [^]Value) -> bool {
	if shared_load(&vm.heap.exhausted) && heap_over(vm) { return true }
	return uintptr(top) > uintptr(shared_load(&vm.stack_limit)) && !stack_extend(vm, top)
}

stack_low :: #force_inline proc "contextless" (vm: ^VM, top: [^]Value) -> bool {
	return intrinsics.expect(uintptr(top) > uintptr(shared_load(&vm.stack_limit)), false) && stack_spent(vm, top)
}

stack_top :: #force_inline proc "contextless" (vm: ^VM) -> [^]Value { return raw_data(vm.stack)[len(vm.stack) - STACK_SLACK:] }

@(private = "file")
stack_extend :: #force_no_inline proc "contextless" (vm: ^VM, top: [^]Value) -> bool {
	when STACK_STEPS {
		need := int(uintptr(top) - uintptr(raw_data(vm.stack))) / size_of(Value) + STACK_SLACK
		if need > STACK_SLOTS { return false }
		if need <= len(vm.stack) { return true }
		least := min((need + STACK_ALIGN - 1) &~ (STACK_ALIGN - 1), STACK_SLOTS)
		return stack_claim(vm, clamp(len(vm.stack) * 2, least, STACK_SLOTS)) || stack_claim(vm, least)
	} else { return false }
}

@(private = "file")
stack_claim :: proc "contextless" (vm: ^VM, slots: int) -> bool {
	at, more := uintptr(raw_data(vm.stack)[len(vm.stack):]), (slots - len(vm.stack)) * size_of(Value)
	if !pages_commit(at, uint(more)) { return false }
	asan_unpoison(at, more)
	stack_resize(vm, slots)
	return true
}

@(private = "file")
stack_resize :: proc "contextless" (vm: ^VM, slots: int) {
	vm.stack = raw_data(vm.stack)[:slots]
	if shared_load(&vm.heap.exhausted) { return }
	shared_store(&vm.stack_limit, stack_top(vm))
	when EMBED { if interrupt_pending(vm) { stack_limits_close(vm) } }
}

stack_trim :: proc "contextless" (vm: ^VM) {
	if len(vm.stack) == STACK_FIRST || uintptr(vm.top) > uintptr(raw_data(vm.stack)[STACK_FIRST - STACK_SLACK:]) { return }
	at, less := uintptr(raw_data(vm.stack)[STACK_FIRST:]), (len(vm.stack) - STACK_FIRST) * size_of(Value)
	stack_resize(vm, STACK_FIRST)
	pages_retire(at, uint(less))
	asan_poison(at, less)
}

native_stack_floor :: proc "contextless" () -> uintptr {
	low, _ := native_stack_bounds()
	return low
}

stack_limits_reset :: proc "contextless" (vm: ^VM) {
	when EMBED { stack_limits_set(vm, native_stack_bounds()) } else {
		vm.stack_limit = stack_top(vm)
		vm.native_limit = native_stack_floor() + NATIVE_STACK_RESERVE
	}
}

stack_limits_set :: proc "contextless" (vm: ^VM, low, high: uintptr) {
	top, floor := stack_top(vm), low + min(NATIVE_STACK_RESERVE, (high - low) / 2)
	if shared_load(&vm.stack_limit) == top && shared_load(&vm.native_limit) == floor { return }
	shared_store(&vm.stack_limit, top)
	shared_store(&vm.native_limit, floor)
	when EMBED { if interrupt_pending(vm) { stack_limits_close(vm) } }
}

stack_limits_close :: proc "contextless" (vm: ^VM) {
	shared_store(&vm.heap.exhausted, true)
	shared_store(&vm.stack_limit, nil)
	shared_store(&vm.native_limit, max(uintptr))
}

shared_load :: #force_inline proc "contextless" (at: ^$T) -> T {
	when EMBED { return intrinsics.atomic_load_explicit(at, .Relaxed) } else { return at^ }
}
shared_store :: #force_inline proc "contextless" (at: ^$T, v: T) {
	when EMBED { intrinsics.atomic_store(at, v) } else { at^ = v }
}

throw_stack_overflow :: #force_no_inline proc "contextless" (vm: ^VM) -> (Value, bool) {
	when EMBED { if interrupt_pending(vm) { return interrupt_throw(vm) } }
	h := &vm.heap
	if !shared_load(&h.exhausted) { return throw_range(vm, "Maximum call stack size exceeded") }
	starved := h.starved
	h.refused, h.starved, h.scrub = false, false, true
	shared_store(&h.exhausted, false)
	stack_limits_reset(vm)
	if !starved { return throw_range(vm, QUICKJS ? "out of memory" : "Heap limit exceeded") }
	if h.n_blocks + SPARE_BLOCKS_LOW >= h.mapped { heap_starve(vm) }
	return throw_range(vm, QUICKJS ? "out of memory" : "Out of memory")
}

op_heap_exhausted :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	sync(vm, pc, r)
	throw_stack_overflow(vm)
	return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0)
}

handlers_fill :: proc(table: Dispatch) {
	for &h in table { h = op_unimplemented }
	register_core_ops(table)
	register_semantic_ops(table)
	register_async_ops(table)
	register_module_ops(table)
	register_using_ops(table)
	register_regexp_ops(table)
	register_copies(table)
}

interp_init :: proc(vm: ^VM) {
	region := vm_region(vm)
	handlers_fill(&region.handlers)
	vm.disp = &region.handlers
	vm.stack = region.stack[:STACK_FIRST]
	vm.base = nil
	vm.pc = nil
	vm.top = raw_data(vm.stack)
	stack_limits_reset(vm)
	vm.interp.gets = raw_data(region.gets[:])
	vm.interp.sets = raw_data(region.sets[:])
	vm.interp.lexicals = new_object(vm, nil, 0)
}
