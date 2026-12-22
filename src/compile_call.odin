package day

frame_at :: proc(g: ^Gen, dst: int) -> int {
	if dst != NO_REG && is_temp(g, dst) && dst == g.next - 1 { g.next = dst }
	return alloc_regs(g, FRAME_SLOTS)
}

gen_callee :: proc(g: ^Gen, e: Expr, f: int) -> (with_this: bool) {
	#partial switch tag(e) {
	case .E_Paren:
		x := (^E_Paren)(e)
		#partial switch node := strip_parens(e); tag(node) {
		case .E_Member, .E_Index, .E_Priv, .E_Ident: y := node; return gen_callee(g, y, f)
		case .E_Chain:
			y := (^E_Chain)(node)
			saved := g.chain
			nullish, done := new_label(g), new_label(g)
			g.chain = nullish
			if !gen_callee(g, y.x, f) { load_prim(g, f + THIS_SLOT, UNDEFINED) }
			g.chain = saved
			jump(g, done)
			bind(g, nullish)
			load_prim(g, f, UNDEFINED)
			load_prim(g, f + THIS_SLOT, UNDEFINED)
			bind(g, done)
			return true
		}
	case .E_Ident:
		x := (^E_Ident)(e)
		if x.ref == 0 || !ref_dynamic(x.ref) { break }
		g.pos = x.pos
		done := new_label(g)
		k := short_name_k(g, ident_name(x))
		for o in ref_scopes(x.ref) {
			next := new_label(g)
			load_binding(g, o, false, f + THIS_SLOT)
			jump_ab(g, .JNoDyn, f + THIS_SLOT, k, next, o.kind == .Eval_Vars ? 1 : 0)
			emit(g, .GetDyn, f, f + THIS_SLOT, k, g.strict ? 1 : 0)
			if o.kind == .Eval_Vars { load_prim(g, f + THIS_SLOT, UNDEFINED) }
			jump(g, done)
			bind(g, next)
		}
		load_prim(g, f + THIS_SLOT, UNDEFINED)
		if ref_binding(x.ref) == nil || ref_binding(x.ref).global { emit_bc(g, .GetGlobal, f, name_k(g, ident_name(x))) } else { load_binding(g, ref_binding(x.ref), ref_tdz(x.ref), f) }
		bind(g, done)
		return true
	case .E_Member:
		x := (^E_Member)(e)
		if s, ok := as(x.obj, E_Super); ok {
			mark := g.next
			mov(g, f + THIS_SLOT, super_receiver(g, s))
			gen_super_get(g, s, member_name(x), nil, f, x.name_pos)
			g.next = mark
			return true
		}
		if arguments_count(g, e) != NO_REG { break }
		expr_to(g, x.obj, f + THIS_SLOT)
		if x.optional { jump_a(g, .JNullish, f + THIS_SLOT, g.chain) }
		g.pos = x.name_pos
		if k, ok := namespace_member(g, x); ok { emit_bc(g, .GetMod, f, k); return true }
		get_named(g, f, f + THIS_SLOT, member_name(x))
		return true
	case .E_Index:
		x := (^E_Index)(e)
		if s, ok := as(x.obj, E_Super); ok {
			mark := g.next
			mov(g, f + THIS_SLOT, super_receiver(g, s))
			gen_super_get(g, s, "", x.index, f, x.pos)
			g.next = mark
			return true
		}
		expr_to(g, x.obj, f + THIS_SLOT)
		if x.optional { jump_a(g, .JNullish, f + THIS_SLOT, g.chain) }
		if name, ok := index_name(g, x.index); ok { g.pos = x.pos; get_named(g, f, f + THIS_SLOT, name); return true }
		if i, ok := index_imm(x.index); ok { g.pos = x.pos; emit(g, .GetElemI, f, f + THIS_SLOT, i); return true }
		key := expr_into(g, x.index, f)
		g.pos = x.pos
		emit(g, .GetElem, f, f + THIS_SLOT, key)
		return true
	case .E_Priv:
		x := (^E_Priv)(e)
		expr_to(g, x.obj, f + THIS_SLOT)
		if x.optional { jump_a(g, .JNullish, f + THIS_SLOT, g.chain) }
		g.pos = x.pos
		get_private(g, f, f + THIS_SLOT, x.ref)
		return true
	}
	expr_to(g, e, f)
	return false
}

gen_args :: proc(g: ^Gen, args: []Expr) -> (argc: int, spread: bool) {
	for a in args { if _, ok := as(a, E_Spread); ok { spread = true } }
	if spread {
		list := make_node(E_Array, 0, 0)
		list.elems = args
		if len(args) != 0 { from, to := span(args[0]); list.pos = from; set_end(&list, to) }
		gen_array(g, &list, temp(g))
		return
	}
	for a in args { expr_to(g, a, temp(g)) }
	return len(args), false
}

call_pos :: proc(e: Expr, fallback: Pos) -> Pos {
	#partial switch tag(e) {
	case .E_Member: x := (^E_Member)(e); return x.name_pos
	}
	return fallback
}

NAMED_CALLEE :: 4
RESULT_TESTED :: 8

@(private = "file")
callee_flag :: proc(callee: Expr, by_name := false) -> int {
	e := strip_parens(callee)
	if seq, ok := as(e, E_Seq); ok && len(seq.exprs) == 2 && tag(seq.exprs[0]) == .E_Num { e = seq.exprs[1] }
	for {
		#partial switch tag(e) {
		case .E_Ident, .E_Super: return NAMED_CALLEE
		case .E_Lit: return (^E_Lit)(e).kind == .This ? NAMED_CALLEE : 0
		case .E_Member:
			if by_name && e == callee { return NAMED_CALLEE }
			e = (^E_Member)(e).obj
		case: return 0
		}
	}
}

gen_call :: proc(g: ^Gen, x: ^E_Call, dst: int) { gen_call_with(g, x, dst, nil) }

gen_call_with :: proc(g: ^Gen, x: ^E_Call, dst: int, template: ^E_Template) {
	mark := g.next
	defer g.next = mark
	tested := g.tested == rawptr(x) ? RESULT_TESTED : 0
	g.tested = nil
	if s, ok := as(x.callee, E_Super); ok { gen_super_call(g, x, s, dst); return }
	f := frame_at(g, dst)
	with_this := gen_callee(g, x.callee, f)
	g.next = f + FRAME_SLOTS
	if x.optional { jump_a(g, .JNullish, f, g.chain) }
	if template != nil {
		gen_template_object(g, template, temp(g))
		for e in template.exprs { expr_to(g, e, temp(g)) }
		g.pos = x.pos
		emit(g, with_this ? .CallThis : .Call, dst, f, len(template.exprs) + 1, callee_flag(x.callee))
		return
	}
	argc: int
	spread: bool
	if g.fn.args_reg != 0 && passes_arguments(x) {
		expr_to(g, x.args[0], temp(g))
		emit(g, .CreateArgs, temp(g), g.fn.args_reg, int(arguments_object_kind(g.fn)), int(Args_Kind.Pass))
		argc = 2
	} else { argc, spread = gen_args(g, x.args) }
	g.pos = call_pos(x.callee, x.pos)
	named := callee_flag(x.callee, true)
	if id, ok := as(strip_parens(x.callee), E_Ident); ok && ident_name(id) == "eval" && !x.optional {
		if env, noted := g.r.notes[x]; noted {
			scope := eval_scope(g, (^Env)(env))
			at := emit(g, .CallEval, dst, f, argc, (spread ? 1 : 0) | (with_this ? 2 : 0) | named)
			g.code[at + 1] = mk_ins_bc(.Nop, 0, scope)
			return
		}
	}
	if spread {
		if !with_this { load_prim(g, f + THIS_SLOT, UNDEFINED) }
		emit(g, .CallSpread, dst, f, 0, named)
		return
	}
	emit(g, with_this ? .CallThis : .Call, dst, f, argc, named | tested)
}

gen_new :: proc(g: ^Gen, x: ^E_New, dst: int) {
	mark := g.next
	defer g.next = mark
	f := frame_at(g, dst)
	expr_to(g, x.callee, f)
	argc, spread := gen_args(g, x.args)
	g.pos = x.pos
	emit(g, spread ? .NewSpread : .New, dst, f, argc, callee_flag(x.callee))
	emit(g, .NewResult, dst, f)
}

gen_super_call :: proc(g: ^Gen, x: ^E_Call, s: ^E_Super, dst: int) {
	f := frame_at(g, dst)
	if g.func.kind == .Derived_Ctor { emit(g, .LoadCallee, f) } else { load_binding(g, pseudo_binding(g.r, g.fn, .Callee), false, f) }
	emit(g, .SuperCtor, f, f)
	argc, spread := gen_args(g, x.args)
	load_binding(g, pseudo_binding(g.r, g.fn, .New_Target), false, f + THIS_SLOT)
	g.pos = x.pos
	emit(g, spread ? .SuperCallSpread : .SuperCall, f, f, argc)
	emit(g, .NewResult, f, f)
	g.next = f + 1
	bind_super_this(g, f, s.tdz)
	if ci, ok := g.r.notes[x]; ok { gen_field_inits(g, (^Class_Info)(ci)) } else { call_field_init(g, f) }
	mov(g, dst, f)
}

bind_super_this :: proc(g: ^Gen, src: int, check: bool) {
	b := this_binding(g.r, g.fn)
	mark := g.next
	if b.env.fn == g.fn {
		if check {
			r := b.reg
			if b.boxed { r = temp(g); emit(g, .GetBox, r, b.reg, 0, MAY_BE_EMPTY) }
			emit(g, .Check, r, 0, 0, int(Check_Kind.Unbound_This))
		}
		init_binding(g, b, src)
	} else {
		r := temp(g)
		i := upval_of(g, b)
		emit(g, .GetUp, r, i, 0, MAY_BE_EMPTY)
		emit(g, .Check, r, 0, 0, int(Check_Kind.Unbound_This))
		emit(g, .SetUp, i, src)
	}
	g.next = mark
}

call_field_init :: proc(g: ^Gen, this: int) {
	t := this_fn(g.fn)
	for fn_is_eval(t) && t.parent != nil { t = this_fn(t.parent) }
	ci := t.class
	if ci == nil || !ci.has_fields || ci.fields_inline { return }
	mark := g.next
	f := alloc_regs(g, FRAME_SLOTS)
	load_binding(g, ci.init_b, false, f)
	mov(g, f + THIS_SLOT, this)
	emit(g, .CallThis, f, f, 0)
	g.next = mark
}

forward_to_parent :: proc(g: ^Gen) -> int {
	f := alloc_regs(g, FRAME_SLOTS + 1)
	emit(g, .SuperForward, f)
	emit(g, .NewResult, f, f)
	g.next = f + 1
	return f
}

gen_default_derived :: proc(g: ^Gen, this: int) {
	init_binding(g, g.fn.this_b, this)
	if ci := g.fn.class; ci.has_fields { gen_field_inits(g, ci) }
	emit(g, .CtorReturn, this, this)
}

gen_yield :: proc(g: ^Gen, x: ^E_Yield, dst: int) {
	if x.delegate { gen_yield_star(g, x, dst); return }
	out := scratch(g, dst)
	v := out
	if x.x != nil { v = expr_into(g, x.x, out) } else { load_prim(g, out, UNDEFINED) }
	g.pos = x.pos
	returned := new_label(g)
	jump_ab(g, .Yield, out, v, returned)
	if has_cleanup(g) {
		over := new_label(g)
		jump(g, over)
		bind(g, returned)
		leave_to(g, Exit{is_return = true, target = -1}, out)
		bind(g, over)
	} else { append_one(&g.stubs, Stub{kind = .Generator_Return, label = returned, reg = out, value = out, pos = g.pos}) }
	mov(g, dst, out)
}

RESUME_THROW, RESUME_RETURN :: 1, 2

gen_yield_star :: proc(g: ^Gen, x: ^E_Yield, dst: int) {
	async := g.func.is_async
	it := alloc_regs(g, 3)
	received := alloc_regs(g, 2)
	kind := received + 1
	result := temp(g)
	v := expr_into(g, x.x, received)
	g.pos = x.pos
	emit(g, .GetIter, it, v, 0, async ? 1 : 2)
	loop, on_throw, on_return, got, finished, deliver := new_label(g), new_label(g), new_label(g), new_label(g), new_label(g), new_label(g)
	load_prim(g, received, UNDEFINED)
	f := alloc_regs(g, FRAME_SLOTS + 1)
	invoke :: proc(g: ^Gen, f, it, received, result: int) {
		mov(g, f + THIS_SLOT, it)
		mov(g, f + FRAME_SLOTS, received)
		emit(g, .CallThis, result, f, 1)
	}
	bind(g, loop)
	mov(g, f, it + 1)
	invoke(g, f, it, received, result)
	bind(g, got)
	if async { emit(g, .Await, result, result) }
	emit(g, .Check, result, 0, 0, int(Check_Kind.Iter_Result))
	get_named(g, f, result, "done")
	jump_a(g, .JTrue, f, finished)
	bind(g, deliver)
	if async { get_named(g, result, result, "value") }
	emit(g, .Yield, received, result, it, 1)
	jump_ab(g, .JSEqI, kind, 0, loop)
	jump_ab(g, .JSEqI, kind, RESUME_RETURN, on_return)
	bind(g, on_throw)
	missing := new_label(g)
	get_named(g, f, it, "throw")
	jump_a(g, .JNullish, f, missing)
	invoke(g, f, it, received, result)
	jump(g, got)
	bind(g, missing)
	if async { close_async_iterator(g, it, false) } else { emit(g, .IterClose, it) }
	throw_error(g, .Type, "The iterator does not provide a 'throw' method")
	bind(g, on_return)
	absent := new_label(g)
	get_named(g, f, it, "return")
	jump_a(g, .JNullish, f, absent)
	invoke(g, f, it, received, result)
	if async { emit(g, .Await, result, result) }
	emit(g, .Check, result, 0, 0, int(Check_Kind.Iter_Result))
	get_named(g, f, result, "done")
	jump_a(g, .JFalse, f, deliver)
	get_named(g, received, result, "value")
	leave_to(g, Exit{is_return = true, target = -1}, received)
	bind(g, absent)
	if async { emit(g, .Await, received, received) }
	leave_to(g, Exit{is_return = true, target = -1}, received)
	bind(g, finished)
	get_named(g, dst, result, "value")
}
