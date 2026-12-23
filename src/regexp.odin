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
	spent:        bool,
	depth:        i16,
	n_groups:     int,
	bytes:        int,
}

Re_Subject :: struct { data: uintptr, length: int, shift: uint }

re_subject :: #force_inline proc "contextless" (vm: ^VM, s: ^String) -> Re_Subject {
	f := str_flags(s)
	data := uintptr(str_payload(s))
	if intrinsics.expect(f & (STR_ROPE | STR_SLICE) != 0, false) { data = str_data_indirect(vm, s) }
	return {data, int(s.len), uint(f & STR_LATIN1 ~ STR_LATIN1)}
}

re_view :: #force_inline proc "contextless" (s: Re_Subject) -> Str_View { return s.shift == 0 ? {s.length, ([^]u8)(s.data), nil} : {s.length, nil, ([^]u16)(s.data)} }

Re_Context :: struct {
	stack:     []u64,
	committed: int,
	most:      int,
	vm:        ^VM,
	parsed:    Re_Parsed,
	fuel:      u64,
	epoch:     u64,
}

Re_Run_State :: struct {
	using subject: Re_Subject,
	ctx:      ^Re_Context,
	re:       ^Regexp,
	program:  ^Re_Program,
	regs:     [^]u64,
	top:      [^]u64,
	epoch:    u64,
	count:    int,
	sticky:   bool,
}

Re_Parsed :: struct { re: ^Regexp, ast: Re_Ast, arena: Arena }

Re_Result :: enum u8 { No_Match, Too_Complex, Match }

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
RE_FUEL_AGAIN :: 256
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
	if program != nil && program.variant == variant && !program.quick { return program }
	return program_prepare(ctx, re, variant, length)
}

@(private="file")
program_prepare :: #force_no_inline proc "contextless" (ctx: ^Re_Context, re: ^Regexp, variant: Re_Variant, length: int) -> ^Re_Program {
	link := &re.programs
	for link^ != nil && link^.variant != variant { link = &link^.next }
	known := link^
	if known != nil && !known.quick {
		link^ = known.next
		known.next = re.programs
		re.programs = known
		return known
	}
	short := length <= RE_QUICK_LENGTH && .Guarded not_in variant
	if known == nil { return build(ctx, re, variant, short && RE_QUICK_RUNS > 0) }
	known.runs += 1
	if short && known.runs < RE_QUICK_RUNS { return known }
	program := build(ctx, re, variant, false)
	if program == nil { return known }
	link = &re.programs
	for link^ != known { link = &link^.next }
	link^ = known.next
	re.bytes -= int(known.bytes)
	context = ctx.vm.ctx
	free(known)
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

re_begin :: #force_inline proc "contextless" (ctx: ^Re_Context, re: ^Regexp, subject: Re_Subject, sticky: bool, count: int) -> (run: Re_Run_State) {
	run.ctx, run.re, run.sticky, run.count = ctx, re, sticky, count
	run.data, run.length, run.shift = subject.data, subject.length, subject.shift
	return run
}

Re_Mode :: bit_field u64 { shift: uint | 1, sticky: bool | 1, count: int | 32 }

re_exec :: proc "contextless" (ctx: ^Re_Context, re: ^Regexp, data: uintptr, length: int, start: int, captures: [^]i32, mode: Re_Mode) -> Re_Result {
	shift, sticky, count := mode.shift, mode.sticky, mode.count
	program := program_of(ctx, re, variant_of(re, shift, count), length)
	if program == nil { return .Too_Complex }
	if program.direct != .None && !sticky { return find_direct(program, data, length, start, captures, count) }
	if !has_room(ctx, program, 0) { return .Too_Complex }
	regs, top := arrange(ctx, program, 0)
	end := launch(ctx, re, program, regs, top, data, length, shift, start, sticky, fuel_of(re, length))
	if end == 0 {
		settle(ctx)
		return .No_Match
	}
	if intrinsics.expect(end <= RE_SPENT, false) { return stopped(ctx, re, end, data, length, captures, mode, regs) }
	settle(ctx)
	return deliver(regs, data, shift, end, int(program.n_groups), captures, count)
}

RE_NONE :: max(u64)
RE_UNDECIDED :: max(u64) - 1

re_probe :: #force_inline proc "contextless" (ctx: ^Re_Context, re: ^Regexp, subject: Re_Subject, start: int, sticky: bool) -> u64 {
	program := re.programs
	if program == nil || program.quick || program.variant != variant_of(re, subject.shift, 1) || re.spent { return RE_UNDECIDED }
	base, length, shift := subject.data, subject.length, subject.shift
	if program.direct != .None && !sticky {
		from, to := re_find_direct(program.direct, uintptr(program) + uintptr(program.operand), ([^]u8)(base)[start:], ([^]u8)(base)[length:])
		return from == nil ? RE_NONE : u64(uintptr(from) - base) | u64(uintptr(to) - base) << 32
	}
	if ctx.committed < (int(program.n_regs) + 2 * RE_STACK_MARGIN) * 8 { return RE_UNDECIDED }
	regs, top := arrange(ctx, program, 0)
	end := launch(ctx, re, program, regs, top, base, length, shift, start, sticky, RE_FUEL)
	settle(ctx)
	if end == 0 { return RE_NONE }
	if intrinsics.expect(end <= RE_SPENT, false) { return RE_UNDECIDED }
	return (regs[0] - u64(base)) >> (shift & 1) | (u64(end) - u64(base)) >> (shift & 1) << 32
}

re_next :: proc "contextless" (run: ^Re_Run_State, start: int, captures: [^]i32) -> Re_Result {
	ctx, re := run.ctx, run.re
	data, length, shift, sticky, count := run.data, run.length, run.shift, run.sticky, run.count
	program := run.program
	if program == nil || run.epoch != ctx.epoch || program.quick {
		program = program_of(ctx, re, variant_of(re, shift, count), length)
		if program == nil { return .Too_Complex }
		run.program = program
		if program.direct == .None || sticky {
			if !has_room(ctx, program, 0) { return .Too_Complex }
			run.regs, run.top = arrange(ctx, program, 0)
		}
		run.epoch = ctx.epoch
	}
	if program.direct != .None && !sticky { return find_direct(program, data, length, start, captures, count) }
	regs := run.regs
	end := launch(ctx, re, program, regs, run.top, data, length, shift, start, sticky, fuel_of(re, length))
	if end == 0 {
		settle(ctx)
		return .No_Match
	}
	if intrinsics.expect(end <= RE_SPENT, false) { return stopped(ctx, re, end, data, length, captures, re_mode(shift, sticky, count), regs) }
	settle(ctx)
	return deliver(regs, data, shift, end, int(program.n_groups), captures, count)
}

re_mode :: #force_inline proc "contextless" (shift: uint, sticky: bool, count: int) -> Re_Mode { return Re_Mode(u64(shift & 1) | u64(sticky) << 1 | u64(count) << 2) }

@(private="file")
settle :: #force_inline proc "contextless" (ctx: ^Re_Context) { if intrinsics.expect(ctx.committed > RE_STACK_KEEP, false) { shrink(ctx) } }

@(private="file")
shrink :: #force_no_inline proc "contextless" (ctx: ^Re_Context) {
	pages_clear(uintptr(raw_data(ctx.stack)) + RE_STACK_KEEP, uint(ctx.committed - RE_STACK_KEEP))
	ctx.committed = RE_STACK_KEEP
	ctx.epoch += 1
}

@(private="file")
variant_of :: #force_inline proc "contextless" (re: ^Regexp, shift: uint, count: int) -> Re_Variant {
	return transmute(Re_Variant)(u8(shift) | u8(count > 1 || re.has_backrefs) << 1)
}

@(private="file")
fuel_of :: #force_inline proc "contextless" (re: ^Regexp, length: int) -> u64 {
	if intrinsics.expect(re.spent, false) { return re.unlimited ? max(u64) : min(RE_FUEL, RE_FUEL_AGAIN + 2 * u64(length)) }
	return RE_FUEL
}

re_direct :: #force_inline proc "contextless" (ctx: ^Re_Context, re: ^Regexp, length: int) -> (direct: Re_Direct, operand: uintptr) {
	if re.indirect { return .None, 0 }
	program := program_of(ctx, re, {}, length)
	if program == nil { return .None, 0 }
	return program.direct, uintptr(program) + uintptr(program.operand)
}

@(private="file")
find_direct :: #force_inline proc "contextless" (program: ^Re_Program, base: uintptr, length, start: int, captures: [^]i32, count: int) -> Re_Result {
	from, to := re_find_direct(program.direct, uintptr(program) + uintptr(program.operand), ([^]u8)(base)[start:], ([^]u8)(base)[length:])
	if from == nil { return .No_Match }
	pairs := ([^]u64)(captures)
	pairs[0] = u64(uintptr(from) - base) | u64(uintptr(to) - base) << 32
	for g in 1 ..< count { intrinsics.volatile_store(&pairs[g], max(u64)) }
	return .Match
}

@(private="file")
stopped :: #force_no_inline proc "contextless" (ctx: ^Re_Context, re: ^Regexp, end, data: uintptr, length: int, captures: [^]i32, mode: Re_Mode, regs: [^]u64) -> Re_Result {
	shift, sticky, count := mode.shift, mode.sticky, mode.count
	at := int((uintptr(regs[0]) - data) >> shift)
	settle(ctx)
	when EMBED { if end == RE_SPENT && interrupt_pending(ctx.vm) { return .Too_Complex } }
	if end == RE_TOO_COMPLEX {
		if len(ctx.stack) < RE_STACK_RESERVE / 8 { stack_drop(ctx) }
		return .Too_Complex
	}
	variant := variant_of(re, shift, count)
	program := program_of(ctx, re, variant, max(int))
	if program == nil { return .Too_Complex }
	table := 0
	if !re.unlimited {
		if memoising := program_of(ctx, re, variant + {.Guarded}, length); memoising != nil {
			program, table = memoising, (int(memoising.n_memo) * (length + 1) + 63) / 64
		} else if ctx.vm.heap.refused { return .Too_Complex } else { re.unlimited = true }
		re.spent = true
	}
	for {
		if has_room(ctx, program, table) {
			regs, top := arrange(ctx, program, table)
			end := launch(ctx, re, program, regs, top, data, length, shift, at, sticky, max(u64))
			result := Re_Result.No_Match
			if end > RE_SPENT { result = deliver(regs, data, shift, end, int(program.n_groups), captures, count) }
			settle(ctx)
			when EMBED { if end == RE_SPENT { return .Too_Complex } }
			if end == 0 || end > RE_SPENT { return result }
			if len(ctx.stack) < RE_STACK_RESERVE / 8 { stack_drop(ctx) }
		}
		if table == 0 || ctx.vm.heap.refused { return .Too_Complex }
		program, table = program_of(ctx, re, variant, max(int)), 0
	}
}

@(private="file", no_sanitize_address)
enter :: #force_inline proc "contextless" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
	return (transmute(Re_Op)pc[0])(pc[1:], p, end, start, bt, regs, limit)
}

@(private="file")
has_room :: #force_inline proc "contextless" (ctx: ^Re_Context, program: ^Re_Program, table: int) -> bool {
	for intrinsics.expect(ctx.committed < (table + int(program.n_regs) + 2 * RE_STACK_MARGIN) * 8, false) { if re_grow_stack(ctx) == nil { return false } }
	return true
}

@(private="file")
arrange :: #force_inline proc "contextless" (ctx: ^Re_Context, program: ^Re_Program, table: int) -> (regs, top: [^]u64) {
	ctx.epoch += 1
	regs = raw_data(ctx.stack)[table + RE_FIXED_REGS:]
	regs[-1] = u64(uintptr(ctx))
	if table > 0 {
		regs[-3] = u64(uintptr(raw_data(ctx.stack)))
		runtime.mem_zero(raw_data(ctx.stack), min(table * 8, RE_STACK_KEEP))
	}
	bt := regs[program.n_regs:]
	bt[1] = u64(uintptr(re_code(program)[program.final:]))
	return regs, bt[2:]
}

@(private="file")
splits_at :: proc "contextless" (units: [^]u16, length, start: int) -> bool {
	return start > 0 && start < length && units[start] & 0xfc00 == 0xdc00 && units[start - 1] & 0xfc00 == 0xd800
}

@(private="file")
launch :: #force_inline proc "contextless" (ctx: ^Re_Context, re: ^Regexp, program: ^Re_Program, regs, top: [^]u64, base: uintptr, length: int, shift: uint, start: int, sticky: bool, fuel: u64) -> uintptr {
	start := start
	if shift != 0 && re.flags & {.Unicode, .Unicode_Sets} != {} && splits_at(([^]u16)(base), length, start) { start -= 1 }
	when EMBED {
		ctx.fuel = fuel
		regs[-2] = RE_PORTION
		regs[-4] = RE_STARTS
	} else { regs[-2] = fuel }
	at := base + uintptr(start) << (shift & 1)
	regs[0] = u64(at)
	regs[1] = 0
	for g := int(program.n_groups) - 1; g > 0; g -= 1 {
		intrinsics.volatile_store(&regs[2 * g], 0)
		intrinsics.volatile_store(&regs[2 * g + 1], 0)
	}
	code := re_code(program)
	pc := sticky ? code[program.body:] : code
	return uintptr(enter(pc, rawptr(at), rawptr(base + uintptr(length) << (shift & 1)), rawptr(base), top, regs, stack_limit(ctx)))
}

@(private="file")
deliver :: #force_inline proc "contextless" (regs: [^]u64, base: uintptr, shift: uint, end: uintptr, n_groups: int, captures: [^]i32, count: int) -> Re_Result {
	pairs, base, shift := ([^]u64)(captures), u64(base), shift & 1
	pairs[0] = (regs[0] - base) >> shift | (u64(end) - base) >> shift << 32
	for g := 1; g < count; g += 1 {
		pair := max(u64)
		if g < n_groups {
			from, to := regs[2 * g], regs[2 * g + 1]
			if from != 0 && to != 0 { pair = (from - base) >> shift | (to - base) >> shift << 32 }
		}
		pairs[g] = pair
	}
	return .Match
}
