package day

import "base:intrinsics"
import "base:runtime"

Label :: distinct int
NO_LABEL :: Label(-1)
NO_REG :: -1

Patch :: struct { label: Label, at: u32, wide: bool }
Table_Patch :: struct { table: ^Jump_Table, labels: []Label, at: u32 }

Ctl_Kind :: enum u8 { Loop, Breakable, Labelled, Iterator, Async_Iterator, Catch, Finally }
Exit :: struct { is_return, is_continue: bool, target: int }
Ctl :: struct {
	kind: Ctl_Kind,
	labels: []string,
	brk, cont, handler: Label,
	open: bool,
	range_start, live: int,
	reg: int,
	value, state: int,
	exits: ^[dynamic]Exit,
}

Stub_Kind :: enum u8 { Close_Iterator, Close_Async_Iterator, Enter_Finally, Generator_Return }
Outer_Handler :: struct { label: Label, live: int }
Stub :: struct { kind: Stub_Kind, label, next: Label, reg, value, state: int, outer: []Outer_Handler, pos: Pos }

Gen :: struct {
	vm: ^VM,
	src: ^Source,
	r: ^Resolver,
	fn: ^Fn,
	func: ^Func,
	parent: ^Gen,
	out: ^Code,
	roots: ^Object,
	module: ^Module_Info,
	code: [dynamic]Ins,
	k: [dynamic]Value,
	k_index: Index,
	inner, built: [dynamic]^Code,
	replayed: int,
	upvals: [dynamic]Upval_Desc,
	upval_index: Index,
	module_index: Index,
	member_index: map[[2]string]int,
	cached: Index,
	handlers: [dynamic]Handler,
	lines: [dynamic]u8,
	line_pc: int,
	line_pos, pos: Pos,
	labels: [dynamic]int,
	patches: [dynamic]Patch,
	tables: [dynamic]Table_Patch,
	ctl: [dynamic]Ctl,
	stubs: [dynamic]Stub,
	pending_labels: [dynamic]string,
	next, high, local_top, fresh: int,
	completion: int,
	env: ^Env,
	disposal: int,
	chain: Label,
	tested: rawptr,
	long_jumps, strict: bool,
	protected: int,
	last_op, last_bound: int,
	err: ^Maybe(Syntax_Error),
}

MAX_REGS :: 65000
MAX_UPVALS :: 65536
MAX_SHORT_JUMP :: 32000

TOO_DEEP :: "Maximum nesting depth exceeded"

compile :: proc(vm: ^VM, src: ^Source, fn: ^Func) -> (code: ^Code, err: Maybe(Syntax_Error)) {
	return compile_in(vm, src, fn, nil)
}

compile_in :: proc(vm: ^VM, src: ^Source, func: ^Func, outer: ^Env) -> (code: ^Code, err: Maybe(Syntax_Error)) {
	fn, r := resolve_program(vm, func, outer)
	if r.too_deep { return nil, Syntax_Error{pos = func.pos, msg = TOO_DEEP} }
	vm.compiler.trees += 1
	r.tree = vm.compiler.trees
	code, err = generate(vm, src, r, fn, "")
	if err == nil && r.waiting {
		t := arena_of(context.allocator).tree
		t.r, t.id = r, r.tree
	}
	return
}

generate :: proc(vm: ^VM, src: ^Source, r: ^Resolver, fn: ^Fn, name: string) -> (code: ^Code, err: Maybe(Syntax_Error)) {
	r.keep = context.allocator
	r.spare.allocator, r.gens.allocator = r.keep, r.keep
	clear(&r.spare)
	clear(&r.gens)
	r.scratch.backing, r.scratch.vm = vm.ctx.allocator, vm
	vm.compiler.resolver = r
	defer {
		vm.compiler.resolver = nil
		for g in r.gens { keep_gen(vm, g) }
		arena_destroy(&r.scratch)
	}
	vm.compiler.active += 1
	defer vm.compiler.active -= 1
	vm.compiler.compiled += 1
	vm.compiler.scratch = true
	vm.compiler.kept.visits = 0
	roots := new_array(vm, 0)
	code = gen_function(vm, src, r, fn, nil, roots, name, &err)
	_ = intrinsics.volatile_load(&roots)
	if err != nil { return nil, err }
	return code, nil
}

compile_abandon :: proc(vm: ^VM) {
	if s := vm.compiler.parsing; s != nil { stacks_free(s) }
	if r := vm.compiler.resolver; r != nil {
		for g in r.gens { if g != nil { free_gen(g) } }
		arena_destroy(&r.scratch)
	}
	vm.compiler.parsing, vm.compiler.resolver = nil, nil
}

fail :: proc(g: ^Gen, msg: string) {
	if g.err^ == nil { g.err^ = Syntax_Error{pos = g.pos, msg = msg} }
}

within_stack :: #force_inline proc(g: ^Gen) -> bool {
	probe: u8
	if uintptr(&probe) > shared_load(&g.vm.native_limit) { return true }
	fail(g, TOO_DEEP)
	return false
}

emit_ins :: proc(g: ^Gen, i: Ins) -> int {
	at := len(g.code)
	if g.pos != g.line_pos { note_line(g, at) }
	g.last_op = at
	append_one(&g.code, i)
	if n := op_words(ins_op(i)); n != 0 {
		append_one(&g.code, Ins(0))
		if n > 1 { append_one(&g.code, Ins(0)) }
	}
	return at
}
emit :: #force_no_inline proc(g: ^Gen, op: Op, a := 0, b := 0, c := 0, x := 0) -> int { return emit_ins(g, mk_ins(op, a, b, c, x)) }
emit_bc :: #force_no_inline proc(g: ^Gen, op: Op, a, bc: int, x := 0) -> int { return emit_ins(g, mk_ins_bc(op, a, bc, x)) }

put_varint :: proc(out: ^[dynamic]u8, v: u32) {
	x := v
	for x >= 0x80 { append_one(out, u8(x) | 0x80); x >>= 7 }
	append_one(out, u8(x))
}

note_line :: #force_inline proc(g: ^Gen, at: int) {
	put_varint(&g.lines, u32(at - g.line_pc))
	d := i32(g.pos) - i32(g.line_pos)
	put_varint(&g.lines, u32(d << 1) ~ u32(d >> 31))
	g.line_pc, g.line_pos = at, g.pos
}

code_pos :: proc "contextless" (code: ^Code, pc: int) -> Pos {
	i, at := 0, 0
	pos := i32(code.pos)
	varint :: #force_inline proc "contextless" (b: []u8, i: ^int) -> u32 {
		v, shift: u32
		for i^ < len(b) {
			x := b[i^]
			i^ += 1
			v |= u32(x & 0x7f) << shift
			if x < 0x80 { return v }
			shift += 7
		}
		return v
	}
	for i < len(code.lines) {
		at += int(varint(code.lines, &i))
		if at > pc { break }
		z := varint(code.lines, &i)
		pos += i32(z >> 1) ~ -i32(z & 1)
	}
	return Pos(pos)
}

alloc_regs :: proc(g: ^Gen, n: int) -> int {
	at := g.next
	g.next += n
	if g.next > g.high { g.high = g.next }
	if g.next > MAX_REGS { fail(g, "Function has too many variables"); g.next = at }
	return at
}
temp :: #force_inline proc(g: ^Gen) -> int { return alloc_regs(g, 1) }
reserve :: proc(g: ^Gen, n: int) { if g.next + n > g.high { g.high = g.next + n } }
is_temp :: #force_inline proc(g: ^Gen, r: int) -> bool { return r >= g.local_top || (r == g.fresh && r != NO_REG) }
scratch :: #force_inline proc(g: ^Gen, dst: int) -> int { return is_temp(g, dst) ? dst : temp(g) }

root :: proc(g: ^Gen, v: Value) -> Value {
	if is_cell(v) { array_keep(g.vm, g.roots, v) }
	return v
}

konst :: proc(g: ^Gen, v: Value) -> int {
	if i, ok := index_find(&g.k_index, u64(v)); ok { return i }
	append_one(&g.k, root(g, v))
	index_put(g.r, &g.k_index, u64(v), len(g.k) - 1)
	return len(g.k) - 1
}

key_of :: #force_inline proc(g: ^Gen, name: string) -> Key { return atom(g.vm, name) }

MAX_INTERNED :: 64
string_value :: proc(g: ^Gen, s: string) -> Value {
	if len(s) <= MAX_INTERNED {
		k := key_of(g, s)
		if !key_is_index(k) { return Value(k) }
	}
	return from_cell(str_from_utf8(g.vm, s))
}

name_k :: proc(g: ^Gen, name: string) -> int {
	k := key_of(g, name)
	if key_is_index(k) { return konst(g, string_value(g, name)) }
	return konst(g, Value(k))
}
short_name_k :: proc(g: ^Gen, name: string) -> int {
	i := name_k(g, name)
	if i >= 65536 { fail(g, "Function has too many constants") }
	return i
}
tdz_name :: proc(g: ^Gen, name: string) -> int { i := name_k(g, name); return i < 65536 ? i : 0 }

new_label :: proc(g: ^Gen) -> Label { append_one(&g.labels, -1); return Label(len(g.labels) - 1) }
bind :: proc(g: ^Gen, l: Label) { g.labels[l], g.last_bound = len(g.code), len(g.code) }
unreachable_here :: proc(g: ^Gen) -> bool {
	if len(g.code) == 0 || g.last_bound == len(g.code) { return false }
	#partial switch ins_op(g.code[g.last_op]) {
	case .Return, .ReturnUndef, .Jmp, .Throw, .ThrowErr, .GenReturn, .CtorReturn: return true
	}
	return false
}
is_bound :: proc(g: ^Gen, l: Label) -> bool { return g.labels[l] >= 0 }

jump :: proc(g: ^Gen, l: Label) {
	if unreachable_here(g) { return }
	at := emit_bc(g, .Jmp, 0, 0)
	append_one(&g.patches, Patch{l, u32(at), true})
}

jump_a :: proc(g: ^Gen, op: Op, a: int, l: Label) {
	at := emit_bc(g, op, a, 0)
	append_one(&g.patches, Patch{l, u32(at), true})
}

jump_is :: proc(g: ^Gen, positive: bool, a: int, v: Value, l: Label) {
	at := emit_bc(g, positive ? .JIs : .JIsNot, a, 0, int(u64(v)))
	append_one(&g.patches, Patch{l, u32(at), true})
}

jump_ab :: proc(g: ^Gen, op: Op, a, b: int, l: Label, x := 0) {
	if !g.long_jumps {
		at := emit(g, op, a, b, 0, x)
		append_one(&g.patches, Patch{l, u32(at), false})
		return
	}
	emit(g, op, a, b, 1, x)
	emit_bc(g, .Jmp, 0, 1)
	at := emit_bc(g, .Jmp, 0, 0)
	append_one(&g.patches, Patch{l, u32(at), true})
	g.last_bound = len(g.code)
}

resolve_jumps :: proc(g: ^Gen) -> bool {
	for p in g.patches {
		target := g.labels[p.label]
		off := target - (int(p.at) + 1)
		i := g.code[p.at]
		if p.wide {
			g.code[p.at] = mk_ins_bc(ins_op(i), int(ins_a(i)), off, int(ins_x(i)))
		} else {
			if abs(off) > MAX_SHORT_JUMP { return false }
			g.code[p.at] = mk_ins(ins_op(i), int(ins_a(i)), int(ins_b(i)), off, int(ins_x(i)))
		}
	}
	for t in g.tables {
		for l, i in t.labels { t.table.off[i] = i32(g.labels[l] - int(t.at) - 1) }
	}
	return true
}

patch_label :: proc(g: ^Gen, at: int) -> Label {
	lo, hi := 0, len(g.patches)
	for lo < hi {
		mid := (lo + hi) / 2
		if int(g.patches[mid].at) < at { lo = mid + 1 } else { hi = mid }
	}
	return lo < len(g.patches) && int(g.patches[lo].at) == at ? g.patches[lo].label : NO_LABEL
}

thread_jumps :: proc(g: ^Gen) {
	for &p in g.patches {
		for _ in 0 ..< 8 {
			target := g.labels[p.label]
			if target >= len(g.code) || ins_op(g.code[target]) != .Jmp { break }
			next := patch_label(g, target)
			if next == NO_LABEL || next == p.label { break }
			p.label = next
		}
	}
}

range_open :: proc(g: ^Gen, c: ^Ctl) { c.open, c.range_start = true, len(g.code) }
range_close :: proc(g: ^Gen, c: ^Ctl) {
	if !c.open { return }
	c.open = false
	if len(g.code) > c.range_start { append_one(&g.handlers, Handler{u32(c.range_start), u32(len(g.code)), u32(c.handler), u32(c.live)}) }
}

outer_handlers :: proc(g: ^Gen) -> []Outer_Handler {
	out: [dynamic]Outer_Handler
	#reverse for c in g.ctl { if c.open { append_one(&out, Outer_Handler{c.handler, c.live}) } }
	return out[:]
}

push_ctl :: proc(g: ^Gen, c: Ctl) -> int {
	append_one(&g.ctl, c)
	top := &g.ctl[len(g.ctl) - 1]
	top.live = g.next
	if c.kind >= .Iterator { range_open(g, top); g.protected += 1 }
	return len(g.ctl) - 1
}

pop_ctl :: proc(g: ^Gen) {
	c := &g.ctl[len(g.ctl) - 1]
	if c.kind >= .Iterator { range_close(g, c); g.protected -= 1 }
	pop(&g.ctl)
}

exit_index :: proc(c: ^Ctl, e: Exit) -> int {
	for x, i in c.exits { if x == e { return i + 2 } }
	append_one(c.exits, e)
	return len(c.exits) + 1
}

leave_to :: proc(g: ^Gen, e: Exit, value: int) {
	closed := len(g.ctl)
	reached := true
	for i := len(g.ctl) - 1; i > e.target; i -= 1 {
		c := &g.ctl[i]
		if c.kind < .Iterator { continue }
		if c.open { range_close(g, c); closed = i }
		#partial switch c.kind {
		case .Iterator: emit(g, .IterClose, c.reg)
		case .Async_Iterator: close_async_iterator(g, c.reg, false)
		case .Finally:
			if e.is_return { mov(g, c.value, value) }
			complete_with(g, c.state, exit_index(c, e))
			jump(g, c.brk)
			reached = false
		}
		if !reached { break }
	}
	if reached {
		if e.is_return { emit_return(g, value) } else {
			c := g.ctl[e.target]
			jump(g, e.is_continue ? c.cont : c.brk)
		}
	}
	for i in closed ..< len(g.ctl) { if g.ctl[i].kind >= .Iterator { range_open(g, &g.ctl[i]) } }
}

has_cleanup :: proc(g: ^Gen) -> bool {
	for c in g.ctl { if c.kind == .Iterator || c.kind == .Async_Iterator || c.kind == .Finally { return true } }
	return false
}

is_generator_like :: proc(g: ^Gen) -> bool { return g.func.is_async || g.func.is_generator }

emit_return :: proc(g: ^Gen, value: int) {
	if is_generator_like(g) {
		emit(g, .GenReturn, value)
	} else if g.func.kind == .Derived_Ctor {
		b := g.fn.this_b
		mark := g.next
		reg := b.reg
		if b.boxed { reg = temp(g); emit(g, .GetBox, reg, b.reg, 0, MAY_BE_EMPTY) }
		emit(g, .CtorReturn, value, reg)
		g.next = mark
	} else { emit(g, .Return, value) }
}

close_async_iterator :: proc(g: ^Gen, reg: int, swallow: bool) {
	mark := g.next
	done := new_label(g)
	f := alloc_regs(g, FRAME_SLOTS)
	get_named(g, f, reg, "return")
	jump_a(g, .JNullish, f, done)
	mov(g, f + THIS_SLOT, reg)
	emit(g, .CallThis, f, f, 0)
	emit(g, .Await, f, f)
	if !swallow { emit(g, .Check, f, 0, 0, int(Check_Kind.Iter_Result)) }
	bind(g, done)
	g.next = mark
}

iterator_stub :: proc(g: ^Gen, async: bool, reg: int) -> Label {
	l := new_label(g)
	append_one(&g.stubs, Stub{kind = async ? .Close_Async_Iterator : .Close_Iterator, label = l, reg = reg, value = g.next, outer = outer_handlers(g), pos = g.pos})
	reserve(g, 1 + (async ? FRAME_SLOTS + 1 : 0))
	return l
}

emit_stubs :: proc(g: ^Gen) {
	for i := 0; i < len(g.stubs); i += 1 {
		s := g.stubs[i]
		start := len(g.code)
		g.pos = s.pos
		bind(g, s.label)
		g.next = max(s.value, s.reg) + 1
		switch s.kind {
		case .Close_Iterator:
			emit(g, .Catch, s.value)
			emit(g, .IterClose, s.reg, 0, 0, 1)
			emit(g, .Throw, s.value)
		case .Close_Async_Iterator:
			emit(g, .Catch, s.value)
			swallow, rethrow := new_label(g), new_label(g)
			from := len(g.code)
			close_async_iterator(g, s.reg, true)
			append_one(&g.handlers, Handler{u32(from), u32(len(g.code)), u32(swallow), u32(g.next)})
			jump(g, rethrow)
			bind(g, swallow)
			emit(g, .Catch, s.value + 1)
			bind(g, rethrow)
			emit(g, .Throw, s.value)
		case .Enter_Finally:
			emit(g, .Catch, s.value)
			complete_with(g, s.state, 1)
			jump(g, s.next)
		case .Generator_Return:
			emit(g, .GenReturn, s.reg)
		}
		for h in s.outer { append_one(&g.handlers, Handler{u32(start), u32(len(g.code)), u32(h.label), u32(h.live)}) }
	}
}

mov :: proc(g: ^Gen, dst, src: int) { if dst != src { emit(g, .Mov, dst, src) } }
load_prim :: proc(g: ^Gen, dst: int, v: Value) { emit(g, .LoadPrim, dst, int(u64(v))) }
load_const :: proc(g: ^Gen, dst: int, v: Value) {
	if is_int(v) { emit_bc(g, .LoadInt, dst, int(as_int(v))) } else if u64(v) < 0x20 { load_prim(g, dst, v) } else { emit_bc(g, .LoadK, dst, konst(g, v)) }
}
load_string :: proc(g: ^Gen, dst: int, s: string) { emit_bc(g, .LoadK, dst, konst(g, string_value(g, s))) }

throw_error :: proc(g: ^Gen, kind: Error_Kind, msg: string) {
	emit_bc(g, .ThrowErr, int(kind), name_k(g, msg))
}

Index_Slot :: struct { key: u64, value: i32, epoch: u32 }
Index :: struct { slots: []Index_Slot, count: int, epoch: u32 }
INDEX_MIN :: 16

index_hash :: #force_inline proc "contextless" (ix: ^Index, key: u64) -> u64 { return (key * 0x9e3779b97f4a7c15 >> 32) & u64(len(ix.slots) - 1) }

index_find :: #force_inline proc "contextless" (ix: ^Index, key: u64) -> (value: int, ok: bool) {
	if ix.count == 0 { return }
	for i := index_hash(ix, key); ix.slots[i].epoch == ix.epoch; i = (i + 1) & u64(len(ix.slots) - 1) {
		if ix.slots[i].key == key { return int(ix.slots[i].value), true }
	}
	return
}

index_put :: proc(r: ^Resolver, ix: ^Index, key: u64, value: int) {
	if (ix.count + 1) * 2 > len(ix.slots) {
		old := ix.slots
		ix.slots = make([]Index_Slot, max(INDEX_MIN, len(old) * 2), r.scratch.backing)
		ix.count = 0
		for s in old { if s.epoch == ix.epoch { index_put(r, ix, s.key, int(s.value)) } }
		delete(old, r.scratch.backing)
	}
	i := index_hash(ix, key)
	for ix.slots[i].epoch == ix.epoch && ix.slots[i].key != key { i = (i + 1) & u64(len(ix.slots) - 1) }
	if ix.slots[i].epoch != ix.epoch { ix.count += 1 }
	ix.slots[i] = {key, i32(value), ix.epoch}
}

index_clear :: proc "contextless" (ix: ^Index) { ix.count = 0; ix.epoch += 1 }

cached_reg :: proc(g: ^Gen, b: ^Binding) -> (reg: int, ok: bool) {
	reg, ok = index_find(&g.cached, u64(uintptr(b)))
	return reg, ok && reg != NO_REG
}
is_cached :: proc(g: ^Gen, b: ^Binding) -> bool { _, ok := cached_reg(g, b); return ok }
cache_reg :: proc(g: ^Gen, b: ^Binding, reg: int) { index_put(g.r, &g.cached, u64(uintptr(b)), reg) }

take_gen :: proc(r: ^Resolver) -> ^Gen {
	if len(r.spare) != 0 { return pop(&r.spare) }
	for &kept in r.vm.compiler.gens {
		if kept == nil { continue }
		append_one(&r.gens, kept)
		g := kept
		kept = nil
		return g
	}
	h := r.scratch.backing
	append_one(&r.gens, nil)
	g := new(Gen, h)
	r.gens[len(r.gens) - 1] = g
	g.code.allocator, g.k.allocator, g.inner.allocator, g.built.allocator, g.upvals.allocator, g.handlers.allocator, g.lines.allocator = h, h, h, h, h, h, h
	g.labels.allocator, g.patches.allocator, g.tables.allocator, g.ctl.allocator, g.stubs.allocator = h, h, h, h, h
	g.pending_labels.allocator, g.member_index.allocator = h, h
	return g
}

@(private = "file")
keep_gen :: proc(vm: ^VM, g: ^Gen) {
	size := (cap(g.code) + cap(g.k) + cap(g.inner) + cap(g.built) + cap(g.labels)) * 8 + cap(g.lines) + cap(g.member_index) * 48
	size += cap(g.upvals) * size_of(Upval_Desc) + cap(g.handlers) * size_of(Handler) + cap(g.patches) * size_of(Patch) + cap(g.tables) * size_of(Table_Patch)
	size += cap(g.ctl) * size_of(Ctl) + cap(g.stubs) * size_of(Stub) + cap(g.pending_labels) * size_of(string)
	size += (len(g.k_index.slots) + len(g.upval_index.slots) + len(g.module_index.slots) + len(g.cached.slots)) * size_of(Index_Slot)
	if size <= GEN_KEPT_BYTES {
		for &kept in vm.compiler.gens { if kept == nil { kept = g; return } }
	}
	free_gen(g)
}

free_gen :: proc(g: ^Gen) {
	backing := g.code.allocator
	delete(g.code); delete(g.k); delete(g.inner); delete(g.built); delete(g.upvals); delete(g.handlers); delete(g.lines); delete(g.labels)
	delete(g.patches); delete(g.tables); delete(g.ctl); delete(g.stubs); delete(g.pending_labels); delete(g.member_index)
	for ix in ([]Index{g.k_index, g.upval_index, g.module_index, g.cached}) { delete(ix.slots, backing) }
	free(g, backing)
}

reset_gen :: proc(g: ^Gen, retry: bool) {
	if !retry { clear(&g.built); clear(&g.upvals); index_clear(&g.upval_index) }
	g.replayed = 0
	clear(&g.code); clear(&g.k); clear(&g.inner); clear(&g.handlers); clear(&g.lines); clear(&g.labels)
	clear(&g.patches); clear(&g.tables); clear(&g.ctl); clear(&g.stubs); clear(&g.pending_labels)
	if len(g.member_index) != 0 { clear(&g.member_index) }
	index_clear(&g.k_index); index_clear(&g.module_index); index_clear(&g.cached)
	g.env = nil
	g.next, g.high, g.local_top, g.line_pc, g.disposal, g.protected, g.last_op = 0, 0, 0, 0, 0, 0, 0
}

code_new :: proc(vm: ^VM, src: ^Source, roots: ^Object) -> ^Code {
	out := (^Code)(alloc(vm, size_of(Code), .Code))
	array_keep(vm, roots, from_cell(out))
	if src.owned {
		if !finalizers_ready(vm) { out_of_memory(vm) }
		src.refs += 1
		out.source = src
		gc_finalizer(vm, out, code_release)
	}
	return out
}

gen_function :: proc(vm: ^VM, src: ^Source, r: ^Resolver, fn: ^Fn, parent: ^Gen, roots: ^Object, name: string, err: ^Maybe(Syntax_Error)) -> ^Code {
	lazy := parent == nil && r.lazy != nil ? r.lazy : nil
	out := lazy != nil ? lazy.code : code_new(vm, src, roots)
	rooted := elem_hdr(roots).len
	g := take_gen(r)
	mark := arena_mark(&r.scratch)
	context.allocator = arena_allocator(&r.scratch)
	attempt: for long in ([]bool{false, true}) {
		reset_gen(g, long)
		g.vm, g.src, g.r, g.fn, g.func, g.parent, g.out, g.roots, g.err = vm, src, r, fn, fn.func, parent, out, roots, err
		g.long_jumps, g.strict = long, fn.func.is_strict
		g.completion, g.fresh = NO_REG, NO_REG
		g.chain, g.last_bound = NO_LABEL, -1
		g.pos, g.line_pos = fn.func.pos, fn.class != nil && fn.class.ctor == fn ? fn.class.class.pos : fn.func.pos
		g.module = parent != nil ? parent.module : fn.func.module
		if lazy != nil && !long {
			for b, i in lazy.upvals {
				append_one(&g.upvals, lazy.code.upvals[i])
				g.upvals[i].last = false
				index_put(r, &g.upval_index, u64(uintptr(b)), i)
			}
		}
		gen_body(g)
		if err^ != nil { return out }
		thread_jumps(g)
		if !resolve_jumps(g) { continue attempt }
		peephole(g.code[:], g.k[:])
		fuse_pairs(g.code[:])
		finish_code(g, out, name)
		when VERIFY { verify(vm, out) }
		break
	}
	elem_hdr(roots).len = rooted
	arena_rewind(&r.scratch, mark)
	append_one(&r.spare, g)
	return out
}

source_new :: proc(vm: ^VM, name, text: string, owned: bool) -> ^Source {
	src := new(Source)
	src.name, src.text, src.owned, src.refs = name, text, owned, 1
	if owned { gc_external(vm, source_size(src)) }
	return src
}

source_size :: proc "contextless" (src: ^Source) -> int {
	return size_of(Source) + (src.image == nil ? len(src.text) : .Borrowed in src.how ? 0 : len(src.image))
}

source_release :: proc "contextless" (vm: ^VM, src: ^Source) {
	src.refs -= 1
	if !src.owned || src.refs > 0 { return }
	gc_external(vm, -source_size(src))
	context = vm.ctx
	if src.image == nil { delete(src.text) } else if .Borrowed not_in src.how { delete(src.image) }
	if src.named { delete(src.name) }
	runtime.heap_free(raw_data(src.lines))
	free(src)
}

code_release :: proc "contextless" (vm: ^VM, c: ^Cell) {
	code := (^Code)(c)
	if code.block != nil {
		sizes := .Lazy in code.cflags ? int((^Lazy_Head)(code.block).bytes) : int(code.n_ins + code.n_k) * 8 + len(code.inner) * 8 + len(code.handlers) * size_of(Handler)
		if code.source.image == nil && .Lazy not_in code.cflags { sizes += len(code.upvals) * size_of(Upval_Desc) + len(code.lines) }
		gc_external(vm, -sizes)
		context = vm.ctx
		free(code.block)
	}
	source_release(vm, code.source)
}

finish_code :: proc(g: ^Gen, out: ^Code, name: string) {
	func := g.func
	label := func.name != "" ? func.name : name
	name_value := root(g, string_value_named(g, label))
	for &h in g.handlers { h.target = u32(g.labels[h.target]) }
	if g.pos != g.line_pos { note_line(g, len(g.code)) }
	n_ins, n_k := len(g.code), len(g.k)
	sizes := [?]int{n_ins * 8, n_k * 8, len(g.inner) * 8, len(g.handlers) * size_of(Handler), len(g.upvals) * size_of(Upval_Desc), len(g.lines)}
	total := 0
	for s in sizes { total += s }
	block, _ := runtime.mem_alloc_bytes(total, 16, g.vm.ctx.allocator)
	base := raw_data(block)
	take :: proc(base: ^[^]u8, src: []$T) -> []T {
		dst := ([^]T)(base^)[:len(src)]
		copy(dst, src)
		base^ = base^[len(src) * size_of(T):]
		return dst
	}
	at := base
	out.block = base
	out.ins = raw_data(take(&at, g.code[:]))
	out.k = raw_data(take(&at, g.k[:]))
	out.inner = take(&at, g.inner[:])
	out.handlers = take(&at, g.handlers[:])
	out.upvals = take(&at, g.upvals[:])
	if n := len(g.upvals); n != 0 { out.upvals[n - 1].last = true }
	out.lines = take(&at, g.lines[:])
	out.n_ins, out.n_k = u32(n_ins), u32(n_k)
	out.nregs = u32(g.high)
	describe_code(g, g.fn, out, as_string(name_value))
	hint := 0
	for i in 0 ..< len(g.code) {
		if ins_op(g.code[i]) == .SetProp && ins_a(g.code[i]) == 0 { hint += 1 }
	}
	out.ctor_inline_hint = u8(min(hint + g.fn.field_count, 255))
	gc_external(g.vm, total)
	barrier_code(g, out)
}

describe_code :: proc(g: ^Gen, fn: ^Fn, out: ^Code, name: ^String) {
	func := fn.func
	out.nparams = u16(len(func.params))
	out.n_upvals = u16(len(out.upvals))
	out.length = u16(min(func.length, 65535))
	out.source = g.src
	out.pos, out.end = func.pos, func.end
	out.entry = code_entry(out.ins, len(func.params), func.kind == .Class_Ctor || func.kind == .Derived_Ctor)
	out.name = name
	flags: bit_set[Code_Flag; u16]
	if func.is_strict { flags += {.Strict} }
	if func.is_generator { flags += {.Generator} }
	if func.is_async { flags += {.Async} }
	switch func.kind {
	case .Normal:
	case .Arrow: flags += {.Arrow, .No_Construct}
	case .Method, .Getter, .Setter: flags += {.Method, .No_Construct}
	case .Class_Ctor: flags += {.Class_Ctor}
	case .Derived_Ctor: flags += {.Class_Ctor, .Derived}
	case .Field_Init, .Static_Block: flags += {.Method, .No_Construct}
	case .Script: flags += {.No_Construct}
	case .Module: flags += {.Module, .No_Construct}
	case .Eval: flags += {.Eval, .No_Construct}
	}
	if func.is_async || func.is_generator { flags += {.No_Construct} }
	if fn.nt_b != nil && fn.nt_b.touched { flags += {.Uses_New_Target} }
	out.cflags = flags
}

string_value_named :: proc(g: ^Gen, s: string) -> Value {
	k := key_of(g, s)
	return key_is_index(k) ? from_cell(str_from_utf8(g.vm, s)) : Value(k)
}

barrier_code :: proc(g: ^Gen, out: ^Code) {
	for v in g.k { if is_cell(v) { barrier(g.vm, out, v) } }
	for c in g.inner { barrier(g.vm, out, from_cell(c)) }
	if out.name != nil { barrier(g.vm, out, from_cell(out.name)) }
}

is_module_level :: proc(b: ^Binding) -> bool { return b.env.scope != nil && b.env.scope.kind == .Module }
in_module_slot :: proc(b: ^Binding) -> bool { return is_module_level(b) && (b.captured || b.exported || b.kind == .Import) }

enter_scope :: proc(g: ^Gen, e: ^Env) {
	if e == nil || e.scope == nil { return }
	for &d in e.scope.decls { enter_binding(g, (^Binding)(d.user)) }
	g.local_top = g.next
}

enter_binding :: proc(g: ^Gen, b: ^Binding) {
	if b.global || !b.touched || b.reg >= 0 || b.in_eval_vars || b.alias != nil { return }
	if in_module_slot(b) { return }
	b.reg = temp(g)
	#partial switch b.kind {
	case .Fn_Name:
		if b.captured { emit(g, .LoadCallee, b.reg); if b.boxed { emit(g, .NewBox, b.reg, b.reg) } }
	case .Var, .Function:
		if b.boxed { load_prim(g, b.reg, UNDEFINED); emit(g, .NewBox, b.reg, b.reg) } else if b.needs_undefined { load_prim(g, b.reg, UNDEFINED) }
	case:
		if b.early { load_prim(g, b.reg, EMPTY); if b.boxed { emit(g, .NewBox, b.reg, b.reg) } }
	}
}

boxed_at_entry :: proc(b: ^Binding) -> bool { return b.boxed && (b.early || b.kind == .Var || b.kind == .Function) }

init_binding :: proc(g: ^Gen, b: ^Binding, src: int) {
	if b == nil || (!b.touched && !b.global) { return }
	if b.global {
		k := emit_bc(g, .SetGlobal, src, name_k(g, b.name), 2)
		_ = k
		return
	}
	if in_module_slot(b) { emit_bc(g, .SetMod, src, module_pair(g, b), 1); return }
	if b.boxed {
		if boxed_at_entry(b) { emit(g, .SetBox, b.reg, src) } else { emit(g, .NewBox, b.reg, src) }
	} else { mov(g, b.reg, src) }
}

module_pair :: proc(g: ^Gen, b: ^Binding) -> int {
	if k, ok := index_find(&g.module_index, u64(uintptr(b))); ok { return k }
	k := len(g.k)
	append_one(&g.k, UNDEFINED)
	append_one(&g.k, root(g, string_value(g, b.name)))
	g.k[k] = root(g, module_box(g, b, g.out, k))
	index_put(g.r, &g.module_index, u64(uintptr(b)), k)
	return k
}

module_box :: proc(g: ^Gen, b: ^Binding, out: ^Code, k: int) -> Value {
	if l := g.r.lazy; l != nil && l.again { return l.code.k[b.reg] }
	slot := module_slot(g.vm, g.module, b.name, b.kind == .Var ? UNDEFINED : EMPTY)
	if b.kind == .Const || (!b.reassigned && b.kind != .Var && b.kind != .Import) { module_slot_const(g.module, slot) }
	return module_ref(g.module, out, k, slot)
}

@(private = "file")
member_box :: proc(g: ^Gen, x: ^E_Member, id: ^E_Ident, k: int) -> (box: Value, ok: bool) {
	if g.r.lazy == nil {
		slot := module_member_slot(g.vm, g.module, ident_name(id), member_name(x)) or_return
		return module_ref(g.module, g.out, k, slot), true
	}
	ns := (^Box)(as_cell(module_box(g, ref_binding(id.ref), g.out, k))).value
	if !is_kind(ns, .Module_Namespace) { return }
	at := namespace_find(g.vm, as_object(ns), atom(g.vm, member_name(x)))
	if at == nil {
		at = new_box(g.vm, UNDEFINED)
		at.aux |= BOX_CONST
	}
	return from_cell(at), true
}

namespace_member :: proc(g: ^Gen, x: ^E_Member) -> (k: int, ok: bool) {
	if g.module == nil && g.r.lazy == nil || x.optional { return }
	id := as(x.obj, E_Ident) or_return
	if id.ref == 0 || ref_dynamic(id.ref) || ref_binding(id.ref) == nil || ref_binding(id.ref).kind != .Import { return }
	if at, known := g.member_index[{ident_name(id), member_name(x)}]; known { return at, true }
	k = len(g.k)
	box := root(g, member_box(g, x, id, k) or_return)
	append_one(&g.k, box)
	append_one(&g.k, root(g, string_value(g, member_name(x))))
	g.member_index[{ident_name(id), member_name(x)}] = k
	return k, true
}

upval_desc :: proc(parent: ^Gen, b: ^Binding) -> (d: Upval_Desc) {
	switch {
	case parent == nil: d = {index = u16(b.reg)}
	case b.env.fn == parent.fn: d = {from_parent_reg = true, index = u16(b.reg)}
	case: d = {from_parent_reg = false, index = u16(upval_of(parent, b))}
	}
	d.boxed = b.boxed
	return
}

upval_of :: proc(g: ^Gen, b: ^Binding) -> int {
	if i, ok := index_find(&g.upval_index, u64(uintptr(b))); ok { return i }
	if len(g.upvals) >= MAX_UPVALS || b.reg >= MAX_UPVALS { fail(g, "Function has too many variables"); return 0 }
	if g.parent == nil && g.r.lazy != nil { panic("a lazy function captures something new") }
	d := upval_desc(g.parent, b)
	i := len(g.upvals)
	append_one(&g.upvals, d)
	index_put(g.r, &g.upval_index, u64(uintptr(b)), i)
	return i
}

through_callee :: proc(g: ^Gen, b: ^Binding) -> (f: ^Fn, ok: bool) {
	if b.kind == .Fn_Name && b.env.fn == g.fn { return g.fn, true }
	if b.self_fn == nil || b.reassigned || b.kind == .Fn_Name { return nil, false }
	for f := g.fn; f != nil && f != b.env.fn; f = f.parent { if f == b.self_fn { return f, true } }
	return nil, false
}

load_binding :: proc(g: ^Gen, b: ^Binding, tdz: bool, dst: int) {
	if b.global { emit_bc(g, .GetGlobal, dst, name_k(g, b.name)); return }
	if f, ok := through_callee(g, b); ok {
		if f == g.fn { emit(g, .LoadCallee, dst) } else { load_binding(g, f.callee_b, false, dst) }
		return
	}
	if b.literal != nil && !tdz && b.env.fn != g.fn { if v, ok := const_value(g, b.literal^); ok { load_const(g, dst, v); return } }
	if in_module_slot(b) { emit_bc(g, .GetMod, dst, module_pair(g, b)); return }
	x := tdz ? 1 : 0
	c := tdz ? tdz_name(g, b.name) : 0
	if b.env.fn == g.fn {
		if b.boxed { emit(g, .GetBox, dst, b.reg, c, x); return }
		if tdz { emit(g, .CheckTDZ, b.reg, 0, c) }
		mov(g, dst, b.reg)
		return
	}
	if r, ok := cached_reg(g, b); ok { mov(g, dst, r); return }
	i := upval_of(g, b)
	if b.boxed { emit(g, .GetUp, dst, i, c, x) } else { emit(g, .GetUpVal, dst, i) }
}

binding_reg :: proc(g: ^Gen, b: ^Binding, tdz: bool) -> int {
	if b == nil || b.global || in_module_slot(b) { return NO_REG }
	if _, ok := through_callee(g, b); ok { return NO_REG }
	if b.boxed { return NO_REG }
	if b.env.fn == g.fn {
		if tdz { emit(g, .CheckTDZ, b.reg, 0, tdz_name(g, b.name)) }
		return b.reg
	}
	if r, ok := cached_reg(g, b); ok { return r }
	return NO_REG
}

store_binding :: proc(g: ^Gen, b: ^Binding, tdz: bool, src: int, name: string) {
	if b == nil || b.global { emit_bc(g, .SetGlobal, src, name_k(g, name), g.strict ? 1 : 0); return }
	#partial switch b.kind {
	case .Fn_Name:
		if g.strict { throw_error(g, .Type, "Assignment to constant variable.") }
		return
	case .Const, .Import:
		if tdz && b.kind != .Import { mark := g.next; load_binding(g, b, true, temp(g)); g.next = mark }
		throw_error(g, .Type, "Assignment to constant variable.")
		return
	}
	if in_module_slot(b) { emit_bc(g, .SetMod, src, module_pair(g, b)); return }
	x := tdz ? 1 : 0
	c := tdz ? tdz_name(g, b.name) : 0
	if b.env.fn == g.fn {
		if b.boxed { emit(g, .SetBox, b.reg, src, c, x); return }
		if tdz { emit(g, .CheckTDZ, b.reg, 0, c) }
		mov(g, b.reg, src)
		return
	}
	emit(g, .SetUp, upval_of(g, b), src, c, x)
}

MAX_FOLDED_DEPTH :: 64

const_number :: proc(e: Expr, depth := 0) -> (v: f64, ok: bool) {
	if depth > MAX_FOLDED_DEPTH { return }
	#partial switch tag(e) {
	case .E_Num: x := (^E_Num)(e); return x.value, true
	case .E_Ident:
		x := (^E_Ident)(e)
		n := as(known_literal(x), E_Num) or_return
		return n.value, true
	case .E_Paren: x := (^E_Paren)(e); return const_number(x.x, depth + 1)
	case .E_Unary:
		x := (^E_Unary)(e)
		n := const_number(x.x, depth + 1) or_return
		#partial switch x.op {
		case .Neg: return -n, true
		case .Plus: return n, true
		case .BitNot: return f64(~js_to_int32(n)), true
		}
	case .E_Binary:
		x := (^E_Binary)(e)
		l, r: f64
		if _, chained := as(x.l, E_Binary); chained {
			r = const_number(x.r, depth + 1) or_return
			l = const_number(x.l, depth + 1) or_return
		} else {
			l = const_number(x.l, depth + 1) or_return
			r = const_number(x.r, depth + 1) or_return
		}
		#partial switch x.op {
		case .Add: return l + r, true
		case .Sub: return l - r, true
		case .Mul: return l * r, true
		case .Div: return l / r, true
		case .BitAnd: return f64(js_to_int32(l) & js_to_int32(r)), true
		case .BitOr: return f64(js_to_int32(l) | js_to_int32(r)), true
		case .BitXor: return f64(js_to_int32(l) ~ js_to_int32(r)), true
		case .Shl: return f64(i32(u32(js_to_int32(l)) << (u32(js_to_int32(r)) & 31))), true
		case .Shr: return f64(js_to_int32(l) >> (u32(js_to_int32(r)) & 31)), true
		case .UShr: return f64(u32(js_to_int32(l)) >> (u32(js_to_int32(r)) & 31)), true
		}
	}
	return 0, false
}

js_to_int32 :: proc "contextless" (f: f64) -> i32 {
	if f >= -2147483648 && f <= 2147483647 { return i32(f) }
	if f - f != 0 { return 0 }
	m := c_fmod(f < 0 ? -f_floor(-f) : f_floor(f), 4294967296.0)
	if m < 0 { m += 4294967296.0 }
	return i32(u32(m))
}
