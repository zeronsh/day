package day

import "base:runtime"
import "core:strings"

VERIFY :: #config(DAY_VERIFY, ODIN_DEBUG)

Reg_Kind :: enum u8 { Unset, Value, Empty, Box, Iter, Open_Iter, For_In, Using, Leftover, Unset_On_Error, Empty_On_Error, Unset_On_Exit, Empty_On_Exit }
Reg_Kinds :: bit_set[Reg_Kind; u16]

when VERIFY {
	Verify_Program :: struct { upvals: map[^Code][]Reg_Kinds }
} else {
	Verify_Program :: struct {}
}

@(private = "file") PLAIN :: Reg_Kinds{.Value, .Leftover, .Open_Iter}
@(private = "file") MAYBE_EMPTY :: Reg_Kinds{.Value, .Empty, .Empty_On_Error, .Empty_On_Exit, .Leftover, .Open_Iter}
@(private = "file") VERIFY_BUDGET :: 64 << 20
@(private = "file") VERIFY_WORK :: 128 << 20

@(private = "file")
Block :: struct { start, end, handler: int, reached, queued: bool, state: []Reg_Kinds }

@(private = "file")
Verifier :: struct {
	vm: ^VM,
	code: ^Code,
	inner_upvals: map[^Code][]Reg_Kinds,
	upvals: []Reg_Kinds,
	starts: []bool,
	block_at: []i32,
	blocks: [dynamic]Block,
	queued: int,
	state: []Reg_Kinds,
	handler_state: []Reg_Kinds,
	handler_live: int,
	at: int,
}

@(private = "file")
broken :: proc(v: ^Verifier, msg: string, n := -1) {
	sb := strings.builder_make()
	strings.write_string(&sb, "bytecode verifier: ")
	strings.write_string(&sb, msg)
	if n >= 0 { strings.write_string(&sb, " "); strings.write_int(&sb, n) }
	strings.write_string(&sb, " at ")
	strings.write_int(&sb, v.at)
	strings.write_string(&sb, " in ")
	strings.write_string(&sb, v.code.source.name)
	strings.write_string(&sb, "\n")
	if v.code.n_ins < 20000 { disasm_into(v.vm, v.code, &sb) }
	sys_write(STDERR, strings.to_string(sb))
	panic("bytecode verifier")
}

@(private = "file")
use :: proc(v: ^Verifier, r: int, allowed := PLAIN) {
	if r < 0 || r >= int(v.code.nregs) { broken(v, "register out of range: r", r) }
	if v.state == nil { return }
	s := v.state[r]
	if s <= allowed { return }
	switch {
	case s & {.Unset, .Unset_On_Error, .Unset_On_Exit} != {}: broken(v, "read before it is written: r", r)
	case s & {.Empty, .Empty_On_Error, .Empty_On_Exit} != {}: broken(v, "may be uninitialized: r", r)
	case .Box in s: broken(v, "a box read as a value: r", r)
	case .Box in allowed: broken(v, "a value read as a box: r", r)
	}
	broken(v, "holds the wrong kind of state: r", r)
}

@(private = "file")
use_range :: proc(v: ^Verifier, from, n: int, allowed := PLAIN) { for r in from ..< from + n { use(v, r, allowed) } }

@(private = "file")
def :: proc(v: ^Verifier, r: int, kind := Reg_Kinds{.Value}) {
	if r < 0 || r >= int(v.code.nregs) { broken(v, "register out of range: r", r) }
	if v.state == nil { return }
	v.state[r] = kind
	if r < v.handler_live { v.handler_state[r] += kind }
}

@(private = "file")
leftover :: proc(v: ^Verifier, r: int) { if v.state != nil && !(v.state[r] <= PLAIN) { def(v, r, v.state[r] & PLAIN + {.Leftover}) } }

@(private = "file") ON_ERROR :: Reg_Kinds{.Unset_On_Error, .Empty_On_Error}
@(private = "file") ON_EXIT :: Reg_Kinds{.Unset_On_Exit, .Empty_On_Exit}

@(private = "file")
hide :: proc(state: []Reg_Kinds, unset, empty: Reg_Kind) {
	for &k in state {
		if .Unset in k { k += {unset} }
		if .Empty in k { k += {empty} }
		k -= {.Unset, .Empty}
	}
}

@(private = "file")
reveal :: proc(k, hidden: Reg_Kinds) -> Reg_Kinds {
	seen := k - hidden
	if k & hidden & {.Unset_On_Error, .Unset_On_Exit} != {} { seen += {.Unset} }
	if k & hidden & {.Empty_On_Error, .Empty_On_Exit} != {} { seen += {.Empty} }
	return seen
}

@(private = "file")
forget :: proc(state: []Reg_Kinds, hidden: Reg_Kinds) { for &k in state { k -= hidden } }

@(private = "file")
use_iter :: proc(v: ^Verifier, r: int) { for i in 0 ..< 3 { use(v, r + i, {.Iter, .Open_Iter}) } }

@(private = "file")
upval :: proc(v: ^Verifier, i: int, kind: Reg_Kind) {
	if i >= len(v.upvals) { broken(v, "upvalue out of range: up", i) }
	v.upvals[i] += {kind}
	if card(v.upvals[i]) != 1 { broken(v, "upvalue used both as a box and as a value: up", i) }
}

@(private = "file")
constant :: proc(v: ^Verifier, i: int) -> Value {
	if i < 0 || i >= int(v.code.n_k) { broken(v, "constant out of range: k", i) }
	return v.code.k[i]
}

@(private = "file")
name_constant :: proc(v: ^Verifier, i: int) {
	k := constant(v, i)
	if !is_string(k) && !is_number(k) && !is_symbol(k) { broken(v, "constant is not a name: k", i) }
}

@(private = "file")
cell_constant :: proc(v: ^Verifier, i: int, kinds: bit_set[Kind; u64]) -> ^Cell {
	k := constant(v, i)
	if !is_cell(k) || as_cell(k).kind not_in kinds { broken(v, "constant of the wrong kind: k", i) }
	return as_cell(k)
}

@(private = "file")
module_constant :: proc(v: ^Verifier, i: int) {
	k := constant(v, i)
	if k != UNDEFINED && !is_kind(k, .Box) { broken(v, "constant is not a module variable: k", i) }
	name_constant(v, i + 1)
}

@(private = "file")
closure :: proc(v: ^Verifier, i: int) {
	if i < 0 || i >= len(v.code.inner) { broken(v, "function out of range", i) }
	inner := v.code.inner[i]
	kinds, known := v.inner_upvals[inner]
	if !known || len(kinds) != len(inner.upvals) { broken(v, "function was not verified", i) }
	for u, j in inner.upvals {
		if u.from_parent_reg {
			box := .Box in kinds[j]
			if kinds[j] == {} { use(v, int(u.index), MAYBE_EMPTY + {.Box}) } else { use(v, int(u.index), box ? {.Box} : PLAIN) }
		} else if kinds[j] != {} { upval(v, int(u.index), .Box in kinds[j] ? .Box : .Value) }
	}
}

@(private = "file")
clobber :: proc(v: ^Verifier, from: int) {
	if v.state == nil { return }
	for r in from ..< len(v.state) {
		v.state[r] = {.Unset}
		if r < v.handler_live { v.handler_state[r] += {.Unset} }
	}
}

@(private = "file")
at_entry :: proc(v: ^Verifier) {
	for at := 0; at < v.at; at += 1 + op_words(ins_op(v.code.ins[at])) {
		#partial switch ins_op(v.code.ins[at]) {
		case .CreateArgs, .CreateRest, .NewTarget, .NewBox:
		case: broken(v, "the entry of the call is read after code ran")
		}
	}
	if v.state == nil || ins_op(v.code.ins[v.at]) == .NewTarget { return }
	for r in 1 + int(v.code.nparams) ..< len(v.state) { if v.state[r] != {.Unset} { broken(v, "extra arguments overwritten by r", r) } }
}

@(private = "file")
eval_uses :: proc(v: ^Verifier, scope: ^Eval_Scope) {
	for e in scope.entries {
		switch e.location {
		case .None: broken(v, "eval sees a variable without a place")
		case .Register: use(v, int(i32(e.index)), e.boxed ? {.Box} : MAYBE_EMPTY)
		case .Upvalue: upval(v, int(e.index), e.boxed ? .Box : .Value)
		case .Constant: module_constant(v, int(e.index))
		}
	}
}

@(private = "file")
plain_op :: proc(op: Op) -> Op {
	#partial switch op {
	case .MovGetProp, .MovCall, .MovCallThis: return .Mov
	case .IncJLt ..= .IncLengthJLt: return .Inc
	case .MulAdd: return .Mul
	case .AddL, .AddR: return .Add
	case .SubL, .SubR: return .Sub
	case .MulL, .MulR: return .Mul
	case .DivL, .DivR: return .Div
	case .AddLK ..= .KDivR: return .AddK
	}
	return op
}

@(private = "file")
step :: proc(v: ^Verifier, at: int) {
	code := v.code
	i := code.ins[at]
	op, x, a, b, c, bc := plain_op(ins_op(i)), int(ins_x(i)), int(ins_a(i)), int(ins_b(i)), int(ins_c(i)), ins_bc(i)
	v.at = at
	#partial switch op {
	case .Nop, .LoopHint, .Debugger, .Jmp, .JIterPristine, .ReturnUndef, .GenStart:
	case .Mov:
		use(v, b, MAYBE_EMPTY)
		def(v, a, v.state == nil ? {.Value} : v.state[b])
	case .LoadK:
		if k := constant(v, bc); k == EMPTY || is_cell(k) && as_cell(k).kind != .String && as_cell(k).kind != .BigInt && as_cell(k).kind != .Symbol { broken(v, "constant is not a value: k", bc) }
		def(v, a)
	case .LoadInt:
		if x == COMPLETION {
			if bc == 1 { use(v, a - 1) }
			leftover(v, a - 1)
			def(v, a)
			if bc != NORMAL_COMPLETION { hide(v.state, .Unset_On_Exit, .Empty_On_Exit) }
		}
		def(v, a)
	case .LoadPrim: def(v, a, Value(b) == EMPTY ? {.Empty} : {.Value})
	case .ThisSloppy: use(v, 0); def(v, 0)
	case .NewTarget: at_entry(v); def(v, a)
	case .LoadCallee, .ImportMeta, .Catch, .NewObject: def(v, a)
	case .NewBox: use(v, b, MAYBE_EMPTY); def(v, a, {.Box})
	case .GetBox:
		use(v, b, {.Box})
		if x != 0 { constant(v, c) }
		def(v, a, {.Value})
	case .SetBox:
		use(v, a, {.Box})
		use(v, b, MAYBE_EMPTY)
	case .GetUp: upval(v, b, .Box); def(v, a)
	case .SetUp: upval(v, a, .Box); use(v, b)
	case .GetUpVal: upval(v, b, .Value); def(v, a)
	case .CheckTDZ:
		use(v, a, MAYBE_EMPTY)
		if v.state != nil { v.state[a] -= {.Empty, .Empty_On_Error, .Empty_On_Exit} }
	case .GetGlobal: name_constant(v, bc); def(v, a)
	case .SetGlobal: name_constant(v, bc); use(v, a)
	case .DelGlobal: name_constant(v, bc); def(v, a)
	case .DeclGlobals: cell_constant(v, bc, {.Internal})
	case .GetMod: module_constant(v, bc); def(v, a)
	case .SetMod: module_constant(v, bc); use(v, a)
	case .Add ..= .UShr, .Lt ..= .In: use(v, b); use(v, c); def(v, a)
	case .AddI ..= .UShrI, .GetElemI: use(v, b); def(v, a)
	case .AddK ..= .KDiv: use(v, b); constant(v, c); def(v, a)
	case .Neg ..= .ToStr, .ToObject, .SuperCtor, .Await: use(v, b); def(v, a)
	case .Concat, .NewArray: use_range(v, b, c, op == .NewArray ? MAYBE_EMPTY : PLAIN); def(v, a)
	case .JTrue ..= .JNotUndef, .JTypeof, .JNTypeof, .JLtI ..= .JSNeI: use(v, a)
	case .JLt ..= .JSNe: use(v, a); use(v, b)
	case .JLtK ..= .JSNeK: use(v, a); constant(v, b)
	case .Switch: use(v, a); cell_constant(v, bc, {.Internal})
	case .GetProp, .GetLength:
		if op == .GetProp { name_constant(v, c) }
		use(v, b)
		def(v, a)
	case .SetProp, .DefField: name_constant(v, c); use(v, a); use(v, b)
	case .GetElem:
		use(v, b)
		use(v, c)
		if x & ELEM_KEEPS_KEY != 0 {
			def(v, a + 1, {.Leftover})
		}
		def(v, a)
	case .SetElem:
		use(v, a); use(v, b); use(v, c)
		if x & ELEM_KEPT_KEY != 0 { use(v, c + 1) }
	case .SetElemI: use(v, a); use(v, c)
	case .DelProp: name_constant(v, c); use(v, b); def(v, a)
	case .DelElem, .InPriv: use(v, b); use(v, c); def(v, a)
	case .GetPriv: use(v, b); use(v, c); def(v, a)
	case .SetPriv, .DefPriv, .DefElem, .DefMethod: use(v, a); use(v, b); use(v, c)
	case .GetSuper:
		if x & SUPER_TAKE_BASE == 0 {
			use(v, b); use(v, c)
			if x & SUPER_FIXED_BASE != 0 { use(v, b + 1, MAYBE_EMPTY); def(v, b) }
		}
		def(v, a, x & SUPER_TAKE_BASE != 0 ? {.Value, .Empty} : {.Value})
	case .SetSuper:
		use(v, a); use(v, b); use(v, c)
		if x & SUPER_FIXED_BASE != 0 { use(v, a + 1, MAYBE_EMPTY) }
	case .SetProto, .SetFnName, .SetHome, .ArraySpread: use(v, a); use(v, b)
	case .CopyProps: use(v, a); use(v, b); def(v, a)
	case .RestProps: use(v, b); use_range(v, a + 1, c); def(v, a)
	case .NewPrivName: name_constant(v, bc); def(v, a)
	case .NewObjectLit:
		t := (^Object_Template)(cell_constant(v, c, {.Internal}))
		use_range(v, b, int(t.n))
		def(v, a)
	case .NewArrayK:
		if b + c > int(code.n_k) { broken(v, "constant out of range: k", b + c) }
		def(v, a)
	case .ArrayPush: use(v, a); use_range(v, b, c, MAYBE_EMPTY)
	case .NewRegExp, .TemplateObj: constant(v, bc); def(v, a)
	case .Closure: closure(v, bc); def(v, a)
	case .NewClass:
		use(v, b, MAYBE_EMPTY)
		if x & 1 != 0 { use(v, a) }
		closure(v, c)
		def(v, a)
		def(v, a + 1)
	case .CreateArgs:
		at_entry(v)
		if Args_Kind(x) == .Mapped { for r in 1 ..= int(code.nparams) { use(v, r); def(v, r, {.Box}) } }
		def(v, a)
	case .CreateRest:
		if x != 0 { use(v, c) } else { at_entry(v) }
		def(v, a)
	case .Call, .CallThis, .CallSpread, .New, .NewSpread, .SuperCall, .SuperCallSpread, .CallEval:
		spread := op == .CallSpread || op == .NewSpread || op == .SuperCallSpread || op == .CallEval && x & 1 != 0
		use(v, b)
		if op == .CallThis || op == .CallSpread || op == .SuperCall || op == .SuperCallSpread || op == .CallEval && x & 2 != 0 { use(v, b + THIS_SLOT) }
		use_range(v, b + FRAME_SLOTS, spread ? 1 : c)
		if op == .CallEval { eval_uses(v, (^Eval_Scope)(cell_constant(v, ins_bc(code.ins[at + 1]), {.Internal}))) }
		clobber(v, b)
		if op == .New || op == .NewSpread || op == .SuperCall || op == .SuperCallSpread { def(v, b + THIS_SLOT) }
		def(v, a)
	case .SuperForward:
		at_entry(v)
		def(v, a)
		def(v, a + THIS_SLOT)
	case .NewResult: use(v, a); use(v, b + THIS_SLOT); def(v, a)
	case .CtorReturn: use(v, a); use(v, b, MAYBE_EMPTY)
	case .Return, .Throw, .GenReturn: use(v, a)
	case .GetIter: use(v, b); for r in a ..< a + 3 { def(v, r, x == 0 ? {.Iter} : {.Open_Iter}) }
	case .IterNext:
		use_iter(v, b)
		def(v, a)
	case .IterClose: use_iter(v, a)
	case .IterRest: use_iter(v, b); def(v, a)
	case .ForInPrep: use(v, b); def(v, a, {.For_In})
	case .ForInNext: use(v, b, {.For_In})
	case .ThrowErr: name_constant(v, bc)
	case .Check: use(v, a, Check_Kind(x) == .Unbound_This ? MAYBE_EMPTY : PLAIN)
	case .Yield:
		use(v, b)
		if x != 0 { use(v, c); use(v, c + 1); def(v, a + 1) }
		def(v, a)
	case .JNoDyn: name_constant(v, b); use(v, a)
	case .GetDyn: name_constant(v, c); use(v, b); def(v, a)
	case .SetDyn: name_constant(v, c); use(v, a); use(v, b)
	case .ImportCall: use(v, b); use(v, c); def(v, a)
	case .UsingOpen: for r in a ..< a + 3 { def(v, r, {.Using}) }
	case .UsingAdd: use(v, a, {.Using}); use(v, b)
	case .UsingFail:
		use(v, a, {.Using})
		use(v, b)
		leftover(v, a + 3)
		leftover(v, a + 4)
		hide(v.state, .Unset_On_Error, .Empty_On_Error)
	case .UsingStep: for r in a ..< a + 3 { use(v, r, {.Using}) }
	case: broken(v, "unexpected instruction")
	}
}

@(private = "file")
offset_of :: proc(i: Ins) -> (offset: int, jumps, falls: bool) {
	op := plain_op(ins_op(i))
	#partial switch op {
	case .Jmp: return ins_bc(i), true, false
	case .JTrue ..= .JNotUndef, .JIterPristine: return ins_bc(i), true, true
	case .JLt ..= .JNTypeof, .JNoDyn, .ForInNext, .UsingStep: return ins_sc(i), true, true
	case .IterNext, .Yield: return ins_sc(i), ins_x(i) == 0, true
	case .Return, .ReturnUndef, .CtorReturn, .GenReturn, .Throw, .ThrowErr: return 0, false, false
	}
	return 0, false, true
}

@(private = "file")
handler_of :: proc(v: ^Verifier, at: int) -> int {
	for h, j in v.code.handlers { if at >= int(h.start) && at < int(h.end) { return j } }
	return -1
}

@(private = "file")
target :: proc(v: ^Verifier, to: int) -> int {
	if to < 0 || to >= int(v.code.n_ins) || !v.starts[to] { broken(v, "jump into nowhere:", to) }
	return to
}

@(private = "file")
arrive :: proc(v: ^Verifier, to: int, from: []Reg_Kinds, live := max(int)) {
	j := int(v.block_at[to])
	b := &v.blocks[j]
	grown := !b.reached
	for k, r in from {
		k := live == max(int) ? k : r < live ? reveal(k, ON_ERROR + ON_EXIT) : {.Unset}
		if k <= b.state[r] { continue }
		b.state[r] += k
		grown = true
	}
	b.reached = true
	if grown && !b.queued { b.queued = true; v.queued += 1 }
}

verify_code :: proc(g: ^Gen, code: ^Code) {
	when VERIFY {
		arena: runtime.Arena
		_ = runtime.arena_init(&arena, 4096, runtime.heap_allocator())
		defer runtime.arena_destroy(&arena)
		context.allocator = runtime.arena_allocator(&arena)
		g.r.verify.upvals.allocator = g.r.keep
		n := int(code.n_ins)
		v := Verifier{vm = g.vm, code = code, inner_upvals = g.r.verify.upvals}
		v.upvals = make([]Reg_Kinds, len(code.upvals), g.r.keep)
		v.starts = make([]bool, n)
		v.block_at = make([]i32, n)
		for f in g.built {
			inside := false
			for c in code.inner { if c == f { inside = true } }
			if !inside && len(f.upvals) != 0 { broken(&v, "a module function captures registers") }
		}
		if 1 + int(code.nparams) > int(code.nregs) { broken(&v, "parameters out of range") }
		last := 0
		for at := 0; at < n; at += 1 + op_words(ins_op(code.ins[at])) { v.starts[at] = true; last = at }
		v.at = last
		if last + 1 + op_words(ins_op(code.ins[last])) != n { broken(&v, "the last instruction is cut off") }
		if _, _, falls := offset_of(code.ins[last]); falls { broken(&v, "the last instruction falls off the end") }
		leads := make([]bool, n + 1)
		leads[0] = true
		for at := 0; at < n; {
			i := code.ins[at]
			v.at = at
			next := at + 1 + op_words(ins_op(i))
			offset, jumps, falls := offset_of(i)
			if jumps { leads[target(&v, next + offset)] = true }
			if ins_op(i) == .Switch {
				t := (^Jump_Table)(cell_constant(&v, ins_bc(i), {.Internal}))
				for j in 0 ..< int(t.n) { leads[target(&v, next + int(t.off[j]))] = true }
			}
			if jumps || !falls { leads[next] = true }
			at = next
		}
		for h in code.handlers {
			if h.start >= h.end || int(h.end) > n || !v.starts[h.start] || (int(h.end) < n && !v.starts[h.end]) { broken(&v, "handler range is not on instructions:", int(h.start)) }
			if h.live > code.nregs { broken(&v, "handler keeps registers out of range:", int(h.live)) }
			leads[h.start], leads[h.end], leads[target(&v, int(h.target))] = true, true, true
		}
		for at := 0; at < n; at += 1 {
			if !v.starts[at] { continue }
			if leads[at] { append(&v.blocks, Block{start = at, handler = handler_of(&v, at)}) }
			v.block_at[at] = i32(len(v.blocks) - 1)
			v.blocks[len(v.blocks) - 1].end = at + 1 + op_words(ins_op(code.ins[at]))
		}
		nregs := int(code.nregs)
		given_up := len(v.blocks) * nregs > VERIFY_BUDGET
		if !given_up {
			states := make([]Reg_Kinds, len(v.blocks) * nregs)
			for &b, j in v.blocks { b.state = states[j * nregs:][:nregs] }
			entry := make([]Reg_Kinds, nregs)
			for &k, r in entry { k = r <= int(code.nparams) ? {.Value} : {.Unset} }
			if .Derived in code.cflags { entry[0] = {.Empty} }
			current := make([]Reg_Kinds, nregs)
			v.handler_state = make([]Reg_Kinds, nregs)
			arrive(&v, 0, entry)
			for spent, next := 0, 0; v.queued != 0; next = next + 1 < len(v.blocks) ? next + 1 : 0 {
				b := &v.blocks[next]
				if !b.queued { continue }
				b.queued = false
				v.queued -= 1
				spent += nregs
				if spent > VERIFY_WORK { given_up = true; break }
				copy(current, b.state)
				v.state = current
				v.handler_live = 0
				if b.handler >= 0 { v.handler_live = int(code.handlers[b.handler].live); copy(v.handler_state, current) }
				at := b.start
				i: Ins
				for at < b.end {
					i = code.ins[at]
					step(&v, at)
					at += 1 + op_words(ins_op(i))
				}
				if b.handler >= 0 { arrive(&v, int(code.handlers[b.handler].target), v.handler_state, v.handler_live) }
				offset, jumps, falls := offset_of(i)
				if ins_op(i) == .Switch {
					t := (^Jump_Table)(as_cell(code.k[ins_bc(i)]))
					for j in 0 ..< int(t.n) { arrive(&v, at + int(t.off[j]), current) }
				}
				if jumps {
					op := ins_op(i)
					if op == .UsingStep || op == .ForInNext {
						to := int(op == .UsingStep ? ins_b(i) : ins_a(i))
						kept := v.state[to]
						v.handler_live = 0
						def(&v, to)
						arrive(&v, at + offset, current)
						current[to] = kept
					} else if op == .JSEqI && ins_x(i) == COMPLETION {
						copy(entry, current)
						forget(entry, ON_EXIT)
						arrive(&v, at + offset, entry)
						for &k in current { k = reveal(k, ON_EXIT) }
					} else { arrive(&v, at + offset, current) }
				}
				if ins_op(i) == .UsingStep { forget(current, ON_ERROR) }
				if falls { arrive(&v, at, current) }
			}
		}
		if given_up {
			v.state, v.handler_live = nil, 0
			for at := 0; at < n; at += 1 + op_words(ins_op(code.ins[at])) { step(&v, at) }
		}
		g.r.verify.upvals[code] = v.upvals
	}
}

@(private = "file")
upval_kinds :: proc(v: ^Verifier) {
	code := v.code
	for at := 0; at < int(code.n_ins); at += 1 + op_words(ins_op(code.ins[at])) {
		i := code.ins[at]
		v.at = at
		#partial switch ins_op(i) {
		case .GetUp: upval(v, int(ins_b(i)), .Box)
		case .SetUp: upval(v, int(ins_a(i)), .Box)
		case .GetUpVal: upval(v, int(ins_b(i)), .Value)
		case .CallEval: for e in (^Eval_Scope)(as_cell(code.k[ins_bc(code.ins[at + 1])])).entries { if e.location == .Upvalue { upval(v, int(e.index), e.boxed ? .Box : .Value) } }
		}
	}
	for c in code.inner {
		inner := Verifier{vm = v.vm, code = c, upvals = make([]Reg_Kinds, len(c.upvals))}
		upval_kinds(&inner)
		for u, j in c.upvals { if !u.from_parent_reg && inner.upvals[j] != {} { upval(v, int(u.index), .Box in inner.upvals[j] ? .Box : .Value) } }
	}
}

verify_eval :: proc(vm: ^VM, code: ^Code, scope: ^Eval_Scope) {
	when VERIFY {
		v := Verifier{vm = vm, code = code, upvals = make([]Reg_Kinds, len(code.upvals))}
		upval_kinds(&v)
		for u, i in code.upvals {
			if u.from_parent_reg || int(u.index) >= len(scope.entries) { broken(&v, "eval captures a variable that does not exist: up", i) }
			if v.upvals[i] != {} && (.Box in v.upvals[i]) != scope.entries[u.index].boxed { broken(&v, "eval disagrees about a box: up", i) }
		}
	}
}
