package day

NORMAL_COMPLETION, THROW_COMPLETION :: 0, 1

always_completes :: proc(s: Stmt) -> bool {
	#partial switch tag(s) {
	case .S_Expr, .S_If, .S_For, .S_ForIn, .S_ForOf, .S_While, .S_DoWhile, .S_Switch, .S_Try, .S_With: return true
	case .S_Block: x := (^S_Block)(s); for b in x.body { if always_completes(b) { return true } }
	}
	return false
}

ends_abruptly :: proc(s: Stmt) -> bool {
	#partial switch tag(s) {
	case .S_Return, .S_Throw, .S_Break, .S_Continue: return true
	case .S_Block:
		x := (^S_Block)(s)
		for b in x.body {
			if v, ok := as(b, S_Var); ok && v.kind >= .Using { return false }
			if ends_abruptly(b) { return true }
		}
	case .S_If: x := (^S_If)(s); return x.else_ != nil && ends_abruptly(x.then) && ends_abruptly(x.else_)
	}
	return false
}

can_break :: proc(g: ^Gen) -> bool {
	for c in g.ctl { if c.kind <= .Labelled { return true } }
	return false
}

gen_list :: proc(g: ^Gen, e: ^Env, body: []Stmt, is_program := false) {
	saved_env := g.env
	if e != nil { g.env = e }
	defer g.env = saved_env
	disposal, saved_disposal := open_disposal(g, body), g.disposal
	if disposal != nil { g.disposal = disposal.reg }
	completion := g.completion
	settled := 0
	if completion != NO_REG && !can_break(g) {
		#reverse for s, i in body { if always_completes(s) { settled = i; break } }
	}
	cursor := 0
	for s, i in body {
		if e != nil { create_functions(g, e, i, &cursor) }
		if i < settled { g.completion = NO_REG }
		gen_stmt(g, s)
		g.completion = completion
		if ends_abruptly(s) { break }
	}
	if disposal != nil { close_disposal(g, disposal); g.disposal = saved_disposal }
}

scope_env :: proc(s: ^Scope) -> ^Env { return s != nil && len(s.decls) != 0 ? (^Env)(s.user) : nil }

gen_block :: proc(g: ^Gen, scope: ^Scope, body: []Stmt) {
	mark, top := g.next, g.local_top
	e := scope_env(scope)
	if e != nil { enter_scope(g, e) }
	gen_list(g, e, body)
	g.next, g.local_top = mark, top
}

reset_completion :: proc(g: ^Gen) { if g.completion != NO_REG { load_prim(g, g.completion, UNDEFINED) } }

gen_stmt :: proc(g: ^Gen, stmt: Stmt) {
	mark := g.next
	defer g.next = mark
	#partial switch tag(stmt) {
	case .S_Expr:
		s := (^S_Expr)(stmt)
		g.pos = s.pos
		if g.completion != NO_REG { expr_to(g, s.x, g.completion) } else { expr_void(g, s.x) }
	case .S_Var: s := (^S_Var)(stmt); gen_var(g, s)
	case .S_Func: s := (^S_Func)(stmt); if s.annexb_hoist { gen_annexb_hoist(g, s) }
	case .S_Class:
		s := (^S_Class)(stmt)
		g.pos = s.pos
		b := env_find(g.env, s.class.name)
		t := temp(g)
		gen_class(g, s.class, t, s.class.name)
		init_binding(g, b, t)
	case .S_Block: s := (^S_Block)(stmt); gen_block(g, s.scope, s.body)
	case .S_If: s := (^S_If)(stmt); gen_if(g, s)
	case .S_For: s := (^S_For)(stmt); gen_for(g, s)
	case .S_ForIn: s := (^S_ForIn)(stmt); gen_for_in(g, s)
	case .S_ForOf: s := (^S_ForOf)(stmt); gen_for_of(g, s)
	case .S_While: s := (^S_While)(stmt); gen_while(g, s)
	case .S_DoWhile: s := (^S_DoWhile)(stmt); gen_do_while(g, s)
	case .S_Return: s := (^S_Return)(stmt); gen_return_stmt(g, s)
	case .S_Break: s := (^S_Break)(stmt); leave_to(g, Exit{target = break_target(g, s.label)}, NO_REG)
	case .S_Continue: s := (^S_Continue)(stmt); leave_to(g, Exit{is_continue = true, target = continue_target(g, s.label)}, NO_REG)
	case .S_Throw:
		s := (^S_Throw)(stmt)
		v := expr_any(g, s.x)
		g.pos = s.pos
		emit(g, .Throw, v)
	case .S_Try: s := (^S_Try)(stmt); gen_try(g, s)
	case .S_Switch: s := (^S_Switch)(stmt); gen_switch(g, s)
	case .S_Labeled: s := (^S_Labeled)(stmt); gen_labelled(g, s)
	case .S_With: s := (^S_With)(stmt); gen_with(g, s)
	case .S_Empty, .S_Import:
	case .S_Debugger: emit(g, .Nop)
	case .S_Export: s := (^S_Export)(stmt); gen_export(g, s)
	}
}

gen_annexb_hoist :: proc(g: ^Gen, s: ^S_Func) {
	t := temp(g)
	load_binding(g, env_find(g.env, s.fn.name), false, t)
	id := make_node(E_Ident, s.pos, s.pos)
	name_ident(&id, s.fn.name, s.pos + Pos(len(s.fn.name)))
	id.ref = Ref(uintptr(g.r.notes[s]))
	store_ident(g, &id, resolve_dyn(g, &id), t)
}

gen_export :: proc(g: ^Gen, s: ^S_Export) {
	b := s.is_default ? env_find(g.fn.body_env, "*default*") : nil
	t := temp(g)
	switch {
	case s.default_expr != nil: expr_named(g, s.default_expr, "default", t)
	case s.decl != nil:
		c, ok := as(s.decl, S_Class)
		if !ok || c.class.name != "" { gen_stmt(g, s.decl); return }
		gen_class(g, c.class, t, "default")
	case: return
	}
	init_binding(g, b, t)
}

is_void_value :: proc(e: Expr) -> bool {
	#partial switch tag(e) {
	case .E_Func, .E_Num, .E_Str: return true
	case .E_Paren: x := (^E_Paren)(e); return is_void_value(x.x)
	}
	return false
}

value_named :: proc(g: ^Gen, e: Expr, name: string) -> int {
	if !is_anonymous_fn(e) { return expr_any(g, e) }
	t := temp(g)
	expr_named(g, e, name, t)
	return t
}

gen_var :: proc(g: ^Gen, s: ^S_Var) {
	for d in s.decls {
		mark := g.next
		defer g.next = mark
		g.pos = d.pos
		id, simple := simple_target(d.target)
		if !simple {
			mode: Pattern_Mode = s.kind == .Var ? .Assign : .Declare
			if !gen_literal_pattern(g, d.target, d.init, mode) { gen_pattern(g, d.target, pattern_source(g, d.target, d.init), mode) }
			continue
		}
		if s.kind == .Var {
			if d.init == nil { continue }
			if b, tdz, ok := simple_local(g, id); ok && !tdz { expr_into_local(g, d.init, ident_name(id), b); continue }
			dyn := resolve_dyn(g, id)
			v := value_named(g, d.init, ident_name(id))
			store_ident(g, id, dyn, v)
			continue
		}
		b := ref_binding(id.ref)
		if s.kind >= .Using {
			v := temp(g)
			expr_named(g, d.init, ident_name(id), v)
			g.pos = d.pos
			emit(g, .UsingAdd, g.disposal, v, 0, s.kind == .Await_Using ? 1 : 0)
			init_binding(g, b, v)
			continue
		}
		plain := is_plain_local(g, b)
		if d.init == nil {
			if plain {
				if b.early || b.needs_undefined { load_prim(g, b.reg, UNDEFINED) }
			} else if b.touched || b.global {
				t := temp(g)
				load_prim(g, t, UNDEFINED)
				init_binding(g, b, t)
			}
			continue
		}
		if plain { expr_into_local(g, d.init, ident_name(id), b); continue }
		if !b.touched && !b.global {
			if !is_void_value(d.init) { value_named(g, d.init, ident_name(id)) }
			continue
		}
		init_binding(g, b, value_named(g, d.init, ident_name(id)))
	}
}

break_target :: proc(g: ^Gen, label: string) -> int {
	#reverse for c, i in g.ctl {
		if label == "" { if c.kind <= .Breakable { return i } } else { for l in c.labels { if l == label { return i } } }
	}
	return -1
}

continue_target :: proc(g: ^Gen, label: string) -> int {
	#reverse for c, i in g.ctl {
		if c.kind != .Loop { continue }
		if label == "" { return i }
		for l in c.labels { if l == label { return i } }
	}
	return -1
}

direct_exit :: proc(g: ^Gen, stmt: Stmt) -> (l: Label, ok: bool) {
	target: int
	is_continue := false
	#partial switch tag(stmt) {
	case .S_Block:
		s := (^S_Block)(stmt)
		if len(s.body) != 1 || scope_env(s.scope) != nil { return }
		return direct_exit(g, s.body[0])
	case .S_Break: s := (^S_Break)(stmt); target = break_target(g, s.label)
	case .S_Continue: s := (^S_Continue)(stmt); target, is_continue = continue_target(g, s.label), true
	case: return
	}
	for c in g.ctl[target + 1:] { if c.kind >= .Iterator && c.kind != .Catch { return } }
	return is_continue ? g.ctl[target].cont : g.ctl[target].brk, true
}

gen_if :: proc(g: ^Gen, s: ^S_If) {
	reset_completion(g)
	if t := const_truth(g, s.test); t != .Unknown {
		branch := t == .True ? s.then : s.else_
		if branch != nil { gen_stmt(g, branch) }
		return
	}
	if l, ok := direct_exit(g, s.then); ok {
		cond_jump(g, s.test, true, l)
		if s.else_ != nil { gen_stmt(g, s.else_) }
		return
	}
	if s.else_ != nil {
		if l, ok := direct_exit(g, s.else_); ok {
			cond_jump(g, s.test, false, l)
			gen_stmt(g, s.then)
			return
		}
	}
	other := new_label(g)
	cond_jump(g, s.test, false, other)
	gen_stmt(g, s.then)
	if s.else_ == nil { bind(g, other); return }
	done := new_label(g)
	if !ends_abruptly(s.then) { jump(g, done) }
	bind(g, other)
	gen_stmt(g, s.else_)
	bind(g, done)
}

take_labels :: proc(g: ^Gen) -> []string {
	labels := make([]string, len(g.pending_labels))
	copy(labels, g.pending_labels[:])
	clear(&g.pending_labels)
	return labels
}

gen_labelled :: proc(g: ^Gen, s: ^S_Labeled) {
	append_one(&g.pending_labels, s.label)
	#partial switch tag(s.body) {
	case .S_Labeled, .S_For, .S_ForIn, .S_ForOf, .S_While, .S_DoWhile, .S_Switch: gen_stmt(g, s.body); return
	}
	done := new_label(g)
	push_ctl(g, Ctl{kind = .Labelled, labels = take_labels(g), brk = done})
	gen_stmt(g, s.body)
	pop_ctl(g)
	bind(g, done)
}

Loop_State :: struct { top: int, hoisted: [dynamic]^Binding }

open_loop :: proc(g: ^Gen, node: rawptr) -> (s: Loop_State) {
	s.top = g.local_top
	l := (^Loop)(g.r.notes[node])
	if l == nil { return }
	for b in list_of(l.hoist) {
		if b.boxed || b.global || b.literal != nil || in_module_slot(b) || is_cached(g, b) { continue }
		if _, ok := through_callee(g, b); ok { continue }
		r := temp(g)
		load_binding(g, b, false, r)
		cache_reg(g, b, r)
		append_one(&s.hoisted, b)
	}
	g.local_top = g.next
	return
}

close_loop :: proc(g: ^Gen, s: ^Loop_State) {
	for b in s.hoisted { cache_reg(g, b, NO_REG) }
	g.local_top = s.top
}

is_cheap_test :: proc(e: Expr) -> bool {
	#partial switch tag(e) {
	case .E_Num, .E_Str, .E_Lit: return true
	case .E_Ident: x := (^E_Ident)(e); return x.ref == 0 || !ref_dynamic(x.ref)
	case .E_Paren: x := (^E_Paren)(e); return is_cheap_test(x.x)
	case .E_Member: x := (^E_Member)(e); return is_cheap_test(x.obj)
	case .E_Index: x := (^E_Index)(e); return is_cheap_test(x.obj) && is_cheap_test(x.index)
	case .E_Update: x := (^E_Update)(e); return is_cheap_test(x.x)
	case .E_Unary: x := (^E_Unary)(e); return x.op == .Not && is_cheap_test(x.x)
	case .E_Binary: x := (^E_Binary)(e); return is_cheap_test(x.l) && is_cheap_test(x.r)
	}
	return false
}

starts_true :: proc(init: Stmt, test: Expr) -> bool {
	v, is_var := as(init, S_Var)
	t, is_binary := as(test, E_Binary)
	if !is_var || !is_binary { return false }
	id, is_id := as(t.l, E_Ident)
	if !is_id || id.ref == 0 || ref_binding(id.ref) == nil || ref_dynamic(id.ref) { return false }
	r, known := const_number(t.r)
	if !known { return false }
	from: Maybe(f64)
	for d in v.decls {
		if d.init == nil { continue }
		x, constant := const_number(d.init)
		target, simple := simple_target(d.target)
		if !simple || (!constant && target.ref != 0 && ref_binding(target.ref) == ref_binding(id.ref)) { return false }
		if ident_name(target) == ident_name(id) && target.ref != 0 && ref_binding(target.ref) == ref_binding(id.ref) { from = x } else if !constant { return false }
	}
	l, ok := from.?
	if !ok { return false }
	#partial switch t.op {
	case .Lt: return l < r
	case .Le: return l <= r
	case .Gt: return l > r
	case .Ge: return l >= r
	case .Ne, .SNe: return l != r
	}
	return false
}

enter_test :: proc(g: ^Gen, test: Expr, brk, cond: Label) {
	if const_truth(g, test) == .True { return }
	if is_cheap_test(test) || const_truth(g, test) == .False { cond_jump(g, test, false, brk) } else { jump(g, cond) }
}

gen_while :: proc(g: ^Gen, s: ^S_While) {
	reset_completion(g)
	labels := take_labels(g)
	state := open_loop(g, s)
	defer close_loop(g, &state)
	body, cont, brk := new_label(g), new_label(g), new_label(g)
	enter_test(g, s.test, brk, cont)
	bind(g, body)
	push_ctl(g, Ctl{kind = .Loop, labels = labels, brk = brk, cont = cont})
	gen_stmt(g, s.body)
	pop_ctl(g)
	bind(g, cont)
	cond_jump(g, s.test, true, body)
	bind(g, brk)
}

gen_do_while :: proc(g: ^Gen, s: ^S_DoWhile) {
	reset_completion(g)
	labels := take_labels(g)
	state := open_loop(g, s)
	defer close_loop(g, &state)
	body, cont, brk := new_label(g), new_label(g), new_label(g)
	bind(g, body)
	push_ctl(g, Ctl{kind = .Loop, labels = labels, brk = brk, cont = cont})
	gen_stmt(g, s.body)
	pop_ctl(g)
	bind(g, cont)
	cond_jump(g, s.test, true, body)
	bind(g, brk)
}

fresh_boxes :: proc(g: ^Gen, e: ^Env, header_only: bool) {
	if e == nil { return }
	for &d in e.scope.decls {
		b := (^Binding)(d.user)
		if b.kind != .Let || !b.boxed || !b.reassigned || b.reg < 0 || (header_only && !b.header_captured) { continue }
		t := temp(g)
		emit(g, .GetBox, t, b.reg, 0, MAY_BE_EMPTY)
		emit(g, .NewBox, b.reg, t)
		g.next = t
	}
}

gen_for :: proc(g: ^Gen, s: ^S_For) {
	reset_completion(g)
	labels := take_labels(g)
	mark, top := g.next, g.local_top
	defer g.next, g.local_top = mark, top
	saved_env, saved_disposal := g.env, g.disposal
	defer g.env, g.disposal = saved_env, saved_disposal
	e := scope_env(s.scope)
	if e != nil { enter_scope(g, e); g.env = e }
	disposal: ^Disposal
	if s.init != nil {
		disposal = open_disposal(g, {s.init})
		if disposal != nil { g.disposal = disposal.reg }
		completion := g.completion
		g.completion = NO_REG
		gen_stmt(g, s.init)
		g.completion = completion
	}
	state := open_loop(g, s)
	fresh_boxes(g, e, true)
	body, cont, cond, brk := new_label(g), new_label(g), new_label(g), new_label(g)
	if s.test != nil && !starts_true(s.init, s.test) { enter_test(g, s.test, brk, cond) }
	bind(g, body)
	push_ctl(g, Ctl{kind = .Loop, labels = labels, brk = brk, cont = cont})
	gen_stmt(g, s.body)
	pop_ctl(g)
	bind(g, cont)
	fresh_boxes(g, e, false)
	if s.update != nil { expr_void(g, s.update) }
	bind(g, cond)
	if s.test != nil { cond_jump(g, s.test, true, body) } else { jump(g, body) }
	bind(g, brk)
	close_loop(g, &state)
	if disposal != nil { close_disposal(g, disposal) }
}

gen_each_source :: proc(g: ^Gen, scope: ^Scope, x: Expr) -> int {
	if scope != nil {
		enter_scope(g, (^Env)(g.r.notes[scope]))
	}
	return expr_any(g, x)
}

Each :: struct { env: ^Env, item: int, disposal: ^Disposal, saved_env: ^Env, saved_disposal: int }

open_each :: proc(g: ^Gen, kind: Maybe(Var_Kind), target: Pattern, scope: ^Scope) -> (each: Each) {
	k, declares := kind.?
	lexical := declares && k != .Var
	each.saved_env, each.saved_disposal = g.env, g.disposal
	each.item = temp(g)
	g.local_top = g.next
	if lexical {
		each.env = scope_env(scope)
		if each.env != nil { enter_scope(g, each.env); g.env = each.env }
	}
	if lexical && k >= .Using {
		each.disposal = begin_disposal(g, k == .Await_Using)
		g.disposal = each.disposal.reg
		b := ref_binding(as(pattern_expr(target), E_Ident).ref)
		emit(g, .UsingAdd, g.disposal, each.item, 0, k == .Await_Using ? 1 : 0)
		init_binding(g, b, each.item)
		return
	}
	if id, simple := simple_target(target); simple && lexical {
		if !ref_binding(id.ref).touched { return }
		if is_plain_local(g, ref_binding(id.ref)) && !ref_binding(id.ref).early { each.item = ref_binding(id.ref).reg; return }
	}
	gen_pattern(g, target, each.item, lexical ? .Declare : .Assign)
	return
}

close_each :: proc(g: ^Gen, each: ^Each) {
	if each.disposal != nil { close_disposal(g, each.disposal) }
	g.env, g.disposal = each.saved_env, each.saved_disposal
}

gen_for_in :: proc(g: ^Gen, s: ^S_ForIn) {
	reset_completion(g)
	labels := take_labels(g)
	mark, top := g.next, g.local_top
	defer g.next, g.local_top = mark, top
	if s.init != nil {
		id, _ := simple_target(s.target)
		dyn := resolve_dyn(g, id)
		store_ident(g, id, dyn, value_named(g, s.init, ident_name(id)))
		g.next = mark
	}
	at := alloc_regs(g, 2)
	v := gen_each_source(g, s.scope, s.x)
	from, _ := span(s.x)
	g.pos = from
	emit(g, .ForInPrep, at, v)
	state := open_loop(g, s)
	defer close_loop(g, &state)
	body, next, brk := new_label(g), new_label(g), new_label(g)
	jump(g, next)
	bind(g, body)
	push_ctl(g, Ctl{kind = .Loop, labels = labels, brk = brk, cont = next})
	each := open_each(g, s.kind, s.target, s.scope)
	gen_stmt(g, s.body)
	close_each(g, &each)
	pop_ctl(g)
	bind(g, next)
	g.pos = from
	jump_ab(g, .ForInNext, each.item, at, body)
	bind(g, brk)
}

jumped_to :: proc(g: ^Gen, l: Label, since: int) -> bool {
	for p in g.patches[since:] { if p.label == l { return true } }
	return false
}

gen_for_of :: proc(g: ^Gen, s: ^S_ForOf) {
	reset_completion(g)
	labels := take_labels(g)
	mark, top := g.next, g.local_top
	defer g.next, g.local_top = mark, top
	it := alloc_regs(g, 3)
	v := gen_each_source(g, s.scope, s.x)
	from, _ := span(s.x)
	g.pos = from
	emit(g, .GetIter, it, v, 0, s.is_await ? 1 : 0)
	state := open_loop(g, s)
	defer close_loop(g, &state)
	body, next, brk, done := new_label(g), new_label(g), new_label(g), new_label(g)
	since := len(g.patches)
	jump(g, next)
	push_ctl(g, Ctl{kind = s.is_await ? .Async_Iterator : .Iterator, reg = it, handler = iterator_stub(g, s.is_await, it)})
	push_ctl(g, Ctl{kind = .Loop, labels = labels, brk = brk, cont = next})
	bind(g, body)
	each := open_each(g, s.kind, s.target, s.scope)
	gen_stmt(g, s.body)
	close_each(g, &each)
	pop_ctl(g)
	pop_ctl(g)
	bind(g, next)
	g.pos = from
	if s.is_await {
		f := alloc_regs(g, FRAME_SLOTS)
		mov(g, f, it + 1)
		mov(g, f + THIS_SLOT, it)
		emit(g, .CallThis, f, f, 0)
		emit(g, .Await, f, f)
		emit(g, .Check, f, 0, 0, int(Check_Kind.Iter_Result))
		get_named(g, f + 1, f, "done")
		jump_a(g, .JTrue, f + 1, done)
		get_named(g, each.item, f, "value")
		jump(g, body)
	} else { jump_ab(g, .IterNext, each.item, it, body) }
	if jumped_to(g, brk, since) {
		if !s.is_await { jump(g, done) }
		bind(g, brk)
		if s.is_await { close_async_iterator(g, it, false) } else { emit(g, .IterClose, it) }
	}
	bind(g, done)
}

gen_return_stmt :: proc(g: ^Gen, s: ^S_Return) {
	g.pos = s.pos
	cleanup := has_cleanup(g)
	if s.x == nil {
		if !cleanup && !is_generator_like(g) && g.func.kind != .Derived_Ctor { emit(g, .ReturnUndef); return }
		v := temp(g)
		load_prim(g, v, UNDEFINED)
		leave_to(g, Exit{is_return = true, target = -1}, v)
		return
	}
	return_value(g, s.x, cleanup)
}

return_value :: proc(g: ^Gen, e: Expr, cleanup: bool) {
	mark := g.next
	defer g.next = mark
	#partial switch tag(e) {
	case .E_Paren: x := (^E_Paren)(e); return_value(g, x.x, cleanup); return
	case .E_Cond:
		x := (^E_Cond)(e)
		if cleanup || is_generator_like(g) || const_truth(g, x.test) != .Unknown { break }
		other := new_label(g)
		cond_jump(g, x.test, false, other)
		return_value(g, x.then, false)
		bind(g, other)
		return_value(g, x.else_, false)
		return
	}
	v := expr_any(g, e)
	if g.func.is_async && g.func.is_generator {
		t := scratch(g, v)
		emit(g, .Await, t, v)
		v = t
	}
	leave_to(g, Exit{is_return = true, target = -1}, v)
}

Finally_State :: struct { value, state: int, entry: Label, exits: [dynamic]Exit, top: int }

open_finally :: proc(g: ^Gen) -> ^Finally_State {
	f := new(Finally_State)
	f.top = g.local_top
	f.value, f.state = temp(g), temp(g)
	g.local_top = g.next
	f.entry = new_label(g)
	load_prim(g, f.value, UNDEFINED)
	return f
}

complete_with :: proc(g: ^Gen, state, how: int) { emit_bc(g, .LoadInt, state, how) }

dispatch_exits :: proc(g: ^Gen, f: ^Finally_State, rethrow: bool) {
	done := new_label(g)
	if rethrow || len(f.exits) != 0 { jump_ab(g, .JSEqI, f.state, NORMAL_COMPLETION, done) }
	for e, i in f.exits {
		last := !rethrow && i == len(f.exits) - 1
		next := new_label(g)
		if !last { jump_ab(g, .JSNeI, f.state, i + 2, next) }
		leave_to(g, e, f.value)
		bind(g, next)
	}
	if rethrow { emit(g, .Throw, f.value) }
	bind(g, done)
}

Disposal :: struct { reg: int, awaits: bool, handler: Label, top: int, fin: ^Finally_State }

open_disposal :: proc(g: ^Gen, body: []Stmt) -> ^Disposal {
	found, awaits := false, false
	for s in body {
		if v, ok := as(s, S_Var); ok && v.kind >= .Using { found = true; awaits ||= v.kind == .Await_Using }
	}
	return found ? begin_disposal(g, awaits) : nil
}

begin_disposal :: proc(g: ^Gen, awaits: bool) -> ^Disposal {
	d := new(Disposal)
	d.awaits, d.top = awaits, g.local_top
	d.reg = alloc_regs(g, 3)
	d.fin = open_finally(g)
	d.handler = new_label(g)
	complete_with(g, d.fin.state, NORMAL_COMPLETION)
	emit(g, .UsingOpen, d.reg)
	push_ctl(g, Ctl{kind = .Finally, handler = d.handler, brk = d.fin.entry, value = d.fin.value, state = d.fin.state, exits = &d.fin.exits})
	return d
}

close_disposal :: proc(g: ^Gen, d: ^Disposal) {
	pop_ctl(g)
	t := temp(g)
	waiting, failed, finished := d.awaits ? new_label(g) : d.fin.entry, new_label(g), new_label(g)
	bind(g, d.fin.entry)
	jump_ab(g, .UsingStep, d.reg, t, waiting)
	jump(g, finished)
	if d.awaits {
		bind(g, waiting)
		from := len(g.code)
		emit(g, .Await, t, t)
		append_one(&g.handlers, Handler{u32(from), u32(len(g.code)), u32(failed), u32(g.next)})
		jump(g, d.fin.entry)
	}
	bind(g, failed)
	bind(g, d.handler)
	emit(g, .Catch, t)
	emit(g, .UsingFail, d.reg, t)
	jump(g, d.fin.entry)
	bind(g, finished)
	dispatch_exits(g, d.fin, false)
	g.local_top = d.top
}

gen_try :: proc(g: ^Gen, s: ^S_Try) {
	reset_completion(g)
	if s.finalizer == nil { gen_catch(g, s); return }
	f := open_finally(g)
	handler := new_label(g)
	append_one(&g.stubs, Stub{kind = .Enter_Finally, label = handler, next = f.entry, value = f.value, state = f.state, outer = outer_handlers(g), pos = s.finalizer.pos})
	push_ctl(g, Ctl{kind = .Finally, handler = handler, brk = f.entry, value = f.value, state = f.state, exits = &f.exits})
	if s.handler != nil { gen_catch(g, s) } else { gen_block(g, s.block.scope, s.block.body) }
	pop_ctl(g)
	complete_with(g, f.state, NORMAL_COMPLETION)
	bind(g, f.entry)
	saved := NO_REG
	if g.completion != NO_REG {
		saved = temp(g)
		g.local_top = g.next
		mov(g, saved, g.completion)
		reset_completion(g)
	}
	gen_block(g, s.finalizer.scope, s.finalizer.body)
	if !ends_abruptly(s.finalizer) {
		if saved != NO_REG { mov(g, g.completion, saved) }
		g.pos = s.finalizer.pos
		dispatch_exits(g, f, true)
	}
	g.local_top = f.top
}

gen_catch :: proc(g: ^Gen, s: ^S_Try) {
	mark, top := g.next, g.local_top
	handler, done := new_label(g), new_label(g)
	push_ctl(g, Ctl{kind = .Catch, handler = handler})
	gen_block(g, s.block.scope, s.block.body)
	pop_ctl(g)
	if !ends_abruptly(s.block) { jump(g, done) }
	bind(g, handler)
	g.pos = s.handler.pos
	e := scope_env(s.param_scope)
	saved := g.env
	if e != nil { g.env = e; enter_scope(g, e) }
	inner := g.next
	id, simple := simple_target(s.param)
	if simple && is_plain_local(g, ref_binding(id.ref)) { emit(g, .Catch, ref_binding(id.ref).reg) } else {
		t := temp(g)
		emit(g, .Catch, t)
		if s.param != nil { gen_pattern(g, s.param, t, .Declare) }
		g.next = inner
	}
	reset_completion(g)
	gen_stmt(g, s.handler)
	g.env = saved
	g.next, g.local_top = mark, top
	bind(g, done)
}

DENSE_CASES :: 4

case_int :: proc(g: ^Gen, e: Expr) -> (int, bool) {
	if i, small := const_imm(e); small { return i, true }
	v, known := const_value(g, e)
	return 0, known && is_double(v) && as_double(v) == 0
}

switch_table :: proc(g: ^Gen, s: ^S_Switch) -> (lo, n: int, ok: bool) {
	low, high, count := max(int), min(int), 0
	for c in s.cases {
		if c.test == nil { continue }
		if i, small := case_int(g, c.test); small {
			low, high = min(low, i), max(high, i)
			count += 1
		} else if !is_const_expr(c.test) { return }
	}
	if count < DENSE_CASES || high - low >= count * 8 { return }
	return low, high - low + 1, true
}

TEXT_CASES :: 6

case_text :: proc(g: ^Gen, e: Expr) -> (s: ^String, ok: bool) {
	v := const_value(g, e) or_return
	if !is_string(v) { return }
	return as_string(v), true
}

text_buckets :: proc(g: ^Gen, s: ^S_Switch) -> int {
	count := 0
	for c in s.cases {
		if c.test == nil { continue }
		if !is_const_expr(c.test) { return 0 }
		if _, ok := as(strip_parens(c.test), E_Str); ok { count += 1 }
	}
	if count < TEXT_CASES { return 0 }
	n := 8
	for n < count * 2 { n *= 2 }
	return n
}

new_jump_table :: proc(g: ^Gen, lo, n: int, fallback: Label) -> (table: ^Jump_Table, targets: []Label, k: int) {
	table = (^Jump_Table)(alloc(g.vm, size_of(Jump_Table) + n * size_of(i32), .Internal))
	table.aux, table.lo, table.n = u8(Constant.Jump_Table), i32(lo), i32(n)
	table.off = ([^]i32)(uintptr(table) + size_of(Jump_Table))
	targets = make([]Label, n)
	for &t in targets { t = fallback }
	append_one(&g.k, root(g, from_cell(table)))
	return table, targets, len(g.k) - 1
}

gen_switch :: proc(g: ^Gen, s: ^S_Switch) {
	reset_completion(g)
	labels := take_labels(g)
	mark, top := g.next, g.local_top
	defer g.next, g.local_top = mark, top
	later := make([]Expr, len(s.cases))
	bodies := make([]Label, len(s.cases))
	for c, i in s.cases { later[i], bodies[i] = c.test, new_label(g) }
	v := expr_stable(g, s.x, NO_REG, ..later)
	g.pos = s.pos
	g.local_top = g.next
	saved_env, saved_disposal := g.env, g.disposal
	defer g.env, g.disposal = saved_env, saved_disposal
	brk := new_label(g)
	disposal: ^Disposal
	for c in s.cases { if disposal == nil { disposal = open_disposal(g, c.body); if disposal != nil { g.disposal = disposal.reg } } }
	if e := scope_env(s.scope); e != nil {
		enter_scope(g, e)
		g.env = e
		cursor := 0
		create_functions(g, e, 0, &cursor)
	}
	lo, n, dense := switch_table(g, s)
	fallback := brk
	for c, i in s.cases { if c.test == nil { fallback = bodies[i] } }
	if dense {
		table, targets, k := new_jump_table(g, lo, n, fallback)
		#reverse for c, i in s.cases { if c.test != nil { if x, small := case_int(g, c.test); small { targets[x - lo] = bodies[i] } } }
		at := emit_bc(g, .Switch, v, k)
		append_one(&g.tables, Table_Patch{table, targets, u32(at)})
	}
	texts := dense ? 0 : text_buckets(g, s)
	first := make([]i32, texts)
	after := make([]i32, len(s.cases))
	targets: []Label
	others := fallback
	if texts != 0 {
		for c in s.cases { if c.test != nil { if _, is_text := case_text(g, c.test); !is_text { others = new_label(g); break } } }
		table: ^Jump_Table
		k: int
		table, targets, k = new_jump_table(g, 0, texts, others)
		#reverse for c, i in s.cases {
			if c.test == nil { continue }
			text := case_text(g, c.test) or_continue
			b := int(str_hash(g.vm, text)) & (texts - 1)
			if first[b] == 0 { targets[b] = new_label(g) }
			after[i], first[b] = first[b], i32(i + 1)
		}
		at := emit_bc(g, .Switch, v, k, 1)
		append_one(&g.tables, Table_Patch{table, targets, u32(at)})
	}
	if others != fallback { bind(g, others) }
	for c, i in s.cases {
		if c.test == nil { continue }
		_, small := case_int(g, c.test)
		if dense && small { continue }
		if texts != 0 { if _, is_text := case_text(g, c.test); is_text { continue } }
		case_jump(g, v, c.test, bodies[i])
	}
	if len(s.cases) == 0 || s.cases[0].test != nil || dense || len(s.cases) > 1 { jump(g, fallback) }
	for head, b in first {
		if head == 0 { continue }
		bind(g, targets[b])
		for i := head; i != 0; i = after[i - 1] { case_jump(g, v, s.cases[i - 1].test, bodies[i - 1]) }
		jump(g, others)
	}
	push_ctl(g, Ctl{kind = .Breakable, labels = labels, brk = brk})
	for c, i in s.cases {
		bind(g, bodies[i])
		gen_case_body(g, c.body)
	}
	pop_ctl(g)
	bind(g, brk)
	if disposal != nil { close_disposal(g, disposal) }
}

gen_case_body :: proc(g: ^Gen, body: []Stmt) {
	for s in body {
		gen_stmt(g, s)
		if ends_abruptly(s) { break }
	}
}

case_jump :: proc(g: ^Gen, v: int, test: Expr, target: Label) {
	mark := g.next
	defer g.next = mark
	from, _ := span(test)
	g.pos = from
	if i, ok := const_imm(test); ok { jump_ab(g, .JSEqI, v, i, target); return }
	if c, ok := const_value(g, test); ok {
		if is_tag(c) { jump_is(g, true, v, c, target); return }
		k := konst(g, c)
		if k < 65536 { jump_ab(g, .JSEqK, v, k, target); return }
	}
	x := expr_any(g, test)
	jump_ab(g, .JSEq, v, x, target)
}

gen_with :: proc(g: ^Gen, s: ^S_With) {
	reset_completion(g)
	mark, top := g.next, g.local_top
	b := (^Binding)(g.r.notes[s])
	v := expr_any(g, s.obj)
	g.pos = s.pos
	b.reg = temp(g)
	emit(g, .ToObject, b.reg, v)
	if b.boxed { emit(g, .NewBox, b.reg, b.reg) }
	g.local_top = g.next
	gen_stmt(g, s.body)
	g.next, g.local_top = mark, top
}

gen_program_prologue :: proc(g: ^Gen) {
	e := g.fn.body_env
	if e.scope == nil { return }
	gen_eval_vars(g, e)
	Group :: enum { Lets, Consts, Vars, Annex_B, Funcs }
	names: [Group][dynamic]Key
	total := 0
	for &d in e.scope.decls {
		b := (^Binding)(d.user)
		if !b.global { continue }
		group := Group.Vars
		#partial switch b.kind {
		case .Let, .Class: group = .Lets
		case .Const: group = .Consts
		case .Function: group = .Funcs
		case .Var: if b.annexb { group = .Annex_B }
		}
		append_one(&names[group], key_of(g, b.name))
		total += 1
	}
	if total == 0 { return }
	decls := (^Global_Decls)(alloc(g.vm, size_of(Global_Decls) + total * size_of(Key), .Internal))
	decls.aux, decls.deletable = u8(Constant.Globals), g.func.kind == .Eval
	at := ([^]Key)(uintptr(decls) + size_of(Global_Decls))
	lists: [Group][]Key
	for list, group in names {
		lists[group] = at[:len(list)]
		copy(lists[group], list[:])
		at = at[len(list):]
	}
	decls.lets, decls.consts, decls.vars, decls.annex_b, decls.funcs = lists[.Lets], lists[.Consts], lists[.Vars], lists[.Annex_B], lists[.Funcs]
	append_one(&g.k, root(g, from_cell(decls)))
	emit_bc(g, .DeclGlobals, 0, len(g.k) - 1)
	mark := g.next
	t := temp(g)
	for &d in e.scope.decls {
		b := (^Binding)(d.user)
		if !b.global || b.kind != .Function || b.func == nil { continue }
		gen_closure(g, b.func, b.name, t)
		emit_bc(g, .SetGlobal, t, name_k(g, b.name))
	}
	g.next = mark
}

gen_eval_vars :: proc(g: ^Gen, e: ^Env) {
	for &d in e.scope.decls {
		b := (^Binding)(d.user)
		if !b.in_eval_vars || b.kind != .Var { continue }
		mark := g.next
		o, v := temp(g), temp(g)
		missing, done := new_label(g), new_label(g)
		load_binding(g, g.fn.eval_vars, false, o)
		jump_ab(g, .JNoDyn, o, short_name_k(g, b.name), missing, 1)
		jump(g, done)
		bind(g, missing)
		load_prim(g, v, UNDEFINED)
		set_named(g, o, b.name, v)
		bind(g, done)
		g.next = mark
	}
}
