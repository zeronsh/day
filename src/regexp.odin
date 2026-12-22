package day

import "base:runtime"

Regexp :: struct {
	source:       ^String,
	programs:     ^Re_Program,
	names:        []Re_Name,
	flags:        Re_Flags,
	has_backrefs: bool,
	unlimited:    bool,
	depth:        i16,
	n_groups:     int,
	bytes:        int,
}

Re_Context :: struct {
	stack:     []u64,
	committed: int,
	most:      int,
	vm:        ^VM,
	parsed:    Re_Parsed,
	resume:    int,
	fuel:      u64,
}

Re_Parsed :: struct { re: ^Regexp, ast: Re_Ast, arena: Arena }

Re_Result :: enum u8 { No_Match, Too_Complex, Spent, Match }

@(private="file")
parse_source :: proc(vm: ^VM, source: ^String, flags: Re_Flags) -> (ast: Re_Ast, message: string) {
	view := str_view(vm, source)
	if view.l1 == nil { return re_parse(view.u16s[:view.len], flags) }
	units := make_list(u16, view.len)
	widen(raw_data(units), view.l1, view.len)
	return re_parse(units, flags)
}

re_compile :: proc(vm: ^VM, source: ^String, flags: Re_Flags) -> (re: ^Regexp, err: string) {
	arena := Arena{vm = vm}
	heap := context.allocator
	context.allocator = arena_allocator(&arena)
	ast, message := parse_source(vm, source, flags)
	context.allocator = heap
	if message != "" {
		arena_destroy(&arena)
		return nil, message
	}
	re = new(Regexp)
	re.flags = flags
	re.n_groups = ast.n_groups
	re.depth = i16(ast.depth)
	re.has_backrefs = ast.has_backrefs
	re.source = source
	re.bytes = size_of(Regexp)
	if len(ast.names) > 0 {
		re.names = make_list(Re_Name, len(ast.names))
		for n, i in ast.names {
			text := make_list(u8, len(n.name))
			copy(text, n.name)
			re.names[i] = {string(text), n.group}
			re.bytes += size_of(Re_Name) + len(text)
		}
	}
	arena_destroy(&vm.regexp.parsed.arena)
	vm.regexp.parsed = {re, ast, arena}
	return re, ""
}

re_release :: proc(re: ^Regexp) {
	for program := re.programs; program != nil; {
		next := program.next
		free(program)
		program = next
	}
	for n in re.names { delete(n.name) }
	delete(re.names)
	free(re)
}

RE_FUEL :: #config(DAY_RE_FUEL, 1 << 16)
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
		memory := pages_reserve(RE_STACK_RESERVE)
		if memory == 0 { return nil }
		ctx.stack = ([^]u64)(memory)[:RE_STACK_RESERVE / 8]
	}
	size := max(ctx.committed * 2, RE_STACK_INITIAL)
	if size > ctx.most { return nil }
	if !pages_commit(uintptr(raw_data(ctx.stack)), uint(size)) { return nil }
	ctx.committed = size
	return stack_limit(ctx)
}

re_context_destroy :: proc(ctx: ^Re_Context) {
	arena_destroy(&ctx.parsed.arena)
	if ctx.stack != nil { pages_unmap(uintptr(raw_data(ctx.stack)), uint(len(ctx.stack) * 8)) }
	ctx^ = {}
}

@(private="file")
build :: #force_no_inline proc "contextless" (ctx: ^Re_Context, re: ^Regexp, variant: Re_Variant, quick: bool) -> ^Re_Program {
	probe: u8 = ---
	if uintptr(&probe) < native_stack_floor() + RE_STACK_SPARE + uintptr(int(re.depth) * RE_STACK_PER_LEVEL) { return nil }
	context = ctx.vm.ctx
	heap := context.allocator
	ast := ctx.parsed.ast
	arena := ctx.parsed.arena
	reuse := ctx.parsed.re == re
	if reuse { ctx.parsed = {} } else { arena = {vm = ctx.vm} }
	context.temp_allocator = arena_allocator(&arena)
	defer arena_destroy(&arena)
	if !reuse {
		context.allocator = context.temp_allocator
		message: string
		ast, message = parse_source(ctx.vm, re.source, re.flags)
		if message != "" { return nil }
	}
	context.allocator = heap
	program := re_build(&ast, .Unicode in re.flags || .Unicode_Sets in re.flags, variant, quick)
	if program == nil { return nil }
	program.next = re.programs
	re.programs = program
	re.bytes += int(program.bytes)
	return program
}

@(private="file")
program_of :: #force_inline proc "contextless" (ctx: ^Re_Context, re: ^Regexp, variant: Re_Variant, length: int) -> ^Re_Program {
	program := re.programs
	for program != nil && program.variant != variant { program = program.next }
	if program != nil && !program.quick { return program }
	return program_prepare(ctx, re, program, variant, length)
}

@(private="file")
program_prepare :: #force_no_inline proc "contextless" (ctx: ^Re_Context, re: ^Regexp, quick: ^Re_Program, variant: Re_Variant, length: int) -> ^Re_Program {
	short := length <= RE_QUICK_LENGTH && .Guarded not_in variant
	if quick == nil { return build(ctx, re, variant, short && RE_QUICK_RUNS > 0) }
	quick.runs += 1
	if short && quick.runs < RE_QUICK_RUNS { return quick }
	program := build(ctx, re, variant, false)
	if program == nil { return quick }
	for link := &re.programs; link^ != nil; link = &link^.next {
		if link^ != quick { continue }
		link^ = quick.next
		break
	}
	re.bytes -= int(quick.bytes)
	context = ctx.vm.ctx
	free(quick)
	return program
}

re_exec :: proc "contextless" (ctx: ^Re_Context, re: ^Regexp, input: Str_View, start: int, sticky: bool, captures: []i32) -> Re_Result {
	variant: Re_Variant
	if input.l1 == nil { variant += {.Wide} }
	if re.has_backrefs || (re.n_groups > 1 && len(captures) > 2) { variant += {.Captures} }
	program := program_of(ctx, re, variant, input.len)
	if program == nil { return .Too_Complex }
	fuel := re.unlimited ? max(u64) : RE_FUEL
	result: Re_Result
	if input.l1 == nil {
		unicode := .Unicode in re.flags || .Unicode_Sets in re.flags
		result = run_units(ctx, program, input.u16s, input.len, start, sticky, unicode, captures, fuel, 0)
	} else {
		result = run_units(ctx, program, input.l1, input.len, start, sticky, false, captures, fuel, 0)
	}
	return result != .Spent ? result : run_guarded(ctx, re, input, sticky, variant, captures)
}

@(private="file")
run_guarded :: #force_no_inline proc "contextless" (ctx: ^Re_Context, re: ^Regexp, input: Str_View, sticky: bool, variant: Re_Variant, captures: []i32) -> Re_Result {
	program := program_of(ctx, re, variant, max(int))
	if program == nil { return .Too_Complex }
	unicode := .Wide in variant && (.Unicode in re.flags || .Unicode_Sets in re.flags)
	if !re.unlimited {
		if memoising := program_of(ctx, re, variant + {.Guarded}, input.len); memoising != nil {
			result := run(ctx, memoising, input, ctx.resume, sticky, unicode, captures, max(u64), (int(memoising.n_memo) * (input.len + 1) + 63) / 64)
			if result != .Too_Complex { return result }
		} else { re.unlimited = true }
	}
	return run(ctx, program, input, ctx.resume, sticky, unicode, captures, max(u64), 0)
}

@(private="file")
run :: proc "contextless" (ctx: ^Re_Context, program: ^Re_Program, input: Str_View, start: int, sticky, unicode: bool, captures: []i32, fuel: u64, table: int) -> Re_Result {
	if input.l1 == nil { return run_units(ctx, program, input.u16s, input.len, start, sticky, unicode, captures, fuel, table) }
	return run_units(ctx, program, input.l1, input.len, start, sticky, false, captures, fuel, table)
}

@(private="file", no_sanitize_address)
enter :: #force_inline proc "contextless" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
	return (transmute(Re_Op)pc[0])(pc[1:], p, end, start, bt, regs, limit)
}

@(private="file")
run_units :: #force_inline proc "contextless" (ctx: ^Re_Context, program: ^Re_Program, units: [^]$T, length, start: int, sticky, unicode: bool, captures: []i32, fuel: u64, table: int) -> Re_Result {
	for ctx.committed < (table + int(program.n_regs) + 2 * RE_STACK_MARGIN) * 8 { if re_grow_stack(ctx) == nil { return .Too_Complex } }
	base := length > 0 ? units : ([^]T)(ctx)
	at := base[start:]
	when T == u16 {
		if unicode && start > 0 && start < length && at[0] & 0xfc00 == 0xdc00 && at[-1] & 0xfc00 == 0xd800 { at = at[-1:] }
	}
	regs := raw_data(ctx.stack)[table + RE_FIXED_REGS:]
	when EMBED {
		ctx.fuel = fuel
		regs[-2] = RE_PORTION
		regs[-4] = RE_STARTS
	} else { regs[-2] = fuel }
	if table > 0 {
		regs[-3] = u64(uintptr(raw_data(ctx.stack)))
		runtime.mem_zero(raw_data(ctx.stack), min(table * 8, RE_STACK_KEEP))
	}
	regs[-1] = u64(uintptr(ctx))
	regs[0] = u64(uintptr(at))
	regs[1] = 0
	if program.n_groups > 1 { for &r in regs[2:2 * int(program.n_groups)] { r = 0 } }
	bt := regs[program.n_regs:]
	code := re_code(program)
	final := u64(uintptr(code[program.final:]))
	bt[0], bt[1], bt[2], bt[3] = 0, final, 0, final
	pc := sticky ? code[program.body:] : code
	top := sticky || program.body == 0 ? bt[4:] : bt[2:]
	end := enter(pc, at, base[length:], base, top, regs, stack_limit(ctx))
	if ctx.committed > RE_STACK_KEEP {
		pages_clear(uintptr(raw_data(ctx.stack)) + RE_STACK_KEEP, uint(ctx.committed - RE_STACK_KEEP))
		ctx.committed = RE_STACK_KEEP
	}
	if uintptr(end) <= RE_SPENT {
		when EMBED { if uintptr(end) == RE_SPENT && interrupt_pending(ctx.vm) { return .Too_Complex } }
		if uintptr(end) == RE_SPENT { ctx.resume = int(uintptr(regs[0]) - uintptr(base)) / size_of(T) }
		return Re_Result(uintptr(end))
	}
	regs[1] = u64(uintptr(end))
	pairs := ([^]u64)(raw_data(captures))[:len(captures) / 2]
	known := min(len(pairs), int(program.n_groups))
	for &pair, g in pairs[:known] {
		from, to := regs[2 * g], regs[2 * g + 1]
		pair = max(u64)
		if from != 0 && to != 0 { pair = (from - u64(uintptr(base))) / size_of(T) | (to - u64(uintptr(base))) / size_of(T) << 32 }
	}
	for &pair in pairs[known:] { pair = max(u64) }
	return .Match
}
