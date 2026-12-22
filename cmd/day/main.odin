package main

import "core:fmt"
import "core:os"
import "core:strings"
import day "../../src"

main :: proc() {
	args := os.args[1:]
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
		if run_module(vm, path) { return }
	} else {
		data, err := os.read_entire_file(path, context.allocator)
		if err != nil { fmt.eprintln("cannot read", path); os.exit(2) }
		if dump {
			code: ^day.Code
			ok: bool
			if is_module {
				m: ^day.Module
				if m, ok = day.module_from_source(vm, path, string(data)); ok { code = m.body.code }
			} else { code, ok = day.compile_source(vm, path, string(data), {}) }
			if ok { day.disasm(vm, code); return }
		} else if _, ok := day.eval_script(vm, path, string(data)); ok && run_event_loop(vm) { return }
	}
	fmt.eprintln("Uncaught", day.inspect(vm, vm.exception))
	os.exit(1)
}

usage :: proc() -> ! {
	fmt.eprintln("usage: day [-d] [--module] file")
	os.exit(2)
}
