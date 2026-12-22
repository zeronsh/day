package day

import "base:runtime"

Regexp :: struct {
	flags:        Re_Flags,
	n_groups:     int,
	names:        []Re_Name,
	refs:         i32,
	has_backrefs: bool,
	pattern:      []u16,
	bytes, depth: int,
	allocator:    runtime.Allocator,
	programs:     [2][2]^Re_Program,
}

Re_Context :: struct {
	stack:     []u64,
	committed: int,
	most:      int,
	vm:        ^VM,
	parsed:    Re_Parsed,
}

Re_Parsed :: struct { re: ^Regexp, ast: Re_Ast, arena: Arena }

Re_Result :: enum u8 { No_Match, Match, Too_Complex }

re_compile :: proc(vm: ^VM, pattern: []u16, flags: Re_Flags) -> (re: ^Regexp, err: string) {
	kept := make([]u16, len(pattern))
	copy(kept, pattern)
	arena := Arena{vm = vm}
	heap := context.allocator
	context.allocator = arena_allocator(&arena)
	ast, message := re_parse(kept, flags)
	context.allocator = heap
	if message != "" {
		arena_destroy(&arena)
		delete(kept)
		return nil, message
	}
	re = new(Regexp)
	re.flags = flags
	re.refs = 1
	re.allocator = heap
	re.n_groups = ast.n_groups
	re.depth = ast.depth
	re.has_backrefs = ast.has_backrefs
	re.pattern = kept
	re.bytes = size_of(Regexp) + len(pattern) * 2
	if len(ast.names) > 0 {
		re.names = make([]Re_Name, len(ast.names))
		for n, i in ast.names {
			text := make([]u8, len(n.name))
			copy(text, n.name)
			re.names[i] = {string(text), n.group}
			re.bytes += size_of(Re_Name) + len(text)
		}
	}
	arena_destroy(&vm.regexp.parsed.arena)
	vm.regexp.parsed = {re, ast, arena}
	return re, ""
}

re_retain :: proc "contextless" (re: ^Regexp) -> ^Regexp {
	re.refs += 1
	return re
}

re_release :: proc "contextless" (re: ^Regexp) {
	re.refs -= 1
	if re.refs > 0 { return }
	context = runtime.default_context()
	context.allocator = re.allocator
	for row in re.programs { for program in row { free(program) } }
	for n in re.names { delete(n.name) }
	delete(re.names)
	delete(re.pattern)
	free(re)
}

RE_STACK_RESERVE :: 256 << 20
RE_STACK_INITIAL :: 64 << 10
RE_STACK_KEEP :: 4 << 20
RE_STACK_SPARE :: 64 << 10
RE_STACK_PER_LEVEL :: 4 << 10

@(private="file")
stack_limit :: proc "contextless" (ctx: ^Re_Context) -> rawptr {
	return rawptr(uintptr(raw_data(ctx.stack)) + uintptr(ctx.committed - RE_STACK_MARGIN * 8))
}

re_grow_stack :: #force_no_inline proc "contextless" (ctx: ^Re_Context) -> rawptr {
	if ctx.stack == nil {
		memory := pages_map(RE_STACK_RESERVE)
		if memory == 0 { return nil }
		ctx.stack = ([^]u64)(memory)[:RE_STACK_RESERVE / 8]
	}
	size := max(ctx.committed * 2, RE_STACK_INITIAL)
	if size > ctx.most { return nil }
	ctx.committed = size
	return stack_limit(ctx)
}

re_context_destroy :: proc(ctx: ^Re_Context) {
	arena_destroy(&ctx.parsed.arena)
	if ctx.stack != nil { pages_unmap(uintptr(raw_data(ctx.stack)), uint(len(ctx.stack) * 8)) }
	ctx^ = {}
}

@(private="file")
build :: #force_no_inline proc "contextless" (ctx: ^Re_Context, re: ^Regexp, wide, captures: bool) -> ^Re_Program {
	probe: u8 = ---
	if uintptr(&probe) < native_stack_floor() + RE_STACK_SPARE + uintptr(re.depth * RE_STACK_PER_LEVEL) { return nil }
	context = runtime.default_context()
	ast := ctx.parsed.ast
	arena := ctx.parsed.arena
	reuse := ctx.parsed.re == re
	if reuse { ctx.parsed = {} } else { arena = {vm = ctx.vm} }
	context.temp_allocator = arena_allocator(&arena)
	defer arena_destroy(&arena)
	if !reuse {
		context.allocator = context.temp_allocator
		message: string
		ast, message = re_parse(re.pattern, re.flags)
		if message != "" { return nil }
	}
	context.allocator = re.allocator
	program := re_build(&ast, .Unicode in re.flags || .Unicode_Sets in re.flags, wide, captures)
	if program == nil { return nil }
	re.programs[int(wide)][int(captures)] = program
	re.bytes += program.bytes
	return program
}

re_exec :: proc "contextless" (ctx: ^Re_Context, re: ^Regexp, input: Str_View, start: int, sticky: bool, captures: []i32) -> Re_Result {
	wide := input.l1 == nil
	with_captures := re.has_backrefs || (re.n_groups > 1 && len(captures) > 2)
	program := re.programs[int(wide)][int(with_captures)]
	if program == nil {
		program = build(ctx, re, wide, with_captures)
		if program == nil { return .Too_Complex }
	}
	if wide { return run(ctx, program, input.u16s, input.len, start, sticky, .Unicode in re.flags || .Unicode_Sets in re.flags, captures) }
	return run(ctx, program, input.l1, input.len, start, sticky, false, captures)
}

@(private="file", no_sanitize_address)
enter :: #force_inline proc "contextless" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
	return (transmute(Re_Op)pc[0])(pc[1:], p, end, start, bt, regs, limit)
}

@(private="file")
run :: #force_inline proc "contextless" (ctx: ^Re_Context, program: ^Re_Program, units: [^]$T, length, start: int, sticky, unicode: bool, captures: []i32) -> Re_Result {
	for ctx.committed < (program.n_regs + 2 * RE_STACK_MARGIN) * 8 { if re_grow_stack(ctx) == nil { return .Too_Complex } }
	base := length > 0 ? units : ([^]T)(ctx)
	at := base[start:]
	when T == u16 {
		if unicode && start > 0 && start < length && at[0] & 0xfc00 == 0xdc00 && at[-1] & 0xfc00 == 0xd800 { at = at[-1:] }
	}
	regs := raw_data(ctx.stack)[1:]
	regs[-1] = u64(uintptr(ctx))
	regs[0] = u64(uintptr(at))
	regs[1] = 0
	if program.n_groups > 1 { for &r in regs[2:2 * program.n_groups] { r = 0 } }
	bt := regs[program.n_regs:]
	bt[0] = 0
	bt[1] = u64(uintptr(program.final))
	bt[2] = 0
	bt[3] = u64(uintptr(program.final))
	pc := sticky ? program.body : program.entry
	top := pc == program.body ? bt[4:] : bt[2:]
	end := enter(pc, at, base[length:], base, top, regs, stack_limit(ctx))
	if ctx.committed > RE_STACK_KEEP {
		pages_clear(uintptr(raw_data(ctx.stack)) + RE_STACK_KEEP, uint(ctx.committed - RE_STACK_KEEP))
		ctx.committed = RE_STACK_KEEP
	}
	if uintptr(end) <= RE_TOO_COMPLEX { return end == nil ? .No_Match : .Too_Complex }
	regs[1] = u64(uintptr(end))
	known := min(len(captures), 2 * program.n_groups)
	for &c, i in captures[:known] { c = regs[i] == 0 ? -1 : i32((uintptr(regs[i]) - uintptr(base)) / size_of(T)) }
	for &c in captures[known:] { c = -1 }
	return .Match
}
