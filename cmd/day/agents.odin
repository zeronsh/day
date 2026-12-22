package main

import "base:intrinsics"
import "base:runtime"
import "core:strings"
import "core:time"
import day "../../src"

AGENT_STACK :: 8 << 20

Agent :: struct {
	source:   string,
	inbox:    ^day.Shared_Block,
	growable: bool,
	left:     bool,
}

agents: struct {
	mutex:   day.Lock,
	changed: day.Signal,
	list:    [dynamic]^Agent,
	reports: [dynamic]string,
	running: int,
}

@(thread_local) current_agent: ^Agent

agents_running :: proc "contextless" () -> bool { return intrinsics.atomic_load(&agents.running) > 0 }

agent_host :: proc(vm: ^day.VM, host: ^day.Object) {
	o := day.new_object(vm, vm.protos[.Object])
	day.put(vm, host, day.atom(vm, "agent"), day.from_cell(o))
	day.def_fn(vm, o, "sleep", 1, agent_sleep)
	day.def_fn(vm, o, "monotonicNow", 0, agent_now)
	if current_agent == nil {
		day.def_fn(vm, o, "start", 1, agent_start)
		day.def_fn(vm, o, "broadcast", 1, agent_broadcast)
		day.def_fn(vm, o, "getReport", 0, agent_get_report)
	} else {
		day.def_fn(vm, o, "receiveBroadcast", 1, agent_receive)
		day.def_fn(vm, o, "report", 1, agent_report)
		day.def_fn(vm, o, "leaving", 0, agent_leaving)
	}
}

agent_start :: proc "contextless" (vm: ^day.VM, this: day.Value, args: [^]day.Value, argc: int) -> (result: day.Value, ok: bool) {
	source := day.to_str(vm, day.arg(args, argc, 0)) or_return
	context = vm.ctx
	a := new(Agent)
	a.source = day.str_to_utf8(vm, source)
	day.lock_scope(&agents.mutex)
	day.append_one(&agents.list, a)
	intrinsics.atomic_add(&agents.running, 1)
	if !day.sys_thread(AGENT_STACK, agent_main, a) {
		intrinsics.atomic_sub(&agents.running, 1)
		a.left = true
		return day.throw_type(vm, "cannot start an agent")
	}
	return day.UNDEFINED, true
}

agent_main :: proc "c" (data: rawptr) -> rawptr {
	context = runtime.default_context()
	a := (^Agent)(data)
	current_agent = a
	vm := day.vm_create()
	timers_init(vm)
	test262_host(vm)
	if _, ok := day.eval_script(vm, "agent", a.source); ok { run_event_loop(vm, false) }
	if vm.exception != day.EMPTY { agent_send(strings.concatenate({"agent threw ", day.inspect(vm, vm.exception)})) }
	day.lock(&agents.mutex)
	a.left = true
	day.signal_all(&agents.changed)
	day.unlock(&agents.mutex)
	intrinsics.atomic_sub(&agents.running, 1)
	return nil
}

agent_send :: proc(message: string) {
	day.lock_scope(&agents.mutex)
	day.append_one(&agents.reports, message)
}

agent_broadcast :: proc "contextless" (vm: ^day.VM, this: day.Value, args: [^]day.Value, argc: int) -> (result: day.Value, ok: bool) {
	v := day.arg(args, argc, 0)
	if !day.is_kind(v, .Shared_Array_Buffer) { return day.throw_type(vm, "broadcast needs a SharedArrayBuffer") }
	b := (^day.Array_Buffer)(day.as_cell(v))
	context = vm.ctx
	day.lock_scope(&agents.mutex)
	for a in agents.list {
		if a.left { continue }
		day.shared_block_retain(b.shared)
		a.inbox, a.growable = b.shared, .Resizable in b.bflags
	}
	day.signal_all(&agents.changed)
	for a in agents.list { for a.inbox != nil && !a.left { day.signal_wait(&agents.changed, &agents.mutex) } }
	return day.UNDEFINED, true
}

agent_receive :: proc "contextless" (vm: ^day.VM, this: day.Value, args: [^]day.Value, argc: int) -> (result: day.Value, ok: bool) {
	fn := day.arg(args, argc, 0)
	if !day.is_callable(fn) { return day.throw_type(vm, "callback is not a function") }
	a := current_agent
	day.lock(&agents.mutex)
	for a.inbox == nil { day.signal_wait(&agents.changed, &agents.mutex) }
	block := a.inbox
	a.inbox = nil
	day.signal_all(&agents.changed)
	day.unlock(&agents.mutex)
	day.call(vm, fn, day.UNDEFINED, day.from_cell(day.shared_buffer_from_block(vm, block, a.growable))) or_return
	return day.UNDEFINED, true
}

agent_report :: proc "contextless" (vm: ^day.VM, this: day.Value, args: [^]day.Value, argc: int) -> (result: day.Value, ok: bool) {
	s := day.to_str(vm, day.arg(args, argc, 0)) or_return
	context = vm.ctx
	agent_send(day.str_to_utf8(vm, s))
	return day.UNDEFINED, true
}

agent_get_report :: proc "contextless" (vm: ^day.VM, this: day.Value, args: [^]day.Value, argc: int) -> (day.Value, bool) {
	context = vm.ctx
	day.lock_scope(&agents.mutex)
	if len(agents.reports) == 0 { return day.NULL, true }
	report := agents.reports[0]
	ordered_remove(&agents.reports, 0)
	return day.from_cell(day.str_from_utf8(vm, report)), true
}

agent_leaving :: proc "contextless" (vm: ^day.VM, this: day.Value, args: [^]day.Value, argc: int) -> (day.Value, bool) { return day.UNDEFINED, true }

agent_sleep :: proc "contextless" (vm: ^day.VM, this: day.Value, args: [^]day.Value, argc: int) -> (result: day.Value, ok: bool) {
	ms := day.to_number(vm, day.arg(args, argc, 0)) or_return
	if ms > 0 {
		ns := i64(min(ms, 1e9) * 1e6)
		day.sys_nanosleep(&{ns / 1e9, ns % 1e9})
	}
	return day.UNDEFINED, true
}

agent_now :: proc "contextless" (vm: ^day.VM, this: day.Value, args: [^]day.Value, argc: int) -> (day.Value, bool) {
	return day.from_f64(f64(time.tick_now()._nsec) / 1e6), true
}
