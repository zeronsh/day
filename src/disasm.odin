package day

import "core:reflect"
import "core:strings"

Operand :: enum u8 { None, Reg, Src, Imm, Const, Jump, Up, Num }

Operands :: struct { a, b, c, bc: Operand }

operands_of :: proc(op: Op) -> Operands {
	#partial switch op {
	case .Nop, .ReturnUndef, .Debugger, .LoopHint, .GenStart, .ThisSloppy, .Exit: return {}
	case .MovGetProp ..= .IncLengthJLt, .Mov, .Neg, .Plus, .BitNot, .Not, .Inc, .Dec, .ToNumeric, .Typeof, .ToKey, .ToStr, .ToObject, .NewBox, .SetBox, .Await, .GetIter, .IterRest, .ForInPrep, .UsingAdd, .UsingFail, .CopyProps, .SetProto, .SetFnName, .SetHome, .ArrayPush, .ArraySpread: return {a = .Reg, b = .Reg}
	case .GetBox, .GetLength: return {a = .Reg, b = .Reg}
	case .LoadK: return {a = .Reg, bc = .Const}
	case .GetGlobal, .SetGlobal, .DelGlobal, .GetMod, .SetMod, .GetGlobalBox, .SetGlobalBox, .GetGlobalConst, .GetModBox, .SetModBox: return {a = .Reg, bc = .Const}
	case .LoadInt, .Closure: return {a = .Reg, bc = .Num}
	case .LoadPrim: return {a = .Reg, b = .Num}
	case .LoadCallee, .CheckTDZ, .Return, .Throw, .Catch, .GenReturn, .IterClose, .UsingOpen, .Check, .NewTarget, .ImportMeta, .CtorReturn, .CreateArgs, .CreateRest, .SuperForward: return {a = .Reg, b = .Num}
	case .GetUp, .GetUpVal: return {a = .Reg, b = .Up}
	case .SetUp: return {a = .Up, b = .Reg}
	case .DeclGlobals: return {bc = .Const}
	case .ThrowErr: return {a = .Num, bc = .Const}
	case .AddI ..= .UShrI, .GetElemI: return {a = .Reg, b = .Reg, c = .Imm}
	case .SetElemI: return {a = .Reg, b = .Num, c = .Reg}
	case .AddK ..= .KDiv, .AddLK ..= .KDivR: return {a = .Reg, b = .Reg, c = .Const}
	case .Jmp, .JIterPristine: return {bc = .Jump}
	case .JTrue ..= .JNotUndef: return {a = .Reg, bc = .Jump}
	case .JLt ..= .JSNe, .IterNext, .ForInNext, .UsingStep, .Yield: return {a = .Reg, b = .Reg, c = .Jump}
	case .JLtI ..= .JSNeI: return {a = .Reg, b = .Imm, c = .Jump}
	case .JLtK ..= .JSNeK, .JNoDyn: return {a = .Reg, b = .Const, c = .Jump}
	case .JTypeof, .JNTypeof: return {a = .Reg, b = .Num, c = .Jump}
	case .Switch, .NewPrivName: return {a = .Reg, bc = .Const}
	case .GetProp, .SetProp, .DefField, .DelProp, .GetDyn, .SetDyn, .NewObjectLit, .GetPropInline, .GetPropOOL, .GetPropProto, .GetPropPoly, .GetPropMega, .GetPropPrim, .SetPropInline, .SetPropOOL, .SetPropAdd, .SetPropPoly: return {a = .Reg, b = .Reg, c = .Const}
	case .Call, .CallThis, .New, .SuperCall, .Concat, .RestProps, .NewArray: return {a = .Reg, b = .Reg, c = .Num}
	case .NewObject, .NewArrayK: return {a = .Reg, b = .Num, c = .Num}
	case .NewRegExp, .TemplateObj: return {a = .Reg, bc = .Num}
	}
	return {a = .Reg, b = .Reg, c = .Reg}
}

DISASM :: #config(DAY_DISASM, ODIN_DEBUG)

disasm :: proc(vm: ^VM, code: ^Code) {
	sb := strings.builder_make()
	disasm_into(vm, code, &sb)
	sys_write(STDOUT, strings.to_string(sb))
}

disasm_into :: proc(vm: ^VM, code: ^Code, sb: ^strings.Builder) {
	put :: strings.write_string
	num :: proc(sb: ^strings.Builder, n: int) { strings.write_int(sb, n) }
	pad :: proc(sb: ^strings.Builder, from, width: int) { for strings.builder_len(sb^) - from < width { strings.write_byte(sb, ' ') } }
	name := code.name != nil ? str_to_utf8(vm, code.name) : ""
	put(sb, "function ")
	put(sb, name == "" ? "(anonymous)" : name)
	put(sb, " line "); num(sb, line_of(code.source.text, code.pos))
	put(sb, " params "); num(sb, int(code.nparams))
	put(sb, " regs "); num(sb, int(code.nregs))
	put(sb, " words "); num(sb, int(code.n_ins))
	put(sb, "\n")
	for u, i in code.upvals {
		put(sb, "  up"); num(sb, i)
		put(sb, u.from_parent_reg ? " = parent r" : " = parent up"); num(sb, int(u.index)); put(sb, "\n")
	}
	line := 0
	for at := 0; at < int(code.n_ins); {
		i := code.ins[at]
		op := ins_op(i)
		next := at + 1 + op_words(op)
		start := strings.builder_len(sb^)
		here := line_of(code.source.text, code_pos(code, at))
		if here != line { num(sb, here); line = here }
		pad(sb, start, 6)
		num(sb, at)
		pad(sb, start, 12)
		put(sb, reflect.enum_string(op))
		if x := ins_x(i); x != 0 { put(sb, "."); num(sb, int(x)) }
		pad(sb, start, 28)
		o := operands_of(op)
		first := true
		show :: proc(vm: ^VM, code: ^Code, sb: ^strings.Builder, kind: Operand, v, signed, next: int, first: ^bool) {
			if kind == .None { return }
			if !first^ { strings.write_string(sb, ", ") }
			first^ = false
			switch kind {
			case .None:
			case .Reg, .Src: strings.write_string(sb, "r"); strings.write_int(sb, v)
			case .Up: strings.write_string(sb, "up"); strings.write_int(sb, v)
			case .Imm: strings.write_string(sb, "#"); strings.write_int(sb, signed)
			case .Num: strings.write_int(sb, signed)
			case .Jump: strings.write_string(sb, "-> "); strings.write_int(sb, next + signed)
			case .Const:
				k := code.k[v]
				if is_cell(k) && as_cell(k).kind == .Internal { strings.write_string(sb, "k"); strings.write_int(sb, v) } else { strings.write_string(sb, inspect(vm, k)) }
			}
		}
		show(vm, code, sb, o.a, int(ins_a(i)), int(ins_a(i)), next, &first)
		if o.bc != .None { show(vm, code, sb, o.bc, ins_bc(i), ins_bc(i), next, &first) } else {
			show(vm, code, sb, o.b, int(ins_b(i)), ins_sb(i), next, &first)
			show(vm, code, sb, o.c, int(ins_c(i)), ins_sc(i), next, &first)
		}
		if op == .Switch {
			t := (^Jump_Table)(uintptr(code.k[ins_bc(i)]))
			for j in 0 ..< int(t.n) { put(sb, j == 0 ? " [" : " "); num(sb, int(t.lo) + j); put(sb, ":"); num(sb, next + int(t.off[j])) }
			put(sb, "]")
		}
		put(sb, "\n")
		at = next
	}
	for h in code.handlers {
		put(sb, "  handler "); num(sb, int(h.start)); put(sb, ".."); num(sb, int(h.end))
		put(sb, " -> "); num(sb, int(h.target)); put(sb, "\n")
	}
	put(sb, "\n")
	for c in code.inner { disasm_into(vm, c, sb) }
}
