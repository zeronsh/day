package day

import "base:runtime"

VM_Region :: struct {
	vm:         VM,
	handlers:   [256]Op_Handler,
	intrinsics: [Intrinsic]Op_Handler,
	atoms:      [ATOMS_MIN]u64,
	gets, sets: [MEGA_ENTRIES]Mega_Entry,
	verdicts:   [VERDICT_ENTRIES]Verdict_Entry,
	classes:    [SMALL_MAX / 16 + 1]u8,
	stack:      [STACK_SLOTS]Value,
}

vm_region :: proc "contextless" (vm: ^VM) -> ^VM_Region { return (^VM_Region)(vm) }

vm_create :: proc() -> ^VM {
	region := (^VM_Region)(pages_map(size_of(VM_Region)))
	if region == nil { return nil }
	vm := &region.vm
	vm.ctx = context
	when EMBED { vm_embed_init(vm) }
	context = vm.ctx
	vm.exception = EMPTY
	vm.new_target = UNDEFINED
	vm.proto_epoch = GC_STRESS > 0 ? EPOCH_SPENT - 2000 : 1
	if !heap_init(vm) {
		pages_unmap(uintptr(region), size_of(VM_Region))
		return nil
	}
	atoms_init(vm)
	shapes_init(vm)
	interp_init(vm)
	vm.heap.disabled = 0
	realm_init(vm)
	return vm
}

compile_failed :: proc(vm: ^VM, name, text: string, e: Syntax_Error) {
	switch {
	case vm.heap.refused || e.msg == TOO_DEEP: throw_stack_overflow(vm)
	case e.is_reference: throw_reference(vm, "%s", e.msg)
	case name == "": throw_syntax(vm, "%s", e.msg)
	case: throw_syntax(vm, "%s (%s:%d)", e.msg, name, line_of(text, e.pos))
	}
}

source_text :: proc(vm: ^VM, s: ^String) -> (text: string, ok: bool) {
	heap_ok(vm) or_return
	heap_require(vm, int(s.len) * 4) or_return
	return str_to_utf8(vm, s), true
}

compile_source :: proc(vm: ^VM, name, text: string, opts: Parse_Options, owned := false) -> (code: ^Code, ok: bool) {
	src := source_new(vm, name, text, owned)
	defer source_release(vm, src)
	heap_ok(vm) or_return
	arena := Arena{vm = vm}
	defer arena_destroy(&arena)
	if opts.goal != .Script && vm.base != nil { src.referrer = source_path(frame_code(vm.base).source) }
	err: Maybe(Syntax_Error)
	{
		context.allocator = arena_allocator(&arena)
		fn, perr := parse(src, opts)
		if perr == nil {
			code, err = compile(vm, src, fn)
		} else { err = perr }
		if e, bad := err.?; bad {
			compile_failed(vm, name, text, e)
			return nil, false
		}
	}
	return code, true
}

line_of :: proc "contextless" (text: string, pos: Pos) -> int {
	n := 1
	for i in 0 ..< min(int(pos), len(text)) { if text[i] == '\n' { n += 1 } }
	return n
}

eval_script :: proc(vm: ^VM, name, text: string) -> (Value, bool) {
	code, ok := compile_source(vm, name, text, {goal = .Script})
	if !ok { return EXC, false }
	return call(vm, from_cell(new_closure(vm, code)), UNDEFINED)
}
_ :: runtime
