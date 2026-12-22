package image_fuzz

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import lib "../../lib"
import day "../../src"

when day.ASAN {
	@(export, link_name = "__asan_default_options")
	asan_default_options :: proc "c" () -> cstring { return "detect_stack_use_after_return=0:detect_leaks=0:allocator_may_return_null=1" }
	@(export, link_name = "__asan_on_error")
	asan_on_error :: proc "c" () { context = {}; buf: [32]u8; day.sys_write(day.STDERR, "\ncase ", strconv.write_int(buf[:], i64(current), 10), "\n") }
}

foreign import libc "system:c"
foreign libc { alarm :: proc "c" (seconds: u32) -> u32 --- }

current: int
verbose: bool
Rng :: struct { state: u64 }

rnd :: proc(r: ^Rng, n: int) -> int {
	r.state ~= r.state << 13
	r.state ~= r.state >> 7
	r.state ~= r.state << 17
	return n <= 0 ? 0 : int((r.state >> 11) % u64(n))
}

codes_of :: proc(code: ^day.Code, all: ^[dynamic]^day.Code) {
	append(all, code)
	for c in code.inner { codes_of(c, all) }
}

twist_instruction :: proc(r: ^Rng, code: ^day.Code) {
	starts := make([dynamic]int, context.temp_allocator)
	for at := 0; at < int(code.n_ins); at += 1 + day.op_words(day.ins_op(code.ins[at])) { append(&starts, at) }
	at := starts[rnd(r, len(starts))]
	i := u64(code.ins[at])
	op := day.ins_op(code.ins[at])
	some := code.ins[starts[rnd(r, len(starts))]]
	switch rnd(r, 7) {
	case 0:
		to := day.Op(rnd(r, int(day.Op.Q_LAST)))
		if day.op_words(to) == day.op_words(op) && to != .CallEval && op != .CallEval { i = i &~ 0xff | u64(to) }
	case 1: i = i &~ 0xff00 | u64(rnd(r, 9)) << 8
	case 2, 3:
		shift := uint(16 + 16 * rnd(r, 3))
		i = i &~ (0xffff << shift) | u64(rnd(r, 3) == 0 ? rnd(r, int(code.nregs) + 2) : int(some) >> 16 & 0xffff) << shift
	case 4:
		shift := uint(16 + 16 * rnd(r, 3))
		i += (rnd(r, 2) == 0 ? 1 : 0xffff) << shift
	case 5: if day.op_words(day.ins_op(some)) == day.op_words(op) && day.ins_op(some) != .CallEval && op != .CallEval { i = u64(some) }
	case 6:
		other := starts[rnd(r, len(starts))]
		if day.op_words(day.ins_op(code.ins[other])) == day.op_words(op) && day.ins_op(code.ins[other]) != .CallEval && op != .CallEval {
			i = u64(code.ins[other])
			code.ins[other] = code.ins[at]
		}
	}
	if verbose { fmt.eprintln("  at", at, op, day.ins_x(code.ins[at]), day.ins_a(code.ins[at]), day.ins_b(code.ins[at]), day.ins_c(code.ins[at]), "to", day.ins_op(day.Ins(i)), day.ins_x(day.Ins(i)), day.ins_a(day.Ins(i)), day.ins_b(day.Ins(i)), day.ins_c(day.Ins(i))) }
	code.ins[at] = day.Ins(i)
}

twist_code :: proc(r: ^Rng, code: ^day.Code) {
	kind := rnd(r, 16)
	if verbose { fmt.eprintln("twist", kind, "in function at", code.pos, "registers", code.nregs, "parameters", code.nparams) }
	defer if verbose { fmt.eprintln("  now registers", code.nregs, "parameters", code.nparams) }
	switch kind {
	case 0: code.nregs = u32(max(int(code.nregs) + rnd(r, 5) - 2, 0))
	case 1: code.nparams = u16(max(int(code.nparams) + rnd(r, 3) - 1, 0))
	case 2: code.cflags ~= {day.Code_Flag(rnd(r, int(day.Code_Flag.Lazy)))}
	case 3: if n := len(code.handlers); n > 0 {
		h := &code.handlers[rnd(r, n)]
		switch rnd(r, 4) {
		case 0: h.start = u32(rnd(r, int(code.n_ins) + 1))
		case 1: h.end = u32(rnd(r, int(code.n_ins) + 1))
		case 2: h.target = u32(rnd(r, int(code.n_ins) + 1))
		case 3: h.live = u32(rnd(r, int(code.nregs) + 1))
		}
	}
	case 4: if n := len(code.upvals); n > 0 {
		u := &code.upvals[rnd(r, n)]
		switch rnd(r, 3) {
		case 0: u.boxed = !u.boxed
		case 1: u.from_parent_reg = !u.from_parent_reg
		case 2: u.index = u16(max(int(u.index) + rnd(r, 5) - 2, 0))
		}
	}
	case 5: if n := int(code.n_k); n > 1 { a, b := rnd(r, n), rnd(r, n); code.k[a], code.k[b] = code.k[b], code.k[a] }
	case 6: if n := int(code.n_k); n > 1 { code.k[rnd(r, n)] = code.k[rnd(r, n)] }
	case 7: if n := len(code.inner); n > 1 { code.inner[rnd(r, n)] = code.inner[rnd(r, n)] }
	case: twist_instruction(r, code)
	}
}

twist_bytes :: proc(r: ^Rng, image: []u8) {
	from := size_of(day.Image_Header)
	at := from + rnd(r, len(image) - from)
	switch rnd(r, 7) {
	case 0: image[at] ~= 1 << uint(rnd(r, 8))
	case 1: image[at] = u8(rnd(r, 256))
	case 2: image[at] = 0xff
	case 3: image[at] = 0
	case 4:
		n := min(1 + rnd(r, 12), len(image) - at)
		other := from + rnd(r, len(image) - from - n)
		copy(image[at:][:n], image[other:][:n])
	case 5: image[at] += rnd(r, 2) == 0 ? 1 : 255
	case 6: image[4 * (4 + rnd(r, 8))] ~= 1 << uint(rnd(r, 8))
	}
}

twisted :: proc(r: ^Rng, name, text: string) -> (bytes: []u8) {
	vm := lib.new_vm()
	defer lib.free_vm(vm)
	outside := context.allocator
	day.enter(vm)
	context = vm.ctx
	vm.compiler.whole = true
	code: ^day.Code
	info: ^day.Module_Info
	if strings.has_suffix(name, ".mjs") {
		m, ok := day.module_from_source(vm, "fuzz", strings.clone(text))
		if !ok { return }
		code, info = m.body.code, m.info
	} else {
		ok: bool
		if code, ok = day.compile_source(vm, "fuzz", strings.clone(text), {goal = .Script}, true); !ok { return }
	}
	all := make([dynamic]^day.Code)
	codes_of(code, &all)
	if info != nil { for s in info.slots { if s.code != nil { codes_of(s.code, &all) } } }
	if rnd(r, 4) != 0 { for _ in 0 ..= rnd(r, 3) { twist_code(r, all[rnd(r, len(all))]) } }
	image, ok := day.image_write(vm, code, info, rnd(r, 4) == 0 ? {.Source} : rnd(r, 8) == 0 ? {.Source, .Lines} : {})
	if ok { bytes = make([]u8, len(image), outside); copy(bytes, image) }
	return
}

show :: proc(vm: ^day.VM, code: ^day.Code) {
	day.enter(vm)
	when day.DISASM {
		if !day.code_load(vm, code) { fmt.eprintln("refused", day.str_to_utf8(vm, code.name)); vm.exception = day.EMPTY; return }
		if code.n_ins < 3000 { day.disasm(vm, code) }
		for c in code.inner { show(vm, c) }
	}
}

resolve :: proc "c" (vm: ^day.VM, data: rawptr, specifier, referrer: cstring) -> day.Handle {
	context = vm.ctx
	folder := string(referrer) == "fuzz" ? "tests/modules" : filepath.dir(string(referrer))
	path, _ := filepath.join({folder, string(specifier)})
	defer delete(path)
	return lib.string_value(vm, raw_data(path), uint(len(path)))
}

load :: proc "c" (vm: ^day.VM, data: rawptr, name, type: cstring) -> day.Handle {
	context = vm.ctx
	text, readable := day.read_file(string(name))
	if !readable { return {} }
	defer delete(text)
	return lib.string_value(vm, raw_data(text), uint(len(text)))
}

sample :: proc(r: ^Rng, name, text: string) -> (loaded, ran: bool) {
	bytes := twisted(r, name, text)
	if bytes == nil { return }
	defer delete(bytes)
	vm := lib.new_vm()
	defer lib.free_vm(vm)
	lib.set_heap_limit(vm, 16 << 20)
	lib.set_modules(vm, resolve, load, nil)
	scope := lib.open_scope(vm)
	print := "globalThis.print = () => {}; globalThis.console = { log() {}, error() {} };"
	lib.eval(vm, "host", raw_data(print), len(print))
	if rnd(r, 3) == 0 { for _ in 0 ..= rnd(r, 4) { twist_bytes(r, bytes) } }
	(^day.Image_Header)(raw_data(bytes)).sum = day.image_sum(bytes)
	if verbose { _ = os.write_entire_file("/tmp/image-fuzz.day", bytes) }
	lib.set_time_limit(vm, 60)
	fn := lib.load(vm, raw_data(bytes), len(bytes), rnd(r, 2) == 0 ? 2 : 0)
	if lib.type_of(vm, fn) == .Exception { lib.take_exception(vm); lib.close_scope(vm, scope, {}); return }
	loaded = true
	if verbose { when day.DISASM { v, _ := day.handle_get(vm, fn); if day.is_kind(v, .Function) { show(vm, (^day.Function)(day.as_object(v)).code) } } }
	ran = lib.type_of(vm, lib.call(vm, fn, {}, nil, 0)) != .Exception
	if !ran { error := lib.take_exception(vm); size: uint; text := lib.inspect(vm, error, &size); if verbose { fmt.eprintln(text) } }
	for _ in 0 ..< 3 { if !lib.has_jobs(vm) { break }; if !lib.run_jobs(vm) { lib.take_exception(vm) } }
	lib.set_time_limit(vm, 0)
	lib.collect(vm)
	lib.close_scope(vm, scope, {})
	return
}

main :: proc() {
	if len(os.args) < 4 { fmt.eprintln("usage: image FIRST COUNT file..."); os.exit(2) }
	first, _ := strconv.parse_int(os.args[1])
	count, _ := strconv.parse_int(os.args[2])
	files := os.args[3:]
	verbose = count == 1
	loaded, ran := 0, 0
	for i in first ..< first + count {
		current = i
		alarm(20)
		r := Rng{(u64(i) + 1) * 0x9e37_79b9_7f4a_7c15}
		for _ in 0 ..< 8 { rnd(&r, 2) }
		name := files[rnd(&r, len(files))]
		text, readable := day.read_file(name)
		if !readable { fmt.eprintln("cannot read", name); os.exit(2) }
		if verbose { fmt.eprintln(name) }
		a, b := sample(&r, name, text)
		loaded += int(a)
		ran += int(b)
		delete(text)
		free_all(context.temp_allocator)
	}
	fmt.println("image ok:", count, "files,", loaded, "loaded,", ran, "ran to the end")
}
