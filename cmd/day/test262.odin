package main

import "core:strconv"
import "core:strings"
import day "../../src"

FAILURE_MARK :: "\x1f"
STATUS_MARK :: "\x1e"

Test262_Job :: struct {
	seconds:  int,
	mode:     string,
	path:     string,
	includes: []string,
}

test262_preload :: proc(preloads: []string) -> ^day.VM {
	vm := new_vm()
	test262_host(vm)
	for path in preloads { if !test262_run_file(vm, path, "") { day.sys_exit(1) } }
	return vm
}

test262_worker :: proc(preloads: []string) {
	vm := test262_preload(preloads)
	line := make([dynamic]u8)
	chunk: [4096]u8
	for {
		n := day.sys_read(day.STDIN, chunk[:])
		if n <= 0 { return }
		for b in chunk[:n] {
			if b != '\n' { day.append_one(&line, b); continue }
			test262_dispatch(vm, string(line[:]))
			clear(&line)
		}
	}
}

test262_dispatch :: proc(vm: ^day.VM, line: string) {
	fields := strings.split(line, "\t")
	defer delete(fields)
	kind, code := test262_isolate(vm, line, test262_job(fields))
	buf: [16]u8
	day.sys_write(day.STDOUT, STATUS_MARK, kind, strconv.write_int(buf[:], i64(code), 10), "\n")
}

test262_job :: proc(fields: []string) -> Test262_Job {
	seconds, _ := strconv.parse_int(fields[0])
	return {seconds, fields[1], fields[2], fields[3:]}
}

test262_run_job :: proc(preloaded: ^day.VM, job: Test262_Job) -> bool {
	vm := preloaded
	if strings.contains(job.mode, "raw") {
		vm = new_vm()
		test262_host(vm)
	}
	timers_init(vm)
	modules_init(vm)
	for include in job.includes { if !test262_run_file(vm, include, "") { return false } }
	switch {
	case strings.contains(job.mode, "module"): return test262_run_module(vm, job.path)
	case strings.contains(job.mode, "strict"): return test262_run_file(vm, job.path, "\"use strict\";\n")
	case: return test262_run_file(vm, job.path, "")
	}
}

test262_run_file :: proc(vm: ^day.VM, path, prefix: string) -> bool {
	data, ok := day.read_file(path)
	if !ok { return test262_failure(vm, "host", "cannot read file") }
	text := prefix == "" ? data : strings.concatenate({prefix, data})
	code, compiled := day.compile_source(vm, path, text, {goal = .Script})
	if !compiled { return test262_exception(vm, "parse") }
	if _, ok := day.call(vm, day.from_cell(day.new_closure(vm, code)), day.UNDEFINED); !ok { return test262_exception(vm, "runtime") }
	if !run_event_loop(vm, false) { return test262_exception(vm, "runtime") }
	return true
}

test262_run_module :: proc(vm: ^day.VM, path: string) -> bool {
	m, parsed := day.module_fetch(vm, path, "", "")
	if !parsed { return test262_exception(vm, "parse") }
	if !day.module_load(vm, m) || !day.module_link(vm, m) { return test262_exception(vm, "resolution") }
	promise := day.module_evaluate(vm, m)
	if !run_event_loop(vm, false) { return test262_exception(vm, "runtime") }
	switch promise.state {
	case .Fulfilled: return true
	case .Rejected:
		vm.exception = promise.value
		return test262_exception(vm, "runtime")
	case .Pending:
	}
	return test262_failure(vm, "runtime", "module evaluation never settled")
}

test262_failure :: proc(vm: ^day.VM, phase, message: string) -> bool {
	day.sys_write(day.STDOUT, FAILURE_MARK, phase, "\t\t", message, "\n")
	return false
}

test262_exception :: proc(vm: ^day.VM, phase: string) -> bool {
	thrown := vm.exception
	vm.exception = day.EMPTY
	name := ""
	if day.is_object(thrown) {
		if constructor, ok := day.get(vm, thrown, vm.names.constructor); ok && day.is_object(constructor) {
			if v, got := day.get(vm, constructor, vm.names.name); got && day.is_string(v) { name = day.str_to_utf8(vm, day.as_string(v)) }
		}
	}
	vm.exception = day.EMPTY
	message := "unprintable exception"
	if s, ok := day.to_str(vm, thrown); ok { message = day.str_to_utf8(vm, s) }
	message, _ = strings.replace_all(message, "\n", " ")
	day.sys_write(day.STDOUT, FAILURE_MARK, phase, "\t", name, "\t", message, "\n")
	return false
}

test262_host :: proc(vm: ^day.VM) {
	host := day.new_object(vm, vm.protos[.Object])
	day.put(vm, vm.global, day.atom(vm, "$262"), day.from_cell(host), day.ATTR_HIDDEN)
	day.put(vm, host, day.atom(vm, "global"), day.from_cell(vm.global))
	day.def_fn(vm, host, "evalScript", 1, host_eval_script)
	day.def_fn(vm, host, "detachArrayBuffer", 1, host_detach_array_buffer)
	day.def_fn(vm, host, "gc", 0, host_gc)
	day.def_fn(vm, host, "drainJobs", 0, host_drain_jobs)
	agent_host(vm, host)
}

host_eval_script :: proc "contextless" (vm: ^day.VM, this: day.Value, args: [^]day.Value, argc: int) -> (result: day.Value, ok: bool) {
	source := day.to_str(vm, day.arg(args, argc, 0)) or_return
	context = vm.ctx
	return day.eval_script(vm, "evalScript", day.str_to_utf8(vm, source))
}

host_detach_array_buffer :: proc "contextless" (vm: ^day.VM, this: day.Value, args: [^]day.Value, argc: int) -> (result: day.Value, ok: bool) {
	buffer := day.arg(args, argc, 0)
	if !day.is_kind(buffer, .Array_Buffer) || .Immutable in (^day.Array_Buffer)(day.as_cell(buffer)).bflags { return day.throw_type(vm, "cannot detach this buffer") }
	day.buffer_detach(vm, (^day.Array_Buffer)(day.as_cell(buffer)))
	return day.NULL, true
}

host_gc :: proc "contextless" (vm: ^day.VM, this: day.Value, args: [^]day.Value, argc: int) -> (day.Value, bool) {
	day.gc_collect(vm, true)
	return day.UNDEFINED, true
}

host_drain_jobs :: proc "contextless" (vm: ^day.VM, this: day.Value, args: [^]day.Value, argc: int) -> (day.Value, bool) {
	return day.UNDEFINED, day.run_jobs(vm)
}
