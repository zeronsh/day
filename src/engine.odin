package day

import "base:runtime"

VM_Tables :: struct {
	vm:         VM,
	handlers:   [HANDLERS]Op_Handler,
	intrinsics: [Intrinsic]Op_Handler,
	classes:    [SMALL_MAX / 16 + 1]u8,
	near:       Near_Tables,
	atoms:      [ATOMS_MIN]u64,
}

STACK_ALIGN :: 16384 when ODIN_ARCH == .arm64 else 4096

VM_Region :: struct {
	using tables: VM_Tables,
	apart:      [-size_of(VM_Tables) & (STACK_ALIGN - 1)]u8,
	stack:      [STACK_SLOTS]Value,
	marks:      [MARKS_KEPT]^Cell,
	gets, sets: [MEGA_ENTRIES]Mega_Entry,
	verdicts:   [VERDICT_ENTRIES]Verdict_Entry,
	zone:       Zone_Cache,
	spare:      [SPARE_BYTES]u8,
	scrap:      [SCRAP_BYTES]u8,
}

@(private = "file")
region_open :: proc "contextless" () -> ^VM_Region {
	when STACK_STEPS {
		at := pages_reserve(size_of(VM_Region))
		if at == 0 { return nil }
		first := uint(offset_of(VM_Region, stack)) + STACK_FIRST * size_of(Value)
		rest := uint(offset_of(VM_Region, marks))
		if !pages_commit(at, first) || !pages_commit(at + uintptr(rest), size_of(VM_Region) - rest) {
			pages_unmap(at, size_of(VM_Region))
			return nil
		}
		asan_poison(at + uintptr(first), int(rest - first))
		return (^VM_Region)(at)
	} else { return (^VM_Region)(pages_map(size_of(VM_Region))) }
}

region_close :: proc "contextless" (vm: ^VM) {
	asan_unpoison(uintptr(vm), size_of(VM_Region))
	pages_unmap(uintptr(vm), size_of(VM_Region))
}

vm_region :: proc "contextless" (vm: ^VM) -> ^VM_Region { return (^VM_Region)(vm) }

vm_create :: proc() -> ^VM {
	region := region_open()
	if region == nil { return nil }
	vm := &region.vm
	vm.ctx = context
	when EMBED { vm_embed_init(vm) }
	memory_init(vm)
	context = vm.ctx
	vm.exception = EMPTY
	vm.new_target = UNDEFINED
	vm.proto_epoch = GC_STRESS > 0 ? EPOCH_SPENT - 2000 : 1
	if !heap_init(vm) {
		region_close(vm)
		return nil
	}
	if !attempt(vm, vm_populate, vm) {
		vm_abandon(vm)
		return nil
	}
	vm.memory.rescue = nil
	return vm
}

@(private = "file")
vm_populate :: proc(data: rawptr) {
	vm := (^VM)(data)
	atoms_init(vm)
	shapes_init(vm)
	interp_init(vm)
	vm.heap.disabled = 0
	realm_init(vm)
	memory_ready(vm)
}

@(private = "file")
vm_abandon :: proc(vm: ^VM) {
	when EMBED { vm_destroy(vm) } else {
		atoms_destroy(vm)
		delete(vm.shapes.roots)
		heap_destroy(vm)
		region_close(vm)
	}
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
	v := str_view(vm, s)
	bytes := make_or_throw(vm, u8, view_utf8_len(v)) or_return
	view_utf8_fill(v, raw_data(bytes))
	return string(bytes), true
}

compile_source :: proc(vm: ^VM, name, text: string, opts: Parse_Options, owned := false) -> (code: ^Code, ok: bool) {
	src := source_new(vm, name, text, owned)
	defer source_release(vm, src)
	heap_ok(vm) or_return
	tree: Tree
	tree_open(vm, &tree, len(text))
	defer tree_close(vm, &tree)
	if opts.goal != .Script && vm.base != nil { src.referrer = source_path(frame_code(vm.base).source) }
	Job :: struct { vm: ^VM, src: ^Source, opts: Parse_Options, arena: ^Arena, code: ^Code, err: Maybe(Syntax_Error) }
	job := Job{vm = vm, src = src, opts = opts, arena = &tree.arena}
	compile_attempt(vm, &tree.arena, &job, proc(data: rawptr) {
		job := (^Job)(data)
		context.allocator = arena_allocator(job.arena)
		fn, err := parse(job.src, job.opts)
		if err == nil { job.code, job.err = compile(job.vm, job.src, fn) } else { job.err = err }
	}) or_return
	if e, bad := job.err.?; bad {
		compile_failed(vm, name, text, e)
		return nil, false
	}
	when ROUNDTRIP { if opts.goal == .Script { code, _ = image_again(vm, job.code, nil); return code, code != nil } }
	return job.code, true
}

compile_attempt :: proc(vm: ^VM, arena: ^Arena, job: rawptr, body: proc(data: rawptr)) -> bool {
	active := vm.compiler.active
	if attempt(vm, body, job) { return true }
	vm.compiler.active = active
	compile_abandon(vm)
	if arena != nil {
		if arena.tree != nil { arena.tree.r = nil }
		arena_destroy(arena)
	}
	memory_throw(vm)
	return false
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
