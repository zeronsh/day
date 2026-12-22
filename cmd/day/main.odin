package main

import "core:fmt"
import "core:os"
import day "../../src"

main :: proc() {
	args := os.args[1:]
	if len(args) == 0 { fmt.eprintln("usage: day [-d] file.js"); os.exit(2) }
	if args[0] == "--test262" { test262_worker(args[1:]); return }
	dump := args[0] == "-d"
	if dump { args = args[1:] }
	data, err := os.read_entire_file(args[0], context.allocator)
	if err != nil { fmt.eprintln("cannot read", args[0]); os.exit(2) }
	vm := day.vm_create()
	timers_init(vm)
	if dump {
		if code, ok := day.compile_source(vm, args[0], string(data), {}); ok { day.disasm(vm, code); return }
	} else if _, ok := day.eval_script(vm, args[0], string(data)); ok && run_event_loop(vm) { return }
	fmt.eprintln("Uncaught", day.inspect(vm, vm.exception))
	os.exit(1)
}
