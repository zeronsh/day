package day

Pattern_Mode :: enum u8 { Declare, Assign }

pattern_writes :: proc(p: Pattern, reg: int) -> bool {
	#partial switch tag(p) {
	case .None:
	case:
		t := p
		id, ok := as(strip_parens(t), E_Ident)
		return ok && id.ref != nil && id.ref.b != nil && id.ref.b.reg == reg
	case .P_Array:
		t := (^P_Array)(p)
		for el in t.elems { if v, ok := el.?; ok && pattern_writes(v.target, reg) { return true } }
		return t.rest != nil && pattern_writes(t.rest, reg)
	case .P_Object:
		t := (^P_Object)(p)
		for pr in t.props { if pattern_writes(pr.value.target, reg) { return true } }
		return t.rest != nil && pattern_writes(t.rest, reg)
	}
	return false
}

gen_pattern :: proc(g: ^Gen, p: Pattern, value: int, mode: Pattern_Mode) {
	mark := g.next
	defer g.next = mark
	v := value
	if _, simple := pattern_expr(p); !simple && !is_temp(g, v) && pattern_writes(p, v) {
		v = temp(g)
		mov(g, v, value)
	}
	#partial switch tag(p) {
	case .None:
	case: t := p; bind_target(g, t, v, mode)
	case .P_Array: t := (^P_Array)(p); gen_array_pattern(g, t, v, mode)
	case .P_Object: t := (^P_Object)(p); gen_object_pattern(g, t, v, mode)
	}
}

bind_target :: proc(g: ^Gen, target: Expr, v: int, mode: Pattern_Mode) {
	if mode == .Declare { init_binding(g, as(target, E_Ident).ref.b, v) } else { store_target(g, target, v) }
}

is_plain_local :: proc(g: ^Gen, b: ^Binding) -> bool {
	return b != nil && b.env.fn == g.fn && b.touched && !b.boxed && !b.global && b.reg >= 0 && !in_module_slot(b) && b.alias == nil && !b.in_eval_vars
}

direct_target :: proc(g: ^Gen, p: Pattern, init: Expr, mode: Pattern_Mode) -> int {
	e, simple := pattern_expr(p)
	if !simple { return NO_REG }
	b: ^Binding
	if mode == .Declare {
		b = as(e, E_Ident).ref.b
		if !is_plain_local(g, b) || (b.early && init != nil) { return NO_REG }
	} else {
		local, tdz, ok := simple_local(g, e)
		if !ok || tdz { return NO_REG }
		b = local
		if init != nil {
			from, to := span(init)
			if g.protected != 0 || mentioned_in(b, from, to) { return NO_REG }
		}
	}
	return b.reg
}

Slot :: struct { direct: int, place: Place, placed: bool, reg: int }

open_slot :: proc(g: ^Gen, p: Pattern, init: Expr, mode: Pattern_Mode) -> (s: Slot) {
	s.direct = direct_target(g, p, init, mode)
	if s.direct != NO_REG { s.reg = s.direct; return }
	if e, simple := pattern_expr(p); simple && mode == .Assign {
		s.place = gen_place(g, strip_parens(e), nil)
		s.placed = true
	}
	s.reg = temp(g)
	return
}

close_slot :: proc(g: ^Gen, s: ^Slot, p: Pattern, init: Expr, mode: Pattern_Mode) {
	if init != nil {
		name := ""
		if id, ok := simple_target(p); ok { name = id.name }
		have := new_label(g)
		jump_a(g, .JNotUndef, s.reg, have)
		expr_named(g, init, name, s.reg)
		bind(g, have)
	}
	if s.direct != NO_REG { return }
	if s.placed { place_set(g, &s.place, s.reg) } else { gen_pattern(g, p, s.reg, mode) }
}

pattern_pos :: proc(p: Pattern) -> Pos {
	#partial switch tag(p) {
	case .None:
	case:
		t := p
		from, _ := span(t)
		return from
	case .P_Array: t := (^P_Array)(p); return t.pos
	case .P_Object: t := (^P_Object)(p); return t.pos
	}
	return 0
}

needs_coercible_check :: proc(p: ^P_Object, mode: Pattern_Mode) -> bool {
	if len(p.props) == 0 { return p.rest == nil }
	if p.props[0].key.kind == .Computed { return true }
	_, plain := simple_target(p.props[0].value.target)
	return mode == .Assign && !plain
}

gen_object_pattern :: proc(g: ^Gen, p: ^P_Object, value: int, mode: Pattern_Mode) {
	g.pos = p.pos
	if needs_coercible_check(p, mode) { emit(g, .Check, value, 0, 0, int(Check_Kind.Coercible)) }
	base := NO_REG
	if p.rest != nil { base = alloc_regs(g, 1 + len(p.props)) }
	for &pr, i in p.props {
		mark := g.next
		g.pos = pr.key.pos
		name, static := static_key(g, &pr.key)
		key := NO_REG
		if !static {
			key = base != NO_REG ? base + 1 + i : temp(g)
			expr_to(g, pr.key.expr, key)
			emit(g, .ToKey, key, key)
		}
		s := open_slot(g, pr.value.target, pr.value.init, mode)
		g.pos = pr.key.pos
		switch {
		case !static: emit(g, .GetElem, s.reg, value, key)
		case pr.key.kind == .Number && pr.key.num <= 65535 && f64(int(pr.key.num)) == pr.key.num: emit(g, .GetElemI, s.reg, value, int(pr.key.num))
		case: get_named(g, s.reg, value, name)
		}
		close_slot(g, &s, pr.value.target, pr.value.init, mode)
		g.next = mark
	}
	if p.rest == nil { return }
	for &pr, i in p.props {
		if name, static := static_key(g, &pr.key); static { load_string(g, base + 1 + i, name) }
	}
	s := open_slot(g, p.rest, nil, mode)
	g.pos = pattern_pos(p.rest)
	emit(g, .RestProps, base, value, len(p.props))
	mov(g, s.reg, base)
	close_slot(g, &s, p.rest, nil, mode)
}

gen_array_pattern :: proc(g: ^Gen, p: ^P_Array, value: int, mode: Pattern_Mode) {
	g.pos = p.pos
	it := alloc_regs(g, 3)
	emit(g, .GetIter, it, value)
	push_ctl(g, Ctl{kind = .Iterator, reg = it, handler = iterator_stub(g, false, it)})
	for el in p.elems {
		mark := g.next
		if v, ok := el.?; ok {
			s := open_slot(g, v.target, v.init, mode)
			g.pos = pattern_pos(v.target)
			emit(g, .IterNext, s.reg, it, 0, 1)
			close_slot(g, &s, v.target, v.init, mode)
		} else { emit(g, .IterNext, temp(g), it, 0, 1) }
		g.next = mark
	}
	if p.rest != nil {
		s := open_slot(g, p.rest, nil, mode)
		g.pos = pattern_pos(p.rest)
		emit(g, .IterRest, s.reg, it)
		close_slot(g, &s, p.rest, nil, mode)
	}
	pop_ctl(g)
	if p.rest == nil { g.pos = p.pos; emit(g, .IterClose, it) }
}

LITERAL_PATTERN_LIMIT :: 8

is_literal_pattern :: proc(p: Pattern, e: Expr) -> (targets: ^P_Array, values: ^E_Array, ok: bool) {
	targets = as(p, P_Array) or_return
	values = as(strip_parens(e), E_Array) or_return
	if targets.rest != nil || len(targets.elems) == 0 || len(targets.elems) > LITERAL_PATTERN_LIMIT || len(values.elems) > LITERAL_PATTERN_LIMIT { return }
	for v in values.elems { if v == nil { return } else if _, spread := as(v, E_Spread); spread { return } }
	for el in targets.elems {
		t := el.? or_return
		x := pattern_expr(t.target) or_return
		if t.init != nil || !is_cheap_test(x) { return }
	}
	return targets, values, true
}

gen_literal_pattern :: proc(g: ^Gen, p: Pattern, e: Expr, mode: Pattern_Mode) -> bool {
	targets, values, ok := is_literal_pattern(p, e)
	if !ok { return false }
	mark := g.next
	defer g.next = mark
	regs := make([]int, len(values.elems))
	for x, i in values.elems {
		r := expr_stable(g, x, NO_REG, ..values.elems[i + 1:])
		if !is_temp(g, r) {
			for el, j in targets.elems {
				if j < i && pattern_writes(el.?.target, r) { t := temp(g); mov(g, t, r); r = t; break }
			}
		}
		regs[i] = r
	}
	fast, done := new_label(g), new_label(g)
	g.pos = values.pos
	at := emit_bc(g, .JIterPristine, 0, 0)
	append_one(&g.patches, Patch{fast, u32(at), true})
	after := g.next
	list := temp(g)
	first := alloc_regs(g, len(regs))
	for r, i in regs { mov(g, first + i, r) }
	emit(g, .NewArray, list, first, len(regs))
	gen_array_pattern(g, targets, list, mode)
	jump(g, done)
	bind(g, fast)
	g.next = after
	for el, i in targets.elems {
		target := el.?.target
		src := NO_REG
		if i < len(regs) { src = regs[i] } else { src = temp(g); load_prim(g, src, UNDEFINED) }
		bind_target(g, pattern_expr(target), src, mode)
		g.next = after
	}
	bind(g, done)
	return true
}
