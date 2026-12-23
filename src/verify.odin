package day

import "core:strings"

VERIFY :: #config(DAY_VERIFY, ODIN_DEBUG)

@(private = "file") Held :: distinct u16
@(private = "file") NOTHING :: Held(0)
@(private = "file") VALUE :: Held(1)
@(private = "file") MAYBE :: Held(2)
@(private = "file") STRING :: Held(3)
@(private = "file") FRESH_ARRAY :: Held(4)
@(private = "file") BOX :: Held(5)
@(private = "file") ITERATOR :: Held(6)
@(private = "file") ITERATOR_REST :: Held(7)
@(private = "file") KEYS :: Held(8)
@(private = "file") USING :: Held(9)
@(private = "file") USING_REST :: Held(10)
@(private = "file") CONSTRUCTED :: Held(11)
@(private = "file") ARGUMENTS :: Held(12)
@(private = "file") STRING_OR_INT :: Held(13)
@(private = "file") KEPT :: Held(16)

@(private = "file") AT_ENTRY, STARTED, CAUGHT, PSEUDO :: 0, 1, 2, 3
@(private = "file") VERIFY_WORK :: 1 << 28
@(private = "file") NO_BLOCK :: i32(-1)

@(private = "file")
Block :: struct { start, handler: i32, reached, queued: bool, state: [^]Held }

@(private = "file")
Verifier :: struct {
	vm: ^VM,
	code: ^Code,
	block_at: []i32,
	blocks: []Block,
	state, thrown: [^]Held,
	nregs, live, at, queued, kept_to: int,
	keeps, failed: bool,
	why: string,
}

@(private = "file")
broken :: #force_inline proc "contextless" (v: ^Verifier, why: string) {
	when VERIFY { if !v.failed { v.why = why } }
	v.failed = true
}

@(private = "file")
merge :: #force_no_inline proc "contextless" (a, b: Held) -> Held {
	if a == b { return a }
	if max(a, b) > FRESH_ARRAY || min(a, b) == NOTHING { return NOTHING }
	return a == MAYBE || b == MAYBE ? MAYBE : VALUE
}

@(private = "file")
def :: #force_no_inline proc "contextless" (v: ^Verifier, r: int, h := VALUE) {
	if uint(r - 1) >= uint(v.nregs - 1) { broken(v, "register out of range"); return }
	if r <= v.kept_to { broken(v, "a kept argument is overwritten"); return }
	v.state[r] = h
	if r < v.live { v.thrown[r] = merge(v.thrown[r], h) }
	if v.keeps { for &k, j in v.state[:v.nregs] { if k == KEPT + Held(r) { k = NOTHING; if j < v.live { v.thrown[j] = NOTHING } } } }
}

@(private = "file")
expect :: #force_no_inline proc "contextless" (v: ^Verifier, r: int, h: Held) {
	if uint(r) >= uint(v.nregs) { broken(v, "register out of range") } else if v.state[r] != h { broken(v, "a register holds the wrong kind of state") }
}

@(private = "file")
use :: #force_no_inline proc "contextless" (v: ^Verifier, r: int, empty := false) {
	if uint(r) >= uint(v.nregs) { broken(v, "register out of range"); return }
	switch v.state[r] {
	case VALUE, STRING:
	case FRESH_ARRAY: def(v, r)
	case MAYBE: if !empty { broken(v, "a register may be uninitialized") }
	case NOTHING: broken(v, "a register is read before it is written")
	case: broken(v, "a register read as a value holds something else")
	}
}

@(private = "file")
use_range :: #force_no_inline proc "contextless" (v: ^Verifier, from, n: int, empty := false) { for r in from ..< from + n { use(v, r, empty) } }

@(private = "file")
triple :: #force_no_inline proc "contextless" (v: ^Verifier, r: int, head: Held) { for j in 0 ..< 3 { expect(v, r + j, head + Held(min(j, 1))) } }

@(private = "file")
def_triple :: #force_no_inline proc "contextless" (v: ^Verifier, r: int, head: Held) { for j in 0 ..< 3 { def(v, r + j, head + Held(min(j, 1))) } }

@(private = "file")
upvalue :: #force_no_inline proc "contextless" (v: ^Verifier, i: int, boxed: bool) {
	if i >= len(v.code.upvals) || v.code.upvals[i].boxed != boxed { broken(v, "wrong upvalue") }
}

@(private = "file")
constant :: #force_no_inline proc "contextless" (v: ^Verifier, i: int, allowed: bit_set[Constant; u32]) -> Value {
	if uint(i) >= uint(v.code.n_k) { broken(v, "constant out of range"); return EMPTY }
	if constant_kind(v.code, i) not_in allowed { broken(v, "constant of the wrong kind") }
	return v.code.k[i]
}

@(private = "file") VALUES :: bit_set[Constant; u32]{.Primitive, .Int, .Double, .Atom, .String, .BigInt}
@(private = "file") STRINGS :: bit_set[Constant; u32]{.Atom, .String}

@(private = "file")
closure :: proc "contextless" (v: ^Verifier, i: int) {
	if uint(i) >= uint(len(v.code.inner)) { broken(v, "function out of range"); return }
	for u in v.code.inner[i].upvals {
		if !u.from_parent_reg { upvalue(v, int(u.index), u.boxed) } else if u.boxed { expect(v, int(u.index), BOX) } else { use(v, int(u.index)) }
	}
}

@(private = "file")
constructed :: proc "contextless" (v: ^Verifier, next, a, b: int) {
	def(v, b + THIS_SLOT, CONSTRUCTED)
	if v.code.ins[next] != mk_ins(.NewResult, a, b) { broken(v, "the result of a constructor is not used at once") }
}

@(private = "file")
arguments_intact :: proc "contextless" (v: ^Verifier) {
	if v.state[v.nregs + AT_ENTRY] == NOTHING { broken(v, "the arguments are read after code ran") }
	use_range(v, 1, int(v.code.nparams))
	for r in 1 + int(v.code.nparams) ..< v.nregs { if v.state[r] != NOTHING { broken(v, "extra arguments were overwritten") } }
}

@(private = "file")
eval_sees :: proc "contextless" (v: ^Verifier, scope: ^Eval_Scope) {
	sound := scope.this >= 0 && (scope.arguments >= 0 ? scope.callee >= 0 && (scope.new_target >= 0 || .Field_Init in scope.modes) : .Super_Call not_in scope.modes)
	for e in scope.envs { sound &&= (e.kind == .With || e.kind == .Eval_Vars) == (e.object >= 0) }
	for p in scope.privates { sound &&= p.bindings[0] >= 0 }
	if !sound { broken(v, "eval lacks a variable it needs") }
	for e in scope.entries {
		at := int(e.index)
		switch e.location {
		case .None: broken(v, "eval sees a variable without a place")
		case .Register: if e.boxed { expect(v, at, BOX) } else { use(v, at, e.early) }
		case .Upvalue: upvalue(v, at, e.boxed)
		case .Constant: constant(v, at, {.Module}); if !e.boxed { broken(v, "eval sees a variable without its box") }
		}
	}
}

plain_op :: proc "contextless" (op: Op) -> Op {
	#partial switch op {
	case .MovGetProp ..= .MovCallThis: return .Mov
	case .IncJLt ..= .IncLengthJLt: return .Inc
	case .MulAdd: return .Mul
	}
	return op
}

@(private = "file")
operand :: proc "contextless" (v: ^Verifier, o: Operand, op: Op, x, n: int) {
	#partial switch o {
	case .In: use(v, n)
	case .Maybe: use(v, n, true)
	case .Boxed: expect(v, n, BOX)
	case .Const: constant(v, n, VALUES)
	case .Number: constant(v, n, op == .ScaleK ? {.Double} : {.Int, .Double})
	case .Name: constant(v, n, {.Atom})
	case .Text: constant(v, n, {.Atom, .String})
	case .Label: if x & TDZ_NAMED != 0 || op == .CheckTDZ { constant(v, n, VALUES) }
	case .Pair: constant(v, n, {.Module}); constant(v, n + 1, {.Module_Name})
	case .Up_Box: upvalue(v, n, true)
	case .Up_Value: upvalue(v, n, false)
	}
}

@(private = "file")
step :: proc "contextless" (v: ^Verifier, at: int) {
	code := v.code
	i := code.ins[at]
	op, x, a, b, c := plain_op(ins_op(i)), int(ins_x(i)), int(ins_a(i)), int(ins_b(i)), int(ins_c(i))
	v.at = at
	o := operands[op]
	operand(v, o.a, op, x, a)
	if o.wide { b = ins_bc(i); operand(v, o.b, op, x, b) } else { operand(v, o.b, op, x, b); operand(v, o.c, op, x, c) }
	result := VALUE
	pseudo := v.state[v.nregs:]
	entry, caught := pseudo[AT_ENTRY], pseudo[CAUGHT]
	if op != .LoadPrim && op != .NewBox { pseudo[CAUGHT] = NOTHING }
	generator, async := .Generator in code.cflags, .Async in code.cflags
	#partial switch op {
	case .Nop, .Jmp, .JIterPristine:
	case .Mov: if b < v.nregs { def(v, a, v.state[b]) }
	case .LoadPrim:
		switch Value(b) {
		case UNDEFINED, NULL, TRUE, FALSE: def(v, a)
		case EMPTY: def(v, a, MAYBE)
		case: broken(v, "not a primitive")
		}
	case .ThisSloppy: use(v, 0)
	case .NewBox: def(v, a, BOX)
	case .GetBox, .GetUp: def(v, a, x & MAY_BE_EMPTY != 0 ? MAYBE : VALUE)
	case .CheckTDZ: use(v, a, true); def(v, a)
	case .NewTarget: if entry == NOTHING { broken(v, "new.target is read after code ran") }
	case .Concat: for r in b ..< b + c { if uint(r) >= uint(v.nregs) || v.state[r] != STRING_OR_INT { expect(v, r, STRING) } }; result = STRING
	case .ToStr: result = STRING_OR_INT
	case .PostStep: if a == c { broken(v, "both values of a step in one register") } else { def(v, a); def(v, c); if x != 1 && x != 255 { broken(v, "not a step") } }
	case .LoadK: if !v.failed && constant_kind(code, b) in STRINGS { result = STRING }
	case .NewArray: use_range(v, b, c, true); def(v, a, FRESH_ARRAY)
	case .NewArrayK:
		for j in b ..< b + c { constant(v, j, VALUES + {.Hole}) }
		def(v, a, FRESH_ARRAY)
	case .ArrayPush: expect(v, a, FRESH_ARRAY); use_range(v, b, c, true)
	case .ArraySpread: expect(v, a, FRESH_ARRAY)
	case .Switch:
		table := (^Jump_Table)(uintptr(constant(v, b, {.Jump_Table})))
		if x > 1 || !v.failed && x == 1 && table.n <= 0 { broken(v, "not a table of texts") }
	case .DeclGlobals: constant(v, b, {.Globals})
	case .NewRegExp: constant(v, b, {.RegExp})
	case .TemplateObj:
		if t := (^Template_Site)(uintptr(constant(v, b, {.Template_Site}))); !v.failed { for j in 0 ..< 2 * int(t.n) { constant(v, int(t.first) + j, {.Primitive, .Atom, .String}) } }
	case .NewObjectLit: if t := (^Object_Template)(uintptr(constant(v, c, {.Object_Template}))); !v.failed { use_range(v, b, int(t.n)) }
	case .NewObject: if b > OBJECT_CAP_HINT { broken(v, "object too large") }
	case .GetElem:
		if x & ELEM_KEEPS_KEY != 0 {
			def(v, a)
			v.keeps = true
			if a != c { def(v, a + 1, KEPT + Held(c)) } else { def(v, a + 1, NOTHING) }
		}
	case .SetElem: if x & ELEM_KEPT_KEY != 0 { expect(v, c + 1, KEPT + Held(b)) }
	case .GetSuper:
		if x & SUPER_TAKE_BASE != 0 { result = MAYBE } else {
			use(v, b); use(v, c)
			if x & SUPER_FIXED_BASE != 0 { use(v, b + 1, true); def(v, b) }
		}
		def(v, a, result)
	case .SetSuper: if x & SUPER_FIXED_BASE != 0 { use(v, a + 1, true) }
	case .SetFnName: if x > int(max(Method_Kind)) { broken(v, "unknown kind of method") }
	case .CopyProps: def(v, a)
	case .RestProps: use_range(v, a + 1, c)
	case .Closure: closure(v, b)
	case .NewClass:
		if x & 1 != 0 { use(v, a) }
		closure(v, c)
		def(v, a)
		def(v, a + 1)
	case .CreateArgs:
		#partial switch Args_Kind(x) {
		case .Count: if entry == NOTHING { broken(v, "the arguments are counted after code ran") }
		case .Keep:
			arguments_intact(v)
			if generator || async { broken(v, "a function that is resumed keeps no arguments") }
			result = ARGUMENTS
		case .Pass:
			expect(v, b, ARGUMENTS)
			use(v, a - FRAME_SLOTS - 1)
			call := at + 1 < int(code.n_ins) ? code.ins[at + 1] : 0
			if plain_op(ins_op(call)) != .CallThis || int(ins_b(call)) != a - FRAME_SLOTS - 1 || ins_c(call) != 2 { broken(v, "the arguments are passed on without a call") }
		case: arguments_intact(v)
		}
		if Args_Kind(x) == .Mapped { for r in 1 ..= int(code.nparams) { def(v, r, BOX) } }
	case .CreateRest: if x != 0 { use(v, c) } else { arguments_intact(v) }
	case .SuperForward:
		arguments_intact(v)
		if .Derived not_in code.cflags { broken(v, "not a derived constructor") }
		def(v, a)
		constructed(v, at + 1, a, a)
	case .Call, .CallThis, .CallSpread, .New, .NewSpread, .SuperCall, .SuperCallSpread, .CallEval:
		spread := op == .CallSpread || op == .NewSpread || op == .SuperCallSpread || op == .CallEval && x & 1 != 0
		use(v, b)
		if op == .CallThis || op == .CallSpread || op == .SuperCall || op == .SuperCallSpread || op == .CallEval && x & 2 != 0 { use(v, b + THIS_SLOT) }
		if spread { expect(v, b + FRAME_SLOTS, FRESH_ARRAY) } else { use_range(v, b + FRAME_SLOTS, c) }
		if op == .CallEval { if s := (^Eval_Scope)(uintptr(constant(v, ins_bc(code.ins[at + 1]), {.Eval_Scope}))); !v.failed { eval_sees(v, s) } }
		if b <= v.kept_to || b + THIS_SLOT >= v.nregs { broken(v, "the frame of a call is out of range"); return }
		for r in b ..< v.nregs { v.state[r] = NOTHING; if r < v.live { v.thrown[r] = NOTHING } }
		if v.keeps { for r in 0 ..< b { if v.state[r] >= KEPT + Held(b) { def(v, r, NOTHING) } } }
		def(v, a)
		if op == .New || op == .NewSpread || op == .SuperCall || op == .SuperCallSpread { constructed(v, at + 2, a, b) }
	case .NewResult: expect(v, b + THIS_SLOT, CONSTRUCTED); def(v, a); if a != b + THIS_SLOT { def(v, b + THIS_SLOT, NOTHING) }
	case .Return, .ReturnUndef, .CtorReturn: if generator || async || op != .CtorReturn && .Derived in code.cflags { broken(v, "this kind of function does not return so") }
	case .GetIter: if x != 0 { for r in a ..< a + 3 { def(v, r) } } else { def_triple(v, a, ITERATOR) }
	case .IterNext: triple(v, b, ITERATOR); def(v, a)
	case .IterClose: if a < v.nregs && v.state[a] == ITERATOR { triple(v, a, ITERATOR) } else { use_range(v, a, 3) }
	case .IterRest: triple(v, b, ITERATOR)
	case .ForInPrep: def(v, a, KEYS)
	case .ForInNext: expect(v, b, KEYS)
	case .ThrowErr: if a > int(max(Error_Kind)) { broken(v, "unknown kind of error") }
	case .Check: use(v, a, Check_Kind(x) == .Unbound_This)
	case .Catch: if caught == NOTHING { broken(v, "nothing was thrown") }
	case .GenStart:
		if !generator && !async || pseudo[STARTED] != NOTHING { broken(v, "not a generator") }
		pseudo[STARTED] = VALUE
	case .Yield:
		if x != 0 { use(v, c); use(v, c + 1); def(v, a + 1) }
		if !generator || pseudo[STARTED] == NOTHING { broken(v, "not a running generator") }
	case .Await, .GenReturn: if op == .Await && !async || pseudo[STARTED] == NOTHING { broken(v, "not a running generator or async function") }
	case .UsingOpen: def_triple(v, a, USING)
	case .UsingAdd, .UsingFail, .UsingStep: triple(v, a, USING)
	case: if o == {} { broken(v, "unexpected instruction") }
	}
	if op != .CreateArgs && op != .CreateRest && op != .NewTarget { pseudo[AT_ENTRY] = NOTHING }
	if o.a == .Out || op == .Concat { def(v, a, result) }
}

@(private = "file")
offset_of :: proc "contextless" (i: Ins) -> (offset: int, jumps, falls: bool) {
	#partial switch plain_op(ins_op(i)) {
	case .Jmp: return ins_bc(i), true, false
	case .IterNext, .Yield: return ins_sc(i), ins_x(i) == 0, true
	case .Return, .ReturnUndef, .CtorReturn, .GenReturn, .Throw, .ThrowErr: return 0, false, false
	}
	o := operands[ins_op(i)]
	if o.wide { return ins_bc(i), o.b == .Jump, true }
	return ins_sc(i), o.c == .Jump, true
}

@(private = "file")
lead :: proc "contextless" (v: ^Verifier, to: int) {
	if uint(to) >= uint(v.code.n_ins) || v.block_at[to] == NO_BLOCK { broken(v, "jump into nowhere") } else { v.block_at[to] = 1 }
}

@(private = "file")
arrive :: proc "contextless" (v: ^Verifier, to: int, from: [^]Held, live := max(int)) {
	b := &v.blocks[v.block_at[to]]
	changed := !b.reached
	for r in 0 ..< v.nregs + PSEUDO {
		k := from[r]
		if live != max(int) { if r >= live && r != v.nregs + STARTED { k = r == v.nregs + CAUGHT ? VALUE : NOTHING } }
		if b.reached { k = merge(b.state[r], k) }
		changed ||= k != b.state[r]
		b.state[r] = k
	}
	b.reached = true
	if changed && !b.queued { b.queued = true; v.queued += 1 }
}

@(private = "file")
verify_flow :: proc(v: ^Verifier) {
	code := v.code
	n := int(code.n_ins)
	v.nregs = int(code.nregs)
	v.block_at = make([]i32, n + 1)
	if 1 + int(code.nparams) > v.nregs || v.nregs > MAX_REGS { broken(v, "parameters out of range"); return }
	if .Derived in code.cflags && .Class_Ctor not_in code.cflags { broken(v, "a derived constructor of no class"); return }
	for &b in v.block_at { b = NO_BLOCK }
	last := -1
	for at := 0; at < n; at += 1 + op_words(ins_op(code.ins[at])) { v.block_at[at], last = 0, at }
	if last < 0 || last + 1 + op_words(ins_op(code.ins[last])) != n { broken(v, "the last instruction is cut off"); return }
	if _, _, falls := offset_of(code.ins[last]); falls { broken(v, "the last instruction falls off the end"); return }
	v.block_at[n] = 0
	lead(v, 0)
	for at := 0; at < n && !v.failed; {
		i := code.ins[at]
		v.at = at
		next := at + 1 + op_words(ins_op(i))
		offset, jumps, falls := offset_of(i)
		if jumps { lead(v, next + offset) }
		if ins_op(i) == .Switch {
			if t := (^Jump_Table)(uintptr(constant(v, ins_bc(i), {.Jump_Table}))); !v.failed { for j in 0 ..< int(t.n) { lead(v, next + int(t.off[j])) } }
		}
		if jumps || !falls || ins_op(i) == .Switch { v.block_at[next] = 1 }
		if plain := plain_op(ins_op(i)); plain != ins_op(i) && fused_op(code.ins[:n], at, plain) != ins_op(i) { broken(v, "instructions fused in the wrong place") }
		if ins_op(i) == .CreateArgs && Args_Kind(ins_x(i)) == .Keep { v.kept_to = int(code.nparams) + KEPT_ROOM }
		at = next
	}
	if v.kept_to >= v.nregs { broken(v, "no room for the kept arguments"); return }
	for h in code.handlers {
		if h.start >= h.end || int(h.end) > n || h.live > code.nregs { broken(v, "handler out of range"); return }
		lead(v, int(h.start)); lead(v, int(h.target))
		if int(h.end) < n { lead(v, int(h.end)) }
	}
	if v.failed { return }
	count := 0
	for b in v.block_at[:n] { if b == 1 { count += 1 } }
	width := v.nregs + PSEUDO
	if count * width > VERIFY_WORK / 8 { broken(v, "too large to verify"); return }
	v.blocks = make([]Block, count)
	states := make([]Held, (count + 2) * width)
	if v.blocks == nil || states == nil { broken(v, "out of memory"); return }
	count = 0
	for &b, at in v.block_at[:n] {
		if b != 1 { continue }
		b = i32(count)
		v.blocks[count] = {start = i32(at), handler = -1, state = raw_data(states)[count * width:]}
		#reverse for h, j in code.handlers { if at >= int(h.start) && at < int(h.end) { v.blocks[count].handler = i32(j) } }
		count += 1
	}
	v.state, v.thrown = raw_data(states)[count * width:], raw_data(states)[(count + 1) * width:]
	for r in 0 ..= int(code.nparams) { v.state[r] = VALUE }
	if .Derived in code.cflags { v.state[0] = MAYBE }
	v.state[v.nregs + AT_ENTRY] = VALUE
	arrive(v, 0, v.state)
	for spent, next := 0, 0; v.queued != 0; next = next + 1 < count ? next + 1 : 0 {
		b := &v.blocks[next]
		if !b.queued { continue }
		b.queued = false
		v.queued -= 1
		spent += width
		if spent > VERIFY_WORK { broken(v, "too complex to verify") }
		copy(v.state[:width], b.state[:width])
		v.live = 0
		if b.handler >= 0 { v.live = int(code.handlers[b.handler].live); copy(v.thrown[:width], b.state[:width]) }
		at, end := int(b.start), next + 1 < count ? int(v.blocks[next + 1].start) : n
		i: Ins
		for at < end {
			i = code.ins[at]
			step(v, at)
			if v.failed { return }
			at += 1 + op_words(ins_op(i))
		}
		if b.handler >= 0 {
			v.thrown[v.nregs + STARTED] = merge(v.thrown[v.nregs + STARTED], v.state[v.nregs + STARTED])
			arrive(v, int(code.handlers[b.handler].target), v.thrown, v.live)
		}
		offset, jumps, falls := offset_of(i)
		if ins_op(i) == .Switch {
			t := (^Jump_Table)(uintptr(code.k[ins_bc(i)]))
			for j in 0 ..< int(t.n) { arrive(v, at + int(t.off[j]), v.state) }
		}
		if jumps {
			op := ins_op(i)
			if op == .UsingStep || op == .ForInNext {
				to := int(op == .UsingStep ? ins_b(i) : ins_a(i))
				kept := v.state[to]
				v.live = 0
				def(v, to)
				arrive(v, at + offset, v.state)
				v.state[to] = kept
			} else { arrive(v, at + offset, v.state) }
		}
		if falls { arrive(v, at, v.state) }
	}
}

verify :: proc(vm: ^VM, code: ^Code) -> bool {
	v := Verifier{vm = vm, code = code}
	verify_flow(&v)
	when VERIFY {
		if v.failed && (code.source.image == nil || ROUNDTRIP) {
			sb := strings.builder_make()
			strings.write_string(&sb, "bytecode verifier: ")
			strings.write_string(&sb, v.why)
			strings.write_string(&sb, " at ")
			strings.write_int(&sb, v.at)
			strings.write_string(&sb, " in ")
			strings.write_string(&sb, code.source.name)
			strings.write_string(&sb, "\n")
			if code.n_ins < 20000 { disasm_into(vm, code, &sb) }
			sys_write(STDERR, strings.to_string(sb))
			panic("bytecode verifier")
		}
	}
	return !v.failed
}
