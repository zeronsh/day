package day

import "base:intrinsics"
import "core:sys/posix"

NOT_CELL :: u64(NOT_CELL_MASK)
STACK_SLOTS :: 1 << 19
STACK_SLACK :: 1 << 16 + 1 << 12
NATIVE_STACK_RESERVE :: 256 << 10
ENTRY_SLOTS :: 7

Interp_State :: struct {
	lexicals:       ^Object,
	gets, sets:     [^]Mega_Entry,
	empty_shapes:   [MAX_CACHED_CAP + 1]u32,
	array_header: u64,
	iter:           Iter_Guard,
	result_shapes:  [RESULT_SHAPES]Result_Shape,
	instances:      [INSTANCE_CACHE_SIZE]Instance_Of_Entry,
	args:           [2]^Object,
	enum_cache:     [ENUM_CACHE_SIZE]Enum_Cache_Entry,
}

Slow_Op :: #type proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> bool
Jump_Op :: #type proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (offset: int, ok: bool)
Value_Op :: #type proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (Value, bool)

frame_code :: #force_inline proc "contextless" (r: [^]Value) -> ^Code { return (^Function)(uintptr(r[F_CALLEE])).code }
frame_callee :: #force_inline proc "contextless" (r: [^]Value) -> ^Function { return (^Function)(uintptr(r[F_CALLEE])) }

frame_argc :: proc "contextless" (vm: ^VM, r: [^]Value) -> int {
	if is_entry_frame(r) { return vm.argc }
	site := ([^]Ins)(uintptr(r[F_RET]))[-1]
	#partial switch ins_op(site) {
	case .Call, .CallThis, .New, .SuperCall: return int(ins_c(site))
	case .CallEval: if ins_x(site) == 0 { return int(ins_c(site)) }
	}
	return vm.argc
}

sync :: #force_inline proc "contextless" (vm: ^VM, pc: [^]Ins, r: [^]Value) {
	vm.pc = pc
	vm.base = r
	vm.top = r[frame_code(r).nregs:]
}

slow :: proc($F: Slow_Op, $WORDS: int) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
		sync(vm, pc, r)
		if !F(vm, i, r, k) { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0) }
		if intrinsics.expect(vm.heap.exhausted, false) { return #must_tail op_heap_exhausted(i, pc, r, d, vm, k, t, m, 0) }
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

unwind :: proc "contextless" (vm: ^VM) -> bool {
	r, pc := vm.base, vm.pc
	for {
		code := frame_code(r)
		at := u32((uintptr(pc) - uintptr(code.ins)) / size_of(Ins)) - 1
		for h in code.handlers {
			if at >= h.start && at < h.end {
				vm.pc, vm.base = code.ins[h.target:], r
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
		if is_iterate_frame(r) {
			pc, r = ([^]Ins)(uintptr(r[F_LINK_PC])), ([^]Value)(uintptr(r[F_LINK_BASE]))
			iterate_abandon(r, pc[-1])
			continue
		}
		pc = ([^]Ins)(uintptr(r[F_RET]))
		r = ([^]Value)(uintptr(r[F_BASE]))
		pc = resolve_return(vm, pc)
	}
}

Frame_Link :: struct { base: [^]Value, pc: [^]Ins }
caller_frame :: #force_inline proc "contextless" (vm: ^VM, r: [^]Value) -> Frame_Link {
	if is_entry_frame(r) || is_resumed_inline(r) || is_iterate_frame(r) { return {([^]Value)(uintptr(r[F_LINK_BASE])), ([^]Ins)(uintptr(r[F_LINK_PC]))} }
	pc := ([^]Ins)(uintptr(r[F_RET]))
	return {([^]Value)(uintptr(r[F_BASE])), resolve_return(vm, pc)}
}

frame_open :: #force_inline proc "contextless" (vm: ^VM, callee: ^Function, owner: Value) -> (f: [^]Value, ok: bool) {
	f = vm.top[ENTRY_SLOTS:]
	if uintptr(f) > uintptr(vm.stack_limit) || native_stack_low(vm) {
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
	return uintptr(&probe) < vm.native_limit
}

when ODIN_OS == .Darwin {
	foreign import libc "system:System"
	@(private = "file", default_calling_convention = "c")
	foreign libc {
		pthread_get_stackaddr_np :: proc(t: posix.pthread_t) -> rawptr ---
		pthread_get_stacksize_np :: proc(t: posix.pthread_t) -> uint ---
	}
	native_stack_bounds :: proc "contextless" () -> (low, high: uintptr) {
		self := posix.pthread_self()
		high = uintptr(pthread_get_stackaddr_np(self))
		return high - uintptr(pthread_get_stacksize_np(self)), high
	}
} else {
	foreign import libc "system:c"
	@(private = "file", default_calling_convention = "c")
	foreign libc {
		pthread_getattr_np :: proc(t: posix.pthread_t, attr: ^posix.pthread_attr_t) -> i32 ---
	}
	@(private = "file", thread_local) thread_stack: [2]uintptr
	native_stack_bounds :: proc "contextless" () -> (low, high: uintptr) {
		if thread_stack[1] == 0 {
			attr: posix.pthread_attr_t
			lo: [^]u8
			size: uint
			pthread_getattr_np(posix.pthread_self(), &attr)
			posix.pthread_attr_getstack(&attr, &lo, &size)
			posix.pthread_attr_destroy(&attr)
			thread_stack = {uintptr(lo), uintptr(lo) + uintptr(size)}
		}
		return thread_stack[0], thread_stack[1]
	}
}

native_stack_floor :: proc "contextless" () -> uintptr {
	low, _ := native_stack_bounds()
	return low
}

stack_limits_reset :: proc "contextless" (vm: ^VM) {
	vm.stack_limit = raw_data(vm.stack)[STACK_SLOTS - STACK_SLACK:]
	vm.native_limit = native_stack_floor() + NATIVE_STACK_RESERVE
}

throw_stack_overflow :: #force_no_inline proc "contextless" (vm: ^VM) -> (Value, bool) {
	if !vm.heap.exhausted { return throw_range(vm, "Maximum call stack size exceeded") }
	vm.heap.exhausted = false
	stack_limits_reset(vm)
	return throw_range(vm, "Heap limit exceeded")
}

op_heap_exhausted :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	sync(vm, pc, r)
	throw_stack_overflow(vm)
	return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0)
}

interp_init :: proc(vm: ^VM) {
	region := vm_region(vm)
	table := &region.handlers
	for &h in table { h = op_unimplemented }
	register_core_ops(table)
	register_semantic_ops(table)
	register_async_ops(table)
	register_module_ops(table)
	register_using_ops(table)
	register_regexp_ops(table)
	vm.disp = table
	vm.stack = region.stack[:]
	vm.base = nil
	vm.pc = nil
	vm.top = raw_data(vm.stack)
	stack_limits_reset(vm)
	vm.interp.gets = raw_data(region.gets[:])
	vm.interp.sets = raw_data(region.sets[:])
	vm.interp.lexicals = new_object(vm, nil, 0)
}
