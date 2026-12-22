package day

import "core:reflect"
import "core:strings"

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
		o := operands[op]
		first := true
		show :: proc(vm: ^VM, code: ^Code, sb: ^strings.Builder, kind: Operand, v, signed, next: int, first: ^bool) {
			if kind == .None { return }
			if !first^ { strings.write_string(sb, ", ") }
			first^ = false
			switch kind {
			case .None:
			case .Reg, .In, .Maybe, .Boxed, .Out: strings.write_string(sb, "r"); strings.write_int(sb, v)
			case .Up_Box, .Up_Value: strings.write_string(sb, "up"); strings.write_int(sb, v)
			case .Imm: strings.write_string(sb, "#"); strings.write_int(sb, signed)
			case .Num, .Label: strings.write_int(sb, signed)
			case .Jump: strings.write_string(sb, "-> "); strings.write_int(sb, next + signed)
			case .Const, .Number, .Name, .Text, .Cell, .Pair:
				k := code.k[v]
				if is_cell(k) && as_cell(k).kind == .Internal { strings.write_string(sb, "k"); strings.write_int(sb, v) } else { strings.write_string(sb, inspect(vm, k)) }
			}
		}
		show(vm, code, sb, o.a, int(ins_a(i)), int(ins_a(i)), next, &first)
		if o.wide { show(vm, code, sb, o.b, ins_bc(i), ins_bc(i), next, &first) } else {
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
