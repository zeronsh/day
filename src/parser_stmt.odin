package day

import "core:strings"

@(private) Stmt_Place :: enum u8 { List, Case_List, Branch, If_Branch, Label_List, Label_Branch }

@(private) in_list :: #force_inline proc "contextless" (place: Stmt_Place) -> bool { return place == .List || place == .Case_List }

@(private) p_statements :: proc(p: ^Parser, end: Tok) -> (body: []Stmt, ok: bool) {
	mark := len(p.stmts)
	for p.tok.kind != end {
		s := p_statement(p, .List) or_return
		append_one(&p.stmts, s)
	}
	return take(p, &p.stmts, mark), true
}

@(private) p_block :: proc(p: ^Parser) -> (b: ^S_Block, ok: bool) {
	pos := p.tok.pos
	p_expect(p, .LBrace) or_return
	b = mk(p, S_Block, pos)
	block := p_open_block(p, .Block)
	b.scope = p.scope
	b.body = p_statements(p, .RBrace) or_return
	p_close_block(p, block) or_return
	lex_next(p)
	set_end(b, p.prev_end)
	return b, true
}

@(private) p_paren_expr :: proc(p: ^Parser) -> (x: Expr, ok: bool) {
	p_expect(p, .LParen) or_return
	x = p_expr(p) or_return
	return x, p_expect(p, .RParen)
}

@(private) p_loop_body :: proc(p: ^Parser) -> (s: Stmt, ok: bool) {
	p.fn.loops += 1
	p.fn.breakables += 1
	s = p_statement(p, .Branch) or_return
	p.fn.loops -= 1
	p.fn.breakables -= 1
	return s, true
}

@(private) p_statement :: proc(p: ^Parser, place: Stmt_Place) -> (out: Stmt, ok: bool) {
	p_check_depth(p) or_return
	pos := p.tok.pos
	#partial switch p.tok.kind {
	case .LBrace: return p_block(p)
	case .Semi:
		lex_next(p)
		return mk(p, S_Empty, pos), true
	case .Var:
		lex_next(p)
		return p_var(p, .Var, pos)
	case .Const:
		if !in_list(place) { return nil, p_unexpected(p) }
		lex_next(p)
		return p_var(p, .Const, pos)
	case .Let:
		if p.tok.escaped { break }
		mark := p_mark(p)
		lex_next(p)
		if p.tok.kind == .LBracket || ((p.tok.kind == .LBrace || p.tok.kind >= .Escaped_Keyword) && (in_list(place) || !p.tok.nl)) {
			if !in_list(place) { return nil, p_fail(p, pos, "Lexical declaration cannot appear in a single-statement context") }
			return p_var(p, .Let, pos)
		}
		p_reset(p, mark)
	case .Using, .Await:
		kind := p_using_kind(p, false) or_break
		if place != .List || p.scope.kind == .Script || p.scope.kind == .Eval { return nil, p_unexpected(p) }
		if kind == .Await_Using {
			if p.fn.no_await { return nil, p_unexpected(p) }
			p.fn.await_pos = pos + 1
			lex_next(p)
		}
		lex_next(p)
		return p_var(p, kind, pos)
	case .Function: return p_function_decl(p, place, pos, false)
	case .Async:
		if p.tok.escaped { break }
		mark := p_mark(p)
		lex_next(p)
		if p.tok.kind == .Function && !p.tok.nl { return p_function_decl(p, place, pos, true) }
		p_reset(p, mark)
	case .Class:
		if !in_list(place) { return nil, p_unexpected(p) }
		s := mk(p, S_Class, pos)
		s.class = p_class(p, true, false) or_return
		p_declare(p, s.class.name, .Class, pos) or_return
		set_end(s, p.prev_end)
		return s, true
	case .If:
		lex_next(p)
		s := mk(p, S_If, pos)
		s.test = p_paren_expr(p) or_return
		s.then = p_statement(p, .If_Branch) or_return
		if p_eat(p, .Else) { s.else_ = p_statement(p, .If_Branch) or_return }
		set_end(s, p.prev_end)
		return s, true
	case .For: return p_for(p)
	case .While:
		p_mark_loop_labels(p, pos)
		lex_next(p)
		s := mk(p, S_While, pos)
		s.test = p_paren_expr(p) or_return
		s.body = p_loop_body(p) or_return
		set_end(s, p.prev_end)
		return s, true
	case .Do:
		p_mark_loop_labels(p, pos)
		lex_next(p)
		s := mk(p, S_DoWhile, pos)
		s.body = p_loop_body(p) or_return
		p_expect(p, .While) or_return
		s.test = p_paren_expr(p) or_return
		p_eat(p, .Semi)
		set_end(s, p.prev_end)
		return s, true
	case .Return:
		if !p.fn.can_return { return nil, p_fail(p, pos, "Illegal return statement") }
		lex_next(p)
		s := mk(p, S_Return, pos)
		if p.tok.kind != .Semi && p.tok.kind != .RBrace && p.tok.kind != .EOF && !p.tok.nl { s.x = p_expr(p) or_return }
		p_semi(p) or_return
		set_end(s, p.prev_end)
		return s, true
	case .Break:
		lex_next(p)
		label := p_jump_label(p, false) or_return
		if label == "" && p.fn.breakables == 0 { return nil, p_fail(p, pos, "Illegal break statement") }
		s := mk(p, S_Break, pos)
		s.label = label
		return s, true
	case .Continue:
		lex_next(p)
		label := p_jump_label(p, true) or_return
		if p.fn.loops == 0 { return nil, p_fail(p, pos, "Illegal continue statement: no surrounding iteration statement") }
		s := mk(p, S_Continue, pos)
		s.label = label
		return s, true
	case .Throw:
		lex_next(p)
		if p.tok.nl { return nil, p_fail(p, p.tok.pos, "Illegal newline after throw") }
		s := mk(p, S_Throw, pos)
		s.x = p_expr(p) or_return
		p_semi(p) or_return
		set_end(s, p.prev_end)
		return s, true
	case .Try: return p_try(p)
	case .Switch: return p_switch(p)
	case .With:
		if p.strict { return nil, p_fail(p, pos, "Strict mode code may not include a with statement") }
		lex_next(p)
		s := mk(p, S_With, pos)
		s.obj = p_paren_expr(p) or_return
		block := p_open_block(p, .With)
		s.scope = p.scope
		s.body = p_statement(p, .Branch) or_return
		p_close_block(p, block) or_return
		set_end(s, p.prev_end)
		return s, true
	case .Debugger:
		lex_next(p)
		p_semi(p) or_return
		return mk(p, S_Debugger, pos), true
	case .Import:
		mark := p_mark(p)
		lex_next(p)
		if p.tok.kind != .LParen && p.tok.kind != .Dot {
			if !p.module || p.scope.kind != .Module || !in_list(place) { return nil, p_fail(p, pos, "Cannot use import statement outside a module") }
			return p_import(p, pos)
		}
		p_reset(p, mark)
	case .Arguments:
		if !p.fn.no_arguments { break }
		mark := p_mark(p)
		lex_next(p)
		if p.tok.kind == .Colon {
			id := mk(p, E_Ident, pos)
			name_ident(id, mark.tok.str, mark.tok.end)
			return p_labeled(p, id, place)
		}
		p_reset(p, mark)
	case .Export:
		if !p.module || p.scope.kind != .Module || !in_list(place) { return nil, p_unexpected(p) }
		return p_export(p)
	}
	x := p_expr(p) or_return
	if p.tok.kind == .Colon {
		if id, is_ident := as(x, E_Ident); is_ident { return p_labeled(p, id, place) }
	}
	p_semi(p) or_return
	s := mk(p, S_Expr, pos)
	s.x = x
	return s, true
}

@(private) p_mark_loop_labels :: proc(p: ^Parser, pos: Pos) {
	#reverse for &l in p.labels[p.fn.label_base:] {
		if l.target != pos { break }
		l.is_loop = true
	}
}

@(private) p_labeled :: proc(p: ^Parser, id: ^E_Ident, place: Stmt_Place) -> (out: Stmt, ok: bool) {
	for l in p.labels[p.fn.label_base:] {
		if l.name == ident_name(id) { return nil, p_fail(p, id.pos, strings.concatenate({"Label '", ident_name(id), "' has already been declared"})) }
	}
	lex_next(p)
	#reverse for &l in p.labels[p.fn.label_base:] {
		if l.target != id.pos { break }
		l.target = p.tok.pos
	}
	mark := len(p.labels)
	append_one(&p.labels, Parse_Label{ident_name(id), p.tok.pos, false})
	s := mk(p, S_Labeled, id.pos)
	s.label = ident_name(id)
	s.body = p_statement(p, in_list(place) || place == .Label_List ? .Label_List : .Label_Branch) or_return
	resize(&p.labels, mark)
	set_end(s, p.prev_end)
	return s, true
}

@(private) p_jump_label :: proc(p: ^Parser, needs_loop: bool) -> (label: string, ok: bool) {
	if p.tok.kind >= .Escaped_Keyword && !p.tok.nl {
		if e := p_word_error(p, &p.tok); e != "" { return "", p_fail(p, p.tok.pos, e) }
		found := false
		for l in p.labels[p.fn.label_base:] {
			if l.name == p.tok.str && (l.is_loop || !needs_loop) { found = true }
		}
		if !found { return "", p_fail(p, p.tok.pos, strings.concatenate({"Undefined label '", p.tok.str, "'"})) }
		label = p.tok.str
		lex_next(p)
	}
	return label, p_semi(p)
}

@(private) p_using_kind :: proc(p: ^Parser, in_for: bool) -> (kind: Var_Kind, ok: bool) {
	if p.tok.escaped { return }
	mark := p_mark(p)
	defer p_reset(p, mark)
	kind = .Using
	if p.tok.kind == .Await {
		if !p.fn.is_async { return }
		lex_next(p)
		if !p_is_word(p, .Using) || p.tok.nl { return }
		kind = .Await_Using
	}
	lex_next(p)
	if p.tok.nl || p.tok.kind < .Escaped_Keyword { return }
	if in_for && kind == .Using && p_is_word(p, .Of) {
		lex_next(p)
		return kind, p.tok.kind == .Assign
	}
	return kind, true
}

@(private) p_var_list :: proc(p: ^Parser, kind: Var_Kind, pos: Pos, in_for: bool) -> (s: ^S_Var, ok: bool) {
	s = mk(p, S_Var, pos)
	s.kind = kind
	decl_kind: Decl_Kind
	switch kind {
	case .Var: decl_kind = .Var
	case .Let: decl_kind = .Let
	case .Const, .Using, .Await_Using: decl_kind = .Const
	}
	mark := len(p.declarators)
	for {
		d: Declarator
		d.pos = p.tok.pos
		if kind >= .Using && p.tok.kind < .Escaped_Keyword { return nil, p_unexpected(p) }
		d.target = p_binding(p, decl_kind) or_return
		if p_eat(p, .Assign) {
			d.init = p_value(p, in_for) or_return
		} else if !(in_for && len(p.declarators) == mark && (p.tok.kind == .In || p_is_word(p, .Of))) {
			_, plain := pattern_expr(d.target)
			if kind >= .Const || !plain { return nil, p_fail(p, p.tok.pos, plain ? "Missing initializer in const declaration" : "Missing initializer in destructuring declaration") }
		}
		append_one(&p.declarators, d)
		if !p_eat(p, .Comma) { break }
	}
	s.decls = take(p, &p.declarators, mark)
	set_end(s, p.prev_end)
	return s, true
}

@(private) p_var :: proc(p: ^Parser, kind: Var_Kind, pos: Pos) -> (out: Stmt, ok: bool) {
	s := p_var_list(p, kind, pos, false) or_return
	p_semi(p) or_return
	set_end(s, p.prev_end)
	return s, true
}

@(private) p_function_decl :: proc(p: ^Parser, place: Stmt_Place, pos: Pos, is_async: bool) -> (out: Stmt, ok: bool) {
	wrap := place == .If_Branch
	if !in_list(place) && !(!p.strict && !is_async && (wrap || place == .Label_List)) {
		return nil, p_fail(p, pos, "Function declarations are not allowed in a single-statement context")
	}
	lex_next(p)
	is_gen := p.tok.kind == .Mul
	if is_gen {
		if !in_list(place) { return nil, p_unexpected(p) }
		lex_next(p)
	}
	name, name_pos := p_binding_name(p) or_return
	b: ^S_Block
	block: Block_State
	if wrap {
		b = mk(p, S_Block, pos)
		block = p_open_block(p, .Block)
		b.scope = p.scope
	}
	s := mk(p, S_Func, pos)
	s.fn = p_function(p, .Normal, pos, name, name_pos, is_async, is_gen) or_return
	set_end(s, p.prev_end)
	p_declare_function(p, s, name_pos) or_return
	if !wrap { return s, true }
	b.body = make([]Stmt, 1)
	b.body[0] = s
	set_end(b, p.prev_end)
	return b, p_close_block(p, block)
}

@(private) p_for :: proc(p: ^Parser) -> (out: Stmt, ok: bool) {
	pos := p.tok.pos
	p_mark_loop_labels(p, pos)
	lex_next(p)
	is_await := false
	if p.tok.kind == .Await {
		if !p.fn.is_async || p.tok.escaped || p.fn.no_await { return nil, p_unexpected(p) }
		p.fn.await_pos = p.tok.pos + 1
		is_await = true
		lex_next(p)
	}
	p_expect(p, .LParen) or_return
	head := p.tok.pos
	kind: Maybe(Var_Kind)
	block: Block_State
	#partial switch p.tok.kind {
	case .Var: kind = .Var
	case .Const: kind = .Const
	case .Let:
		if p.tok.escaped { break }
		mark := p_mark(p)
		lex_next(p)
		if p.tok.kind == .LBracket || p.tok.kind == .LBrace || p.tok.kind >= .Escaped_Keyword {
			of_let := p_is_word(p, .Of)
			if of_let {
				lex_next(p)
				of_let = p.tok.kind != .Assign && p.tok.kind != .Semi && p.tok.kind != .Comma && p.tok.kind != .In && !p_is_word(p, .Of)
			}
			if !of_let { kind = .Let }
		}
		p_reset(p, mark)
	case .Using, .Await: if k, declares := p_using_kind(p, true); declares { kind = k }
	}
	init: Stmt
	left: Expr
	if k, declares := kind.?; declares {
		if k == .Await_Using {
			if p.fn.no_await { return nil, p_unexpected(p) }
			p.fn.await_pos = p.tok.pos + 1
			lex_next(p)
		}
		lex_next(p)
		if k != .Var { block = p_open_block(p, .Block) }
		v := p_var_list(p, k, head, true) or_return
		if p.tok.kind == .In || p_is_word(p, .Of) {
			if len(v.decls) != 1 { return nil, p_fail(p, head, "Invalid left-hand side in for-loop: must have a single binding") }
			d := v.decls[0]
			if d.init != nil {
				_, plain := pattern_expr(d.target)
				if p.tok.kind != .In || k != .Var || p.strict || !plain { return nil, p_fail(p, head, "for-loop variable declaration may not have an initializer") }
			}
			if k >= .Using && p.tok.kind == .In { return nil, p_unexpected(p) }
			return p_for_each(p, pos, kind, d.target, d.init, is_await, block)
		}
		init = v
	} else if p.tok.kind != .Semi {
		first := p.tok
		saved := p.cover_error
		p.cover_error = NO_POS
		left = p_assign(p, true) or_return
		if p.tok.kind == .In || p_is_word(p, .Of) {
			if p.tok.kind == .Of {
				if !first.escaped && first.kind == .Let { return nil, p_fail(p, first.pos, "The left-hand side of a for-of loop may not be 'let'") }
				id, is_ident := as(left, E_Ident)
				if !is_await && is_ident && !first.escaped && ident_name(id) == "async" { return nil, p_fail(p, first.pos, "The left-hand side of a for-of loop may not be 'async'") }
			}
			target := p_to_target(p, left) or_return
			#partial switch tag(left) {
			case .E_Array, .E_Object:
			case: p_cover_ok(p) or_return
			}
			p.cover_error = saved
			return p_for_each(p, pos, nil, target, nil, is_await, block)
		}
		p_cover_ok(p) or_return
		p.cover_error = saved
		if p.tok.kind == .Comma {
			mark := len(p.exprs)
			append_one(&p.exprs, left)
			for p_eat(p, .Comma) {
				x := p_value(p, true) or_return
				append_one(&p.exprs, x)
			}
			seq := mk(p, E_Seq, head)
			seq.exprs = take(p, &p.exprs, mark)
			left = seq
		}
		s := mk(p, S_Expr, head)
		s.x = left
		init = s
	}
	if is_await { return nil, p_unexpected(p) }
	s := mk(p, S_For, pos)
	s.init = init
	s.scope = block.scope
	p_expect(p, .Semi) or_return
	if p.tok.kind != .Semi { s.test = p_expr(p) or_return }
	p_expect(p, .Semi) or_return
	if p.tok.kind != .RParen { s.update = p_expr(p) or_return }
	p_expect(p, .RParen) or_return
	s.body = p_loop_body(p) or_return
	if block.scope != nil { p_close_block(p, block) or_return }
	set_end(s, p.prev_end)
	return s, true
}

@(private) p_for_each :: proc(p: ^Parser, pos: Pos, kind: Maybe(Var_Kind), target: Pattern, init: Expr, is_await: bool, block: Block_State) -> (out: Stmt, ok: bool) {
	is_in := p.tok.kind == .In
	if is_in && is_await { return nil, p_unexpected(p) }
	lex_next(p)
	x: Expr
	if is_in { x = p_expr(p) or_return } else { x = p_value(p) or_return }
	p_expect(p, .RParen) or_return
	body := p_loop_body(p) or_return
	if block.scope != nil { p_close_block(p, block) or_return }
	if is_in {
		s := mk(p, S_ForIn, pos)
		s.kind, s.target, s.init, s.x, s.body, s.scope = kind, target, init, x, body, block.scope
		return s, true
	}
	s := mk(p, S_ForOf, pos)
	s.kind, s.target, s.x, s.body, s.is_await, s.scope = kind, target, x, body, is_await, block.scope
	return s, true
}

@(private) p_try :: proc(p: ^Parser) -> (out: Stmt, ok: bool) {
	pos := p.tok.pos
	lex_next(p)
	s := mk(p, S_Try, pos)
	s.block = p_block(p) or_return
	if p_eat(p, .Catch) {
		block := p_open_block(p, .Catch)
		s.param_scope = p.scope
		if p_eat(p, .LParen) {
			s.param = p_binding(p, .Catch_Param) or_return
			p_expect(p, .RParen) or_return
		}
		s.handler = p_block(p) or_return
		_, simple := pattern_expr(s.param)
		p_close_block(p, block, simple) or_return
	}
	if p_eat(p, .Finally) { s.finalizer = p_block(p) or_return }
	if s.handler == nil && s.finalizer == nil { return nil, p_fail(p, p.tok.pos, "Missing catch or finally after try") }
	set_end(s, p.prev_end)
	return s, true
}

@(private) p_switch :: proc(p: ^Parser) -> (out: Stmt, ok: bool) {
	pos := p.tok.pos
	lex_next(p)
	s := mk(p, S_Switch, pos)
	s.x = p_paren_expr(p) or_return
	p_expect(p, .LBrace) or_return
	block := p_open_block(p, .Block)
	s.scope = p.scope
	p.fn.breakables += 1
	cases := make([dynamic]Case)
	seen_default := false
	for p.tok.kind != .RBrace {
		c: Case
		if p_eat(p, .Case) {
			c.test = p_expr(p) or_return
		} else {
			if p.tok.kind != .Default { return nil, p_unexpected(p) }
			if seen_default { return nil, p_fail(p, p.tok.pos, "More than one default clause in switch statement") }
			seen_default = true
			lex_next(p)
		}
		p_expect(p, .Colon) or_return
		mark := len(p.stmts)
		for p.tok.kind != .Case && p.tok.kind != .Default && p.tok.kind != .RBrace {
			x := p_statement(p, .Case_List) or_return
			append_one(&p.stmts, x)
		}
		c.body = take(p, &p.stmts, mark)
		append_one(&cases, c)
	}
	s.cases = cases[:]
	p.fn.breakables -= 1
	p_close_block(p, block) or_return
	lex_next(p)
	set_end(s, p.prev_end)
	return s, true
}

@(private) p_expect_word :: proc(p: ^Parser, k: Tok) -> bool {
	if !p_is_word(p, k) { return p_unexpected(p) }
	lex_next(p)
	return true
}

@(private) is_well_formed :: proc "contextless" (s: string) -> bool {
	for i := 0; i + 1 < len(s); i += 1 {
		if s[i] == 0xed && s[i + 1] >= 0xa0 { return false }
	}
	return true
}

@(private) p_module_name :: proc(p: ^Parser) -> (name: string, ok: bool) {
	if p.tok.kind == .Str {
		if !is_well_formed(p.tok.str) { return "", p_fail(p, p.tok.pos, "Invalid module export name: contains unpaired surrogate character") }
	} else if p.tok.kind < FIRST_NAME { return "", p_unexpected(p) }
	name = p.tok.str
	lex_next(p)
	return name, true
}

@(private) p_from :: proc(p: ^Parser) -> (from: string, attrs: [][2]string, ok: bool) {
	if p.tok.kind != .Str { return "", nil, p_unexpected(p) }
	from = p.tok.str
	lex_next(p)
	if p_eat(p, .With) {
		p_expect(p, .LBrace) or_return
		list := make([dynamic][2]string)
		for p.tok.kind != .RBrace {
			if p.tok.kind != .Str && p.tok.kind < FIRST_NAME { return "", nil, p_unexpected(p) }
			key, key_pos := p.tok.str, p.tok.pos
			lex_next(p)
			p_expect(p, .Colon) or_return
			if p.tok.kind != .Str { return "", nil, p_unexpected(p) }
			for a in list { if a[0] == key { return "", nil, p_fail(p, key_pos, "Import attributes has a duplicate key") } }
			append_one(&list, [2]string{key, p.tok.str})
			lex_next(p)
			if p.tok.kind != .RBrace { p_expect(p, .Comma) or_return }
		}
		lex_next(p)
		attrs = list[:]
	}
	return from, attrs, p_semi(p)
}

@(private) p_import :: proc(p: ^Parser, pos: Pos) -> (out: Stmt, ok: bool) {
	s := mk(p, S_Import, pos)
	if p.tok.kind != .Str {
		specs := make([dynamic]Import_Spec)
		more := true
		if p.tok.kind >= .Escaped_Keyword {
			local, local_pos := p_binding_name(p) or_return
			append_one(&specs, Import_Spec{imported = "default", local = local, pos = local_pos})
			more = p_eat(p, .Comma)
		}
		if more {
			if p_eat(p, .Mul) {
				p_expect_word(p, .As) or_return
				local, local_pos := p_binding_name(p) or_return
				append_one(&specs, Import_Spec{imported = "*", local = local, pos = local_pos, star = true})
			} else {
				p_expect(p, .LBrace) or_return
				for p.tok.kind != .RBrace {
					word := p.tok
					imported := p_module_name(p) or_return
					spec := Import_Spec{imported = imported, local = imported, pos = word.pos}
					if p_is_word(p, .As) {
						lex_next(p)
						spec.local, spec.pos = p_binding_name(p) or_return
					} else {
						if word.kind < .Escaped_Keyword { return nil, p_fail(p, word.pos, "Unexpected token in import specifier") }
						if e := p_binding_word_error(p, &word); e != "" { return nil, p_fail(p, word.pos, e) }
					}
					append_one(&specs, spec)
					if p.tok.kind != .RBrace { p_expect(p, .Comma) or_return }
				}
				lex_next(p)
			}
		}
		for spec in specs { p_declare(p, spec.local, .Import, spec.pos) or_return }
		s.specs = specs[:]
		p_expect_word(p, .From) or_return
	}
	s.from, s.attrs = p_from(p) or_return
	set_end(s, p.prev_end)
	return s, true
}

@(private) p_add_export :: proc(p: ^Parser, specs: ^[dynamic]Export_Spec, spec: Export_Spec) -> bool {
	if spec.exported in p.exported { return p_fail(p, spec.pos, strings.concatenate({"Duplicate export of '", spec.exported, "'"})) }
	p.exported[spec.exported] = spec.pos
	append_one(specs, spec)
	return true
}

@(private) p_export_targets :: proc(p: ^Parser, specs: ^[dynamic]Export_Spec, t: Pattern) -> bool {
	#partial switch tag(t) {
	case .None:
	case .P_Array:
		x := (^P_Array)(t)
		for el in x.elems {
			if el, present := el.?; present { p_export_targets(p, specs, el.target) or_return }
		}
		if x.rest != nil { return p_export_targets(p, specs, x.rest) }
	case .P_Object:
		x := (^P_Object)(t)
		for prop in x.props { p_export_targets(p, specs, prop.value.target) or_return }
		if x.rest != nil { return p_export_targets(p, specs, x.rest) }
	case:
		x := t
		id := as(x, E_Ident)
		return p_add_export(p, specs, {local = ident_name(id), exported = ident_name(id), pos = id.pos})
	}
	return true
}

@(private) p_export :: proc(p: ^Parser) -> (out: Stmt, ok: bool) {
	pos := p.tok.pos
	lex_next(p)
	s := mk(p, S_Export, pos)
	specs := make([dynamic]Export_Spec)
	at := p.tok.pos
	#partial switch p.tok.kind {
	case .Mul:
		lex_next(p)
		if p_is_word(p, .As) {
			lex_next(p)
			name_pos := p.tok.pos
			name := p_module_name(p) or_return
			p_add_export(p, &specs, {local = "*", exported = name, pos = name_pos, star = true}) or_return
		} else {
			append_one(&specs, Export_Spec{pos = at, star = true})
		}
		p_expect_word(p, .From) or_return
		s.has_from = true
		s.from, s.attrs = p_from(p) or_return
	case .LBrace:
		lex_next(p)
		words := make([dynamic]Token)
		for p.tok.kind != .RBrace {
			word := p.tok
			append_one(&words, word)
			spec := Export_Spec{pos = word.pos}
			spec.local = p_module_name(p) or_return
			spec.exported = spec.local
			if p_is_word(p, .As) {
				lex_next(p)
				spec.exported = p_module_name(p) or_return
			}
			p_add_export(p, &specs, spec) or_return
			if p.tok.kind != .RBrace { p_expect(p, .Comma) or_return }
		}
		lex_next(p)
		if p_is_word(p, .From) {
			lex_next(p)
			s.has_from = true
			s.from, s.attrs = p_from(p) or_return
		} else {
			for &word, i in words {
				if word.kind < .Escaped_Keyword { return nil, p_fail(p, word.pos, "Unexpected token in export specifier") }
				if e := p_word_error(p, &word); e != "" { return nil, p_fail(p, word.pos, e) }
				append_one(&p.local_exports, Private_Ref{specs[i].local, word.pos})
			}
			p_semi(p) or_return
		}
	case .Default:
		lex_next(p)
		s.is_default = true
		local := p_export_default(p, s) or_return
		p_add_export(p, &specs, {local = local, exported = "default", pos = at}) or_return
	case .Var, .Const, .Let, .Class, .Function, .Async:
		s.decl = p_statement(p, .List) or_return
		#partial switch tag(s.decl) {
		case .S_Var: d := (^S_Var)(s.decl); for decl in d.decls { p_export_targets(p, &specs, decl.target) or_return }
		case .S_Func: d := (^S_Func)(s.decl); p_add_export(p, &specs, {local = d.fn.name, exported = d.fn.name, pos = d.pos}) or_return
		case .S_Class: d := (^S_Class)(s.decl); p_add_export(p, &specs, {local = d.class.name, exported = d.class.name, pos = d.pos}) or_return
		case: return nil, p_fail(p, at, "Unexpected token after export")
		}
	case: return nil, p_unexpected(p)
	}
	s.specs = specs[:]
	set_end(s, p.prev_end)
	return s, true
}

DEFAULT_EXPORT_NAME :: "*default*"

@(private) p_export_default :: proc(p: ^Parser, s: ^S_Export) -> (local: string, ok: bool) {
	pos := p.tok.pos
	is_async := false
	if p_is_word(p, .Async) {
		mark := p_mark(p)
		lex_next(p)
		is_async = p.tok.kind == .Function && !p.tok.nl
		if !is_async { p_reset(p, mark) }
	}
	if p.tok.kind == .Function {
		lex_next(p)
		is_gen := p_eat(p, .Mul)
		name := ""
		name_pos := pos
		if p.tok.kind != .LParen { name, name_pos = p_binding_name(p) or_return }
		f := mk(p, S_Func, pos)
		f.fn = p_function(p, .Normal, pos, name, name_pos, is_async, is_gen) or_return
		set_end(f, p.prev_end)
		s.decl = f
		if name != "" { return name, p_declare_function(p, f, name_pos) }
		scope_add(p.scope, DEFAULT_EXPORT_NAME, .Function, pos, f.fn, pool = &p.decl_pool)
		return DEFAULT_EXPORT_NAME, true
	}
	if p.tok.kind == .Class {
		c := mk(p, S_Class, pos)
		c.class = p_class(p, true, true) or_return
		set_end(c, p.prev_end)
		s.decl = c
		local = c.class.name == "" ? DEFAULT_EXPORT_NAME : c.class.name
		return local, p_declare(p, local, .Class, pos)
	}
	s.default_expr = p_value(p) or_return
	scope_add(p.scope, DEFAULT_EXPORT_NAME, .Let, pos, pool = &p.decl_pool)
	return DEFAULT_EXPORT_NAME, p_semi(p)
}
