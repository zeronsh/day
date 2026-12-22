package day

import "base:intrinsics"
import "core:time"

Atomic_Op :: enum u8 { Add, And, Compare_Exchange, Exchange, Or, Sub, Xor }

Waiter :: struct {
	addr:         rawptr,
	prev, next:   ^Waiter,
	next_async:   ^Waiter,
	wake:         ^Signal,
	deadline:     time.Tick,
	has_deadline: bool,
	notified:     bool,
	slot:         int,
}

Wait_State :: struct {
	wake:     Signal,
	pending:  ^Waiter,
	promises: ^Object,
}

@(private="file")
waiters: struct {
	mutex:       Lock,
	first, last: ^Waiter,
}

@(private="file")
waiter_append :: proc "contextless" (w: ^Waiter) {
	w.prev = waiters.last
	if waiters.last != nil { waiters.last.next = w } else { waiters.first = w }
	waiters.last = w
}

@(private="file")
waiter_remove :: proc "contextless" (w: ^Waiter) {
	if w.prev != nil { w.prev.next = w.next } else { waiters.first = w.next }
	if w.next != nil { w.next.prev = w.prev } else { waiters.last = w.prev }
	w.prev, w.next = nil, nil
}

waiters_orphan :: proc "contextless" (block: ^Shared_Block) {
	lock(&waiters.mutex)
	for w := waiters.first; w != nil; w = w.next {
		if uintptr(w.addr) - uintptr(block.data) < uintptr(max(block.max_len, 1)) { w.addr = nil }
	}
	unlock(&waiters.mutex)
}

@(private="file")
atomic_receiver :: proc "contextless" (vm: ^VM, args: [^]Value, argc: int, waitable: bool, write := false) -> (ta: ^Typed_Array, len: int, ok: bool) {
	v := arg(args, argc, 0)
	ta, len = typed_validate(vm, v, write) or_return
	if waitable ? ta.elem == .Int32 || ta.elem == .BigInt64 : !elem_is_float(ta.elem) && ta.elem != .Uint8_Clamped { return ta, len, true }
	throw_type(vm, "%s is not a valid typed array for this Atomics operation", elem_names[ta.elem])
	return
}

@(private="file")
atomic_index :: proc "contextless" (vm: ^VM, v: Value, len: int) -> (i: int, ok: bool) {
	n := to_index(vm, v) or_return
	if n >= i64(len) {
		throw_range(vm, "Invalid atomic access index")
		return 0, false
	}
	return int(n), true
}

@(private="file")
atomic_operand :: proc "contextless" (vm: ^VM, e: Elem_Type, v: Value) -> (bits: u64, number: Value, ok: bool) {
	if elem_is_big(e) {
		b := to_bigint(vm, v) or_return
		return big_to_u64(b), from_cell(b), true
	}
	f := to_integer(vm, v) or_return
	number = from_f64(f == 0 ? 0 : f)
	return elem_raw_bits(e, number), number, true
}

@(private="file")
atomic_address :: proc "contextless" (vm: ^VM, ta: ^Typed_Array, i: int) -> (p: rawptr, ok: bool) {
	typed_in_bounds(vm, ta) or_return
	if i >= ta.len {
		throw_range(vm, "Invalid atomic access index")
		return nil, false
	}
	return ta.data[i << ta.shift:], true
}

@(private="file")
atomic_apply :: proc "contextless" (op: Atomic_Op, p: ^$T, v, expected: T) -> T {
	switch op {
	case .Add:              return intrinsics.atomic_add(p, v)
	case .Sub:              return intrinsics.atomic_sub(p, v)
	case .And:              return intrinsics.atomic_and(p, v)
	case .Or:               return intrinsics.atomic_or(p, v)
	case .Xor:              return intrinsics.atomic_xor(p, v)
	case .Exchange:         return intrinsics.atomic_exchange(p, v)
	case .Compare_Exchange: old, _ := intrinsics.atomic_compare_exchange_strong(p, expected, v); return old
	}
	return 0
}

@(private="file")
atomic_run :: proc "contextless" (op: Atomic_Op, p: rawptr, shift: u8, v, expected: u64) -> u64 {
	switch shift {
	case 0: return u64(atomic_apply(op, (^u8)(p), u8(v), u8(expected)))
	case 1: return u64(atomic_apply(op, (^u16)(p), u16(v), u16(expected)))
	case 2: return u64(atomic_apply(op, (^u32)(p), u32(v), u32(expected)))
	}
	return atomic_apply(op, (^u64)(p), v, expected)
}

@(private="file")
read_modify_write :: proc "contextless" ($OP: Atomic_Op) -> Native_Fn {
	return proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
		ta, len := atomic_receiver(vm, args, argc, false, true) or_return
		i := atomic_index(vm, arg(args, argc, 1), len) or_return
		v, _ := atomic_operand(vm, ta.elem, arg(args, argc, 2)) or_return
		expected: u64
		when OP == .Compare_Exchange {
			expected = v
			v, _ = atomic_operand(vm, ta.elem, arg(args, argc, 3)) or_return
		}
		p := atomic_address(vm, ta, i) or_return
		old := atomic_run(OP, p, ta.shift, v, expected)
		return elem_load(vm, ([^]u8)(&old), ta.elem), true
	}
}

atomics_load :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ta, len := atomic_receiver(vm, args, argc, false) or_return
	i := atomic_index(vm, arg(args, argc, 1), len) or_return
	p := atomic_address(vm, ta, i) or_return
	raw: u64
	switch ta.shift {
	case 0: raw = u64(intrinsics.atomic_load((^u8)(p)))
	case 1: raw = u64(intrinsics.atomic_load((^u16)(p)))
	case 2: raw = u64(intrinsics.atomic_load((^u32)(p)))
	case 3: raw = intrinsics.atomic_load((^u64)(p))
	}
	return elem_load(vm, ([^]u8)(&raw), ta.elem), true
}

atomics_store :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ta, len := atomic_receiver(vm, args, argc, false, true) or_return
	i := atomic_index(vm, arg(args, argc, 1), len) or_return
	bits, number := atomic_operand(vm, ta.elem, arg(args, argc, 2)) or_return
	p := atomic_address(vm, ta, i) or_return
	switch ta.shift {
	case 0: intrinsics.atomic_store((^u8)(p), u8(bits))
	case 1: intrinsics.atomic_store((^u16)(p), u16(bits))
	case 2: intrinsics.atomic_store((^u32)(p), u32(bits))
	case 3: intrinsics.atomic_store((^u64)(p), bits)
	}
	return number, true
}

atomics_is_lock_free :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	n := to_integer(vm, arg(args, argc, 0)) or_return
	return from_bool(n == 1 || n == 2 || n == 4 || n == 8), true
}

atomics_pause :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	v := arg(args, argc, 0)
	if v != UNDEFINED && (!is_number(v) || f64_trunc(as_num(v)) != as_num(v) || abs(as_num(v)) == F64_INF) { return throw_type(vm, "Atomics.pause argument must be an integer") }
	intrinsics.cpu_relax()
	return UNDEFINED, true
}

@(private="file")
wait_string :: proc "contextless" (vm: ^VM, s: string) -> Value { return key_to_value(vm, atom(vm, s)) }

@(private="file")
wait_result :: proc "contextless" (vm: ^VM, async: bool, value: Value) -> Value {
	if value == EMPTY { return UNDEFINED }
	o := new_object(vm, vm.protos[.Object], 2)
	put(vm, o, atom(vm, "async"), from_bool(async))
	put(vm, o, vm.names.value, value)
	return from_cell(o)
}

@(private="file")
wait_blocking :: proc "contextless" (vm: ^VM, addr: rawptr, deadline: time.Tick, timed: bool) -> (notified: bool) {
	own: Signal
	cond := &own
	when EMBED { cond = &vm.embed.wake }
	w := Waiter{addr = addr, wake = cond}
	waiter_append((^Waiter)(rawptr(&w)))
	for !w.notified {
		seen := intrinsics.atomic_load(cond)
		when EMBED { if interrupt_pending(vm) { break } }
		left := timed ? time.tick_diff(time.tick_now(), deadline) : 0
		if timed && left <= 0 { break }
		signal_wait_since(cond, seen, &waiters.mutex, i64(left))
	}
	if !w.notified { waiter_remove((^Waiter)(rawptr(&w))) }
	return w.notified
}

@(private="file")
wait_forget :: proc "contextless" (vm: ^VM, slot: int) {
	promises := vm.builtins.waits.promises
	promises.bf[slot] = EMPTY
	elem_hdr(promises).len = u32(slot)
}

@(private="file")
do_wait :: proc "contextless" (vm: ^VM, args: [^]Value, argc: int, async: bool) -> (res: Value, ok: bool) {
	ta, len := atomic_receiver(vm, args, argc, true) or_return
	if ta.buffer == nil || .Shared not_in ta.buffer.bflags { return throw_type(vm, "Atomics.wait requires a typed array on a SharedArrayBuffer") }
	i := atomic_index(vm, arg(args, argc, 1), len) or_return
	expected: u64
	if elem_is_big(ta.elem) {
		b := to_bigint(vm, arg(args, argc, 2)) or_return
		expected = big_to_u64(b)
	} else {
		n := to_int32(vm, arg(args, argc, 2)) or_return
		expected = u64(u32(n))
	}
	ms := to_number(vm, arg(args, argc, 3)) or_return
	timed := ms == ms && ms < 9e15
	ms = max(ms, 0)
	addr := atomic_address(vm, ta, i) or_return
	deadline: time.Tick
	if timed { deadline = time.tick_add(time.tick_now(), time.Duration(min(ms, 9e12) * f64(time.Millisecond))) }
	promise: ^Object
	slot: int
	waiter: ^Waiter
	context = vm.ctx
	defer if waiter != nil { free(waiter) }
	if async {
		waiter = raw_data(make_or_throw(vm, Waiter, 1) or_return)
		promise = promise_new(vm)
		if vm.builtins.waits.promises == nil { vm.builtins.waits.promises = new_array(vm, 0) }
		slot = int(elem_hdr(vm.builtins.waits.promises).len)
		array_append(vm, vm.builtins.waits.promises, from_cell(promise)) or_return
	}

	lock(&waiters.mutex)
	current := ta.shift == 2 ? u64(intrinsics.atomic_load((^u32)(addr))) : intrinsics.atomic_load((^u64)(addr))
	if current != expected {
		unlock(&waiters.mutex)
		s := wait_string(vm, "not-equal")
		if !async { return s, true }
		wait_forget(vm, slot)
		return wait_result(vm, false, s), true
	}
	if !async {
		notified := wait_blocking(vm, addr, deadline, timed)
		unlock(&waiters.mutex)
		when EMBED { if !notified && interrupt_pending(vm) { return interrupt_throw(vm) } }
		return wait_string(vm, notified ? "ok" : "timed-out"), true
	}
	if timed && ms == 0 {
		unlock(&waiters.mutex)
		wait_forget(vm, slot)
		return wait_result(vm, false, wait_string(vm, "timed-out")), true
	}
	{
		state := &vm.builtins.waits
		w := waiter
		waiter = nil
		w.addr, w.wake, w.deadline, w.has_deadline = addr, &state.wake, deadline, timed
		w.slot = slot
		w.next_async = state.pending
		state.pending = w
		waiter_append(w)
	}
	unlock(&waiters.mutex)
	gc_external(vm, size_of(Waiter))
	return wait_result(vm, true, from_cell(promise)), true
}

atomics_wait :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return do_wait(vm, args, argc, false) }
atomics_wait_async :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return do_wait(vm, args, argc, true) }

atomics_notify :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ta, len := atomic_receiver(vm, args, argc, true) or_return
	i := atomic_index(vm, arg(args, argc, 1), len) or_return
	count := F64_INF
	if v := arg(args, argc, 2); v != UNDEFINED { count = max(to_integer(vm, v) or_return, 0) }
	if ta.buffer == nil || .Shared not_in ta.buffer.bflags { return from_int(0), true }
	addr := atomic_address(vm, ta, i) or_return
	woken := 0
	lock(&waiters.mutex)
	for w := waiters.first; w != nil && f64(woken) < count; {
		next := w.next
		if w.addr == addr {
			waiter_remove(w)
			w.notified = true
			signal_all(w.wake)
			woken += 1
		}
		w = next
	}
	unlock(&waiters.mutex)
	return from_i64(i64(woken)), true
}

atomics_waits_pending :: proc "contextless" (vm: ^VM) -> (any, timed: bool) {
	for w := vm.builtins.waits.pending; w != nil; w = w.next_async { any, timed = true, timed || w.has_deadline || w.notified }
	return
}

atomics_poll :: proc "contextless" (vm: ^VM, until: time.Tick, bounded: bool) -> (settled: int) {
	state := &vm.builtins.waits
	done: ^Waiter
	lock(&waiters.mutex)
	for state.pending != nil {
		now := time.tick_now()
		limit, limited := until, bounded
		link := &state.pending
		for w := link^; w != nil; w = link^ {
			expired := w.has_deadline && time.tick_diff(now, w.deadline) <= 0
			if w.notified || expired {
				if !w.notified { waiter_remove(w) }
				link^ = w.next_async
				w.next_async = done
				done = w
				continue
			}
			if w.has_deadline && (!limited || time.tick_diff(limit, w.deadline) < 0) { limit, limited = w.deadline, true }
			link = &w.next_async
		}
		if done != nil || (bounded && time.tick_diff(now, until) <= 0) { break }
		if limited {
			signal_wait(&state.wake, &waiters.mutex, i64(max(time.tick_diff(now, limit), 1)))
		} else { signal_wait(&state.wake, &waiters.mutex) }
	}
	unlock(&waiters.mutex)
	context = vm.ctx
	for done != nil {
		w := done
		done = w.next_async
		promise := (^Promise)(as_object(state.promises.bf[w.slot]))
		state.promises.bf[w.slot] = UNDEFINED
		promise_resolve(vm, promise, wait_string(vm, w.notified ? "ok" : "timed-out"))
		free(w)
		gc_external(vm, -size_of(Waiter))
		settled += 1
	}
	if settled > 0 {
		slots := elem_hdr(state.promises)
		for slots.len > 0 && state.promises.bf[slots.len - 1] == UNDEFINED { wait_forget(vm, int(slots.len) - 1) }
	}
	if state.pending == nil { state.promises = nil }
	return settled
}

atomics_abandon :: proc "contextless" (vm: ^VM) {
	lock(&waiters.mutex)
	for w := vm.builtins.waits.pending; w != nil; w = w.next_async { if !w.notified { waiter_remove(w) } }
	unlock(&waiters.mutex)
}

@(private = "file")
build_atomics :: proc "contextless" (vm: ^VM, o: ^Object) {
	build_open(vm, o, 15)
	def_fn(vm, o, "add", 3, read_modify_write(.Add))
	def_fn(vm, o, "and", 3, read_modify_write(.And))
	def_fn(vm, o, "compareExchange", 4, read_modify_write(.Compare_Exchange))
	def_fn(vm, o, "exchange", 3, read_modify_write(.Exchange))
	def_fn(vm, o, "isLockFree", 1, atomics_is_lock_free)
	def_fn(vm, o, "load", 2, atomics_load)
	def_fn(vm, o, "notify", 3, atomics_notify)
	def_fn(vm, o, "or", 3, read_modify_write(.Or))
	def_fn(vm, o, "pause", 0, atomics_pause)
	def_fn(vm, o, "store", 3, atomics_store)
	def_fn(vm, o, "sub", 3, read_modify_write(.Sub))
	def_fn(vm, o, "wait", 4, atomics_wait)
	def_fn(vm, o, "waitAsync", 4, atomics_wait_async)
	def_fn(vm, o, "xor", 3, read_modify_write(.Xor))
	def_tag(vm, o, "Atomics")
}

init_atomics :: proc(vm: ^VM) { global_lazy(vm, "Atomics", build_atomics) }
