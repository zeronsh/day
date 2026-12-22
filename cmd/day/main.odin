package main

import "base:runtime"
import "core:strings"
import day "../../src"

main :: proc() {
	raw := runtime.args__.([]cstring)[1:]
	args := make([]string, len(raw))
	for a, i in raw { args[i] = string(a) }
	if len(args) > 0 && args[0] == "--test262" { test262_worker(args[1:]); return }
	dump, is_module: bool
	for len(args) > 1 {
		switch args[0] {
		case "-d": dump = true
		case "--module": is_module = true
		case: usage()
		}
		args = args[1:]
	}
	if len(args) == 0 { usage() }
	path := args[0]
	is_module ||= strings.has_suffix(path, ".mjs")
	vm := day.vm_create()
	timers_init(vm)
	modules_init(vm)
	if is_module && !dump {
		if run_module(vm, path) { day.op_stats_write(); return }
	} else {
		text, readable := day.read_file(path)
		if !readable {
			day.sys_write(day.STDERR, "cannot read ", path, "\n")
			day.sys_exit(2)
		}
		if dump {
			code: ^day.Code
			ok: bool
			if is_module {
				m: ^day.Module
				if m, ok = day.module_from_source(vm, path, text); ok { code = m.body.code }
			} else { code, ok = day.compile_source(vm, path, text, {}) }
			if ok { day.disasm(vm, code); return }
		} else if _, ok := day.eval_script(vm, path, text); ok && run_event_loop(vm) { day.op_stats_write(); return }
	}
	day.sys_write(day.STDERR, "Uncaught ", day.inspect(vm, vm.exception), "\n")
	day.sys_exit(1)
}

usage :: proc() -> ! {
	day.sys_write(day.STDERR, "usage: day [-d] [--module] file\n")
	day.sys_exit(2)
}
