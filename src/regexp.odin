package day

import "base:runtime"
import "core:mem/virtual"

Regexp :: struct {
	flags:        Re_Flags,
	n_groups:     int,
	names:        []Re_Name,
	refs:         i32,
	has_backrefs: bool,
	pattern:      []u16,
	bytes:        int,
	allocator:    runtime.Allocator,
	programs:     [2][2]^Re_Program,
}

Re_Context :: struct {
	stack:     []u64,
	committed: int,
	arena:     virtual.Arena,
}

Re_Result :: enum u8 { No_Match, Match, Too_Complex }

re_compile :: proc(pattern: []u16, flags: Re_Flags) -> (re: ^Regexp, err: string) {
	arena: virtual.Arena
	defer virtual.arena_destroy(&arena)
	heap := context.allocator
	context.allocator = virtual.arena_allocator(&arena)
	ast, message := re_parse(pattern, flags)
	if message != "" { return nil, message }
	context.allocator = heap
	re = new(Regexp)
	re.flags = flags
	re.refs = 1
	re.allocator = heap
	re.n_groups = ast.n_groups
	re.has_backrefs = ast.has_backrefs
	re.pattern = make([]u16, len(pattern))
	copy(re.pattern, pattern)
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

@(private="file")
stack_limit :: proc "contextless" (ctx: ^Re_Context) -> rawptr {
	return rawptr(uintptr(raw_data(ctx.stack)) + uintptr(ctx.committed - RE_STACK_MARGIN * 8))
}

re_grow_stack :: #force_no_inline proc "contextless" (ctx: ^Re_Context) -> rawptr {
	if ctx.stack == nil {
		memory, err := virtual.reserve(RE_STACK_RESERVE)
		if err != nil { return nil }
		ctx.stack = ([^]u64)(raw_data(memory))[:len(memory) / 8]
	}
	size := max(ctx.committed * 2, RE_STACK_INITIAL)
	if size > RE_STACK_RESERVE || virtual.commit(raw_data(ctx.stack), uint(size)) != nil { return nil }
	ctx.committed = size
	return stack_limit(ctx)
}

re_context_destroy :: proc(ctx: ^Re_Context) {
	if ctx.stack != nil { virtual.release(raw_data(ctx.stack), len(ctx.stack) * 8) }
	virtual.arena_destroy(&ctx.arena)
	ctx^ = {}
}

@(private="file")
build :: #force_no_inline proc "contextless" (ctx: ^Re_Context, re: ^Regexp, wide, captures: bool) -> ^Re_Program {
	context = runtime.default_context()
	context.temp_allocator = virtual.arena_allocator(&ctx.arena)
	defer virtual.arena_free_all(&ctx.arena)
	ast: Re_Ast
	{
		context.allocator = context.temp_allocator
		ast, _ = re_parse(re.pattern, re.flags)
	}
	context.allocator = re.allocator
	program := re_build(&ast, .Unicode in re.flags || .Unicode_Sets in re.flags, wide, captures)
	re.programs[int(wide)][int(captures)] = program
	re.bytes += program.bytes
	return program
}

re_exec :: proc "contextless" (ctx: ^Re_Context, re: ^Regexp, input: Str_View, start: int, sticky: bool, captures: []i32) -> Re_Result {
	wide := input.l1 == nil
	with_captures := re.has_backrefs || (re.n_groups > 1 && len(captures) > 2)
	program := re.programs[int(wide)][int(with_captures)]
	if program == nil { program = build(ctx, re, wide, with_captures) }
	if wide { return run(ctx, program, input.u16s, input.len, start, sticky, .Unicode in re.flags || .Unicode_Sets in re.flags, captures) }
	return run(ctx, program, input.l1, input.len, start, sticky, false, captures)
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
	for &r in regs[1:2 * program.n_groups] { r = 0 }
	bt := regs[program.n_regs:]
	bt[0] = 0
	bt[1] = u64(uintptr(program.final))
	bt[2] = 0
	bt[3] = u64(uintptr(program.final))
	pc := sticky ? program.body : program.entry
	top := pc == program.body ? bt[4:] : bt[2:]
	end := (transmute(Re_Op)pc[0])(pc[1:], at, base[length:], base, top, regs, stack_limit(ctx))
	if ctx.committed > RE_STACK_KEEP {
		virtual.decommit(rawptr(uintptr(raw_data(ctx.stack)) + RE_STACK_KEEP), uint(ctx.committed - RE_STACK_KEEP))
		ctx.committed = RE_STACK_KEEP
	}
	if uintptr(end) <= RE_TOO_COMPLEX { return end == nil ? .No_Match : .Too_Complex }
	regs[1] = u64(uintptr(end))
	known := min(len(captures), 2 * program.n_groups)
	for &c, i in captures[:known] { c = regs[i] == 0 ? -1 : i32((uintptr(regs[i]) - uintptr(base)) / size_of(T)) }
	for &c in captures[known:] { c = -1 }
	return .Match
}
