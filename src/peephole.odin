package day

@(private = "file")
Held :: struct { regs: [2]i32, float: bool }
@(private = "file")
NOTHING_HELD :: Held{regs = -1}

@(private = "file", rodata)
left_held := #partial [Op]Op{
	.Add = .AddL, .Sub = .SubL, .Mul = .MulL, .Div = .DivL, .AddK = .AddLK, .SubK = .SubLK, .MulK = .MulLK, .ScaleK = .MulLK, .DivK = .DivLK, .KSub = .KSubR, .KDiv = .KDivR,
}
@(private = "file", rodata)
right_held := #partial [Op]Op{.Add = .AddR, .Sub = .SubR, .Mul = .MulR, .Div = .DivR}

peephole :: proc(code: []Ins, k: []Value) {
	floats, loops := false, false
	for at := 0; at < len(code); {
		op := ins_op(code[at])
		at += 1 + op_words(op)
		#partial switch op {
		case .ScaleK:
			floats = true
			exponent := int((u64(k[ins_c(code[at - 1])]) + TAG_INT) >> 52)
			if exponent < 1023 && exponent > 1023 - 31 { code[at - 1] |= Ins(1023 - exponent) << 8 }
		case .Mul, .Div, .SubK, .MulK, .DivK, .KSub, .KDiv: floats = true
		case .AddK: floats ||= is_number(k[ins_c(code[at - 1])])
		}
		loops ||= jump_offset(code[at - 1 - op_words(op)]) < 0
	}
	if !floats { return }
	arrivals: map[int]Held
	defer delete(arrivals)
	if loops { hold_results(code, k, &arrivals, false) }
	hold_results(code, k, &arrivals, true)
}

@(private = "file")
jump_offset :: proc(i: Ins) -> int {
	o := operands[ins_op(i)]
	if o.b == .Jump { return ins_bc(i) }
	return o.c == .Jump ? ins_sc(i) : 0
}

@(private = "file")
hold_results :: proc(code: []Ins, k: []Value, arrivals: ^map[int]Held, rewrite: bool) {
	held := NOTHING_HELD
	for at := 0; at < len(code); {
		if from, known := arrivals[at]; known { held = from }
		i := code[at]
		op := ins_op(i)
		next := at + 1 + op_words(op)
		a, b, c := i32(ins_a(i)), i32(ins_b(i)), i32(ins_c(i))
		has :: proc(held: Held, reg: i32) -> bool { return held.regs[0] == reg || held.regs[1] == reg }
		drop :: proc(held: Held, reg: i32) -> Held { return {{held.regs[0] == reg ? -1 : held.regs[0], held.regs[1] == reg ? -1 : held.regs[1]}, held.float} }
		#partial switch op {
		case .Add, .Sub, .Mul, .Div:
			left, right := has(held, b), has(held, c)
			float := held.float && (left || right)
			if rewrite && (left || right) { code[at] = i &~ 0xff | Ins(left ? left_held[op] : right_held[op]) }
			held = {{a, -1}, float}
		case .AddK ..= .DivK, .KSub, .KDiv:
			float := held.float && has(held, b)
			if rewrite && float && is_number(k[c]) { code[at] = i &~ 0xff | Ins(left_held[op]) }
			held = is_number(k[c]) ? {{a, -1}, float || is_double(k[c])} : NOTHING_HELD
		case .AddI, .SubI, .MulI: held = has(held, b) ? {{a, -1}, held.float} : drop(held, a)
		case .Neg: held = {{a, -1}, held.float && has(held, b)}
		case .PostStep: held = drop(drop(held, a), c)
		case .Mov:
			copies := has(held, b)
			held = drop(held, a)
			if copies { held.regs[held.regs[0] == -1 ? 0 : 1] = a }
		case .SetProp, .SetElem, .SetElemI, .SetBox, .SetGlobal, .SetUp, .SetMod, .JTrue ..= .JNTypeof:
		case .Call, .CallThis, .CallSpread, .New, .NewSpread, .SuperCall, .SuperCallSpread, .CallEval: held = NOTHING_HELD
		case: if o := operands[op].a; o == .Reg || o == .Out { held = drop(held, a) }
		}
		if offset := jump_offset(i); offset != 0 && (offset < 0 || op == .Jmp) { arrivals[next + offset] = held }
		at = next
	}
}
