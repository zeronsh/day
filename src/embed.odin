package day

import "base:intrinsics"
import "base:runtime"
import "core:time"

EMBED :: #config(DAY_EMBED, false)
QUICKJS :: #config(DAY_QUICKJS, false)

Module_Attributes :: union { [][2]string, ^Object }
Compat_Hooks :: struct {
	rt:        rawptr,
	roots:     proc "contextless" (vm: ^VM),
	swept:     proc "contextless" (vm: ^VM),
	collected: proc "contextless" (vm: ^VM),
	poll:      proc "contextless" (vm: ^VM) -> bool,
	polling:   bool,
	rejection: proc "contextless" (vm: ^VM, p: ^Promise, handled: bool),
	fetch:     proc(vm: ^VM, specifier, referrer: string, attrs: Module_Attributes) -> (^Module, bool),
}
when QUICKJS { Compat :: Compat_Hooks } else { Compat :: struct {} }

Handle :: distinct u64
Handle_Slot :: struct { value: Value, stamp: u64 }
Handle_Table :: struct { slots: [^]Handle_Slot, n, cap, room, free: int, serial: u64 }
Handle_Scope :: struct { n, level: u32 }

FAILED :: Handle(EXC)
HANDLE_INDEX_SHIFT :: 4
HANDLE_SERIAL_SHIFT :: 28
HANDLE_INDEX_MAX :: 1 << (HANDLE_SERIAL_SHIFT - HANDLE_INDEX_SHIFT) - 1
HANDLE_CROWD :: HANDLE_INDEX_MAX - 4096
HANDLE_SERIAL_MASK :: u64(1) << (49 - HANDLE_SERIAL_SHIFT) - 1

Host_Arguments :: struct { data: rawptr, self, target: Handle, values: [^]Handle, count: uint }
Host_Callback :: #type proc "c" (vm: ^VM, args: ^Host_Arguments) -> Handle
Host_Release :: #type proc "c" (data: rawptr)
Host_Console :: #type proc "c" (data: rawptr, error: bool, text: [^]u8, length: uint)
Host_Resolve :: #type proc "c" (vm: ^VM, data: rawptr, specifier, referrer: cstring) -> Handle
Host_Load :: #type proc "c" (vm: ^VM, data: rawptr, name, type: cstring) -> Handle

Host_Class :: struct { finalize: Host_Release }
Host_Object :: struct { using obj: Object, class: ^Host_Class, data: rawptr }
Host_Function :: struct { using native: Native_Function, callback: Host_Callback, user: rawptr, release: Host_Release }
Host_Memory :: struct { using cell: Cell, release: Host_Release, data: rawptr, len: int }

HOST_ARGS_INLINE :: 16
HOST_TEXT_CHECKED :: 64 << 10

NO_DEADLINE :: i64(0)
DEADLINE_PASSED :: i64(1)

Tracked_Block :: struct { prev, next: ^Tracked_Block, base: rawptr, _: uint }

Watch :: struct { next, prev: ^VM, on: bool }

Embed_State :: struct {
	handles:   Handle_Table,
	refs:      Handle_Table,
	pending:   Value,
	stopped:   Value,
	floor:     Handle_Scope,
	level:     u32,
	depth:     int,
	stopping:  bool,
	arming:    int,
	armed:     bool,
	cut:       bool,
	requested: bool,
	fp_foreign: bool,
	fp_host:   u64,
	limit_ns:  i64,
	deadline:  i64,
	wake:      Signal,
	stack:     [2]uintptr,
	bounds:    [2]uintptr,
	owner:     rawptr,
	away:      bool,
	console:   Host_Console,
	console_data: rawptr,
	resolve:   Host_Resolve,
	load:      Host_Load,
	loader_data: rawptr,
	watch:     Watch,
	blocks:    Tracked_Block,
	compat:    Compat,
}
when EMBED { Embed :: Embed_State } else { Embed :: struct {} }

when EMBED {
	foreign import embed_c "system:c"
	@(private = "file", default_calling_convention = "c")
	foreign embed_c {
		@(link_name = "abort") c_abort :: proc() -> ! ---
		@(link_name = "malloc") c_malloc :: proc(n: uint) -> rawptr ---
		@(link_name = "calloc") c_calloc :: proc(n, size: uint) -> rawptr ---
		@(link_name = "realloc") c_realloc :: proc(p: rawptr, n: uint) -> rawptr ---
		@(link_name = "free") c_free :: proc(p: rawptr) ---
	}

	misuse :: #force_no_inline proc "contextless" (what: string) -> ! {
		sys_write(STDERR, "day: ", what, "\n")
		c_abort()
	}

	when ODIN_ARCH == .amd64 {
		@(private = "file") FP_DEFAULT :: u64(0x1f80)
		@(private = "file") FP_MODE :: u64(0xffc0)
		@(private = "file", default_calling_convention = "none")
		foreign _ {
			@(link_name = "llvm.x86.sse.stmxcsr") llvm_stmxcsr :: proc(at: rawptr) ---
			@(link_name = "llvm.x86.sse.ldmxcsr") llvm_ldmxcsr :: proc(at: rawptr) ---
		}
		@(private = "file") fp_get :: proc "contextless" () -> u64 {
			mode: u32
			llvm_stmxcsr(&mode)
			return u64(mode)
		}
		@(private = "file") fp_set :: proc "contextless" (mode: u64) {
			mode := u32(mode)
			llvm_ldmxcsr(&mode)
		}
	} else {
		@(private = "file") FP_DEFAULT :: u64(0)
		@(private = "file") FP_MODE :: u64(0x07f7_ff07)
		@(private = "file", default_calling_convention = "none")
		foreign _ {
			@(link_name = "llvm.aarch64.get.fpcr") fp_get :: proc() -> u64 ---
			@(link_name = "llvm.aarch64.set.fpcr") fp_set :: proc(mode: u64) ---
		}
	}

	@(private = "file")
	handles_grow :: #force_no_inline proc "contextless" (t: ^Handle_Table, room := 1, most := HANDLE_CROWD) -> bool {
		if t.n + room > most { return false }
		cap := max(64, t.cap)
		for cap < t.n + room { cap *= 2 }
		cap = min(cap, most)
		slots := ([^]Handle_Slot)(c_realloc(t.slots, uint(cap * size_of(Handle_Slot))))
		if slots == nil { return false }
		t.slots, t.cap = slots, cap
		return true
	}

	handles_ready :: #force_inline proc "contextless" (vm: ^VM, room := 1) -> bool {
		t := &vm.embed.handles
		return intrinsics.expect(t.n + room <= t.cap, true) || handles_grow(t, room) || handles_refuse(vm, room)
	}

	host_ready :: proc "contextless" (vm: ^VM, handles: int) -> bool {
		if vm.heap.starved && !handle_check(vm, true) || !handles_ready(vm, handles) { return false }
		if finalizers_ready(vm) { return true }
		vm.embed.pending = vm.memory.error
		return false
	}

	@(private = "file")
	handles_cut :: #force_inline proc "contextless" (t: ^Handle_Table, n: int) {
		t.n = n
		if intrinsics.expect(t.cap == HANDLE_INDEX_MAX, false) && n < HANDLE_CROWD { t.cap = HANDLE_CROWD }
	}

	@(private = "file")
	handles_refuse :: #force_no_inline proc "contextless" (vm: ^VM, room: int) -> bool {
		t := &vm.embed.handles
		if t.n + room <= HANDLE_CROWD {
			vm.embed.pending = vm.memory.error
			return false
		}
		_, alive := enter(vm)
		if !alive { return false }
		if t.cap == HANDLE_CROWD { handles_grow(t, 4096, HANDLE_INDEX_MAX) }
		throw_range(vm, "Too many values are held; open and close a scope around repeated work")
		handle_fail(vm)
		return false
	}

	@(private = "file")
	handle_stamp :: #force_inline proc "contextless" (t: ^Handle_Table, index: int) -> u64 {
		t.serial += 1
		return (t.serial & HANDLE_SERIAL_MASK) << HANDLE_SERIAL_SHIFT | u64(index + 1) << HANDLE_INDEX_SHIFT
	}

	handle_new :: proc "contextless" (vm: ^VM, v: Value) -> Handle {
		if !is_cell(v) { return Handle(v) }
		t := &vm.embed.handles
		if !handles_ready(vm) { return FAILED }
		stamp := handle_stamp(t, t.n)
		t.slots[t.n] = {v, stamp}
		t.n += 1
		return Handle(stamp)
	}

	handle_get :: proc "contextless" (vm: ^VM, h: Handle) -> (v: Value, ok: bool) {
		if !is_cell(Value(h)) {
			v = Value(h)
			switch {
			case v == EMPTY: return UNDEFINED, true
			case v == EXC: return EXC, false
			case is_number(v): if !is_int(v) || u64(v) >> 32 == TAG_INT >> 32 { return v, true }
			case v == UNDEFINED || v == NULL || is_bool(v): return v, true
			}
			misuse("not a value")
		}
		t := &vm.embed.handles
		index := int(u64(h) >> HANDLE_INDEX_SHIFT & HANDLE_INDEX_MAX) - 1
		if index < 0 || index >= t.n || t.slots[index].stamp != u64(h) { misuse("a value was used after its scope closed, or in another VM") }
		return t.slots[index].value, true
	}

	handle_fail :: proc "contextless" (vm: ^VM) -> Handle {
		vm.embed.pending = take_exception(vm)
		return FAILED
	}

	handle_result :: proc "contextless" (vm: ^VM, v: Value, ok := true) -> Handle {
		if !handle_check(vm, ok) { return FAILED }
		return handle_new(vm, v)
	}

	handle_check :: proc "contextless" (vm: ^VM, ok: bool) -> bool {
		if ok && !vm.embed.stopping && !heap_spent(vm) { return true }
		if ok { throw_stack_overflow(vm) }
		handle_fail(vm)
		return false
	}

	ref_new :: proc "contextless" (vm: ^VM, v: Value) -> Handle {
		t := &vm.embed.refs
		index := t.free - 1
		if index < 0 {
			if t.n == t.cap && !handles_grow(t) {
				if t.n >= HANDLE_CROWD { misuse("too many references are held") }
				vm.embed.pending = vm.memory.error
				return 0
			}
			index = t.n
			t.n += 1
		} else { t.free = int(u64(t.slots[index].value) >> 32) }
		stamp := handle_stamp(t, index)
		t.slots[index] = {v, stamp}
		return Handle(stamp)
	}

	@(private = "file")
	ref_slot :: proc "contextless" (vm: ^VM, ref: Handle) -> int {
		t := &vm.embed.refs
		index := int(u64(ref) >> HANDLE_INDEX_SHIFT & HANDLE_INDEX_MAX) - 1
		if index < 0 || index >= t.n || t.slots[index].stamp != u64(ref) { misuse("a reference was used after it was dropped, or in another VM") }
		return index
	}

	ref_get :: proc "contextless" (vm: ^VM, ref: Handle) -> Value { return ref == 0 ? UNDEFINED : vm.embed.refs.slots[ref_slot(vm, ref)].value }

	ref_drop :: proc "contextless" (vm: ^VM, ref: Handle) {
		if ref == 0 { return }
		t := &vm.embed.refs
		index := ref_slot(vm, ref)
		t.slots[index] = {Value(u64(t.free) << 32 | u64(NULL)), 0}
		t.free = index + 1
	}

	scope_open :: proc "contextless" (vm: ^VM) -> Handle_Scope {
		vm.embed.level += 1
		return {u32(vm.embed.handles.n), vm.embed.level}
	}

	scope_close :: proc "contextless" (vm: ^VM, scope: Handle_Scope, keep: Value) -> Handle {
		e := &vm.embed
		if scope.level > e.level || scope.level <= e.floor.level || int(scope.n) > e.handles.n || scope.n < e.floor.n { misuse("a scope was closed twice or out of order") }
		handles_cut(&e.handles, int(scope.n))
		e.level = scope.level - 1
		return handle_new(vm, keep)
	}

	embed_roots :: proc "contextless" (vm: ^VM) {
		h, e := &vm.heap, &vm.embed
		mark_value(h, e.pending)
		mark_value(h, e.stopped)
		for s in e.handles.slots[:e.handles.n] { mark_value(h, s.value) }
		for s in e.refs.slots[:e.refs.n] { if s.stamp != 0 { mark_value(h, s.value) } }
		when QUICKJS { if e.compat.rt != nil { e.compat.roots(vm) } }
	}

	@(deferred_in_out = leave)
	enter :: #force_inline proc "contextless" (vm: ^VM) -> (outer: ^VM, alive: bool) { return enter_unscoped(vm) }

	@(private = "file")
	enter_unscoped :: #force_inline proc "contextless" (vm: ^VM) -> (outer: ^VM, alive: bool) {
		if vm.embed.depth == 0 || vm.embed.away { outer = enter_switching(vm) }
		when ODIN_DEBUG { if vm.embed.owner != rawptr(&thread_mark) { misuse("a VM was used from two threads at once") } }
		alive = intrinsics.expect(!vm.heap.collecting, true) || enter_spent(vm)
		vm.embed.depth += 1
		fp_enter(vm)
		return
	}

	@(private = "file")
	enter_spent :: #force_no_inline proc "contextless" (vm: ^VM) -> bool {
		if !vm.memory.poisoned { misuse("a finalizer called into the VM") }
		vm.embed.pending = vm.memory.error
		return false
	}

	leave :: #force_inline proc "contextless" (vm: ^VM, outer: ^VM, alive: bool) {
		vm.embed.depth -= 1
		if vm.embed.depth == 0 || outer != nil { leave_switching(vm, outer) }
		fp_leave(vm)
	}

	host_enter :: proc "contextless" (vm: ^VM) -> (outer: ^VM) {
		if vm.embed.depth == 0 || vm.embed.away { outer = enter_switching(vm) }
		if vm.heap.collecting && !vm.memory.poisoned { misuse("a finalizer called into the VM") }
		vm.embed.depth += 1
		return
	}

	host_leave :: proc "contextless" (vm, outer: ^VM) {
		if vm.embed.depth == 0 { misuse("a VM was left more often than it was entered") }
		if running_vm != vm { misuse("visits to VMs have to end in the reverse order") }
		vm.embed.depth -= 1
		if vm.embed.depth == 0 || outer != nil { leave_switching(vm, outer) }
	}

	@(private = "file")
	fp_enter :: #force_inline proc "contextless" (vm: ^VM) {
		mode := fp_get()
		vm.embed.fp_foreign = mode & FP_MODE != FP_DEFAULT
		if intrinsics.expect(vm.embed.fp_foreign, false) {
			vm.embed.fp_host = mode
			fp_set(FP_DEFAULT)
		}
	}

	@(private = "file")
	fp_leave :: #force_inline proc "contextless" (vm: ^VM) { if intrinsics.expect(vm.embed.fp_foreign, false) { fp_set(vm.embed.fp_host) } }

	@(private = "file", thread_local) thread_mark: u8

	@(private = "file")
	enter_switching :: #force_no_inline proc "contextless" (vm: ^VM) -> (outer: ^VM) {
		e := &vm.embed
		probe: u8 = ---
		at := uintptr(&probe)
		outer = running_vm
		if e.depth == 0 {
			when ODIN_DEBUG { e.owner = &thread_mark }
			e.bounds = e.stack[1] != 0 ? e.stack : stack_override
		}
		running_set(outer, vm)
		low, high := native_stack_bounds()
		if high == 0 { low, high = at, (at | 4095) + 1 }
		if at < low || at >= high { misuse("this thread runs on a stack Day does not know; describe it with day_set_stack") }
		if e.depth > 0 { return }
		vm.heap.stack_base = high
		vm.heap.turned = true
		if !shared_load(&vm.heap.exhausted) { stack_limits_set(vm, low, high) }
		if e.limit_ns != 0 { deadline_start(vm) }
		return
	}

	@(private = "file")
	running_set :: proc "contextless" (from, to: ^VM) {
		if from != nil { from.embed.away = true }
		if to != nil { to.embed.away = false }
		running_vm = to
		stack_override = to == nil ? {} : to.embed.bounds
	}

	@(private = "file")
	leave_switching :: #force_no_inline proc "contextless" (vm, outer: ^VM) {
		e := &vm.embed
		if e.depth > 0 {
			running_set(vm, outer)
			return
		}
		defer {
			running_set(vm, outer)
			e.away = false
		}
		vm.heap.refused = false
		if compile_holds(vm) { compile_visit(vm) }
		if e.limit_ns != 0 { intrinsics.atomic_store(&e.deadline, NO_DEADLINE) }
		if intrinsics.atomic_load(&e.arming) != 0 || intrinsics.atomic_load(&e.armed) { interrupt_end(vm) }
	}

	interrupt_end :: proc "contextless" (vm: ^VM) {
		if vm.embed.stopping { intrinsics.atomic_store(&vm.embed.requested, false) }
		vm.embed.stopping = false
		interrupt_settle(vm)
	}

	when QUICKJS {
		interrupt_poll :: proc "contextless" (vm: ^VM) {
			intrinsics.atomic_add(&vm.embed.arming, 1)
			intrinsics.atomic_store(&vm.embed.compat.polling, true)
			interrupt_catch(vm)
			intrinsics.atomic_sub(&vm.embed.arming, 1)
		}
	}

	interrupt_pending :: #force_inline proc "contextless" (vm: ^VM) -> bool {
		when QUICKJS {
			if intrinsics.atomic_load(&vm.embed.compat.polling) {
				intrinsics.atomic_store(&vm.embed.compat.polling, false)
				if vm.embed.compat.poll(vm) {
					intrinsics.atomic_store(&vm.embed.requested, true)
					stack_limits_close(vm)
				}
			}
		}
		return intrinsics.atomic_load(&vm.embed.requested) || intrinsics.atomic_load(&vm.embed.deadline) == DEADLINE_PASSED
	}

	interrupt_cut :: proc "contextless" (vm: ^VM) -> bool { return intrinsics.atomic_load(&vm.embed.cut) && interrupt_pending(vm) }

	interrupt :: proc "contextless" (vm: ^VM) {
		intrinsics.atomic_add(&vm.embed.arming, 1)
		intrinsics.atomic_store(&vm.embed.requested, true)
		interrupt_arm(vm)
		intrinsics.atomic_sub(&vm.embed.arming, 1)
	}

	@(private = "file")
	interrupt_arm :: proc "contextless" (vm: ^VM) {
		intrinsics.atomic_store(&vm.embed.armed, true)
		stack_limits_close(vm)
		interrupt_catch(vm)
	}

	@(private = "file")
	interrupt_catch :: proc "contextless" (vm: ^VM) {
		intrinsics.atomic_store(&vm.embed.armed, true)
		intrinsics.atomic_store(&vm.embed.cut, true)
		for &h in vm_region(vm).handlers { intrinsics.atomic_store_explicit(&h, op_interrupt, .Release) }
		signal_all(&vm.embed.wake)
	}

	@(private = "file")
	interrupt_settle :: proc "contextless" (vm: ^VM) {
		for intrinsics.atomic_load(&vm.embed.arming) != 0 { sys_yield() }
		intrinsics.atomic_store(&vm.embed.cut, false)
		intrinsics.atomic_store(&vm.embed.armed, false)
		table: [HANDLERS]Op_Handler = ---
		{
			context = runtime.default_context()
			handlers_fill(&table)
		}
		for h, i in table { intrinsics.atomic_store_explicit(&vm_region(vm).handlers[i], h, .Release) }
		intrinsics.atomic_store(&vm.heap.exhausted, vm.heap.refused)
		if !vm.heap.refused { stack_limits_reset(vm) }
		if interrupt_pending(vm) { interrupt_arm(vm) }
	}

	interrupt_throw :: proc "contextless" (vm: ^VM) -> (Value, bool) {
		e := &vm.embed
		if !e.stopping {
			e.stopping = true
			timed := !intrinsics.atomic_load(&e.requested)
			e.stopped = from_cell(new_error(vm, vm.protos[.Error], from_cell(str_from_utf8(vm, timed ? "Time limit exceeded" : "Interrupted"))))
		}
		return throw_value(vm, e.stopped)
	}

	op_interrupt :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
		#partial switch ins_op(i) {
		case .Nop: return #must_tail op_nop(i, pc, r, d, vm, k, t, m, acc)
		case .Exit: return #must_tail op_exit(i, pc, r, d, vm, k, t, m, acc)
		case .Resume: return #must_tail op_resume(i, pc, r, d, vm, k, t, m, acc)
		case .IterResult: return #must_tail op_iter_result(i, pc, r, d, vm, k, t, m, acc)
		case .LoopStep: return #must_tail op_loop_step(i, pc, r, d, vm, k, t, m, acc)
		}
		sync(vm, pc, r)
		if !interrupt_pending(vm) {
			interrupt_settle(vm)
			return #must_tail next(i, pc[-1:], r, d, vm, k, t, m, acc)
		}
		interrupt_throw(vm)
		return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0)
	}

	@(private = "file")
	stop_end :: proc "contextless" (vm: ^VM) {
		if vm.embed.stopping && vm.heap.refused { vm.heap.refused, vm.heap.scrub = false, true }
		vm.embed.stopping = false
	}

	time_limit_set :: proc "contextless" (vm: ^VM, ns: i64) -> bool {
		e := &vm.embed
		if ns > 0 && !watch_add(vm) { return false }
		if ns == 0 { intrinsics.atomic_store(&e.deadline, NO_DEADLINE) }
		e.limit_ns = ns
		if ns > 0 && e.depth > 0 { deadline_start(vm) }
		if !interrupt_pending(vm) { stop_end(vm) }
		return true
	}

	@(private = "file")
	deadline_start :: proc "contextless" (vm: ^VM) {
		e := &vm.embed
		now := time.tick_now()._nsec
		at := e.limit_ns > max(i64) - now ? max(i64) : now + e.limit_ns
		intrinsics.atomic_store(&e.deadline, at)
		if intrinsics.atomic_load(&watch.until) <= at { return }
		watch_wake(vm)
	}

	@(private = "file")
	watch: struct { lock: Lock, changed: Signal, until: i64, first: ^VM, thread: Thread, run: uint, running, forks: bool }

	@(private = "file")
	fork_begins :: proc "c" () { lock(&watch.lock) }

	@(private = "file")
	fork_ends :: proc "c" () { unlock(&watch.lock) }

	@(private = "file")
	fork_made_this :: proc "c" () {
		for vm := watch.first; vm != nil; vm = vm.embed.watch.next { intrinsics.atomic_store(&vm.embed.arming, 0) }
		intrinsics.atomic_store(&watch.until, max(i64))
		watch.lock, watch.changed, watch.running = 0, 0, false
	}

	@(private = "file")
	watch_run :: proc "contextless" () -> bool {
		if watch.running { return true }
		if !watch.forks {
			if !sys_forks(fork_begins, fork_ends, fork_made_this) { return false }
			watch.forks = true
		}
		watch.run += 1
		watch.thread, watch.running = sys_thread_open(WATCH_STACK, watch_main, rawptr(uintptr(watch.run)))
		return watch.running
	}

	@(private = "file")
	watch_wake :: proc "contextless" (vm: ^VM) {
		lock(&watch.lock)
		if watch_run() { signal_all(&watch.changed) } else {
			intrinsics.atomic_store(&vm.embed.deadline, DEADLINE_PASSED)
			interrupt_arm(vm)
		}
		unlock(&watch.lock)
	}

	@(private = "file")
	watch_scan :: proc "contextless" (now: i64) -> (next: i64) {
		next = max(i64)
		for vm := watch.first; vm != nil; vm = vm.embed.watch.next {
			e := &vm.embed
			at := intrinsics.atomic_load(&e.deadline)
			if at <= DEADLINE_PASSED { continue }
			if at > now {
				next = min(next, at)
				continue
			}
			intrinsics.atomic_add(&e.arming, 1)
			if _, late := intrinsics.atomic_compare_exchange_strong(&e.deadline, at, DEADLINE_PASSED); late { interrupt_arm(vm) }
			intrinsics.atomic_sub(&e.arming, 1)
		}
		return
	}

	@(private = "file")
	watch_main :: proc "c" (data: rawptr) -> rawptr {
		lock(&watch.lock)
		for watch.run == uint(uintptr(data)) {
			now := time.tick_now()._nsec
			at := watch_scan(now)
			intrinsics.atomic_store(&watch.until, at)
			if watch_scan(now) < at { continue }
			signal_wait(&watch.changed, &watch.lock, at == max(i64) ? 0 : at - now)
		}
		unlock(&watch.lock)
		return nil
	}

	@(private = "file") WATCH_STACK :: 256 << 10

	@(private = "file")
	watch_add :: proc "contextless" (vm: ^VM) -> bool {
		lock(&watch.lock)
		defer unlock(&watch.lock)
		if !watch_run() { return false }
		if vm.embed.watch.on { return true }
		vm.embed.watch = {next = watch.first, on = true}
		if watch.first != nil { watch.first.embed.watch.prev = vm }
		watch.first = vm
		return true
	}

	@(private = "file")
	watch_remove :: proc "contextless" (vm: ^VM) {
		w := &vm.embed.watch
		if !w.on { return }
		lock(&watch.lock)
		if w.prev != nil { w.prev.embed.watch.next = w.next } else { watch.first = w.next }
		if w.next != nil { w.next.embed.watch.prev = w.prev }
		last, t := watch.first == nil && watch.running, watch.thread
		if last {
			watch.run += 1
			watch.running = false
			signal_all(&watch.changed)
		}
		unlock(&watch.lock)
		if last { sys_thread_join(t) }
	}

	@(private = "file")
	tracked_link :: proc "contextless" (list, b: ^Tracked_Block) {
		b.prev, b.next = list, list.next
		if list.next != nil { list.next.prev = b }
		list.next = b
	}

	@(private = "file")
	tracked_unlink :: proc "contextless" (b: ^Tracked_Block) {
		b.prev.next = b.next
		if b.next != nil { b.next.prev = b.prev }
	}

	@(private = "file")
	tracked_proc :: proc(data: rawptr, mode: runtime.Allocator_Mode, size, align: int, old: rawptr, old_size: int, loc := #caller_location) -> ([]byte, runtime.Allocator_Error) {
		list := (^Tracked_Block)(data)
		b := old == nil ? nil : (^Tracked_Block)(uintptr(old) - size_of(Tracked_Block))
		#partial switch mode {
		case .Alloc, .Alloc_Non_Zeroed, .Resize, .Resize_Non_Zeroed:
			zeroed := mode == .Alloc || mode == .Resize
			if b != nil && align <= 16 && b.base == b {
				tracked_unlink(b)
				grown := (^Tracked_Block)(c_realloc(b, uint(size + size_of(Tracked_Block))))
				tracked_link(list, grown == nil ? b : grown)
				if grown == nil { return nil, .Out_Of_Memory }
				grown.base = grown
				out := ([^]byte)(uintptr(grown) + size_of(Tracked_Block))
				if zeroed && size > old_size { runtime.mem_zero(out[old_size:], size - old_size) }
				return out[:size], nil
			}
			slack := align > 16 ? align : 0
			bytes := uint(size + size_of(Tracked_Block) + slack)
			base := zeroed ? c_calloc(1, bytes) : c_malloc(bytes)
			if base == nil { return nil, .Out_Of_Memory }
			at := uintptr(base) + size_of(Tracked_Block)
			if slack > 0 { at = (at + uintptr(align) - 1) &~ (uintptr(align) - 1) }
			made := (^Tracked_Block)(at - size_of(Tracked_Block))
			made.base = base
			tracked_link(list, made)
			if b != nil {
				runtime.mem_copy_non_overlapping(rawptr(at), old, min(size, old_size))
				tracked_unlink(b)
				c_free(b.base)
			}
			return ([^]byte)(at)[:size], nil
		case .Free:
			if b == nil { return nil, nil }
			tracked_unlink(b)
			c_free(b.base)
			return nil, nil
		case .Query_Features:
			(^runtime.Allocator_Mode_Set)(old)^ = {.Alloc, .Alloc_Non_Zeroed, .Resize, .Resize_Non_Zeroed, .Free, .Query_Features}
			return nil, nil
		}
		return nil, .Mode_Not_Implemented
	}

	vm_embed_init :: proc(vm: ^VM) {
		vm.ctx.allocator = {tracked_proc, &vm.embed.blocks}
		vm.ctx.temp_allocator = {tracked_proc, &vm.embed.blocks}
		seed := u64(time.tick_now()._nsec) ~ u64(uintptr(vm)) >> 12
		vm.embed.handles.serial, vm.embed.refs.serial = seed & HANDLE_SERIAL_MASK, seed >> 20 & HANDLE_SERIAL_MASK
	}

	vm_destroy :: proc "contextless" (vm: ^VM) {
		e := &vm.embed
		if e.depth != 0 || vm.heap.collecting && !vm.memory.poisoned { misuse("a VM was freed while it was running") }
		watch_remove(vm)
		for intrinsics.atomic_load(&e.arming) != 0 { sys_yield() }
		atomics_abandon(vm)
		context = vm.ctx
		tree_drop(vm)
		block_drop(vm)
		vm.heap.collecting = true
		heap_destroy(vm)
		re_context_destroy(&vm.regexp)
		runtime.heap_free(vm.builtins.json_writer.buf)
		c_free(e.handles.slots)
		c_free(e.refs.slots)
		for b := e.blocks.next; b != nil; {
			next := b.next
			c_free(b.base)
			b = next
		}
		region_close(vm)
	}

	host_console_write :: proc "contextless" (vm: ^VM, fd: int, text: string) -> bool {
		if vm.embed.console == nil { return false }
		fp_leave(vm)
		vm.embed.console(vm.embed.console_data, fd == STDERR, raw_data(text), len(text))
		fp_enter(vm)
		return true
	}

	@(private = "file")
	host_invoke :: proc "contextless" (vm: ^VM, self, target: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
		if native_stack_low(vm) { return throw_stack_overflow(vm) }
		e := &vm.embed
		f := (^Host_Function)(vm.callee)
		if !handles_ready(vm, argc + 2) {
			thrown := e.pending
			e.pending = EMPTY
			return throw_value(vm, thrown)
		}
		n, floor, level := e.handles.n, e.floor, e.level
		inline: [HOST_ARGS_INLINE]Handle = ---
		values := ([^]Handle)(&inline)
		if argc > HOST_ARGS_INLINE {
			values = ([^]Handle)(c_malloc(uint(argc) * size_of(Handle)))
			if values == nil { return memory_throw(vm) }
		}
		for v, i in args[:argc] { values[i] = handle_new(vm, v) }
		info := Host_Arguments{f.user, handle_new(vm, self), handle_new(vm, target), values, uint(argc)}
		e.floor = {u32(e.handles.n), level}
		fp_leave(vm)
		result := f.callback(vm, &info)
		fp_enter(vm)
		if argc > HOST_ARGS_INLINE { c_free(values) }
		if intrinsics.expect(vm.memory.poisoned, false) { out_of_memory(vm) }
		res, ok = handle_get(vm, result)
		handles_cut(&e.handles, n)
		e.floor, e.level = floor, level
		thrown := e.pending
		e.pending = EMPTY
		if ok { return }
		if thrown == EMPTY { return throw_type(vm, "%s failed without an exception", f.name) }
		return throw_value(vm, thrown)
	}

	@(private = "file")
	host_call :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return host_invoke(vm, this, UNDEFINED, args, argc) }

	@(private = "file")
	host_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
		name := (^Host_Function)(vm.callee).name
		res = host_invoke(vm, UNDEFINED, this, args, argc) or_return
		if !is_object(res) { return throw_type(vm, "Constructor %s must return an object", name) }
		return res, true
	}

	@(private = "file")
	host_function_finalize :: proc "contextless" (vm: ^VM, c: ^Cell) {
		f := (^Host_Function)(c)
		f.release(f.user)
	}

	host_function_new :: proc "contextless" (vm: ^VM, name: string, length: int, callback: Host_Callback, data: rawptr, release: Host_Release) -> ^Host_Function {
		text := str_from_utf8(vm, name)
		shape := shape_root(vm, vm.protos[.Function], .Native_Function, 0)
		f := (^Host_Function)(alloc_uninit(vm, size_of(Host_Function)))
		cell_set_header(f, shape.header)
		f.bf = empty_elements()
		f.call, f.name, f.length = host_call, text, u16(clamp(length, 0, int(max(u16))))
		f.data = {UNDEFINED, UNDEFINED}
		f.flags += {.Callable, .Exotic}
		f.callback, f.user, f.release = callback, data, release
		barrier_cell(vm, f)
		if release != nil { gc_finalizer(vm, f, host_function_finalize) }
		return f
	}

	host_constructor_init :: proc "contextless" (vm: ^VM, f: ^Host_Function, prototype: ^Object) {
		f.construct = host_construct
		f.flags += {.Constructor}
		fn_materialize(vm, f)
		put(vm, f, vm.names.prototype, from_cell(prototype), {})
		put(vm, prototype, vm.names.constructor, from_cell(f), ATTR_HIDDEN)
	}

	@(private = "file")
	host_object_finalize :: proc "contextless" (vm: ^VM, c: ^Cell) {
		o := (^Host_Object)(c)
		o.class.finalize(o.data)
	}

	host_object_new :: proc "contextless" (vm: ^VM, class: ^Host_Class, data: rawptr, proto: ^Object) -> ^Host_Object {
		o := (^Host_Object)(new_object_kind(vm, .Host, size_of(Host_Object), proto))
		o.class, o.data = class, data
		if class.finalize != nil { gc_finalizer(vm, o, host_object_finalize) }
		return o
	}

	@(private = "file")
	host_memory_finalize :: proc "contextless" (vm: ^VM, c: ^Cell) {
		m := (^Host_Memory)(c)
		gc_external(vm, -m.len)
		m.release(m.data)
	}

	host_buffer_new :: proc "contextless" (vm: ^VM, bytes: [^]u8, len: int, release: Host_Release, data: rawptr) -> ^Array_Buffer {
		m := (^Host_Memory)(alloc(vm, size_of(Host_Memory), .Bytes))
		m.release, m.data = release, data
		b := buffer_new_empty(vm, vm.protos[.Array_Buffer])
		b.data, b.store = bytes, m
		b.len, b.cap, b.max_len = len, len, len
		barrier(vm, b, from_cell(m))
		if release != nil {
			m.len = len
			gc_external(vm, len)
			gc_finalizer(vm, m, host_memory_finalize)
		}
		return b
	}

	@(private = "file")
	host_text :: proc(vm: ^VM, h: Handle) -> (text: string, ok: bool) {
		v: Value
		v, ok = handle_get(vm, h)
		if !ok {
			vm.exception = vm.embed.pending
			vm.embed.pending = EMPTY
			return
		}
		if v == UNDEFINED || v == NULL { return "", false }
		return source_text(vm, to_str(vm, v) or_return)
	}

	@(private = "file")
	host_module_resolve :: proc(vm: ^VM, specifier, referrer: string) -> (name: string, ok: bool) {
		scope := scope_open(vm)
		defer scope_close(vm, scope, UNDEFINED)
		a := host_cstring(vm, specifier) or_return
		defer delete(a)
		b := host_cstring(vm, referrer) or_return
		defer delete(b)
		fp_leave(vm)
		given := vm.embed.resolve(vm, vm.embed.loader_data, a, b)
		fp_enter(vm)
		if vm.memory.poisoned { out_of_memory(vm) }
		return host_text(vm, given)
	}

	@(private = "file")
	host_module_load :: proc(vm: ^VM, name, type: string) -> (text: string, m: ^Module, ok: bool) {
		scope := scope_open(vm)
		defer scope_close(vm, scope, UNDEFINED)
		a := host_cstring(vm, name) or_return
		defer delete(a)
		b := host_cstring(vm, type) or_return
		defer delete(b)
		if vm.embed.load == nil { return }
		fp_leave(vm)
		given := vm.embed.load(vm, vm.embed.loader_data, a, b)
		fp_enter(vm)
		if vm.memory.poisoned { out_of_memory(vm) }
		if v, valid := handle_get(vm, given); valid && type == "" { if m = module_of(vm, v); m != nil { return "", m, true } }
		text, ok = host_text(vm, given)
		return
	}

	@(private = "file")
	host_module_meta :: proc(vm: ^VM, name: string, meta: ^Object) { put(vm, meta, vm.names.url, from_cell(str_from_utf8(vm, name))) }

	@(private = "file")
	host_cstring :: proc(vm: ^VM, s: string) -> (text: cstring, ok: bool) {
		out := make_or_throw(vm, u8, len(s) + 1) or_return
		copy(out, s)
		return cstring(raw_data(out)), true
	}

	Host_Rescue :: struct { using rescue: Rescue, from: ^VM, scope: Handle_Scope, floor: Handle_Scope, depth: int, alive: bool }

	@(deferred_in = finish)
	begin :: #force_inline proc "contextless" (vm: ^VM, r: ^Host_Rescue, jumped: i32) -> bool { return jumped != 0 ? host_unwind(r) : r.alive }

	host_open :: #force_no_inline proc "contextless" (vm: ^VM, r: ^Host_Rescue) -> rawptr {
		r.from, r.alive = enter_unscoped(vm)
		rescue_open(vm, r, false)
		e := &vm.embed
		r.scope, r.floor, r.depth = {u32(e.handles.n), e.level}, e.floor, e.depth
		return &r.buf
	}

	finish :: #force_no_inline proc "contextless" (vm: ^VM, r: ^Host_Rescue, _: i32) {
		r.vm.memory.rescue = r.outer
		leave(r.vm, r.from, r.alive)
	}

	@(private = "file")
	host_unwind :: #force_no_inline proc "contextless" (r: ^Host_Rescue) -> bool {
		vm := rescue_unwind(r)
		e := &vm.embed
		handles_cut(&e.handles, int(r.scope.n))
		e.level = r.scope.level
		e.floor, e.depth = r.floor, r.depth
		e.pending, vm.exception = vm.memory.error, EMPTY
		return false
	}

	intrinsics_freeze :: proc "contextless" (vm: ^VM) -> (ok: bool) {
		add :: proc "contextless" (vm: ^VM, seen: ^Collection, work: ^Object, v: Value) -> bool {
			if !is_object(v) || collection_has(vm, seen, Set_Entry, v) { return true }
			return set_put(vm, seen, v) && array_append(vm, work, v)
		}
		seen := collection_new(vm, .Set, vm.protos[.Set])
		work := new_array(vm, 0)
		add(vm, seen, work, from_cell(vm.global)) or_return
		for p in vm.protos { if p != nil { add(vm, seen, work, from_cell(p)) or_return } }
		for next := 0; next < int(elem_hdr(work).len); next += 1 {
			o := as_object(work.bf[next])
			keys := own_keys(vm, o, .All) or_return
			for i in 0 ..< int(elem_hdr(keys).len) {
				key := to_key(vm, keys.bf[i]) or_return
				p := get_own(vm, o, key) or_return
				if !p.found { continue }
				if .Accessor in p.attrs {
					a := (^Accessor)(uintptr(p.value))
					add(vm, seen, work, a.get) or_return
					add(vm, seen, work, a.set) or_return
				} else { add(vm, seen, work, p.value) or_return }
				if o != vm.global || .Configurable not_in p.attrs { continue }
				d := Prop_Desc{mask = {.Configurable}, value = EMPTY, get = EMPTY, set = EMPTY}
				if .Accessor not_in p.attrs { d.mask += {.Writable} }
				define_own(vm, o, key, d, true) or_return
			}
			if o != vm.global && o.kind != .Typed_Array { set_integrity(vm, o, true) or_return }
			if proto := get_prototype_of(vm, o) or_return; proto != nil { add(vm, seen, work, from_cell(proto)) or_return }
		}
		return true
	}

	host_loader_set :: proc "contextless" (vm: ^VM, resolve: Host_Resolve, load: Host_Load, data: rawptr) {
		vm.embed.resolve, vm.embed.load, vm.embed.loader_data = resolve, load, data
		vm.modules.host = resolve == nil || load == nil ? {} : {host_module_resolve, host_module_load, host_module_meta}
	}
}
