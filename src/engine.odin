package day

import "base:runtime"

VM_Region :: struct {
	vm:         VM,
	handlers:   [256]Op_Handler,
	atoms:      [ATOMS_MIN]u64,
	gets, sets: [MEGA_ENTRIES]Mega_Entry,
	verdicts:   [VERDICT_ENTRIES]Verdict_Entry,
	stack:      [STACK_SLOTS]Value,
}

vm_region :: proc "contextless" (vm: ^VM) -> ^VM_Region { return (^VM_Region)(vm) }

vm_create :: proc() -> ^VM {
	region := (^VM_Region)(pages_map(size_of(VM_Region)))
	if region == nil { panic("cannot reserve memory for a VM") }
	vm := &region.vm
	vm.ctx = context
	vm.exception = EMPTY
	vm.new_target = UNDEFINED
	vm.proto_epoch = 1
	heap_init(vm)
	atoms_init(vm)
	shapes_init(vm)
	interp_init(vm)
	vm.heap.disabled = 0
	realm_init(vm)
	return vm
}

compile_source :: proc(vm: ^VM, name, text: string, opts: Parse_Options) -> (code: ^Code, ok: bool) {
	arena: Arena
	defer arena_destroy(&arena)
	src := new(Source)
	src^ = {name = name, text = text}
	if opts.goal != .Script && vm.base != nil { src.referrer = source_path(frame_code(vm.base).source) }
	err: Maybe(Syntax_Error)
	{
		context.allocator = arena_allocator(&arena)
		fn, perr := parse(src, opts)
		if perr == nil {
			code, err = compile(vm, src, fn)
		} else { err = perr }
		if e, bad := err.?; bad {
			if e.is_reference { throw_reference(vm, "%s", e.msg) } else { throw_syntax(vm, "%s (%s:%d)", e.msg, name, line_of(text, e.pos)) }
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
