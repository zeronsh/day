package day

import "base:intrinsics"
import "base:runtime"

Regexp :: struct {
	source:       ^String,
	programs:     ^Re_Program,
	names:        []Re_Name,
	flags:        Re_Flags,
	has_backrefs: bool,
	unlimited:    bool,
	indirect:     bool,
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
	epoch:     u64,
}

Re_Run_State :: struct {
	ctx:      ^Re_Context,
	re:       ^Regexp,
	input:    Str_View,
	program:  ^Re_Program,
	regs:     [^]u64,
	top:      [^]u64,
	pc:       [^]u64,
	base:     uintptr,
	epoch:    u64,
	variant:  Re_Variant,
	shift:    u8,
	sticky:   bool,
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

@(private="file")
Re_Job :: struct { vm: ^VM, source: ^String, flags: Re_Flags, arena: Arena, ast: Re_Ast, re: ^Regexp, message: string, variant: Re_Variant, quick: bool, program: ^Re_Program }

re_compile :: proc(vm: ^VM, source: ^String, flags: Re_Flags) -> (re: ^Regexp, err: string) {
	job := Re_Job{vm = vm, source = source, flags = flags, arena = {vm = vm}}
	done := attempt(vm, compile_job, &job)
	if !done { memory_refuse(vm) }
	if !done || job.message != "" {
		arena_destroy(&job.arena)
		if job.re != nil { re_release(job.re) }
		return nil, job.message
	}
	arena_destroy(&vm.regexp.parsed.arena)
	vm.regexp.parsed = {job.re, job.ast, job.arena}
	return job.re, ""
}

@(private="file")
compile_job :: proc(data: rawptr) {
	job := (^Re_Job)(data)
	heap := context.allocator
	context.allocator = arena_allocator(&job.arena)
	job.ast, job.message = parse_source(job.vm, job.source, job.flags)
	context.allocator = heap
	if job.message != "" { return }
	ast := &job.ast
	re := new(Regexp)
	re.flags = job.flags
	job.re = re
	re.n_groups = ast.n_groups
	re.depth = i16(ast.depth)
	re.has_backrefs = ast.has_backrefs
	re.source = job.source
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
RE_STACK_LEAST :: 1 << 20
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
		reserve := uint(RE_STACK_RESERVE)
		memory := pages_reserve(reserve)
		for memory == 0 && reserve > RE_STACK_LEAST {
			reserve /= 2
			memory = pages_reserve(reserve)
		}
		if memory == 0 {
			memory_refuse(ctx.vm)
			return nil
		}
		ctx.stack = ([^]u64)(memory)[:reserve / 8]
	}
	size := max(ctx.committed * 2, RE_STACK_INITIAL)
	if size > ctx.most { return nil }
	if size > len(ctx.stack) * 8 || !pages_commit(uintptr(raw_data(ctx.stack)), uint(size)) {
		memory_refuse(ctx.vm)
		return nil
	}
	ctx.committed = size
	return stack_limit(ctx)
}

@(private="file")
stack_drop :: #force_no_inline proc "contextless" (ctx: ^Re_Context) {
	if ctx.stack != nil { pages_unmap(uintptr(raw_data(ctx.stack)), uint(len(ctx.stack) * 8)) }
	ctx.stack, ctx.committed = nil, 0
	ctx.epoch += 1
}

re_context_destroy :: proc(ctx: ^Re_Context) {
	arena_destroy(&ctx.parsed.arena)
	stack_drop(ctx)
	ctx^ = {}
}

@(private="file")
build :: #force_no_inline proc "contextless" (ctx: ^Re_Context, re: ^Regexp, variant: Re_Variant, quick: bool) -> ^Re_Program {
	probe: u8 = ---
	if uintptr(&probe) < native_stack_floor() + RE_STACK_SPARE + uintptr(int(re.depth) * RE_STACK_PER_LEVEL) { return nil }
	context = ctx.vm.ctx
	job := Re_Job{vm = ctx.vm, re = re, variant = variant, quick = quick, arena = {vm = ctx.vm}}
	if ctx.parsed.re == re {
		job.ast, job.arena = ctx.parsed.ast, ctx.parsed.arena
		ctx.parsed = {}
	}
	defer arena_destroy(&job.arena)
	if !attempt(ctx.vm, build_job, &job) { memory_refuse(ctx.vm) }
	program := job.program
	if program == nil { return nil }
	re.indirect ||= variant == {} && program.direct == .None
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

@(private="file")
build_job :: proc(data: rawptr) {
	job := (^Re_Job)(data)
	re, heap := job.re, context.allocator
	context.temp_allocator = arena_allocator(&job.arena)
	if job.ast.root == nil {
		context.allocator = context.temp_allocator
		job.ast, job.message = parse_source(job.vm, re.source, re.flags)
		if job.message != "" { return }
	}
	context.allocator = heap
	job.program = re_build(&job.ast, .Unicode in re.flags || .Unicode_Sets in re.flags, job.variant, job.quick)
}

re_begin :: #force_inline proc "contextless" (ctx: ^Re_Context, re: ^Regexp, input: Str_View, sticky: bool, groups: int) -> (run: Re_Run_State) {
	run.ctx, run.re, run.input, run.sticky = ctx, re, input, sticky
	if input.l1 == nil {
		run.variant += {.Wide}
		run.shift = 1
	}
	if re.has_backrefs || (re.n_groups > 1 && groups > 1) { run.variant += {.Captures} }
	return run
}

re_exec :: proc "contextless" (ctx: ^Re_Context, re: ^Regexp, input: Str_View, start: int, sticky: bool, captures: []i32) -> Re_Result {
	run := re_begin(ctx, re, input, sticky, len(captures) / 2)
	program := program_of(ctx, re, run.variant, input.len)
	if program == nil { return .Too_Complex }
	if program.direct != .None && !sticky { return find_direct(program, input, start, captures) }
	if !prepare(&run, program, 0) { return .Too_Complex }
	result := match_from(run, start, captures, re.unlimited ? max(u64) : RE_FUEL)
	return result != .Spent ? result : run_guarded(ctx, re, input, sticky, captures)
}

re_direct :: proc "contextless" (ctx: ^Re_Context, re: ^Regexp, length: int) -> (direct: Re_Direct, operand: uintptr) {
	if re.indirect { return .None, 0 }
	program := program_of(ctx, re, {}, length)
	if program == nil { return .None, 0 }
	return program.direct, uintptr(program) + uintptr(program.operand)
}

@(private="file")
find_direct :: #force_inline proc "contextless" (program: ^Re_Program, input: Str_View, start: int, captures: []i32) -> Re_Result {
	from, to := re_find_direct(program.direct, uintptr(program) + uintptr(program.operand), input.l1[start:], input.l1[input.len:])
	if from == nil { return .No_Match }
	pairs := ([^]u64)(raw_data(captures))
	pairs[0] = u64(uintptr(from) - uintptr(input.l1)) | u64(uintptr(to) - uintptr(input.l1)) << 32
	for g in 1 ..< len(captures) / 2 { pairs[g] = max(u64) }
	return .Match
}

re_next :: proc "contextless" (run: ^Re_Run_State, start: int, captures: []i32) -> Re_Result {
	if run.program == nil || run.epoch != run.ctx.epoch || run.program.quick {
		program := program_of(run.ctx, run.re, run.variant, run.input.len)
		if program == nil { return .Too_Complex }
		if program.direct != .None && !run.sticky {
			run.program, run.epoch = program, run.ctx.epoch
		} else if !prepare(run, program, 0) { return .Too_Complex }
	}
	if run.program.direct != .None && !run.sticky { return find_direct(run.program, run.input, start, captures) }
	result := match_from(run^, start, captures, run.re.unlimited ? max(u64) : RE_FUEL)
	return result != .Spent ? result : run_guarded(run.ctx, run.re, run.input, run.sticky, captures)
}

@(private="file")
run_guarded :: #force_no_inline proc "contextless" (ctx: ^Re_Context, re: ^Regexp, input: Str_View, sticky: bool, captures: []i32) -> Re_Result {
	run := re_begin(ctx, re, input, sticky, len(captures) / 2)
	at := ctx.resume
	program := program_of(ctx, re, run.variant, max(int))
	if program == nil { return .Too_Complex }
	table := 0
	if !re.unlimited {
		if memoising := program_of(ctx, re, run.variant + {.Guarded}, input.len); memoising != nil {
			program, table = memoising, (int(memoising.n_memo) * (input.len + 1) + 63) / 64
		} else if ctx.vm.heap.refused { return .Too_Complex } else { re.unlimited = true }
	}
	for {
		result := Re_Result.Too_Complex
		if prepare(&run, program, table) { result = match_from(run, at, captures, max(u64)) }
		if table == 0 || result != .Too_Complex || ctx.vm.heap.refused { return result }
		program, table = program_of(ctx, re, run.variant, max(int)), 0
	}
}

@(private="file", no_sanitize_address)
enter :: #force_inline proc "contextless" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
	return (transmute(Re_Op)pc[0])(pc[1:], p, end, start, bt, regs, limit)
}

@(private="file")
prepare :: #force_inline proc "contextless" (run: ^Re_Run_State, program: ^Re_Program, table: int) -> bool {
	ctx := run.ctx
	for ctx.committed < (table + int(program.n_regs) + 2 * RE_STACK_MARGIN) * 8 { if re_grow_stack(ctx) == nil { return false } }
	ctx.epoch += 1
	run.epoch = ctx.epoch
	run.program = program
	run.base = run.input.len == 0 ? uintptr(ctx) : run.shift == 0 ? uintptr(run.input.l1) : uintptr(run.input.u16s)
	regs := raw_data(ctx.stack)[table + RE_FIXED_REGS:]
	regs[-1] = u64(uintptr(ctx))
	if table > 0 {
		regs[-3] = u64(uintptr(raw_data(ctx.stack)))
		runtime.mem_zero(raw_data(ctx.stack), min(table * 8, RE_STACK_KEEP))
	}
	bt := regs[program.n_regs:]
	code := re_code(program)
	final := u64(uintptr(code[program.final:]))
	bt[0], bt[1], bt[2], bt[3] = 0, final, 0, final
	run.regs = regs
	run.pc = run.sticky ? code[program.body:] : code
	run.top = run.sticky || program.body == 0 ? bt[4:] : bt[2:]
	return true
}

@(private="file")
splits_at :: proc "contextless" (units: [^]u16, length, start: int) -> bool {
	return start > 0 && start < length && units[start] & 0xfc00 == 0xdc00 && units[start - 1] & 0xfc00 == 0xd800
}

@(private="file")
match_from :: #force_inline proc "contextless" (run: Re_Run_State, start: int, captures: []i32, fuel: u64) -> Re_Result {
	ctx, regs, base, shift := run.ctx, run.regs, run.base, u64(run.shift)
	start := start
	if shift != 0 && run.re.flags & {.Unicode, .Unicode_Sets} != {} && splits_at(run.input.u16s, run.input.len, start) { start -= 1 }
	when EMBED {
		ctx.fuel = fuel
		regs[-2] = RE_PORTION
		regs[-4] = RE_STARTS
	} else { regs[-2] = fuel }
	at := base + uintptr(start) << shift
	regs[0] = u64(at)
	regs[1] = 0
	n_groups := int(run.program.n_groups)
	for i := 2; i < 2 * n_groups; i += 1 { intrinsics.volatile_store(&regs[i], 0) }
	end := uintptr(enter(run.pc, rawptr(at), rawptr(base + uintptr(run.input.len) << shift), rawptr(base), run.top, regs, stack_limit(ctx)))
	if intrinsics.expect(ctx.committed > RE_STACK_KEEP, false) {
		pages_clear(uintptr(raw_data(ctx.stack)) + RE_STACK_KEEP, uint(ctx.committed - RE_STACK_KEEP))
		ctx.committed = RE_STACK_KEEP
		ctx.epoch += 1
	}
	if end <= RE_SPENT {
		when EMBED { if end == RE_SPENT && interrupt_pending(ctx.vm) { return .Too_Complex } }
		if end == RE_TOO_COMPLEX && len(ctx.stack) < RE_STACK_RESERVE / 8 { stack_drop(ctx) }
		if end == RE_SPENT { ctx.resume = int((uintptr(regs[0]) - base) >> shift) }
		return Re_Result(end)
	}
	pairs := ([^]u64)(raw_data(captures))
	count := len(captures) / 2
	pairs[0] = (regs[0] - u64(base)) >> shift | u64(end - base) >> shift << 32
	for g := 1; g < count; g += 1 {
		pair := max(u64)
		if g < n_groups {
			from, to := regs[2 * g], regs[2 * g + 1]
			if from != 0 && to != 0 { pair = (from - u64(base)) >> shift | (to - u64(base)) >> shift << 32 }
		}
		pairs[g] = pair
	}
	return .Match
}
