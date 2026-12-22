package day

import "core:strings"

@(private) PREC_IN :: 8
@(private) PREC_EXP :: 12
@(private, rodata) binary_prec := #partial [Tok]u8{
	.Nullish = 1, .LOr = 2, .LAnd = 3, .BitOr = 4, .BitXor = 5, .BitAnd = 6,
	.Eq = 7, .Ne = 7, .SEq = 7, .SNe = 7,
	.Lt = PREC_IN, .Le = PREC_IN, .Gt = PREC_IN, .Ge = PREC_IN, .InstanceOf = PREC_IN, .In = PREC_IN,
	.Shl = 9, .Shr = 9, .UShr = 9, .Add = 10, .Sub = 10, .Mul = 11, .Div = 11, .Mod = 11, .Exp = PREC_EXP,
}

@(private) expr_pos :: #force_inline proc "contextless" (e: Expr) -> Pos { return e.pos }

@(private) strip_parens :: proc "contextless" (e: Expr) -> Expr {
	x := e
	for {
		paren, ok := as(x, E_Paren)
		if !ok { return x }
		x = paren.x
	}
}

@(private) is_arrow :: #force_inline proc "contextless" (e: Expr) -> bool {
	f, ok := as(e, E_Func)
	return ok && f.fn.kind == .Arrow
}

@(private) p_cover_ok :: #force_inline proc(p: ^Parser) -> bool {
	return p.cover_error == NO_POS || p_fail(p, p.cover_error, "Invalid shorthand property initializer or duplicate __proto__")
}

@(private) p_expr :: proc(p: ^Parser, no_in := false) -> (out: Expr, ok: bool) {
	pos := p.tok.pos
	first := p_value(p, no_in) or_return
	if p.tok.kind != .Comma { return first, true }
	mark := len(p.exprs)
	append_one(&p.exprs, first)
	for p_eat(p, .Comma) {
		x := p_value(p, no_in) or_return
		append_one(&p.exprs, x)
	}
	seq := mk(p, E_Seq, pos)
	seq.exprs = take(p, &p.exprs, mark)
	return seq, true
}

@(private) p_value :: proc(p: ^Parser, no_in := false) -> (out: Expr, ok: bool) {
	saved := p.cover_error
	p.cover_error = NO_POS
	out = p_assign(p, no_in) or_return
	p_cover_ok(p) or_return
	p.cover_error = saved
	return out, true
}

@(private) p_assign :: proc(p: ^Parser, no_in := false) -> (out: Expr, ok: bool) {
	p_check_depth(p) or_return
	pos := p.tok.pos
	k := p.tok.kind
	if k == .Yield && p.fn.is_gen && !p.tok.escaped { return p_yield(p, no_in) }
	saved := p.cover_error
	p.cover_error = NO_POS
	left: Expr
	if k == .LParen || (k >= FIRST_IDENT && !(k == .Await && p.fn.is_async)) {
		left = p_primary(p, true, no_in) or_return
		if is_arrow(left) { p.cover_error = saved; return left, true }
		left = p_subscripts(p, left, pos, false) or_return
		left = p_postfix_update(p, left, pos) or_return
		left = p_binary_rest(p, left, pos, 1, no_in) or_return
	} else {
		left = p_binary(p, 1, no_in) or_return
	}
	k = p.tok.kind
	if k == .Question {
		p_cover_ok(p) or_return
		lex_next(p)
		cond := mk(p, E_Cond, pos)
		cond.test = left
		cond.then = p_value(p) or_return
		p_expect(p, .Colon) or_return
		cond.else_ = p_value(p, no_in) or_return
		set_end(cond, p.prev_end)
		p.cover_error = saved
		return cond, true
	}
	if k >= .Assign && k <= .Nullish_Assign {
		a := mk(p, E_Assign, pos)
		if k == .Assign {
			a.target = p_to_target(p, left) or_return
			#partial switch tag(left) {
			case .E_Array, .E_Object: p.cover_error = NO_POS
			}
		} else {
			if k >= .LAnd_Assign {
				a.kind = .Logical
				a.log = Logical_Op(u8(k) - u8(Tok.LAnd_Assign))
			} else {
				a.kind = .Binary
				a.bin = Binary_Op(u8(k) - u8(Tok.Add_Assign))
			}
			a.target = p_simple_target(p, left, a.kind != .Logical) or_return
		}
		p_cover_ok(p) or_return
		lex_next(p)
		a.value = p_value(p, no_in) or_return
		set_end(a, p.prev_end)
		p.cover_error = saved
		return a, true
	}
	#partial switch tag(left) {
	case .E_Array, .E_Object: p.cover_error = min(p.cover_error, saved)
	case:
		p_cover_ok(p) or_return
		p.cover_error = saved
	}
	return left, true
}

@(private) p_simple_target :: proc(p: ^Parser, e: Expr, allow_call := true) -> (out: Pattern, ok: bool) {
	#partial switch node := strip_parens(e); tag(node) {
	case .E_Ident:
		x := (^E_Ident)(node)
		if p.strict && (ident_name(x) == "eval" || ident_name(x) == "arguments") { return nil, p_fail(p, x.pos, "Unexpected eval or arguments in strict mode") }
		return e, true
	case .E_Member, .E_Index, .E_Priv: return e, true
	case .E_Call: if allow_call && !p.strict { return e, true }
	}
	return nil, p_fail(p, expr_pos(e), "Invalid left-hand side in assignment")
}

@(private) p_to_target :: proc(p: ^Parser, e: Expr, allow_call := true) -> (out: Pattern, ok: bool) {
	#partial switch tag(e) {
	case .E_Array:
		x := (^E_Array)(e)
		arr := mk(p, P_Array, x.pos)
		set_end(arr, node_end(x))
		count := len(x.elems)
		if count > 0 {
			if rest, is_rest := as(x.elems[count - 1], E_Spread); is_rest {
				if rest.comma { return nil, p_fail(p, rest.pos, "Rest element must be last element") }
				arr.rest = p_to_target(p, rest.x, false) or_return
				count -= 1
			}
		}
		arr.elems = make([]Maybe(Pat_Elem), count)
		for el, i in x.elems[:count] {
			if el != nil { arr.elems[i] = p_to_elem(p, el) or_return }
		}
		return arr, true
	case .E_Object:
		x := (^E_Object)(e)
		obj := mk(p, P_Object, x.pos)
		set_end(obj, node_end(x))
		count := len(x.props)
		if count > 0 && x.props[count - 1].kind == .Spread {
			rest := as(x.props[count - 1].value, E_Spread)
			if rest.comma { return nil, p_fail(p, rest.pos, "Rest element must be last element") }
			obj.rest = p_simple_target(p, rest.x, false) or_return
			count -= 1
		}
		obj.props = make([]Pat_Prop, count)
		for &prop, i in x.props[:count] {
			out := &obj.props[i]
			out.key = prop.key
			#partial switch prop.kind {
			case .Shorthand:
				out.value.target = p_simple_target(p, prop.value) or_return
				out.value.init = prop.init
			case .Init: out.value = p_to_elem(p, prop.value) or_return
			case: return nil, p_fail(p, prop.pos, "Invalid destructuring assignment target")
			}
		}
		return obj, true
	}
	return p_simple_target(p, e, allow_call)
}

@(private) p_to_elem :: proc(p: ^Parser, e: Expr) -> (el: Pat_Elem, ok: bool) {
	if a, assigned := as(e, E_Assign); assigned && a.kind == .None {
		if x, simple := pattern_expr(a.target); simple { p_simple_target(p, x, false) or_return }
		return {a.target, a.value}, true
	}
	el.target = p_to_target(p, e, false) or_return
	return el, true
}

@(private) p_bind_target :: proc(p: ^Parser, t: Pattern) -> bool {
	#partial switch tag(t) {
	case .None:
	case .P_Array:
		x := (^P_Array)(t)
		for el in x.elems {
			if el, present := el.?; present { p_bind_target(p, el.target) or_return }
		}
		if x.rest != nil { return p_bind_target(p, x.rest) }
	case .P_Object:
		x := (^P_Object)(t)
		for prop in x.props { p_bind_target(p, prop.value.target) or_return }
		if x.rest != nil { return p_bind_target(p, x.rest) }
	case:
		x := t
		id, ok := as(x, E_Ident)
		if !ok { return p_fail(p, expr_pos(x), "Invalid destructuring binding target") }
		return p_declare_target(p, ident_name(id), id.pos, .Param)
	}
	return true
}

@(private) p_yield :: proc(p: ^Parser, no_in: bool) -> (out: Expr, ok: bool) {
	pos := p.tok.pos
	p.fn.yield_pos = pos + 1
	lex_next(p)
	y := mk(p, E_Yield, pos)
	if p.tok.nl { return y, true }
	#partial switch p.tok.kind {
	case .RParen, .RBracket, .RBrace, .Comma, .Semi, .Colon, .EOF, .In: return y, true
	case .Mul:
		lex_next(p)
		y.delegate = true
	}
	y.x = p_value(p, no_in) or_return
	set_end(y, p.prev_end)
	return y, true
}

@(private) p_binary :: proc(p: ^Parser, min_prec: int, no_in: bool) -> (out: Expr, ok: bool) {
	pos := p.tok.pos
	left: Expr
	if p.tok.kind == .Private_Name {
		name := p.tok.str
		if min_prec > PREC_IN || no_in { return nil, p_unexpected(p) }
		p_use_private(p) or_return
		p_expect(p, .In) or_return
		x := mk(p, E_PrivIn, pos)
		x.name = name
		x.obj = p_binary(p, PREC_IN + 1, no_in) or_return
		set_end(x, p.prev_end)
		left = x
	} else {
		left = p_unary(p) or_return
	}
	return p_binary_rest(p, left, pos, min_prec, no_in)
}

@(private) p_binary_rest :: proc(p: ^Parser, first: Expr, pos: Pos, min_prec: int, no_in: bool) -> (out: Expr, ok: bool) {
	left := first
	for {
		k := p.tok.kind
		prec := int(binary_prec[k])
		if prec < min_prec || prec == 0 || (no_in && k == .In) { return left, true }
		p_check_depth(p) or_return
		lex_next(p)
		right := p_binary(p, k == .Exp ? prec : prec + 1, no_in) or_return
		if prec <= 3 {
			x := mk(p, E_Logical, pos)
			x.op = Logical_Op(u8(k) - u8(Tok.LAnd))
			x.l, x.r = left, right
			for side in ([2]Expr{left, right}) {
				if l, is_logical := as(side, E_Logical); is_logical && (l.op == .Nullish) != (x.op == .Nullish) {
					return nil, p_fail(p, l.pos, "Cannot mix ?? with || or && without parentheses")
				}
			}
			left = x
		} else {
			x := mk(p, E_Binary, pos)
			x.op = Binary_Op(u8(k) - u8(Tok.Add))
			x.l, x.r = left, right
			left = x
		}
	}
}

@(private) p_unary :: proc(p: ^Parser) -> (out: Expr, ok: bool) {
	pos := p.tok.pos
	op: Unary_Op
	#partial switch p.tok.kind {
	case .Sub: op = .Neg
	case .Add: op = .Plus
	case .Bang: op = .Not
	case .Tilde: op = .BitNot
	case .Typeof: op = .Typeof
	case .Void: op = .Void
	case .Delete: op = .Delete
	case .Inc, .Dec:
		p_check_depth(p) or_return
		inc := p.tok.kind == .Inc
		lex_next(p)
		x := p_unary(p) or_return
		p_simple_target(p, x) or_return
		u := mk(p, E_Update, pos)
		u.inc, u.prefix, u.x = inc, true, x
		return u, true
	case .Await:
		if p.fn.is_async && !p.tok.escaped { return p_await(p) }
		fallthrough
	case:
		x := p_primary(p, false, false) or_return
		x = p_subscripts(p, x, pos, false) or_return
		return p_postfix_update(p, x, pos)
	}
	p_check_depth(p) or_return
	lex_next(p)
	x := p_unary(p) or_return
	if op == .Delete {
		target := strip_parens(x)
		if chain, is_chain := as(target, E_Chain); is_chain { target = chain.x }
		#partial switch tag(target) {
		case .E_Ident: if p.strict { return nil, p_fail(p, pos, "Delete of an unqualified identifier in strict mode") }
		case .E_Priv: return nil, p_fail(p, pos, "Private fields can not be deleted")
		}
	}
	u := mk(p, E_Unary, pos)
	u.op, u.x = op, x
	if p.tok.kind == .Exp { return nil, p_unexpected(p) }
	return u, true
}

@(private) p_await :: proc(p: ^Parser) -> (out: Expr, ok: bool) {
	p_check_depth(p) or_return
	pos := p.tok.pos
	if p.fn.no_await { return nil, p_fail(p, pos, "await is not allowed in class static initialization blocks") }
	p.fn.await_pos = pos + 1
	lex_next(p)
	x := p_unary(p) or_return
	a := mk(p, E_Await, pos)
	a.x = x
	if p.tok.kind == .Exp { return nil, p_unexpected(p) }
	return a, true
}

@(private) p_postfix_update :: #force_inline proc(p: ^Parser, x: Expr, pos: Pos) -> (out: Expr, ok: bool) {
	k := p.tok.kind
	if (k != .Inc && k != .Dec) || p.tok.nl { return x, true }
	p_simple_target(p, x) or_return
	lex_next(p)
	u := mk(p, E_Update, pos)
	u.inc, u.x = k == .Inc, x
	return u, true
}

@(private) p_use_private :: proc(p: ^Parser) -> bool {
	append_one(&p.private_refs, Private_Ref{p.tok.str, p.tok.pos})
	if p.class_depth == 0 && !p_private_visible(p, p.tok.str) { return p_undeclared_private(p, p.private_refs[len(p.private_refs) - 1]) }
	lex_next(p)
	return true
}

@(private) p_private_visible :: proc(p: ^Parser, name: string) -> bool {
	for n in p.outer_private { if n == name { return true } }
	return false
}

@(private) p_undeclared_private :: proc(p: ^Parser, ref: Private_Ref) -> bool {
	return p_fail(p, ref.pos, strings.concatenate({"Private field '#", ref.name, "' must be declared in an enclosing class"}))
}

@(private) p_member_name :: proc(p: ^Parser, obj: Expr, pos: Pos, optional: bool) -> (out: Expr, ok: bool) {
	t := p.tok
	if t.kind == .Private_Name {
		if _, is_super := as(obj, E_Super); is_super { return nil, p_unexpected(p) }
		p_use_private(p) or_return
		m := mk(p, E_Priv, pos)
		m.obj, m.name, m.optional = obj, t.str, optional
		return m, true
	}
	if t.kind < FIRST_NAME { return nil, p_unexpected(p) }
	lex_next(p)
	p_called(obj)
	m := mk(p, E_Member, pos)
	m.obj, m.text, m.text_len, m.optional, m.name_pos = obj, raw_data(t.str), u32(len(t.str)), optional, t.pos
	return m, true
}

@(private) p_index :: proc(p: ^Parser, obj: Expr, pos: Pos, optional: bool) -> (out: Expr, ok: bool) {
	lex_next(p)
	index := p_expr(p) or_return
	p_expect(p, .RBracket) or_return
	m := mk(p, E_Index, pos)
	m.obj, m.index, m.optional = obj, index, optional
	return m, true
}

@(private) p_called :: #force_inline proc "contextless" (x: Expr) { if f, ok := as(x, E_Func); ok { f.fn.called = true } }

@(private) p_call :: proc(p: ^Parser, callee: Expr, pos: Pos, optional: bool) -> (out: Expr, ok: bool) {
	saved := p.cover_error
	p.cover_error = NO_POS
	args := p_args(p) or_return
	p_cover_ok(p) or_return
	p.cover_error = saved
	if id, is_ident := as(strip_parens(callee), E_Ident); is_ident && ident_name(id) == "eval" && !optional { p_note_direct_eval(p) }
	p_called(callee)
	c := mk(p, E_Call, pos)
	c.callee, c.args, c.optional = callee, args, optional
	return c, true
}

@(private) p_args :: proc(p: ^Parser) -> (args: []Expr, ok: bool) {
	p_expect(p, .LParen) or_return
	mark := len(p.exprs)
	for p.tok.kind != .RParen {
		x := p_spreadable(p) or_return
		append_one(&p.exprs, x)
		if p.tok.kind != .RParen {
			p_expect(p, .Comma) or_return
			if s, is_spread := as(x, E_Spread); is_spread { s.comma = true }
		}
	}
	lex_next(p)
	return take(p, &p.exprs, mark), true
}

@(private) p_spreadable :: proc(p: ^Parser) -> (out: Expr, ok: bool) {
	if p.tok.kind != .Ellipsis { return p_assign(p) }
	pos := p.tok.pos
	lex_next(p)
	x := p_assign(p) or_return
	s := mk(p, E_Spread, pos)
	s.x = x
	return s, true
}

@(private) p_subscripts :: proc(p: ^Parser, base: Expr, pos: Pos, in_new: bool) -> (out: Expr, ok: bool) {
	e := base
	chain := false
	loop: for {
		#partial switch p.tok.kind {
		case .Dot:
			lex_next(p)
			e = p_member_name(p, e, pos, false) or_return
		case .LBracket: e = p_index(p, e, pos, false) or_return
		case .LParen:
			if in_new { break loop }
			e = p_call(p, e, pos, false) or_return
		case .Quest_Dot:
			if in_new { return nil, p_unexpected(p) }
			chain = true
			lex_next(p)
			#partial switch p.tok.kind {
			case .LParen: e = p_call(p, e, pos, true) or_return
			case .LBracket: e = p_index(p, e, pos, true) or_return
			case: e = p_member_name(p, e, pos, true) or_return
			}
		case .Template:
			if chain { return nil, p_fail(p, p.tok.pos, "Invalid tagged template on optional chain") }
			e = p_template(p, e, pos) or_return
		case: break loop
		}
	}
	if chain {
		c := mk(p, E_Chain, pos)
		c.x = e
		e = c
	}
	return e, true
}

@(private) p_template :: proc(p: ^Parser, tag: Expr, pos: Pos) -> (out: Expr, ok: bool) {
	t := mk(p, E_Template, pos)
	t.tag = tag
	cooked := make([dynamic]Maybe(string), 0, 2)
	raw := make([dynamic]string, 0, 2)
	mark := len(p.exprs)
	for {
		if p.tok.bad_escape {
			if tag == nil { return nil, p_fail(p, p.tok.pos, "Invalid escape sequence in template") }
			append_one(&cooked, nil)
		} else { append_one(&cooked, p.tok.str) }
		append_one(&raw, p.tok.raw)
		tail := p.tok.tail
		lex_next(p)
		if tail { break }
		x := p_expr(p) or_return
		append_one(&p.exprs, x)
		if p.tok.kind != .RBrace { return nil, p_unexpected(p) }
		lex_template(p, int(p.tok.pos))
		if p.tok.kind != .Template { return nil, false }
	}
	t.cooked, t.raw = cooked[:], raw[:]
	t.exprs = take(p, &p.exprs, mark)
	set_end(t, p.prev_end)
	return t, true
}

@(private) p_ident :: proc(p: ^Parser) -> (out: ^E_Ident, ok: bool) {
	t := &p.tok
	if t.kind != .Ident {
		if e := p_word_error(p, t); e != "" { return nil, p_fail(p, t.pos, e) }
		#partial switch t.kind {
		case .Arguments:
			if p.fn.no_arguments { return nil, p_fail(p, t.pos, "'arguments' is not allowed in class field initializer or static initialization block") }
			p.fn.uses += {.Args}
		case .Await: p.fn.await_pos = t.pos + 1
		}
	}
	id := mk(p, E_Ident, t.pos)
	name_ident(id, t.str, t.end)
	lex_next(p)
	return id, true
}

@(private) p_lit :: #force_inline proc(p: ^Parser, kind: Lit_Kind) -> Expr {
	l := mk(p, E_Lit, p.tok.pos)
	l.kind = kind
	set_end(l, p.tok.end)
	lex_next(p)
	return l
}

@(private) p_primary :: proc(p: ^Parser, arrow_ok, no_in: bool) -> (out: Expr, ok: bool) {
	pos := p.tok.pos
	if p.tok.kind >= FIRST_IDENT {
		if p.tok.kind == .Async && !p.tok.escaped { return p_async_primary(p, arrow_ok, no_in) }
		id := p_ident(p) or_return
		if p.tok.kind == .Arrow && arrow_ok && !p.tok.nl { return p_arrow(p, pos, {id}, false, len(p.scope_log), {}, no_in) }
		return id, true
	}
	#partial switch p.tok.kind {
	case .Num:
		p_check_octal(p) or_return
		n := mk(p, E_Num, pos)
		n.value = p.tok.num
		set_end(n, p.tok.end)
		lex_next(p)
		return n, true
	case .Str:
		p_check_octal(p) or_return
		s := mk(p, E_Str, pos)
		s.value, s.escaped = p.tok.str, p.tok.escaped
		set_end(s, p.tok.end)
		lex_next(p)
		return s, true
	case .BigInt:
		b := mk(p, E_BigInt, pos)
		b.digits = p.tok.str
		set_end(b, p.tok.end)
		lex_next(p)
		return b, true
	case .Template: return p_template(p, nil, pos)
	case .LParen: return p_paren(p, arrow_ok, no_in)
	case .LBracket: return p_array(p)
	case .LBrace: return p_object(p)
	case .Null: return p_lit(p, .Null), true
	case .True: return p_lit(p, .True), true
	case .False: return p_lit(p, .False), true
	case .This:
		p.fn.uses += {.This}
		return p_lit(p, .This), true
	case .Function: return p_function_expr(p, pos, false)
	case .Class:
		class := p_class(p, false, false) or_return
		c := mk(p, E_Class, pos)
		c.class = class
		return c, true
	case .Div, .Div_Assign:
		pattern, flags := lex_regex(p) or_return
		r := mk(p, E_Regex, pos)
		r.pattern, r.flags = pattern, flags
		lex_next(p)
		set_end(r, p.prev_end)
		return r, true
	case .New: return p_new(p)
	case .Super:
		lex_next(p)
		#partial switch p.tok.kind {
		case .LParen:
			if !p.fn.allow_super_call { return nil, p_fail(p, pos, "'super' keyword unexpected here") }
			p.fn.uses += {.Super, .This, .New_Target}
		case .Dot, .LBracket:
			if !p.fn.allow_super_prop { return nil, p_fail(p, pos, "'super' keyword unexpected here") }
			p.fn.uses += {.Super, .This}
		case: return nil, p_fail(p, pos, "'super' keyword unexpected here")
		}
		return mk(p, E_Super, pos), true
	case .Import: return p_import_expr(p)
	}
	return nil, p_unexpected(p)
}

@(private) p_import_expr :: proc(p: ^Parser) -> (out: Expr, ok: bool) {
	pos := p.tok.pos
	lex_next(p)
	if p_eat(p, .Dot) {
		if !p_is_word(p, .Meta) { return nil, p_unexpected(p) }
		if !p.module { return nil, p_fail(p, pos, "Cannot use 'import.meta' outside a module") }
		lex_next(p)
		m := mk(p, E_Meta, pos)
		m.kind = .Import_Meta
		return m, true
	}
	p_expect(p, .LParen) or_return
	x := mk(p, E_Import, pos)
	x.spec = p_value(p) or_return
	if p_eat(p, .Comma) && p.tok.kind != .RParen {
		x.options = p_value(p) or_return
		p_eat(p, .Comma)
	}
	p_expect(p, .RParen) or_return
	set_end(x, p.prev_end)
	return x, true
}

@(private) p_new :: proc(p: ^Parser) -> (out: Expr, ok: bool) {
	p_check_depth(p) or_return
	pos := p.tok.pos
	lex_next(p)
	if p_eat(p, .Dot) {
		if !p_is_word(p, .Target) { return nil, p_unexpected(p) }
		if !p.fn.allow_new_target { return nil, p_fail(p, pos, "new.target expression is not allowed here") }
		p.fn.uses += {.New_Target}
		lex_next(p)
		m := mk(p, E_Meta, pos)
		m.kind = .New_Target
		return m, true
	}
	callee_pos := p.tok.pos
	callee: Expr
	if p.tok.kind == .New { callee = p_new(p) or_return } else { callee = p_primary(p, false, false) or_return }
	#partial switch tag(callee) {
	case .E_Import: return nil, p_fail(p, callee_pos, "Cannot use new with import")
	case .E_Super: if p.tok.kind == .LParen { return nil, p_fail(p, callee_pos, "'super' keyword unexpected here") }
	}
	callee = p_subscripts(p, callee, callee_pos, true) or_return
	args: []Expr
	if p.tok.kind == .LParen {
		saved := p.cover_error
		p.cover_error = NO_POS
		args = p_args(p) or_return
		p_cover_ok(p) or_return
		p.cover_error = saved
	}
	p_called(callee)
	n := mk(p, E_New, pos)
	n.callee, n.args = callee, args
	return n, true
}

@(private) p_function_expr :: proc(p: ^Parser, pos: Pos, is_async: bool) -> (out: Expr, ok: bool) {
	lex_next(p)
	is_gen := p_eat(p, .Mul)
	name: string
	name_pos: Pos
	if p.tok.kind != .LParen {
		own := Fn_State{is_async = is_async, is_gen = is_gen, outer = p.fn}
		p.fn = (^Fn_State)(uintptr(&own))
		name, name_pos = p_binding_name(p) or_return
		p.fn = own.outer
	}
	fn := p_function(p, .Normal, pos, name, name_pos, is_async, is_gen) or_return
	if name != "" && scope_find(fn.param_scope, name) < 0 { scope_add(fn.param_scope, name, .Fn_Name, name_pos) }
	e := mk(p, E_Func, pos)
	e.fn = fn
	return e, true
}

@(private) p_async_primary :: proc(p: ^Parser, arrow_ok, no_in: bool) -> (out: Expr, ok: bool) {
	pos := p.tok.pos
	id := p_ident(p) or_return
	if p.tok.kind == .Arrow && arrow_ok && !p.tok.nl { return p_arrow(p, pos, {id}, false, len(p.scope_log), {}, no_in) }
	if p.tok.nl { return id, true }
	if p.tok.kind == .Function { return p_function_expr(p, pos, true) }
	if !arrow_ok { return id, true }
	if p.tok.kind >= FIRST_IDENT {
		mark := p_mark(p)
		lex_next(p)
		is_param := p.tok.kind == .Arrow && !p.tok.nl
		p_reset(p, mark)
		if !is_param { return id, true }
		if p.tok.kind == .Await { return nil, p_unexpected(p) }
		param := p_ident(p) or_return
		return p_arrow(p, pos, {param}, true, len(p.scope_log), {}, no_in)
	}
	if p.tok.kind != .LParen { return id, true }
	saved, uses, scopes := p.cover_error, p.fn.uses, len(p.scope_log)
	p.cover_error = NO_POS
	p.fn.uses = {}
	args := p_args(p) or_return
	inner := p.fn.uses
	p.fn.uses |= uses
	if p.tok.kind == .Arrow && !p.tok.nl {
		p.cover_error = saved
		return p_arrow(p, pos, args, true, scopes, inner, no_in)
	}
	p_cover_ok(p) or_return
	p.cover_error = saved
	call := mk(p, E_Call, pos)
	call.callee, call.args = id, args
	return call, true
}

@(private) p_paren :: proc(p: ^Parser, arrow_ok, no_in: bool) -> (out: Expr, ok: bool) {
	pos := p.tok.pos
	saved, uses, scopes := p.cover_error, p.fn.uses, len(p.scope_log)
	p.cover_error = NO_POS
	p.fn.uses = {}
	lex_next(p)
	mark := len(p.exprs)
	arrow_only := p.tok.kind == .RParen
	inner_pos := p.tok.pos
	for p.tok.kind != .RParen {
		is_rest := p.tok.kind == .Ellipsis
		x := p_spreadable(p) or_return
		append_one(&p.exprs, x)
		if is_rest { arrow_only = true; break }
		if p.tok.kind == .RParen { break }
		p_expect(p, .Comma) or_return
		arrow_only = p.tok.kind == .RParen
	}
	inner_end := p.prev_end
	if p.tok.kind != .RParen { return nil, p_unexpected(p) }
	lex_next(p)
	inner := p.fn.uses
	p.fn.uses |= uses
	if p.tok.kind == .Arrow && arrow_ok && !p.tok.nl {
		p.cover_error = saved
		return p_arrow(p, pos, take(p, &p.exprs, mark), false, scopes, inner, no_in)
	}
	if arrow_only { return nil, p_unexpected(p) }
	p_cover_ok(p) or_return
	p.cover_error = saved
	paren := mk(p, E_Paren, pos)
	if len(p.exprs) - mark == 1 {
		paren.x = pop(&p.exprs)
		p_called(paren.x)
	} else {
		seq := mk(p, E_Seq, inner_pos)
		set_end(seq, inner_end)
		seq.exprs = take(p, &p.exprs, mark)
		paren.x = seq
	}
	return paren, true
}

@(private) p_arrow :: proc(p: ^Parser, pos: Pos, items: []Expr, is_async: bool, scopes: int, uses: bit_set[Fn_Use; u8], no_in: bool) -> (out: Expr, ok: bool) {
	outer := p.fn
	if outer.yield_pos > pos { return nil, p_fail(p, outer.yield_pos - 1, "Yield expression not allowed in formal parameter") }
	if (is_async || outer.is_async) && outer.await_pos > pos { return nil, p_fail(p, outer.await_pos - 1, "Illegal await-expression in formal parameters of async function") }
	fn := mk(p, Func, pos)
	fn.kind = .Arrow
	fn.params_pos = pos
	fn.is_async = is_async
	fn.simple_params = true
	st := Fn_State{
		is_async = is_async, can_return = true, uses = uses, no_arguments = outer.no_arguments, allow_new_target = outer.allow_new_target,
		allow_super_prop = outer.allow_super_prop, allow_super_call = outer.allow_super_call,
	}
	outer_scope, outer_strict := p.scope, p.strict
	scope := p_new_scope(p, .Function_Params, fn, outer_scope)
	fn.param_scope = scope
	scope.has_direct_eval = .Direct_Eval in uses
	for s in p.scope_log[scopes:len(p.scope_log) - 1] {
		if s.parent == outer_scope {
			s.parent = scope
			scope.has_direct_eval |= s.has_direct_eval
		}
		if s.func == outer.func {
			s.func = fn
		} else if s.func.parent == outer.func {
			s.func.parent = fn
			outer.func.inner_count -= 1
			fn.inner_count += 1
		}
	}
	p_enter(p, (^Fn_State)(uintptr(&st)), fn)
	p.scope = scope
	params := make([]Param, len(items))
	count := 0
	seen_default := false
	for item, i in items {
		if spread, is_spread := as(item, E_Spread); is_spread {
			if i != len(items) - 1 || spread.comma { return nil, p_fail(p, spread.pos, "Rest parameter must be last formal parameter") }
			fn.simple_params = false
			fn.rest = p_to_target(p, spread.x) or_return
			p_bind_target(p, fn.rest) or_return
			break
		}
		el := p_to_elem(p, item) or_return
		p_bind_target(p, el.target) or_return
		if _, plain := as(item, E_Ident); !plain { fn.simple_params = false }
		if el.init != nil { seen_default = true }
		if !seen_default { fn.length += 1 }
		params[count] = {el.target, el.init}
		count += 1
	}
	fn.params = params[:count]
	ast_enter(p, fn)
	lex_next(p)
	if p.tok.kind == .LBrace {
		lex_next(p)
		p_function_body(p, &st, "", 0) or_return
		if p.tok.kind != .RBrace { return nil, p_unexpected(p) }
		p.scope, p.strict = outer_scope, outer_strict
		lex_next(p)
	} else {
		if fn.simple_params {
			scope.kind = .Function_Body
			fn.body_scope = scope
		} else {
			fn.body_scope = p_new_scope(p, .Function_Body, fn, scope)
		}
		st.var_scope = fn.body_scope
		p.scope = fn.body_scope
		fn.is_strict = p.strict
		p_check_dup_params(p, fn) or_return
		fn.expr_body = p_value(p, no_in) or_return
		p.scope = outer_scope
	}
	ast_leave(p, fn)
	p_leave(p, &st)
	e := mk(p, E_Func, pos)
	e.fn = fn
	return e, true
}

@(private) p_array :: proc(p: ^Parser) -> (out: Expr, ok: bool) {
	pos := p.tok.pos
	lex_next(p)
	mark := len(p.exprs)
	for p.tok.kind != .RBracket {
		if p_eat(p, .Comma) { append_one(&p.exprs, nil); continue }
		x := p_spreadable(p) or_return
		append_one(&p.exprs, x)
		if p.tok.kind != .RBracket {
			p_expect(p, .Comma) or_return
			if s, is_spread := as(x, E_Spread); is_spread { s.comma = true }
		}
	}
	lex_next(p)
	a := mk(p, E_Array, pos)
	a.elems = take(p, &p.exprs, mark)
	return a, true
}

@(private) p_prop_name :: proc(p: ^Parser, in_class: bool) -> (key: Prop_Name, ok: bool) {
	t := &p.tok
	key.pos = t.pos
	#partial switch t.kind {
	case .Str:
		p_check_octal(p) or_return
		key.kind, key.name = .String, t.str
	case .Num:
		p_check_octal(p) or_return
		key.kind, key.num = .Number, t.num
	case .BigInt: key.kind, key.name = .String, decimal_digits(t.str)
	case .LBracket:
		lex_next(p)
		key.kind = .Computed
		key.expr = p_value(p) or_return
		return key, p_expect(p, .RBracket)
	case .Private_Name:
		if !in_class { return key, p_unexpected(p) }
		key.kind, key.name = .Private, t.str
	case:
		if t.kind < FIRST_NAME { return key, p_unexpected(p) }
		key.kind, key.name = .Ident, t.str
	}
	lex_next(p)
	return key, true
}

@(private) decimal_digits :: proc(digits: string) -> string {
	base := 10
	from := 0
	if len(digits) > 2 {
		switch digits[1] | 0x20 {
		case 'x': base, from = 16, 2
		case 'o': base, from = 8, 2
		case 'b': base, from = 2, 2
		}
	}
	if base == 10 { return digits }
	out := make([dynamic]u8, 1, len(digits) * 2)
	for c in transmute([]u8)digits[from:] {
		carry := int(hex_value(c))
		for &d in out {
			carry += int(d) * base
			d = u8(carry % 10)
			carry /= 10
		}
		for ; carry > 0; carry /= 10 { append_one(&out, u8(carry % 10)) }
	}
	for i in 0 ..< len(out) / 2 { out[i], out[len(out) - 1 - i] = out[len(out) - 1 - i], out[i] }
	for &d in out { d += '0' }
	return string(out[:])
}

@(private) Member_Head :: struct { is_async, is_gen: bool, accessor: Fn_Kind, key: Prop_Name, word: Token }

@(private) p_ends_member_name :: #force_inline proc(p: ^Parser) -> bool {
	#partial switch p.tok.kind {
	case .Comma, .Colon, .LParen, .RBrace, .Assign, .Semi, .EOF: return true
	}
	return false
}

@(private) p_member_head :: proc(p: ^Parser, in_class: bool) -> (h: Member_Head, ok: bool) {
	h.accessor = .Method
	word := p.tok
	if (word.kind == .Get || word.kind == .Set || word.kind == .Async) && !word.escaped {
		lex_next(p)
		plain := p_ends_member_name(p)
		if word.kind == .Async { plain |= p.tok.nl } else { plain |= p.tok.kind == .Mul }
		if plain {
			h.key = {pos = word.pos, kind = .Ident, name = word.str}
			h.word = word
			return h, true
		}
		if word.kind == .Async { h.is_async = true } else { h.accessor = word.kind == .Get ? .Getter : .Setter }
	}
	if p_eat(p, .Mul) { h.is_gen = true }
	h.word = p.tok
	h.key = p_prop_name(p, in_class) or_return
	return h, true
}

@(private) p_method :: proc(p: ^Parser, h: ^Member_Head, kind: Fn_Kind, pos: Pos) -> (value: Expr, fn: ^Func, ok: bool) {
	if p.tok.kind != .LParen { return nil, nil, p_unexpected(p) }
	fn = p_function(p, kind, pos, "", 0, h.is_async, h.is_gen) or_return
	if h.key.kind == .Ident || h.key.kind == .String { fn.name = h.key.name }
	e := mk(p, E_Func, pos)
	e.fn = fn
	return e, fn, true
}

@(private) p_object :: proc(p: ^Parser) -> (out: Expr, ok: bool) {
	pos := p.tok.pos
	lex_next(p)
	mark := len(p.props)
	seen_proto := false
	for p.tok.kind != .RBrace {
		prop: Property
		prop.pos = p.tok.pos
		if p.tok.kind == .Ellipsis {
			prop.kind = .Spread
			prop.value = p_spreadable(p) or_return
		} else {
			h := p_member_head(p, false) or_return
			prop.key = h.key
			if h.is_async || h.is_gen || h.accessor != .Method || p.tok.kind == .LParen {
				prop.kind = h.accessor == .Getter ? .Get : h.accessor == .Setter ? .Set : .Method
				prop.value, _ = p_method(p, &h, h.accessor, prop.pos) or_return
			} else if p_eat(p, .Colon) {
				if h.key.kind != .Computed && h.key.name == "__proto__" {
					if seen_proto { p.cover_error = min(p.cover_error, prop.pos) }
					seen_proto = true
				}
				prop.value = p_assign(p) or_return
			} else {
				if h.key.kind != .Ident { return nil, p_unexpected(p) }
				if e := p_word_error(p, &h.word); e != "" { return nil, p_fail(p, h.word.pos, e) }
				#partial switch h.word.kind {
				case .Arguments:
					if p.fn.no_arguments { return nil, p_fail(p, h.word.pos, "'arguments' is not allowed in class field initializer or static initialization block") }
					p.fn.uses += {.Args}
				case .Await: p.fn.await_pos = h.word.pos + 1
				}
				id := mk(p, E_Ident, h.word.pos)
				name_ident(id, h.word.str, h.word.end)
				prop.kind = .Shorthand
				prop.value = id
				if p.tok.kind == .Assign {
					p.cover_error = min(p.cover_error, p.tok.pos)
					lex_next(p)
					prop.init = p_value(p) or_return
				}
			}
		}
		set_end(&prop, p.prev_end)
		append_one(&p.props, prop)
		if p.tok.kind != .RBrace {
			p_expect(p, .Comma) or_return
			if prop.kind == .Spread { as(prop.value, E_Spread).comma = true }
		}
	}
	lex_next(p)
	o := mk(p, E_Object, pos)
	o.props = take(p, &p.props, mark)
	return o, true
}

@(private) Private_Decl :: struct { kind: Prop_Kind, is_static, paired: bool }

@(private) p_class :: proc(p: ^Parser, is_decl, name_optional: bool) -> (c: ^Class, ok: bool) {
	p_check_depth(p) or_return
	pos := p.tok.pos
	lex_next(p)
	c = mk(p, Class, pos)
	outer_strict := p.strict
	p.strict = true
	name_pos: Pos
	if p.tok.kind >= FIRST_IDENT || (is_decl && !name_optional) { c.name, name_pos = p_binding_name(p) or_return }
	block := p_open_block(p, .Class)
	c.name_scope = p.scope
	if c.name != "" { scope_add(p.scope, c.name, .Const, name_pos, pool = &p.decl_pool) }
	if p_eat(p, .Extends) {
		at := p.tok.pos
		saved := p.cover_error
		p.cover_error = NO_POS
		x := p_primary(p, false, false) or_return
		c.heritage = p_subscripts(p, x, at, false) or_return
		p_cover_ok(p) or_return
		p.cover_error = saved
	}
	refs := len(p.private_refs)
	p_expect(p, .LBrace) or_return
	p.class_depth += 1
	privates: map[string]Private_Decl
	mark := len(p.props)
	for p.tok.kind != .RBrace {
		if p_eat(p, .Semi) { continue }
		p_class_member(p, c, &privates) or_return
	}
	c.members = take(p, &p.props, mark)
	p.class_depth -= 1
	kept := refs
	for ref in p.private_refs[refs:] {
		if ref.name in privates { continue }
		if p.class_depth == 0 && !p_private_visible(p, ref.name) { return nil, p_undeclared_private(p, ref) }
		p.private_refs[kept] = ref
		kept += 1
	}
	resize(&p.private_refs, kept)
	p_close_block(p, block) or_return
	p.strict = outer_strict
	lex_next(p)
	c.end = p.prev_end
	return c, true
}

@(private) p_class_member :: proc(p: ^Parser, c: ^Class, privates: ^map[string]Private_Decl) -> bool {
	m: Property
	m.pos = p.tok.pos
	start := m.pos
	h: Member_Head
	static_word := p.tok
	if p_is_word(p, .Static) {
		lex_next(p)
		if p_ends_member_name(p) {
			h = {accessor = .Method, key = {pos = static_word.pos, kind = .Ident, name = "static"}, word = static_word}
		} else {
			m.is_static = true
			start = p.tok.pos
			if p.tok.kind == .LBrace { return p_static_block(p, &m) }
			h = p_member_head(p, true) or_return
		}
	} else {
		h = p_member_head(p, true) or_return
	}
	m.key = h.key
	literal := h.key.kind == .Ident || h.key.kind == .String
	is_ctor_name := literal && h.key.name == "constructor"
	if m.is_static && literal && h.key.name == "prototype" { return p_fail(p, h.key.pos, "Classes may not have a static property named 'prototype'") }
	if h.key.kind == .Private && h.key.name == "constructor" { return p_fail(p, h.key.pos, "Classes may not have a private field named '#constructor'") }
	if h.is_async || h.is_gen || h.accessor != .Method || p.tok.kind == .LParen {
		if is_ctor_name && !m.is_static {
			if h.is_async || h.is_gen || h.accessor != .Method { return p_fail(p, h.key.pos, "Class constructor may not be a generator, async or an accessor") }
			if c.ctor != nil { return p_fail(p, h.key.pos, "A class may only have one constructor") }
			_, c.ctor = p_method(p, &h, c.heritage != nil ? .Derived_Ctor : .Class_Ctor, start) or_return
			return true
		}
		m.kind = h.accessor == .Getter ? .Get : h.accessor == .Setter ? .Set : .Method
		m.value, _ = p_method(p, &h, h.accessor, start) or_return
	} else {
		if is_ctor_name { return p_fail(p, h.key.pos, "Classes may not have a field named 'constructor'") }
		m.kind = .Field
		if p.tok.kind == .Assign {
			slot := m.is_static ? &c.static_init : &c.field_init
			st := Fn_State{no_arguments = true, allow_new_target = true, allow_super_prop = true}
			outer_scope := p.scope
			p_enter_initializer(p, (^Fn_State)(uintptr(&st)), slot, .Field_Init)
			lex_next(p)
			m.value = p_value(p) or_return
			p_leave(p, &st)
			p.scope = outer_scope
		}
		p_semi(p) or_return
	}
	if h.key.kind == .Private {
		d, seen := privates[h.key.name]
		if seen {
			pair := (d.kind == .Get && m.kind == .Set) || (d.kind == .Set && m.kind == .Get)
			if !pair || d.paired || d.is_static != m.is_static { return p_redeclared(p, h.key.name, h.key.pos) }
		}
		privates[h.key.name] = {m.kind, m.is_static, seen}
	}
	set_end(&m, p.prev_end)
	append_one(&p.props, m)
	return true
}

@(private) p_enter_initializer :: proc(p: ^Parser, st: ^Fn_State, slot: ^^Func, kind: Fn_Kind) {
	if slot^ == nil {
		fn := mk(p, Func, p.tok.pos)
		fn.kind = kind
		fn.is_strict = true
		fn.simple_params = true
		fn.param_scope = p_new_scope(p, .Function_Body, fn, p.scope)
		fn.body_scope = fn.param_scope
		slot^ = fn
		p_enter(p, st, fn)
	} else {
		p_enter(p, st, slot^)
		slot^.parent.inner_count -= 1
	}
	p.scope = slot^.body_scope
	st.var_scope = p.scope
}

@(private) p_static_block :: proc(p: ^Parser, m: ^Property) -> bool {
	m.kind = .Static_Block
	fn: ^Func
	st := Fn_State{no_arguments = true, allow_new_target = true, allow_super_prop = true, is_async = true, no_await = true}
	outer_scope := p.scope
	p_enter_initializer(p, (^Fn_State)(uintptr(&st)), &fn, .Static_Block)
	lex_next(p)
	vars, funcs := len(p.hoisted_vars), len(p.hoist_candidates)
	fn.body = p_statements(p, .RBrace) or_return
	p_hoist_block_functions(p, funcs)
	resize(&p.hoisted_vars, vars)
	p.scope = outer_scope
	lex_next(p)
	p_leave(p, &st)
	e := mk(p, E_Func, m.pos)
	e.fn = fn
	m.value = e
	set_end(m, p.prev_end)
	append_one(&p.props, m^)
	return true
}
