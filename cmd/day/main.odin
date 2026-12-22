package main

import "core:strconv"
import "core:strings"
import day "../../src"

main :: proc() {
	args := arguments()
	if len(args) > 0 && args[0] == "--test262" { test262_worker(args[1:]); return }
	when ODIN_OS == .Windows { if len(args) > 1 && args[0] == "--test262-job" { test262_single(args[1], args[2:]) } }
	dump, is_module, ignore_rejections, save: bool
	strip: bit_set[day.Image_Strip; u8]
	heap_limit := 0
	for len(args) > 1 {
		switch args[0] {
		case "-d":
			when !day.DISASM { usage() }
			dump = true
		case "--module": is_module = true
		case "--compile": save = true
		case "--strip": strip += {.Source}
		case "--strip-all": strip += {.Lines}
		case "--ignore-rejections": ignore_rejections = true
		case "--heap-limit":
			megabytes, valid := strconv.parse_int(args[1])
			if !valid || megabytes <= 0 || len(args) < 3 { usage() }
			heap_limit = megabytes << 20
			args = args[1:]
		case: usage()
		}
		args = args[1:]
	}
	if len(args) == 0 { usage() }
	path := args[0]
	is_module ||= strings.has_suffix(path, ".mjs")
	vm := new_vm()
	if heap_limit > 0 { day.heap_set_limit(vm, heap_limit) }
	timers_init(vm)
	modules_init(vm)
	if is_module && !dump && !save {
		if run_module(vm, path) { day.op_stats_write(); return }
	} else {
		text, readable := day.read_file(path, vm.ctx.allocator)
		if !readable {
			day.sys_write(day.STDERR, "cannot read ", path, "\n")
			day.sys_exit(2)
		}
		if save {
			if image, ok := day.image_compile(vm, path, text, {goal = is_module ? .Module : .Script}, strip); ok {
				if day.sys_write(day.STDOUT, string(image)) { return }
				day.sys_write(day.STDERR, "cannot write the compiled code\n")
				day.sys_exit(2)
			}
		} else if day.is_image(text) {
			if run_image(vm, text, !ignore_rejections) { day.op_stats_write(); return }
		} else if dump {
			code: ^day.Code
			ok: bool
			if is_module {
				m: ^day.Module
				if m, ok = day.module_from_source(vm, path, text); ok { code = m.body.code }
			} else { code, ok = day.compile_source(vm, path, text, {}) }
			if ok { when day.DISASM { day.disasm(vm, code) }; return }
		} else if _, ok := day.eval_script(vm, path, text); ok && run_event_loop(vm, !ignore_rejections) { day.op_stats_write(); return }
	}
	day.sys_write(day.STDERR, "Uncaught ", day.inspect(vm, vm.exception), "\n")
	day.sys_exit(1)
}

run_image :: proc(vm: ^day.VM, bytes: string, report: bool) -> bool {
	fn, m := day.image_load(vm, bytes, {.Borrowed}) or_return
	if m != nil { return finish_module(vm, day.module_import(vm, m) or_return) }
	day.call(vm, day.from_cell(fn), day.UNDEFINED) or_return
	return run_event_loop(vm, report)
}

new_vm :: proc() -> ^day.VM {
	vm := day.vm_create()
	if vm != nil { return vm }
	day.sys_write(day.STDERR, "cannot reserve memory for a VM\n")
	day.sys_exit(2)
}

usage :: proc() -> ! {
	day.sys_write(day.STDERR, (day.DISASM ? "usage: day [-d] [--module]" : "usage: day [--module]"), " [--ignore-rejections] [--heap-limit MB] file\n       day --compile [--strip | --strip-all] [--module] file > compiled\n")
	day.sys_exit(2)
}
