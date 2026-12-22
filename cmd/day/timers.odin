package main

import "core:time"
import day "../../src"

Timer :: struct {
	deadline: time.Tick,
	interval: time.Duration,
	seq:      int,
	slot:     int,
	id:       int,
	repeat:   bool,
}

Timers :: struct {
	pending:    [dynamic]Timer,
	free_slots: [dynamic]int,
	next_id:    int,
}

@(thread_local) timers: Timers

timers_init :: proc(vm: ^day.VM) {
	timers.next_id = 1
	day.def_fn(vm, vm.global, "setTimeout", 1, set_timeout)
	day.def_fn(vm, vm.global, "setInterval", 1, set_interval)
	day.def_fn(vm, vm.global, "setImmediate", 1, set_immediate)
	day.def_fn(vm, vm.global, "clearTimeout", 1, clear_timer)
	day.def_fn(vm, vm.global, "clearInterval", 1, clear_timer)
	day.def_fn(vm, vm.global, "clearImmediate", 1, clear_timer)
}

set_timeout :: proc "contextless" (vm: ^day.VM, this: day.Value, args: [^]day.Value, argc: int) -> (day.Value, bool) {
	return add_timer(vm, args, argc, 2, false)
}

set_interval :: proc "contextless" (vm: ^day.VM, this: day.Value, args: [^]day.Value, argc: int) -> (day.Value, bool) {
	return add_timer(vm, args, argc, 2, true)
}

set_immediate :: proc "contextless" (vm: ^day.VM, this: day.Value, args: [^]day.Value, argc: int) -> (day.Value, bool) {
	return add_timer(vm, args, argc, 1, false)
}

add_timer :: proc "contextless" (vm: ^day.VM, args: [^]day.Value, argc, first_arg: int, repeat: bool) -> (result: day.Value, ok: bool) {
	fn := day.arg(args, argc, 0)
	if !day.is_callable(fn) { return day.throw_type(vm, "callback is not a function") }
	ms: f64
	if first_arg == 2 && argc > 1 { ms = day.to_number(vm, args[1]) or_return }
	if !(ms >= 0) { ms = 0 }
	if ms > 2147483647 { ms = 1 }
	context = vm.ctx
	record := day.new_array(vm, 0)
	day.array_push(vm, record, fn)
	for i in first_arg ..< argc { day.array_push(vm, record, args[i]) }
	roots := vm.builtins.host_roots
	slot: int
	if len(timers.free_slots) > 0 {
		slot = pop(&timers.free_slots)
		roots.bf[slot] = day.from_cell(record)
		day.barrier(vm, roots, day.from_cell(record))
	} else {
		slot = int(day.elem_hdr(roots).len)
		day.array_push(vm, roots, day.from_cell(record))
	}
	id := timers.next_id
	timers.next_id += 1
	delay := time.Duration(ms * f64(time.Millisecond))
	day.append_one(&timers.pending, Timer{time.tick_add(time.tick_now(), delay), delay, id, slot, id, repeat})
	return day.from_i64(i64(id)), true
}

release_slot :: proc(vm: ^day.VM, slot: int) {
	vm.builtins.host_roots.bf[slot] = day.UNDEFINED
	day.append_one(&timers.free_slots, slot)
}

clear_timer :: proc "contextless" (vm: ^day.VM, this: day.Value, args: [^]day.Value, argc: int) -> (day.Value, bool) {
	context = vm.ctx
	v := day.arg(args, argc, 0)
	if !day.is_number(v) { return day.UNDEFINED, true }
	id := int(day.as_num(v))
	for t, i in timers.pending {
		if t.id == id {
			unordered_remove(&timers.pending, i)
			release_slot(vm, t.slot)
			break
		}
	}
	return day.UNDEFINED, true
}

drain_jobs :: proc(vm: ^day.VM, report_rejections: bool) -> bool {
	if !day.run_jobs(vm) { return false }
	if !report_rejections { return true }
	reason, found := day.unhandled_rejection(vm)
	if found { vm.exception = reason }
	return !found
}

AGENT_POLL :: 20 * time.Millisecond

run_event_loop :: proc(vm: ^day.VM, report_rejections := true) -> bool {
	if !drain_jobs(vm, report_rejections) { return false }
	for {
		others := agents_running()
		waiting, timed := day.atomics_waits_pending(vm)
		if len(timers.pending) == 0 && !(waiting && (timed || others)) { return true }
		best := 0
		for t, i in timers.pending {
			d := time.tick_diff(timers.pending[best].deadline, t.deadline)
			if d < 0 || (d == 0 && t.seq < timers.pending[best].seq) { best = i }
		}
		if waiting {
			now := time.tick_now()
			until, bounded := time.tick_add(now, AGENT_POLL), !timed
			if len(timers.pending) > 0 { until, bounded = timers.pending[best].deadline, true }
			settled := day.atomics_poll(vm, until, bounded)
			if settled > 0 {
				if !drain_jobs(vm, report_rejections) { return false }
				continue
			}
			if len(timers.pending) == 0 { continue }
		}
		t := timers.pending[best]
		if wait := time.tick_diff(time.tick_now(), t.deadline); wait > 0 { day.sys_nanosleep(&{i64(wait) / 1e9, i64(wait) % 1e9}) }
		record := day.as_object(vm.builtins.host_roots.bf[t.slot])
		if t.repeat {
			timers.pending[best].deadline = time.tick_add(time.tick_now(), max(t.interval, time.Millisecond))
			timers.pending[best].seq = timers.next_id
			timers.next_id += 1
		} else {
			unordered_remove(&timers.pending, best)
			release_slot(vm, t.slot)
		}
		n := day.elem_hdr(record).len
		_, ok := day.call(vm, record.bf[0], day.UNDEFINED, ..record.bf[1:n])
		if !ok || !drain_jobs(vm, report_rejections) { return false }
	}
	return true
}
