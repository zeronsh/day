package day

import "base:intrinsics"
import "base:runtime"

TIER :: #config(DAY_TIER, false)

Tier_Patch :: struct { at: u32, word: Ins }
Tier_Return :: struct { site, ic, enter: Ins, native: rawptr, real: [^]Ins }
Tier_Code :: struct {
	entry:   rawptr,
	text:    uintptr,
	places:  [^]u32,
	n:       uintptr,
	returns: []Tier_Return,
	patches: [dynamic]Tier_Patch,
	lost, misses: int,
	stale:   bool,
}
Tier_State :: struct { base, data, text, end, generic, resumed: uintptr, bail: int, random: u64 }
Tier_Options :: struct { ready, off, start, loops, stats, stream, hide, blind: bool, after: u32, bail, wx: int }

TIER_RETURN :: Ins(Op.LoopHint) | 0xa5 << 8 | 0xffff << 16
TIER_DATA :: uintptr(32 << 20)
TIER_TEXT :: uintptr(96 << 20)

when TIER { Code_Tier :: ^Tier_Code; VM_Tier :: Tier_State } else { Code_Tier :: struct {}; VM_Tier :: struct {} }

when TIER {

foreign import tier_c "system:c"
@(default_calling_convention = "c")
foreign tier_c {
	@(link_name = "getenv") tier_getenv :: proc(name: cstring) -> cstring ---
	@(link_name = "mmap") tier_mmap :: proc(at: uintptr, n: uint, prot, flags, fd: i32, off: i64) -> uintptr ---
	@(link_name = "mprotect") tier_mprotect :: proc(at: uintptr, n: uint, prot: i32) -> i32 ---
	@(link_name = "munmap") tier_munmap :: proc(at: uintptr, n: uint) -> i32 ---
}

@(rodata) tier_stub := [2]Ins{Ins(Op.LoopHint), Ins(Op.Nop)}
tier_steps: [HANDLERS]Op_Handler
tier_options: Tier_Options
tier_counts: struct { compiled, words, bytes, dropped, steps, bails, entered, back_edges, refused: int, slow: [256]int }

tier_number :: proc "contextless" (name: cstring, otherwise: int) -> int {
	s := tier_getenv(name)
	if s == nil { return otherwise }
	n := 0
	for c in string(s) { if c >= '0' && c <= '9' { n = n * 10 + int(c - '0') } }
	return n
}

tier_setup :: proc "contextless" () {
	if !tier_options.ready {
		mode := tier_number("DAY_TIER", 3)
		tier_options = {ready = true, off = mode == 0, start = mode & 1 != 0, loops = mode & 2 != 0, stats = tier_number("DAY_TIER_STATS", 0) != 0, stream = tier_number("DAY_TIER_STREAM", 0) != 0, hide = tier_number("DAY_TIER_HIDE", 0) != 0, wx = tier_number("DAY_TIER_WX", 0), blind = tier_number("DAY_TIER_HIDE", 0) == 2, after = u32(tier_number("DAY_TIER_AFTER", 2)), bail = tier_number("DAY_TIER_BAIL", 0)}
		for &h in tier_steps { h = op_tier_step }
	}
}

tier_init :: proc "contextless" (vm: ^VM) {
	if tier_options.off { return }
	at := tier_options.wx == 2 ? ~uintptr(0) : tier_mmap(0, uint(TIER_DATA + TIER_TEXT), tier_options.wx == 1 ? 3 : 7, 0x4022, -1, 0)
	if at == ~uintptr(0) { return }
	vm.tier.base, vm.tier.data, vm.tier.text, vm.tier.end = at, at, at + TIER_DATA, at + TIER_DATA + TIER_TEXT
	vm.tier.bail = tier_options.bail
	vm.tier.random = 88172645463325252
	context = runtime.default_context()
	a := Asm{at = vm.tier.text}
	vm.tier.generic = a.at
	x_load(&a, R12, R13, -8)
	vm.tier.resumed = a.at
	mov_imm(&a, R15, u64(uintptr(&tier_steps)))
	x_emit(&a, 0x41, 0x0f, 0xb6, 0xc4)
	x_load(&a, R9, RDI, int(offset_of(VM, disp)))
	jump_table(&a, R9)
	vm.tier.text = (a.at + 63) &~ 63
	tier_writable(vm, vm.tier.base + TIER_DATA, TIER_TEXT, false)
}

tier_writable :: proc "contextless" (vm: ^VM, from: uintptr, n: uintptr, writable: bool) {
	first := from &~ 4095
	if tier_options.wx == 1 { tier_mprotect(first, uint((from + n + 4095) &~ 4095 - first), writable ? 3 : 5) }
}

tier_destroy :: proc "contextless" (vm: ^VM) { if vm.tier.base != 0 { tier_munmap(vm.tier.base, uint(TIER_DATA + TIER_TEXT)) } }

tier_owns :: #force_inline proc "contextless" (vm: ^VM, pc: [^]Ins) -> bool { return uintptr(pc) - vm.tier.base < TIER_DATA }
tier_return_of :: #force_inline proc "contextless" (pc: [^]Ins) -> ^Tier_Return { return (^Tier_Return)(uintptr(pc) - size_of(Ins)) }

tier_attach :: proc(vm: ^VM, code: ^Code) {
	if vm.tier.base == 0 { return }
	context = vm.ctx
	tc := new(Tier_Code)
	code.tier = tc
	if tier_options.start { code_starts_at(code, raw_data(&tier_stub)) }
	if !tier_options.loops || vm.compiler.whole { return }
	for at := 0; at < int(code.n_ins); {
		i := code.ins[at]
		op := ins_op(i)
		if op_words(op) == 0 && tier_offset(code, at) < 0 {
			append(&tc.patches, Tier_Patch{u32(at), i})
			code.ins[at] = i &~ 0xff | Ins(Op.LoopHint)
		}
		at += 1 + op_words(op)
	}
}

tier_offset :: proc "contextless" (code: ^Code, at: int) -> int {
	i := code.ins[at]
	#partial switch ins_op(i) {
	case .IterNext, .ForInNext, .UsingStep, .Yield: return 0
	case .IncJLt ..= .IncJLeK: return ins_sc(code.ins[at + 1])
	case .IncLengthJLt: return ins_sc(code.ins[at + 4])
	}
	o := operands[ins_op(i)]
	if o.b == .Jump { return ins_bc(i) }
	return o.c == .Jump ? ins_sc(i) : 0
}

tier_word :: proc "contextless" (code: ^Code, at: int) -> Ins {
	i := code.ins[at]
	if ins_op(i) != .LoopHint { return i }
	for p in code.tier.patches { if int(p.at) == at { return p.word } }
	return i
}

tier_release :: proc "contextless" (vm: ^VM, code: ^Code) {
	if code.tier == nil { return }
	context = vm.ctx
	free(rawptr(code.tier.places))
	delete(code.tier.patches)
	free(code.tier)
	code.tier = nil
}

tier_drop :: proc "contextless" (vm: ^VM, code: ^Code) {
	tc := code.tier
	if tc == nil || tc.text == 0 { return }
	tc.entry, tc.text = nil, 0
	for &back in tc.returns { back.native = rawptr(op_tier_lost) }
	context = vm.ctx
	free(rawptr(tc.places))
	tc.places = nil
	tc.lost += 1
	tc.misses, tc.stale = 0, false
	tier_counts.dropped += 1
}

op_tier_lost :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	return #must_tail next(i, tier_return_of(pc).real[1:], r, vm.disp, vm, k, t, m, 0)
}

tier_place :: #force_inline proc "contextless" (code: ^Code, pc: [^]Ins) -> rawptr {
	tc := code.tier
	if tc == nil || tc.text == 0 { return nil }
	at := (uintptr(pc) - uintptr(code.ins)) / size_of(Ins) - 1
	if at >= tc.n || tc.places[at] == 0 { return nil }
	return rawptr(tc.text + uintptr(tc.places[at]))
}

tier_bails :: #force_inline proc "contextless" (vm: ^VM) -> bool {
	if vm.tier.bail == 0 { return false }
	x := vm.tier.random
	x ~= x << 13; x ~= x >> 7; x ~= x << 17
	vm.tier.random = x
	if x % u64(vm.tier.bail) != 0 { return false }
	tier_counts.bails += 1
	return true
}

op_tier_step :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	op := ins_op(i)
	if op != .Exit && op != .IterResult && op != .Resume {
		if tc := frame_code(r).tier; tc != nil && tc.stale { tier_drop(vm, frame_code(r)) }
		native := tier_place(frame_code(r), pc)
		if native != nil && !tier_bails(vm) {
			if tier_options.stats { tier_counts.steps += 1 }
			tier_missed(vm, frame_code(r))
			return #must_tail (Op_Handler)(native)(i, pc, r, vm.disp, vm, k, t, m, acc)
		}
	}
	return #must_tail handler(vm.disp, u8(i))(i, pc, r, vm.disp, vm, k, t, m, acc)
}

TIER_MISSES :: 2000
tier_missed :: #force_inline proc "contextless" (vm: ^VM, code: ^Code) {
	tc := code.tier
	tc.misses += 1
	if tc.misses > TIER_MISSES << uint(tc.lost) && tc.lost < 5 { tc.stale = true }
}

tier_collections: int
tier_collect :: #force_no_inline proc "c" (vm: ^VM, r: [^]Value, pc: [^]Ins) {
	sync(vm, pc, r)
	tier_collections += 1
	if tier_collections % 7 != 0 || tier_collections > 7000 && tier_collections % 9973 != 0 { return }
	gc_collect(vm, tier_collections % 21 == 0)
	for n := 16; n <= 128; n += 16 { for _ in 0 ..< 40 { c := alloc(vm, n, .Bytes); for w in 1 ..< n / 8 { ([^]u64)(c)[w] = 0xeeee_eeee_eeee_eeee } } }
}

tier_warm :: #force_no_inline proc "contextless" (vm: ^VM, code: ^Code) -> bool {
	code.hot += 1
	if code.tier.stale { tier_drop(vm, code) }
	if code.tier.text != 0 { return true }
	if code.hot < tier_options.after || code.tier.lost > 20 { return false }
	context = vm.ctx
	return tier_compile(vm, code)
}

op_tier_enter :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	if i == TIER_RETURN {
		back := tier_return_of(pc[-2:])
		return #must_tail (Op_Handler)(back.native)(i, pc[-2:], r, vm.disp, vm, k, t, m, acc)
	}
	code := frame_code(r)
	pc, i := pc, i
	if pc == raw_data(&tier_stub)[1:] {
		if tier_warm(vm, code) && !tier_bails(vm) {
			if tier_options.stats { tier_counts.entered += 1 }
			return #must_tail (Op_Handler)(code.tier.entry)(i, pc, r, vm.disp, vm, k, t, m, acc)
		}
		return #must_tail next(i, code.ins, r, vm.disp, vm, k, t, m, acc)
	}
	if tier_warm(vm, code) && !tier_bails(vm) {
		if tier_options.stats { tier_counts.back_edges += 1 }
		return #must_tail (Op_Handler)(tier_place(code, pc))(i, pc, r, vm.disp, vm, k, t, m, acc)
	}
	i = tier_word(code, int((uintptr(pc) - uintptr(code.ins)) / size_of(Ins)) - 1)
	return #must_tail handler(vm.disp, u8(i))(i, pc, r, vm.disp, vm, k, t, m, acc)
}

tier_loops: [HANDLERS]Op_Handler

op_tier_loop :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	code := frame_code(r)
	if d != &tier_steps && code.tier != nil && tier_warm(vm, code) {
		if native := tier_place(code, pc); native != nil && !tier_bails(vm) {
			if tier_options.stats { tier_counts.back_edges += 1 }
			return #must_tail (Op_Handler)(native)(i, pc, r, vm.disp, vm, k, t, m, acc)
		}
	}
	return #must_tail tier_loops[u8(i)](i, pc, r, d, vm, k, t, m, acc)
}

tier_loop_ops :: proc(d: Dispatch) {
	if !tier_options.loops || tier_options.off { return }
	for op in ([?]Op{.IterNext, .ForInNext, .UsingStep}) { tier_loops[op] = d[op]; d[op] = op_tier_loop }
}

tier_report :: proc() {
	if !tier_options.stats { return }
	c := &tier_counts
	line :: proc(name: string, n: int) {
		text: [24]u8
		at := len(text)
		for n := n; true; { at -= 1; text[at] = u8('0' + n % 10); n /= 10; if n == 0 { break } }
		sys_write(STDERR, name, " ", string(text[at:]), "\n")
	}
	line("compiled", c.compiled); line("words", c.words); line("bytes", c.bytes); line("dropped", c.dropped)
	line("entered at start", c.entered); line("entered at a back edge", c.back_edges); line("steps back into compiled code", c.steps); line("bails", c.bails)
}

RAX, RCX, RDX, RBX, RSI, RDI :: 0, 1, 2, 3, 6, 7
R8, R9, R10, R11, R12, R13, R14, R15 :: 8, 9, 10, 11, 12, 13, 14, 15
CC_O, CC_B, CC_AE, CC_E, CC_NE, CC_BE, CC_A, CC_S, CC_P, CC_NP, CC_L, CC_GE, CC_LE, CC_G :: 0, 2, 3, 4, 5, 6, 7, 8, 10, 11, 12, 13, 14, 15

Fixup :: struct { from: uintptr, to: int }
Slow :: struct { from: uintptr, at: int }
Asm :: struct {
	at: uintptr,
	fixups: [dynamic]Fixup,
	slows: [dynamic]Slow,
	leaves: [dynamic]Fixup,
	vm: ^VM,
	code: ^Code,
	here: int,
}

x_emit :: proc(a: ^Asm, bytes: ..u8) { for b in bytes { (^u8)(a.at)^ = b; a.at += 1 } }
emit32 :: proc(a: ^Asm, n: i32) { intrinsics.unaligned_store((^i32)(a.at), n); a.at += 4 }
emit64 :: proc(a: ^Asm, n: u64) { intrinsics.unaligned_store((^u64)(a.at), n); a.at += 8 }
rex :: proc(a: ^Asm, wide: bool, reg, index, base: int, force := false) {
	b := u8(0x40) | (wide ? 8 : 0) | u8(reg >> 3) << 2 | u8(index >> 3) << 1 | u8(base >> 3)
	if b != 0x40 || force { x_emit(a, b) }
}
place_of :: proc(a: ^Asm, reg, base, disp: int) {
	x_emit(a, 0x80 | u8(reg & 7) << 3 | u8(base & 7))
	if base & 7 == 4 { x_emit(a, 0x24) }
	emit32(a, i32(disp))
}
memory_op :: proc(a: ^Asm, wide: bool, opcode: u8, reg, base, disp: int) { rex(a, wide, reg, 0, base); x_emit(a, opcode); place_of(a, reg, base, disp) }
register_op :: proc(a: ^Asm, wide: bool, opcode: u8, reg, rm: int) { rex(a, wide, reg, 0, rm); x_emit(a, opcode, 0xc0 | u8(reg & 7) << 3 | u8(rm & 7)) }
x_load :: proc(a: ^Asm, reg, base, disp: int) { memory_op(a, true, 0x8b, reg, base, disp) }
save :: proc(a: ^Asm, reg, base, disp: int) { memory_op(a, true, 0x89, reg, base, disp) }
x_mov :: proc(a: ^Asm, to, from: int) { register_op(a, true, 0x8b, to, from) }
mov32 :: proc(a: ^Asm, to, from: int) { register_op(a, false, 0x8b, to, from) }
mov_imm :: proc(a: ^Asm, reg: int, n: u64) {
	if n >> 32 == 0 { rex(a, false, 0, 0, reg); x_emit(a, 0xb8 | u8(reg & 7)); emit32(a, i32(u32(n))); return }
	rex(a, true, 0, 0, reg); x_emit(a, 0xb8 | u8(reg & 7)); emit64(a, n)
}
add_r :: proc(a: ^Asm, wide: bool, to, from: int) { register_op(a, wide, 0x03, to, from) }
sub_r :: proc(a: ^Asm, wide: bool, to, from: int) { register_op(a, wide, 0x2b, to, from) }
and_r :: proc(a: ^Asm, wide: bool, to, from: int) { register_op(a, wide, 0x23, to, from) }
or_r :: proc(a: ^Asm, wide: bool, to, from: int) { register_op(a, wide, 0x0b, to, from) }
xor_r :: proc(a: ^Asm, wide: bool, to, from: int) { register_op(a, wide, 0x33, to, from) }
cmp_r :: proc(a: ^Asm, wide: bool, x, y: int) { register_op(a, wide, 0x3b, x, y) }
test_r :: proc(a: ^Asm, wide: bool, x, y: int) { register_op(a, wide, 0x85, y, x) }
imm_op :: proc(a: ^Asm, wide: bool, ext, reg: int, n: i32) { rex(a, wide, 0, 0, reg); x_emit(a, 0x81, 0xc0 | u8(ext) << 3 | u8(reg & 7)); emit32(a, n) }
cmp_imm :: proc(a: ^Asm, wide: bool, reg: int, n: i32) { imm_op(a, wide, 7, reg, n) }
shift_imm :: proc(a: ^Asm, wide: bool, ext, reg: int, n: u8) { rex(a, wide, 0, 0, reg); x_emit(a, 0xc1, 0xc0 | u8(ext) << 3 | u8(reg & 7), n) }
cmp_mem_imm32 :: proc(a: ^Asm, base, disp: int, n: i32) { rex(a, false, 0, 0, base); x_emit(a, 0x81); place_of(a, 7, base, disp); emit32(a, n) }
cmp_mem_imm8 :: proc(a: ^Asm, base, disp: int, n: u8) { rex(a, false, 0, 0, base); x_emit(a, 0x80); place_of(a, 7, base, disp); x_emit(a, n) }
store_imm :: proc(a: ^Asm, base, disp: int, n: i32) { rex(a, true, 0, 0, base); x_emit(a, 0xc7); place_of(a, 0, base, disp); emit32(a, n) }
indexed :: proc(a: ^Asm, prefix: u8, wide, two: bool, opcode: u8, reg, base, index: int, scale: u8) {
	if prefix != 0 { x_emit(a, prefix) }
	rex(a, wide, reg, index, base)
	if two { x_emit(a, 0x0f) }
	x_emit(a, opcode, 0x44 | u8(reg & 7) << 3, scale << 6 | u8(index & 7) << 3 | u8(base & 7), 0)
}
lea_sum :: proc(a: ^Asm, to, x, y: int) { indexed(a, 0, true, false, 0x8d, to, x, y, 0) }
jump_table :: proc(a: ^Asm, table: int) { rex(a, false, 0, RAX, table); x_emit(a, 0xff, 0x64, 0xc0 | u8(table & 7), 0) }
movq_to :: proc(a: ^Asm, xmm, reg: int) { x_emit(a, 0x66, 0x48 | u8(reg >> 3), 0x0f, 0x6e, 0xc0 | u8(xmm) << 3 | u8(reg & 7)) }
movq_from :: proc(a: ^Asm, reg, xmm: int) { x_emit(a, 0x66, 0x48 | u8(reg >> 3), 0x0f, 0x7e, 0xc0 | u8(xmm) << 3 | u8(reg & 7)) }
convert_int :: proc(a: ^Asm, xmm, reg: int) { x_emit(a, 0x0f, 0x57, 0xc0 | u8(xmm) << 3 | u8(xmm)); x_emit(a, 0xf2); rex(a, false, xmm, 0, reg); x_emit(a, 0x0f, 0x2a, 0xc0 | u8(xmm) << 3 | u8(reg & 7)) }
scalar :: proc(a: ^Asm, opcode: u8, to, from: int) { x_emit(a, 0xf2, 0x0f, opcode, 0xc0 | u8(to) << 3 | u8(from)) }
compare_doubles :: proc(a: ^Asm, x, y: int) { x_emit(a, 0x66, 0x0f, 0x2e, 0xc0 | u8(x) << 3 | u8(y)) }

forward :: proc(a: ^Asm, cc: int) -> uintptr { x_emit(a, 0x0f, 0x80 | u8(cc)); emit32(a, 0); return a.at }
forward_always :: proc(a: ^Asm) -> uintptr { x_emit(a, 0xe9); emit32(a, 0); return a.at }
x_bind :: proc(a: ^Asm, from: uintptr) { intrinsics.unaligned_store((^i32)(from - 4), i32(a.at - from)) }
bind_to :: proc(from, to: uintptr) { intrinsics.unaligned_store((^i32)(from - 4), i32(int(to) - int(from))) }
slow_if :: proc(a: ^Asm, cc: int) { append(&a.slows, Slow{forward(a, cc), a.here}) }
reg_at :: proc(n: u64) -> int { return int(n) * 8 }
get_reg :: proc(a: ^Asm, reg: int, n: u64) { x_load(a, reg, R14, reg_at(n)) }
put_reg :: proc(a: ^Asm, reg: int, n: u64) { save(a, reg, R14, reg_at(n)) }

jump_to :: proc(a: ^Asm, target: int) {
	if target <= a.here {
		x_load(a, RAX, R15, int(Op.LoopHint) * 8)
		mov_imm(a, R8, u64(uintptr(rawptr(op_tier_enter))))
		cmp_r(a, true, RAX, R8)
		append(&a.leaves, Fixup{forward(a, CC_NE), target})
	}
	append(&a.fixups, Fixup{forward_always(a), target})
}
jump_if :: proc(a: ^Asm, cc, target: int) {
	if target > a.here { append(&a.fixups, Fixup{forward(a, cc), target}); return }
	over := forward(a, cc ~ 1)
	jump_to(a, target)
	x_bind(a, over)
}

number_to :: proc(a: ^Asm, xmm, reg: int) {
	cmp_r(a, true, reg, RDX)
	other := forward(a, CC_B)
	convert_int(a, xmm, reg)
	done := forward_always(a)
	x_bind(a, other)
	test_r(a, true, reg, RDX)
	slow_if(a, CC_E)
	lea_sum(a, R8, reg, RDX)
	movq_to(a, xmm, R8)
	x_bind(a, done)
}

put_double :: proc(a: ^Asm, xmm: int, to: u64) {
	movq_from(a, RAX, xmm)
	sub_r(a, true, RAX, RDX)
	put_reg(a, RAX, to)
}

both_ints :: proc(a: ^Asm) -> uintptr {
	x_mov(a, R8, RAX)
	and_r(a, true, R8, RBX)
	cmp_r(a, true, R8, RDX)
	return forward(a, CC_B)
}

tier_arith :: proc(a: ^Asm, A: Arith, to: u64) {
	other: uintptr
	if A != .Div {
		other = both_ints(a)
		#partial switch A {
		case .Add: mov32(a, R9, RAX); add_r(a, false, R9, RBX); slow_if(a, CC_O)
		case .Sub: mov32(a, R9, RAX); sub_r(a, false, R9, RBX); slow_if(a, CC_O)
		case .Mul:
			mov32(a, R9, RAX)
			rex(a, false, R9, 0, RBX); x_emit(a, 0x0f, 0xaf, 0xc0 | u8(R9 & 7) << 3 | u8(RBX))
			slow_if(a, CC_O)
			test_r(a, false, R9, R9)
			slow_if(a, CC_E)
		case .BitAnd: mov32(a, R9, RAX); and_r(a, false, R9, RBX)
		case .BitOr: mov32(a, R9, RAX); or_r(a, false, R9, RBX)
		case .BitXor: mov32(a, R9, RAX); xor_r(a, false, R9, RBX)
		case .Shl, .Shr, .UShr:
			mov32(a, R9, RAX); mov32(a, RCX, RBX)
			ext := A == .Shl ? 4 : A == .Shr ? 7 : 5
			x_emit(a, 0x41, 0xd3, 0xc0 | u8(ext) << 3 | 1)
			x_emit(a, 0x48, 0x8d, 0x4a, 0x02)
			if A == .UShr { test_r(a, false, R9, R9); slow_if(a, CC_S) }
		case .Mod:
			test_r(a, false, RAX, RAX); slow_if(a, CC_S)
			test_r(a, false, RBX, RBX); slow_if(a, CC_LE)
			x_mov(a, R10, RDX)
			xor_r(a, false, RDX, RDX)
			x_emit(a, 0xf7, 0xf3)
			mov32(a, R9, RDX)
			x_mov(a, RDX, R10)
		}
		or_r(a, true, R9, RDX)
		put_reg(a, R9, to)
	}
	#partial switch A {
	case .Add, .Sub, .Mul, .Div:
		done: uintptr
		if A != .Div { done = forward_always(a); x_bind(a, other) }
		number_to(a, 0, RAX)
		number_to(a, 1, RBX)
		scalar(a, A == .Add ? 0x58 : A == .Sub ? 0x5c : A == .Mul ? 0x59 : 0x5e, 0, 1)
		if A == .Div {
			x_emit(a, 0xf2, 0x0f, 0x2c, 0xc0)
			convert_int(a, 1, RAX)
			compare_doubles(a, 1, 0)
			keep := forward(a, CC_NE)
			odd := forward(a, CC_P)
			test_r(a, false, RAX, RAX)
			zero := forward(a, CC_E)
			or_r(a, true, RAX, RDX)
			put_reg(a, RAX, to)
			end := forward_always(a)
			x_bind(a, keep); x_bind(a, odd); x_bind(a, zero)
			put_double(a, 0, to)
			x_bind(a, end)
		} else {
			put_double(a, 0, to)
			x_bind(a, done)
		}
	case: append(&a.slows, Slow{other, a.here})
	}
}

tier_compare :: proc(a: ^Asm, C: Cmp, negate: bool, target: int) {
	other := both_ints(a)
	cmp_r(a, false, RAX, RBX)
	cc: int
	switch C {
	case .Lt: cc = CC_L
	case .Le: cc = CC_LE
	case .Gt: cc = CC_G
	case .Ge: cc = CC_GE
	case .Eq, .SEq: cc = CC_E
	case .Ne, .SNe: cc = CC_NE
	}
	jump_if(a, negate ? cc ~ 1 : cc, target)
	done := forward_always(a)
	x_bind(a, other)
	number_to(a, 0, RAX)
	number_to(a, 1, RBX)
	switch C {
	case .Lt: compare_doubles(a, 1, 0); jump_if(a, negate ? CC_BE : CC_A, target)
	case .Le: compare_doubles(a, 1, 0); jump_if(a, negate ? CC_B : CC_AE, target)
	case .Gt: compare_doubles(a, 0, 1); jump_if(a, negate ? CC_BE : CC_A, target)
	case .Ge: compare_doubles(a, 0, 1); jump_if(a, negate ? CC_B : CC_AE, target)
	case .Eq, .SEq:
		compare_doubles(a, 0, 1)
		odd := forward(a, CC_P)
		jump_if(a, CC_E, target)
		x_bind(a, odd)
	case .Ne, .SNe:
		compare_doubles(a, 0, 1)
		same := forward(a, CC_NP)
		jump_to(a, target)
		x_bind(a, same)
		jump_if(a, CC_NE, target)
	}
	x_bind(a, done)
}

object_in :: proc(a: ^Asm, reg: int, n: u64) {
	get_reg(a, reg, n)
	test_r(a, true, reg, RCX)
	slow_if(a, CC_NE)
}

with_barrier :: proc(a: ^Asm, header: int, next_at: int, slot := false) {
	shift_imm(a, true, 5, header, 48)
	rex(a, false, 0, 0, header, true); x_emit(a, 0xf6, 0xc0 | u8(header & 7), GC_BLACK)
	clean := forward(a, CC_E)
	x_mov(a, R12, RAX)
	if slot { indexed(a, 0, true, false, 0x8d, RSI, R9, RBX, 3) }
	mov_imm(a, R13, u64(uintptr(a.code.ins[next_at:])))
	mov_imm(a, R15, u64(uintptr(&tier_steps)))
	mov_imm(a, RAX, u64(uintptr(slot ? rawptr(op_barrier_at) : rawptr(op_barrier))))
	x_emit(a, 0xff, 0xe0)
	x_bind(a, clean)
}

tier_ic :: proc(a: ^Asm, op: Op, at: int) -> (stream: bool) {
	if !tier_options.stream { return false }
	mov_imm(a, R11, u64(uintptr(a.code.ins[at:])))
	cmp_mem_imm8(a, R11, 0, u8(op))
	slow_if(a, CC_NE)
	return true
}

tier_shape :: proc(a: ^Asm, op: Op, at: int, ic: u64) {
	if tier_ic(a, op, at) {
		x_load(a, R10, R11, 8)
		memory_op(a, false, 0x3b, R10, RAX, 0)
	} else { cmp_mem_imm32(a, RAX, 0, i32(u32(ic))) }
	slow_if(a, CC_NE)
}

tier_get_prop :: proc(a: ^Asm, i: Ins, at: int) -> bool {
	op, ic := ins_op(i), u64(a.code.ins[at + 1])
	#partial switch op {
	case .GetPropInline, .GetPropOOL:
		object_in(a, RAX, ins_b(i))
		tier_shape(a, op, at, ic)
		if op == .GetPropOOL { x_load(a, RAX, RAX, 8) }
		if tier_options.stream { shift_imm(a, true, 7, R10, 32); indexed(a, 0, true, false, 0x8b, RAX, RAX, R10, 0) } else { x_load(a, RAX, RAX, int(i64(ic) >> 32)) }
	case .GetPropProto:
		object_in(a, RAX, ins_b(i))
		tier_shape(a, op, at, ic)
		if tier_options.stream {
			shift_imm(a, true, 5, R10, 32)
			memory_op(a, false, 0x3b, R10, RDI, int(offset_of(VM, proto_epoch)))
			slow_if(a, CC_NE)
			x_load(a, RAX, R11, 16)
		} else {
			cmp_mem_imm32(a, RDI, int(offset_of(VM, proto_epoch)), i32(u32(ic >> 32)))
			slow_if(a, CC_NE)
			mov_imm(a, RAX, u64(a.code.ins[at + 2]))
		}
		x_load(a, RAX, RAX, 0)
	case .GetPropPoly:
		object_in(a, RAX, ins_b(i))
		mov_imm(a, R11, u64(uintptr(a.code.ins[at:])))
		cmp_mem_imm8(a, R11, 0, u8(op))
		slow_if(a, CC_NE)
		x_emit(a, 0x44, 0x8b, 0x10)
		x_load(a, R9, R11, 8)
		cmp_r(a, false, R10, R9)
		hit := forward(a, CC_E)
		x_load(a, R9, R11, 16)
		cmp_r(a, false, R10, R9)
		slow_if(a, CC_NE)
		x_bind(a, hit)
		shift_imm(a, true, 7, R9, 32)
		test_r(a, true, R9, R9)
		own := forward(a, CC_GE)
		x_load(a, RAX, RAX, 8)
		x_bind(a, own)
		indexed(a, 0, true, false, 0x8b, RAX, RAX, R9, 0)
	case: return false
	}
	put_reg(a, RAX, ins_a(i))
	return true
}

tier_set_prop :: proc(a: ^Asm, i: Ins, at: int) -> bool {
	op, ic := ins_op(i), u64(a.code.ins[at + 1])
	#partial switch op {
	case .SetPropInline, .SetPropOOL:
		object_in(a, RAX, ins_a(i))
		x_load(a, R8, RAX, 0)
		cmp_imm(a, false, R8, i32(u32(ic)))
		slow_if(a, CC_NE)
		get_reg(a, RBX, ins_b(i))
		if op == .SetPropOOL { x_load(a, R9, RAX, 8); save(a, RBX, R9, int(i64(ic) >> 32)) } else { save(a, RBX, RAX, int(ic >> 32)) }
		with_barrier(a, R8, at + 3)
	case .SetPropAdd:
		to := int(i32(u32(a.code.ins[at + 2])))
		if to < 0 { return false }
		object_in(a, RAX, ins_a(i))
		x_load(a, R8, RAX, 0)
		cmp_imm(a, false, R8, i32(u32(ic)))
		slow_if(a, CC_NE)
		cmp_mem_imm32(a, RDI, int(offset_of(VM, proto_epoch)), i32(u64(a.code.ins[at + 2]) >> 32))
		slow_if(a, CC_NE)
		mov_imm(a, R9, u64(HEADER_WATCHED))
		test_r(a, true, R8, R9)
		slow_if(a, CC_NE)
		get_reg(a, RBX, ins_b(i))
		save(a, RBX, RAX, to)
		rex(a, false, 0, 0, RAX); x_emit(a, 0xc7, 0x00); emit32(a, i32(u32(ic >> 32)))
	case: return false
	}
	return true
}

tier_typed :: proc(a: ^Asm, object, index: u64, field: int, first: Elem_Type, span: u8) {
	object_in(a, RAX, object)
	cmp_mem_imm8(a, RAX, int(offset_of(Object, kind)), u8(Kind.Typed_Array))
	slow_if(a, CC_NE)
	rex(a, false, R9, 0, RAX); x_emit(a, 0x0f, 0xb6); place_of(a, R9, RAX, field)
	imm_op(a, false, 5, R9, i32(first))
	cmp_imm(a, false, R9, i32(span))
	slow_if(a, CC_A)
	get_reg(a, RBX, index)
	sub_r(a, true, RBX, RDX)
	memory_op(a, true, 0x3b, RBX, RAX, int(offset_of(Typed_Array, len)))
	slow_if(a, CC_AE)
	x_load(a, R9, RAX, int(offset_of(Typed_Array, data)))
}

tier_get_typed :: proc(a: ^Asm, i: Ins) -> bool {
	field := int(offset_of(Typed_Array, get_elem))
	#partial switch ins_op(i) {
	case .GetElemU8: tier_typed(a, ins_b(i), ins_c(i), field, .Uint8, 1); indexed(a, 0, false, true, 0xb6, RAX, R9, RBX, 0)
	case .GetElemI8: tier_typed(a, ins_b(i), ins_c(i), field, .Int8, 0); indexed(a, 0, false, true, 0xbe, RAX, R9, RBX, 0)
	case .GetElemU16: tier_typed(a, ins_b(i), ins_c(i), field, .Uint16, 0); indexed(a, 0, false, true, 0xb7, RAX, R9, RBX, 1)
	case .GetElemI16: tier_typed(a, ins_b(i), ins_c(i), field, .Int16, 0); indexed(a, 0, false, true, 0xbf, RAX, R9, RBX, 1)
	case .GetElemI32: tier_typed(a, ins_b(i), ins_c(i), field, .Int32, 0); indexed(a, 0, false, false, 0x8b, RAX, R9, RBX, 2)
	case .GetElemF64:
		tier_typed(a, ins_b(i), ins_c(i), field, .Float64, 0)
		indexed(a, 0, true, false, 0x8b, RAX, R9, RBX, 3)
		lea_sum(a, R8, RAX, RAX)
		mov_imm(a, R9, 0xffe0_0000_0000_0000)
		cmp_r(a, true, R8, R9)
		slow_if(a, CC_A)
		sub_r(a, true, RAX, RDX)
		put_reg(a, RAX, ins_a(i))
		return true
	case: return false
	}
	or_r(a, true, RAX, RDX)
	put_reg(a, RAX, ins_a(i))
	return true
}

tier_set_typed :: proc(a: ^Asm, i: Ins) -> bool {
	field := int(offset_of(Typed_Array, set_elem))
	op := ins_op(i)
	#partial switch op {
	case .SetElemU8: tier_typed(a, ins_a(i), ins_b(i), field, .Int8, 1)
	case .SetElemU16: tier_typed(a, ins_a(i), ins_b(i), field, .Int16, 1)
	case .SetElemU32: tier_typed(a, ins_a(i), ins_b(i), field, .Int32, 1)
	case .SetElemF64: tier_typed(a, ins_a(i), ins_b(i), field, .Float64, 0)
	case: return false
	}
	get_reg(a, RAX, ins_c(i))
	if op == .SetElemF64 {
		number_to(a, 0, RAX)
		movq_from(a, RAX, 0)
		indexed(a, 0, true, false, 0x89, RAX, R9, RBX, 3)
		return true
	}
	cmp_r(a, true, RAX, RDX)
	slow_if(a, CC_B)
	#partial switch op {
	case .SetElemU8: indexed(a, 0, false, false, 0x88, RAX, R9, RBX, 0)
	case .SetElemU16: indexed(a, 0x66, false, false, 0x89, RAX, R9, RBX, 1)
	case: indexed(a, 0, false, false, 0x89, RAX, R9, RBX, 2)
	}
	return true
}

tier_dense :: proc(a: ^Asm, object, index: u64, constant := -1) {
	object_in(a, RAX, object)
	x_load(a, R8, RAX, 0)
	x_mov(a, R10, R8)
	shift_imm(a, true, 5, R10, 32)
	imm_op(a, false, 4, R10, 0x3ff)
	cmp_imm(a, false, R10, i32(Kind.Array))
	slow_if(a, CC_NE)
	if constant >= 0 { mov_imm(a, RBX, u64(constant)) } else {
		get_reg(a, RBX, index)
		cmp_r(a, true, RBX, RDX)
		slow_if(a, CC_B)
		mov32(a, RBX, RBX)
	}
	x_load(a, R9, RAX, 8)
	memory_op(a, false, 0x3b, RBX, R9, -8)
	slow_if(a, CC_AE)
}

tier_call :: proc(a: ^Asm, i: Ins, at: int, back: ^Tier_Return) {
	base := int(ins_b(i)) + THIS_SLOT
	rex(a, true, R8, 0, R14); x_emit(a, 0x8d); place_of(a, R8, R14, base * 8)
	x_load(a, RAX, R8, F_CALLEE * 8)
	if op := ins_op(i); op == .Call { store_imm(a, R8, 0, i32(UNDEFINED)) }
	test_r(a, true, RAX, RCX)
	slow_if(a, CC_NE)
	cmp_mem_imm8(a, RAX, int(offset_of(Object, kind)), u8(Kind.Function))
	slow_if(a, CC_NE)
	x_load(a, R9, RAX, int(offset_of(Function, code)))
	x_load(a, R10, R9, int(offset_of(Code, entry)))
	x_emit(a, 0x41, 0xf6, 0xc2, ENTRY_CLASS)
	slow_if(a, CC_NE)
	shift_imm(a, true, 5, R10, ENTRY_PARAMS_SHIFT)
	cmp_imm(a, false, R10, i32(ins_c(i)))
	slow_if(a, CC_A)
	memory_op(a, true, 0x3b, R8, RDI, int(offset_of(VM, stack_limit)))
	slow_if(a, CC_A)
	back^ = {site = a.code.ins[at] &~ 0xff | Ins(ins_op(i)), enter = TIER_RETURN, real = a.code.ins[at + 1:]}
	mov_imm(a, R13, u64(uintptr(&back.ic)))
	save(a, R13, R8, F_RET * 8)
	save(a, R14, R8, F_BASE * 8)
	x_load(a, RSI, R9, int(offset_of(Code, k)))
	save(a, RSI, R8, -8)
	x_mov(a, R14, R8)
	x_load(a, RAX, R9, int(offset_of(Code, tier)))
	test_r(a, true, RAX, RAX)
	plain := forward(a, CC_E)
	x_load(a, RAX, RAX, int(offset_of(Tier_Code, entry)))
	test_r(a, true, RAX, RAX)
	cold := forward(a, CC_E)
	x_emit(a, 0xff, 0xe0)
	x_bind(a, plain); x_bind(a, cold)
	x_load(a, R13, R9, int(offset_of(Code, start)))
	tier_dispatch(a)
}

tier_dispatch :: proc(a: ^Asm) {
	x_load(a, R12, R13, 0)
	imm_op(a, true, 0, R13, 8)
	x_emit(a, 0x41, 0x0f, 0xb6, 0xc4)
	jump_table(a, R15)
}

tier_return :: proc(a: ^Asm) {
	x_load(a, R13, R14, F_RET * 8)
	x_load(a, R14, R14, F_BASE * 8)
	rex(a, false, R8, 0, R13); x_emit(a, 0x0f, 0xb7); place_of(a, R8, R13, -6)
	indexed(a, 0, true, false, 0x89, RBX, R14, R8, 3)
	x_load(a, RSI, R14, -8)
	cmp_mem_imm32(a, R13, 8, transmute(i32)u32(TIER_RETURN))
	plain := forward(a, CC_NE)
	rex(a, false, 0, 0, R13); x_emit(a, 0xff); place_of(a, 4, R13, 16)
	x_bind(a, plain)
	imm_op(a, true, 0, R13, 8)
	tier_dispatch(a)
}

tier_fast :: proc(a: ^Asm, i: Ins, at: int, back: ^Tier_Return) -> (done, falls: bool) {
	code := a.code
	op, A, B, C := plain_op(ins_op(i)), ins_a(i), ins_b(i), ins_c(i)
	k := code.k
	next_at := at + 1 + op_words(op)
	constant :: proc(a: ^Asm, reg: int, v: Value) { mov_imm(a, reg, u64(v)) }
	#partial switch op {
	case .Nop:
	case .Mov:
		get_reg(a, RAX, B)
		if tier_options.hide {
			x_mov(a, RBX, RAX)
			store_imm(a, R14, reg_at(B), i32(UNDEFINED))
			if tier_options.blind { x_emit(a, 0x48, 0xf7, 0xd3, 0x31, 0xc0) }
			x_mov(a, R12, RDI)
			x_mov(a, R13, RSI)
			x_mov(a, RSI, R14)
			mov_imm(a, RDX, u64(uintptr(a.code.ins[at + 1:])))
			mov_imm(a, RAX, u64(uintptr(rawptr(tier_collect))))
			x_emit(a, 0x48, 0x83, 0xec, 0x08, 0xff, 0xd0, 0x48, 0x83, 0xc4, 0x08)
			x_mov(a, RDI, R12)
			x_mov(a, RSI, R13)
			mov_imm(a, RDX, TAG_INT)
			mov_imm(a, RCX, NOT_CELL)
			if tier_options.blind { x_emit(a, 0x48, 0xf7, 0xd3) }
			put_reg(a, RBX, B)
			x_mov(a, RAX, RBX)
		}
		put_reg(a, RAX, A)
	case .LoadK: x_load(a, RAX, RSI, int(u64(i) >> 32) * 8); put_reg(a, RAX, A)
	case .LoadInt: constant(a, RAX, Value(TAG_INT | u64(i) >> 32)); put_reg(a, RAX, A)
	case .LoadPrim: store_imm(a, R14, reg_at(A), i32(B))
	case .LoadCallee: x_load(a, RAX, R14, F_CALLEE * 8); put_reg(a, RAX, A)
	case .GetUpVal, .GetUp:
		x_load(a, RAX, R14, F_CALLEE * 8)
		x_load(a, RAX, RAX, size_of(Function) + int(B) * 8)
		if op == .GetUp { x_load(a, RAX, RAX, int(offset_of(Box, value))); test_r(a, true, RAX, RAX); slow_if(a, CC_E) }
		put_reg(a, RAX, A)
	case .GetBox:
		get_reg(a, RAX, B)
		x_load(a, RAX, RAX, int(offset_of(Box, value)))
		test_r(a, true, RAX, RAX)
		slow_if(a, CC_E)
		put_reg(a, RAX, A)
	case .SetBox, .SetUp:
		if ins_x(i) != 0 { return }
		if op == .SetUp { x_load(a, RAX, R14, F_CALLEE * 8); x_load(a, RAX, RAX, size_of(Function) + int(A) * 8) } else { get_reg(a, RAX, A) }
		get_reg(a, RBX, B)
		save(a, RBX, RAX, int(offset_of(Box, value)))
		x_load(a, R8, RAX, 0)
		with_barrier(a, R8, next_at)
	case .CheckTDZ: get_reg(a, RAX, A); test_r(a, true, RAX, RAX); slow_if(a, CC_E)
	case .GetGlobalConst: constant(a, RAX, Value(code.ins[at + 1])); put_reg(a, RAX, A)
	case .GetGlobalBox:
		mov_imm(a, RAX, u64(code.ins[at + 1]))
		x_load(a, RAX, RAX, int(offset_of(Box, value)))
		test_r(a, true, RAX, RAX)
		slow_if(a, CC_E)
		put_reg(a, RAX, A)
	case .SetGlobalBox:
		mov_imm(a, RAX, u64(code.ins[at + 1]))
		x_load(a, RBX, RAX, int(offset_of(Box, value)))
		test_r(a, true, RBX, RBX)
		slow_if(a, CC_E)
		get_reg(a, RBX, A)
		save(a, RBX, RAX, int(offset_of(Box, value)))
		x_load(a, R8, RAX, 0)
		with_barrier(a, R8, next_at)
	case .Add, .Sub, .Mul, .Div, .Mod, .BitAnd, .BitOr, .BitXor, .Shl, .Shr, .UShr:
		get_reg(a, RAX, B); get_reg(a, RBX, C)
		tier_arith(a, Arith(op - .Add), A)
	case .AddL, .AddR, .SubL, .SubR, .MulL, .MulR, .DivL, .DivR:
		get_reg(a, RAX, B); get_reg(a, RBX, C)
		tier_arith(a, Arith(int(op - .AddL) & 3), A)
	case .AddLK, .SubLK, .MulLK, .DivLK, .AddK, .SubK, .MulK, .DivK, .ModK, .BitAndK:
		get_reg(a, RAX, B); x_load(a, RBX, RSI, int(C) * 8)
		kind: Arith
		#partial switch op {
		case .AddLK, .AddK: kind = .Add
		case .SubLK, .SubK: kind = .Sub
		case .MulLK, .MulK: kind = .Mul
		case .DivLK, .DivK: kind = .Div
		case .ModK: kind = .Mod
		case .BitAndK: kind = .BitAnd
		}
		tier_arith(a, kind, A)
	case .KSub, .KDiv, .KSubR, .KDivR:
		get_reg(a, RBX, B); x_load(a, RAX, RSI, int(C) * 8)
		tier_arith(a, op == .KSub || op == .KSubR ? .Sub : .Div, A)
	case .AddI, .SubI, .MulI, .ModI, .BitAndI, .BitOrI, .BitXorI, .ShlI, .ShrI, .UShrI:
		kinds := [10]Arith{.Add, .Sub, .Mul, .Mod, .BitAnd, .BitOr, .BitXor, .Shl, .Shr, .UShr}
		get_reg(a, RAX, B); constant(a, RBX, from_int(i32(ins_sc(i))))
		tier_arith(a, kinds[op - .AddI], A)
	case .Inc, .Dec:
		get_reg(a, RAX, B); constant(a, RBX, from_int(1))
		tier_arith(a, op == .Inc ? .Add : .Sub, A)
	case .PostStep:
		get_reg(a, RAX, B)
		cmp_r(a, true, RAX, RDX)
		slow_if(a, CC_B)
		mov32(a, R9, RAX)
		imm_op(a, false, 0, R9, i32(i8(ins_x(i))))
		slow_if(a, CC_O)
		put_reg(a, RAX, A)
		or_r(a, true, R9, RDX)
		put_reg(a, R9, C)
	case .Jmp:
		jump_to(a, next_at + ins_bc(i))
		return true, false
	case .JLt ..= .JNGe, .JEq ..= .JSNe, .JLtI ..= .JSNeI, .JLtK ..= .JSNeK:
		cmp: Cmp
		negate: bool
		get_reg(a, RAX, A)
		#partial switch op {
		case .JLt ..= .JNGe: cmp, negate = Cmp(u8(op - .JLt) & 3), op >= .JNLt; get_reg(a, RBX, B)
		case .JEq ..= .JSNe: cmp = Cmp(u8(Cmp.Eq) + u8(op - .JEq)); get_reg(a, RBX, B)
		case .JLtI ..= .JNGeI: cmp, negate = Cmp(u8(op - .JLtI) & 3), op >= .JNLtI; constant(a, RBX, from_int(i32(ins_sb(i))))
		case .JSEqI, .JSNeI: cmp = op == .JSEqI ? .SEq : .SNe; constant(a, RBX, from_int(i32(ins_sb(i))))
		case .JLtK ..= .JNGeK: cmp, negate = Cmp(u8(op - .JLtK) & 3), op >= .JNLtK; x_load(a, RBX, RSI, int(B) * 8)
		case: cmp = op == .JSEqK ? .SEq : .SNe; x_load(a, RBX, RSI, int(B) * 8)
		}
		tier_compare(a, cmp, negate, next_at + ins_sc(i))
	case .JTrue, .JFalse:
		get_reg(a, RAX, A)
		x_mov(a, R8, RAX)
		imm_op(a, true, 4, R8, -2)
		cmp_imm(a, true, R8, 6)
		slow_if(a, CC_NE)
		x_emit(a, 0xa8, 1)
		jump_if(a, op == .JTrue ? CC_NE : CC_E, next_at + ins_bc(i))
	case .JNullish, .JNotNullish:
		get_reg(a, RAX, A)
		imm_op(a, true, 4, RAX, -9)
		cmp_imm(a, true, RAX, 2)
		jump_if(a, op == .JNullish ? CC_E : CC_NE, next_at + ins_bc(i))
	case .JIs, .JIsNot:
		get_reg(a, RAX, A)
		cmp_imm(a, true, RAX, i32(ins_x(i)))
		jump_if(a, op == .JIs ? CC_E : CC_NE, next_at + ins_bc(i))
	case .GetPropInline, .GetPropOOL, .GetPropProto, .GetPropPoly:
		if !tier_get_prop(a, i, at) { return }
	case .SetPropInline, .SetPropOOL, .SetPropAdd:
		if !tier_set_prop(a, i, at) { return }
	case .GetLength:
		object_in(a, RAX, B)
		x_load(a, R9, RAX, 8)
		cmp_mem_imm8(a, RAX, int(offset_of(Object, kind)), u8(Kind.Array))
		slow_if(a, CC_NE)
		memory_op(a, false, 0x8b, RBX, R9, -8)
		test_r(a, false, RBX, RBX)
		slow_if(a, CC_S)
		or_r(a, true, RBX, RDX)
		put_reg(a, RBX, A)
	case .GetElem, .GetElemI:
		if ins_x(i) & ELEM_KEEPS_KEY != 0 { return }
		tier_dense(a, B, C, op == .GetElemI ? int(C) : -1)
		indexed(a, 0, true, false, 0x8b, RAX, R9, RBX, 3)
		test_r(a, true, RAX, RAX)
		slow_if(a, CC_E)
		put_reg(a, RAX, A)
	case .SetElem, .SetElemI:
		tier_dense(a, A, B, op == .SetElemI ? int(B) : -1)
		indexed(a, 0, true, false, 0x8b, R10, R9, RBX, 3)
		test_r(a, true, R10, R10)
		slow_if(a, CC_E)
		get_reg(a, R10, C)
		indexed(a, 0, true, false, 0x89, R10, R9, RBX, 3)
		with_barrier(a, R8, next_at, true)
	case .GetElemI8, .GetElemU8, .GetElemI16, .GetElemU16, .GetElemI32, .GetElemF64:
		if !tier_get_typed(a, i) { return }
	case .SetElemU8, .SetElemU16, .SetElemU32, .SetElemF64:
		if !tier_set_typed(a, i) { return }
	case .Call, .CallThis:
		tier_call(a, i, at, back)
		return true, false
	case .Return: get_reg(a, RBX, A); tier_return(a); return true, false
	case .ReturnUndef: mov_imm(a, RBX, u64(UNDEFINED)); tier_return(a); return true, false
	case: return
	}
	return true, true
}

tier_compile :: proc(vm: ^VM, code: ^Code) -> bool {
	st, tc := &vm.tier, code.tier
	n := int(code.n_ins)
	if st.text + uintptr(n) * 400 + 4096 > st.end { tier_counts.refused += 1; tc.lost = 100; return false }
	calls := 0
	for at := 0; at < n; {
		i := tier_word(code, at)
		if op := ins_op(i); op == .Call || op == .CallThis { calls += 1 }
		at += 1 + op_words(ins_op(i))
	}
	if st.data + uintptr(calls) * size_of(Tier_Return) > st.base + TIER_DATA { tier_counts.refused += 1; tc.lost = 100; return false }
	tc.returns = ([^]Tier_Return)(st.data)[:calls]
	st.data += uintptr(calls) * size_of(Tier_Return)
	tc.places = ([^]u32)(raw_data(make([]u32, n + 1)))
	tc.n = uintptr(n)
	base, room := st.text, uintptr(n) * 400 + 4096
	tier_writable(vm, base, room, true)
	defer tier_writable(vm, base, room, false)
	a := Asm{at = base + 16, vm = vm, code = code}
	defer { delete(a.fixups); delete(a.slows); delete(a.leaves) }
	generic :: proc(a: ^Asm, at: int) {
		mov_imm(a, R13, u64(uintptr(a.code.ins[at + 1:])))
		i := a.code.ins[at]
		if ins_op(i) == .LoopHint { mov_imm(a, R12, u64(tier_word(a.code, at))) }
		bind_to(forward_always(a), ins_op(i) == .LoopHint ? a.vm.tier.resumed : a.vm.tier.generic)
	}
	call := 0
	for at := 0; at < n; {
		i := tier_word(code, at)
		op := ins_op(i)
		tc.places[at] = u32(a.at - base)
		a.here = at
		back: ^Tier_Return
		if op == .Call || op == .CallThis { back = &tc.returns[call]; call += 1 }
		n_slows, n_fixups := len(a.slows), len(a.fixups)
		start := a.at
		done, _ := tier_fast(&a, i, at, back)
		if !done {
			a.at = start
			resize(&a.slows, n_slows); resize(&a.fixups, n_fixups)
			generic(&a, at)
		}
		at += 1 + op_words(op)
	}
	slow_at := make([]uintptr, n)
	defer delete(slow_at)
	for s in a.slows {
		if slow_at[s.at] == 0 { slow_at[s.at] = a.at; generic(&a, s.at) }
		bind_to(s.from, slow_at[s.at])
	}
	for f in a.fixups { bind_to(f.from, base + uintptr(tc.places[f.to])) }
	for f in a.leaves {
		x_bind(&a, f.from)
		mov_imm(&a, R13, u64(uintptr(code.ins[f.to:])))
		tier_dispatch(&a)
	}
	call = 0
	for at := 0; at < n; {
		i := tier_word(code, at)
		op := ins_op(i)
		next_at := at + 1 + op_words(op)
		if op == .Call || op == .CallThis { tc.returns[call].native = rawptr(base + uintptr(tc.places[next_at])); call += 1 }
		at = next_at
	}
	st.text = (a.at + 15) &~ 15
	tc.text = base
	tc.entry = rawptr(base + uintptr(tc.places[0]))
	tier_counts.compiled += 1
	tier_counts.words += n
	tier_counts.bytes += int(st.text - base)
	return true
}

}
