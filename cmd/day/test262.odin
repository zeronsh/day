package main

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sys/posix"
import day "../../src"

FAILURE_MARK :: "\x1f"
STATUS_MARK :: "\x1e"

Test262_Job :: struct {
	seconds:  int,
	mode:     string,
	path:     string,
	includes: []string,
}

test262_worker :: proc(preloads: []string) {
	vm := day.vm_create()
	test262_host(vm)
	for path in preloads { if !test262_run_file(vm, path, "") { os.exit(1) } }
	line := make([dynamic]u8)
	chunk: [4096]u8
	for {
		n, err := os.read(os.stdin, chunk[:])
		if err != nil || n <= 0 { return }
		for b in chunk[:n] {
			if b != '\n' { append(&line, b); continue }
			test262_dispatch(vm, string(line[:]))
			clear(&line)
		}
	}
}

test262_dispatch :: proc(vm: ^day.VM, line: string) {
	fields := strings.split(line, "\t")
	defer delete(fields)
	seconds, _ := strconv.parse_int(fields[0])
	job := Test262_Job{seconds, fields[1], fields[2], fields[3:]}
	pid := posix.fork()
	if pid == 0 {
		posix.dup2(posix.STDOUT_FILENO, posix.STDERR_FILENO)
		posix.alarm(u32(job.seconds))
		posix._exit(test262_run_job(vm, job) ? 0 : 1)
	}
	status: i32
	posix.waitpid(pid, &status, {})
	if posix.WIFSIGNALED(status) {
		fmt.printf(STATUS_MARK + "signal %d\n", i32(posix.WTERMSIG(status)))
	} else {
		fmt.printf(STATUS_MARK + "exit %d\n", posix.WEXITSTATUS(status))
	}
}

test262_run_job :: proc(preloaded: ^day.VM, job: Test262_Job) -> bool {
	vm := preloaded
	if strings.contains(job.mode, "raw") {
		vm = day.vm_create()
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
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil { return test262_failure(vm, "host", "cannot read file") }
	text := prefix == "" ? string(data) : strings.concatenate({prefix, string(data)})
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
	fmt.printf(FAILURE_MARK + "%s\t\t%s\n", phase, message)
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
	fmt.printf(FAILURE_MARK + "%s\t%s\t%s\n", phase, name, message)
	return false
}

test262_host :: proc(vm: ^day.VM) {
	host := day.new_object(vm, vm.protos[.Object])
	day.put(vm, vm.global, day.atom(vm, "$262"), day.from_cell(host), day.ATTR_HIDDEN)
	day.put(vm, host, day.atom(vm, "global"), day.from_cell(vm.global))
	day.def_fn(vm, host, "evalScript", 1, host_eval_script)
	day.def_fn(vm, host, "detachArrayBuffer", 1, host_detach_array_buffer)
	day.def_fn(vm, host, "gc", 0, host_gc)
	agent_host(vm, host)
}

host_eval_script :: proc "contextless" (vm: ^day.VM, this: day.Value, args: [^]day.Value, argc: int) -> (result: day.Value, ok: bool) {
	source := day.to_str(vm, day.arg(args, argc, 0)) or_return
	context = vm.ctx
	return day.eval_script(vm, "evalScript", day.str_to_utf8(vm, source))
}

host_detach_array_buffer :: proc "contextless" (vm: ^day.VM, this: day.Value, args: [^]day.Value, argc: int) -> (result: day.Value, ok: bool) {
	buffer := day.arg(args, argc, 0)
	transfer := day.get(vm, buffer, day.atom(vm, "transfer")) or_return
	day.call(vm, transfer, buffer) or_return
	return day.NULL, true
}

host_gc :: proc "contextless" (vm: ^day.VM, this: day.Value, args: [^]day.Value, argc: int) -> (day.Value, bool) {
	day.gc_collect(vm, true)
	return day.UNDEFINED, true
}
