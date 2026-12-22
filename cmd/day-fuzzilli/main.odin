package main

import "base:intrinsics"
import "base:runtime"
import "core:strconv"
import "core:strings"
import day "../../src"

CONTROL_IN, CONTROL_OUT, SCRIPT_IN, FUZZ_OUT :: 100, 101, 102, 103
SCRIPT_MAX :: 16 << 20
HEAP_LIMIT :: 64 << 20
SIGKILL :: 9
PR_SET_PDEATHSIG :: 1

foreign import libc "system:c"
@(default_calling_convention = "c")
foreign libc {
	fork    :: proc() -> i32 ---
	waitpid :: proc(pid: i32, status: ^i32, options: i32) -> i32 ---
	_exit   :: proc(code: i32) -> ! ---
	raise   :: proc(signal: i32) -> i32 ---
	prctl   :: proc(option: i32, #c_vararg args: ..any) -> i32 ---
	getpid  :: proc() -> i32 ---
	getppid :: proc() -> i32 ---
}

MODULE_PREFIX :: `"use module"`
MAIN_MODULE :: "./main"
program: string

MODULE_TEXT :: `
import * as self from "./self";
import { live as other } from "./cycle";
export let live = 1;
export function bump() { return live++; }
export class Kept { static #count = 0; static next() { return ++Kept.#count; } }
export * from "./cycle";
export default { self, other: typeof bump };
`

ASYNC_TEXT :: `
import { live } from "./self";
import * as main from "./main";
export let live_later = await new Promise((resolve) => Promise.resolve(live).then(resolve));
for await (let x of [1, Promise.resolve(2)]) live_later += x;
export default live_later;
`

main :: proc() {
	when day.ASAN { grow_stack() }
	when COVERAGE { coverage_init() }
	args := runtime.args__.([]cstring)[1:]
	limit := HEAP_LIMIT
	repl := false
	files := 0
	preload := ""
	for arg, i in args {
		switch text := string(arg); {
		case text == "--reprl": repl = true
		case strings.has_prefix(text, "--preload="): preload = text[10:]
		case strings.has_prefix(text, "--heap-limit="):
			megabytes, ok := strconv.parse_int(text[13:])
			if ok { limit = megabytes << 20 }
		case:
			args[files] = args[i]
			files += 1
		}
	}
	vm := day.vm_create()
	if vm == nil { die("cannot reserve memory for a VM\n") }
	day.heap_set_limit(vm, limit)
	vm.modules.host = {module_name, module_text, nil}
	day.def_fn(vm, vm.global, "fuzzilli", 2, fuzzilli)
	day.def_fn(vm, vm.global, "gc", 0, collect)
	if preload != "" {
		text, readable := day.read_file(preload)
		if !readable { die("cannot read the preload file\n") }
		if _, ok := day.eval_script(vm, "preload.js", text); !ok { die("the preload file threw\n") }
	}
	if repl {
		when COVERAGE { coverage_arm() }
		serve(vm)
		return
	}
	if files == 0 {
		day.sys_write(day.STDERR, "usage: day-fuzzilli [--heap-limit=MB] [--preload=FILE] --reprl | file...\n")
		day.sys_exit(2)
	}
	failed := false
	for arg in args[:files] {
		text, readable := day.read_file(string(arg))
		if !readable { day.sys_write(day.STDERR, "cannot read ", string(arg), "\n"); day.sys_exit(2) }
		if files == 1 { day.sys_exit(run(vm, text) ? 0 : 1) }
		status := run_apart(vm, text)
		if status == 0 { continue }
		digits: [16]u8
		day.sys_write(day.STDOUT, status & 0x7f != 0 ? "signal " : "exit ", strconv.write_int(digits[:], i64(status & 0x7f != 0 ? status & 0x7f : status >> 8), 10), " ", string(arg), "\n")
		failed ||= status & 0x7f != 0
	}
	day.sys_exit(failed ? 1 : 0)
}

run :: proc(vm: ^day.VM, text: string) -> bool {
	context = vm.ctx
	when day.GC_STRESS > 1 {
		phase := u32(2166136261)
		for i in 0 ..< len(text) { phase = (phase ~ u32(text[i])) * 16777619 }
		vm.heap.stress = int(phase % day.GC_STRESS)
	}
	ok: bool
	if strings.has_prefix(text, MODULE_PREFIX) {
		program = text
		main: ^day.Promise
		if main, ok = day.module_main(vm, MAIN_MODULE); ok { ok = day.run_jobs(vm) }
		if ok && main.state == .Rejected { ok, vm.exception = false, main.value }
	} else {
		_, ok = day.eval_script(vm, "fuzz.js", text)
		if ok { ok = day.run_jobs(vm) }
	}
	if !ok && vm.exception != day.EMPTY { day.sys_write(day.STDERR, "Uncaught ", day.inspect(vm, vm.exception), "\n") }
	day.gc_collect(vm, false)
	day.gc_collect(vm, true)
	return ok
}

run_apart :: proc(vm: ^day.VM, text: string) -> (status: i32) {
	parent := getpid()
	pid := fork()
	if pid < 0 { die("fork failed\n") }
	if pid == 0 {
		prctl(PR_SET_PDEATHSIG, i32(SIGKILL))
		if getppid() != parent { _exit(0) }
		_exit(run(vm, text) ? 0 : 1)
	}
	for waitpid(pid, &status, 0) < 0 {}
	return
}

serve :: proc(vm: ^day.VM) {
	word: [4]u8
	day.sys_write(CONTROL_OUT, "HELO")
	if !receive(CONTROL_IN, word[:]) || string(word[:]) != "HELO" { die("no handshake\n") }
	buffer := make([]u8, SCRIPT_MAX)
	for {
		size: u64
		if !receive(CONTROL_IN, word[:]) { return }
		if string(word[:]) != "exec" { die("unknown command\n") }
		if !receive(CONTROL_IN, ([^]u8)(&size)[:size_of(size)]) || size > SCRIPT_MAX { die("bad size\n") }
		if !receive(SCRIPT_IN, buffer[:size]) { die("short script\n") }
		status := run_apart(vm, string(buffer[:size]))
		if number := status & 0x7f; number != 0 {
			raise(number)
			_exit(1)
		}
		status &= 0xff00
		day.sys_write(CONTROL_OUT, string(([^]u8)(&status)[:size_of(status)]))
	}
}

receive :: proc(fd: int, into: []u8) -> bool {
	rest := into
	for len(rest) > 0 {
		n := day.sys_read(fd, rest)
		if n <= 0 { return false }
		rest = rest[n:]
	}
	return true
}

die :: proc(what: string) -> ! {
	day.sys_write(day.STDERR, what)
	_exit(3)
}

module_name :: proc(vm: ^day.VM, specifier, referrer: string) -> (string, bool) {
	if len(specifier) == 0 || specifier[0] != '.' { return "", false }
	return strings.clone(specifier), true
}
module_text :: proc(vm: ^day.VM, name, type: string) -> (string, ^day.Module, bool) {
	if name == MAIN_MODULE && program != "" { return strings.clone(program), nil, true }
	if type == "json" || strings.contains(name, "json") { return strings.clone(`{"a":[1,{"b":null}]}`), nil, true }
	if strings.contains(name, "async") { return strings.clone(ASYNC_TEXT), nil, true }
	if strings.contains(name, "throw") { return strings.clone(`import "./async"; throw new Error("module")`), nil, true }
	return strings.clone(MODULE_TEXT), nil, true
}

collect :: proc "contextless" (vm: ^day.VM, this: day.Value, args: [^]day.Value, argc: int) -> (day.Value, bool) {
	day.gc_collect(vm, argc == 0 || day.to_bool(args[0]))
	return day.UNDEFINED, true
}

fuzzilli :: proc "contextless" (vm: ^day.VM, this: day.Value, args: [^]day.Value, argc: int) -> (result: day.Value, ok: bool) {
	operation := day.to_str(vm, day.arg(args, argc, 0)) or_return
	context = vm.ctx
	name := day.str_to_utf8(vm, operation)
	defer delete(name)
	switch name {
	case "FUZZILLI_CRASH":
		kind := day.to_int32(vm, day.arg(args, argc, 1)) or_return
		switch kind {
		case 0: intrinsics.trap()
		case 1: assert(false, "FUZZILLI_CRASH assertion")
		case 2:
			p := ([^]u8)(day.alloc(vm, 32, .Bytes))
			when day.ASAN { intrinsics.volatile_store(&p[32], 1) } else { intrinsics.volatile_store((^u8)(uintptr(p) & 0xff0), 1) }
		}
	case "FUZZILLI_PRINT":
		text := day.to_str(vm, day.arg(args, argc, 1)) or_return
		utf8 := day.str_to_utf8(vm, text)
		defer delete(utf8)
		day.sys_write(FUZZ_OUT, utf8, "\n")
	}
	return day.UNDEFINED, true
}
