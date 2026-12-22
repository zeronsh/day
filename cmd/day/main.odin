package main

import "core:fmt"
import "core:os"
import day "../../src"

main :: proc() {
	args := os.args[1:]
	if len(args) == 0 { fmt.eprintln("usage: day [-d] file.js"); os.exit(2) }
	dump := args[0] == "-d"
	if dump { args = args[1:] }
	data, err := os.read_entire_file(args[0], context.allocator)
	if err != nil { fmt.eprintln("cannot read", args[0]); os.exit(2) }
	vm := day.vm_create()
	if dump {
		if code, ok := day.compile_source(vm, args[0], string(data), {}); ok { day.disasm(vm, code); return }
	} else if _, ok := day.eval_script(vm, args[0], string(data)); ok && day.run_jobs(vm) { return }
	if s, ok := day.to_str(vm, vm.exception); ok { fmt.eprintln("Uncaught", day.str_to_utf8(vm, s)) }
	os.exit(1)
}
