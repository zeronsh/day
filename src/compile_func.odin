package day

gen_body :: proc(g: ^Gen) {
	func, fn := g.func, g.fn
	nparams := len(func.params)
	g.next = 0
	alloc_regs(g, 1 + nparams)
	g.local_top = g.next
	reset_bindings(g)
	fn.args_counted = fn.count_reads > 0 && func.rest == nil && !fn.args_escape && !func.has_direct_eval && !fn.args_b.captured && int(fn.args_b.uses.len) == fn.count_reads
	kept := keeps_arguments(g)
	if kept { fn.args_counted = fn.count_reads > 0 }
	mapped := !fn.args_counted && !kept && maps_arguments(g)
	forwarded := fn.default_ctor && func.kind == .Derived_Ctor ? forward_to_parent(g) : NO_REG
	if kept { alloc_regs(g, KEPT_ROOM) }
	extras := alloc_pseudo(g, fn.args_b)
	if kept {
		fn.args_reg = fn.args_counted ? temp(g) : extras
		emit(g, .CreateArgs, fn.args_reg, 0, int(arguments_object_kind(fn)), int(Args_Kind.Keep))
	}
	if fn.args_b != nil && fn.args_b.touched && forwarded != NO_REG { load_prim(g, extras, UNDEFINED) } else if fn.args_b != nil && fn.args_b.touched && (!kept || fn.args_counted) { emit(g, .CreateArgs, extras, 0, 0, int(arguments_kind(fn, mapped))) }
	rest := NO_REG
	if func.rest != nil {
		rest = temp(g)
		has_args := fn.args_b != nil && fn.args_b.touched && !fn.args_counted
		emit(g, .CreateRest, rest, nparams, has_args ? extras : 0, has_args ? 1 : 0)
	}
	if b := fn.nt_b; b != nil && b.touched { b.reg = temp(g); if forwarded != NO_REG { load_prim(g, b.reg, UNDEFINED) } else { emit(g, .NewTarget, b.reg) }; box_pseudo(g, b) }
	if b := fn.args_b; b != nil && b.touched { box_pseudo(g, b) }
	if b := fn.this_b; b != nil && b.touched && func.kind != .Derived_Ctor {
		if !func.is_strict && has_own_this(func.kind) || func.kind == .Script || (func.kind == .Eval && fn.parent == nil) { emit(g, .ThisSloppy) }
		if b.boxed { b.reg = temp(g); emit(g, .NewBox, b.reg, 0) }
	}
	if func.is_async && !func.is_generator { emit(g, .GenStart) }
	if b := fn.callee_b; b != nil && b.touched { b.reg = temp(g); emit(g, .LoadCallee, b.reg); box_pseudo(g, b) }
	if b := fn.this_b; b != nil && func.kind == .Derived_Ctor {
		b.reg = temp(g)
		if b.early || fn.default_ctor == false && !derived_this_is_certain(g) {
			b.early = true
			load_prim(g, b.reg, EMPTY)
			if b.boxed { emit(g, .NewBox, b.reg, b.reg) }
		}
	}
	for b in ([2]^Binding{fn.eval_vars, fn.body_vars}) { if b != nil && b.env.fn == fn { b.reg = temp(g); emit(g, .NewObject, b.reg, MAX_CACHED_CAP, 0, 1); box_pseudo(g, b) } }
	g.local_top = g.next
	if ci := fn.class; ci != nil && ci.fields_inline && func.kind == .Class_Ctor { gen_field_inits(g, ci) }
	#partial switch func.kind {
	case .Field_Init: gen_field_inits(g, fn.class)
	case .Static_Block: gen_static_inits(g, fn.class)
	}
	if fn.default_ctor {
		if func.kind == .Derived_Ctor { gen_default_derived(g, forwarded) }
		emit(g, .ReturnUndef)
		emit_stubs(g)
		return
	}
	if func.kind == .Field_Init || func.kind == .Static_Block { emit(g, .ReturnUndef); emit_stubs(g); return }
	gen_params(g, mapped, rest)
	if func.is_generator { emit(g, .GenStart) }
	if func.kind == .Script || func.kind == .Eval || func.kind == .Module { gen_program_prologue(g) }
	if fn.body_env.scope != func.param_scope { enter_body_scope(g) }
	if func.kind == .Eval && fn.eval_vars != nil { declare_eval_vars(g) }
	if func.expr_body != nil {
		gen_return(g, func.expr_body)
	} else {
		if func.kind == .Script || func.kind == .Eval {
			g.completion = temp(g)
			g.local_top = g.next
			load_prim(g, g.completion, UNDEFINED)
		}
		gen_list(g, fn.body_env, func.body, func.kind == .Script || func.kind == .Eval)
		gen_fallthrough(g)
	}
	emit_stubs(g)
}

gen_return :: proc(g: ^Gen, e: Expr) {
	mark := g.next
	defer g.next = mark
	cleanup := has_cleanup(g)
	if e == nil {
		if !cleanup && !is_generator_like(g) && g.func.kind != .Derived_Ctor { emit(g, .ReturnUndef); return }
		v := temp(g)
		load_prim(g, v, UNDEFINED)
		leave_to(g, Exit{is_return = true, target = -1}, v)
		return
	}
	#partial switch tag(e) {
	case .E_Paren: x := (^E_Paren)(e); gen_return(g, x.x); return
	case .E_Cond:
		x := (^E_Cond)(e)
		if cleanup || const_truth(g, x.test) != .Unknown { break }
		other := new_label(g)
		cond_jump(g, x.test, false, other)
		gen_return(g, x.then)
		bind(g, other)
		gen_return(g, x.else_)
		return
	}
	v := expr_any(g, e)
	if g.func.is_async && g.func.is_generator {
		t := is_temp(g, v) ? v : temp(g)
		emit(g, .Await, t, v)
		v = t
	}
	leave_to(g, Exit{is_return = true, target = -1}, v)
}

gen_fallthrough :: proc(g: ^Gen) {
	if unreachable_here(g) { return }
	switch {
	case g.func.kind == .Script || g.func.kind == .Eval: emit(g, .Return, g.completion)
	case is_generator_like(g):
		v := temp(g)
		load_prim(g, v, UNDEFINED)
		emit(g, .GenReturn, v)
	case g.func.kind == .Derived_Ctor:
		b := g.fn.this_b
		if !b.early && !b.boxed { emit(g, .CtorReturn, b.reg, b.reg); return }
		v := temp(g)
		load_prim(g, v, UNDEFINED)
		emit_return(g, v)
	case: emit(g, .ReturnUndef)
	}
}

has_own_this :: proc(k: Fn_Kind) -> bool {
	#partial switch k {
	case .Normal, .Method, .Getter, .Setter: return true
	}
	return false
}

derived_this_is_certain :: proc(g: ^Gen) -> bool { return !g.fn.this_b.early && g.fn.this_b.init_region == g.fn.top.region }

reset_bindings :: proc(g: ^Gen) {
	for b in list_of(g.fn.owned) {
		b.reg = b.kind == .This && g.func.kind != .Derived_Ctor ? 0 : NO_REG
	}
}

alloc_pseudo :: proc(g: ^Gen, b: ^Binding) -> int {
	if b == nil || !b.touched { return NO_REG }
	b.reg = temp(g)
	return b.reg
}

box_pseudo :: proc(g: ^Gen, b: ^Binding) { if b.boxed { emit(g, .NewBox, b.reg, b.reg) } }

@(private = "file") arguments_kind :: proc(fn: ^Fn, mapped: bool) -> Args_Kind {
	if fn.args_counted { return .Count }
	return mapped ? .Mapped : arguments_object_kind(fn)
}

arguments_object_kind :: proc(fn: ^Fn) -> Args_Kind { return !fn.func.is_strict && fn.func.simple_params ? .Unmapped_Callee : .Unmapped }

@(private = "file") keeps_arguments :: proc(g: ^Gen) -> bool {
	fn, func := g.fn, g.func
	if fn.pass_reads == 0 || fn.args_escape || fn.args_b.captured || int(fn.args_b.uses.len) != fn.pass_reads + fn.count_reads { return false }
	if func.has_direct_eval || func.is_generator || func.is_async || !func.simple_params { return false }
	for p in func.params {
		b := env_find(fn.body_env, ident_name(as(pattern_expr(p.target), E_Ident)))
		if b.reassigned || b.func != nil || b.boxed || !func.is_strict && b.uses.len != 0 { return false }
	}
	return true
}

maps_arguments :: proc(g: ^Gen) -> bool {
	fn, func := g.fn, g.func
	if fn.args_b == nil || !fn.args_b.touched || func.is_strict || !func.simple_params || len(func.params) == 0 { return false }
	aliased := fn.args_escape || fn.pass_reads != 0 || func.has_direct_eval
	bindings := make([]^Binding, len(func.params))
	for p, i in func.params {
		b := env_find(fn.body_env, ident_name(as(pattern_expr(p.target), E_Ident)))
		bindings[i] = b
		if b.reassigned || b.func != nil { aliased = true }
	}
	if !aliased { return false }
	for b in bindings { b.boxed, b.touched = true, true }
	return true
}

gen_params :: proc(g: ^Gen, mapped: bool, rest: int) {
	func, fn := g.func, g.fn
	env := (^Env)(func.param_scope.user)
	if func.simple_params {
		for p, i in func.params {
			b := env_find(env, ident_name(as(pattern_expr(p.target), E_Ident)))
			if b.func != nil && !mapped { continue }
			b.reg = i + 1
		}
		if !mapped {
			for p, i in func.params {
				b := env_find(env, ident_name(as(pattern_expr(p.target), E_Ident)))
				if b.func == nil && b.boxed && b.reg == i + 1 { emit(g, .NewBox, b.reg, b.reg) }
			}
		}
		enter_scope(g, env)
		return
	}
	for p, i in func.params {
		id, plain := simple_target(p.target)
		if !plain { continue }
		b := env_find(env, ident_name(id))
		if !b.early && !b.boxed && env_count(env, ident_name(id)) == 1 { b.reg = i + 1 }
	}
	rest_binding: ^Binding
	if id, plain := simple_target(func.rest); plain {
		rest_binding = env_find(env, ident_name(id))
		if !rest_binding.early && !rest_binding.boxed && env_count(env, ident_name(id)) == 1 { rest_binding.reg = rest }
	}
	enter_scope(g, env)
	for p, i in func.params {
		mark := g.next
		id, plain := simple_target(p.target)
		if p.init != nil {
			skip := new_label(g)
			jump_is(g, false, i + 1, UNDEFINED, skip)
			expr_named(g, p.init, plain ? ident_name(id) : "", i + 1)
			bind(g, skip)
		}
		if plain { init_binding(g, env_find(env, ident_name(id)), i + 1) } else { gen_pattern(g, p.target, i + 1, .Declare) }
		g.next = mark
	}
	if func.rest != nil {
		if rest_binding != nil { init_binding(g, rest_binding, rest) } else { gen_pattern(g, func.rest, rest, .Declare) }
	}
}

env_count :: proc(e: ^Env, name: string) -> int {
	n := 0
	for d in e.scope.decls { if d.name == name { n += 1 } }
	return n
}

simple_target :: proc(p: Pattern) -> (^E_Ident, bool) {
	e, ok := pattern_expr(p)
	if !ok { return nil, false }
	id, is_id := as(e, E_Ident)
	return id, is_id
}

enter_body_scope :: proc(g: ^Gen) {
	func := g.func
	enter_scope(g, g.fn.body_env)
	if func.simple_params || func.kind == .Script || func.kind == .Eval || func.kind == .Module { return }
	params := (^Env)(func.param_scope.user)
	for &d in func.body_scope.decls {
		b := (^Binding)(d.user)
		if b.kind != .Var || !b.touched { continue }
		if outer := parameter_behind(g.fn, params, b.name); outer != nil {
			mark := g.next
			t := temp(g)
			load_binding(g, outer, false, t)
			init_binding(g, b, t)
			g.next = mark
		}
	}
}

gen_inner :: proc(g: ^Gen, fn: ^Fn, name: string) -> int {
	append_one(&g.inner, inner_code(g, fn, name))
	return len(g.inner) - 1
}

inner_code :: proc(g: ^Gen, fn: ^Fn, name: string) -> ^Code {
	if g.replayed == len(g.built) {
		when ODIN_DEBUG { assert(fn.func.ast != nil || fn.func.ast_last == nil) }
		if code, waits := lazy_code(g, fn, name); waits { append_one(&g.built, code) } else { append_one(&g.built, gen_function(g.vm, g.src, g.r, fn, g, g.roots, name, g.err)) }
		if g.err^ == nil { ast_release(fn.func) }
	}
	g.replayed += 1
	return g.built[g.replayed - 1]
}

gen_closure :: proc(g: ^Gen, func: ^Func, name: string, dst: int) {
	i := gen_inner(g, (^Fn)(func.user), name)
	emit_bc(g, .Closure, dst, i)
}

create_functions :: proc(g: ^Gen, e: ^Env, index: int, cursor: ^int) {
	for cursor^ < int(e.creations.len) && int(e.creations.data[cursor^].index) == index {
		b := e.creations.data[cursor^].b
		cursor^ += 1
		if b.global { continue }
		if in_module_slot(b) {
			slot := module_slot(g.vm, g.module, b.name)
			if !b.reassigned { module_slot_const(g.module, slot) }
			module_slot_function(g.vm, g.module, slot, inner_code(g, (^Fn)(b.func.user), b.name == DEFAULT_EXPORT_NAME ? "default" : b.name))
			continue
		}
		if b.boxed || b.alias != nil || b.in_eval_vars {
			mark := g.next
			t := temp(g)
			gen_closure(g, b.func, b.name, t)
			store_function(g, b, t)
			g.next = mark
		} else { gen_closure(g, b.func, b.name, b.reg) }
	}
}

declare_eval_vars :: proc(g: ^Gen) {
	mark := g.next
	defer g.next = mark
	vars, v := temp(g), temp(g)
	load_binding(g, g.fn.eval_vars, false, vars)
	load_prim(g, v, UNDEFINED)
	for &d in g.fn.body_env.scope.decls {
		b := (^Binding)(d.user)
		if b.kind != .Var || !b.in_eval_vars { continue }
		define, done := new_label(g), new_label(g)
		jump_ab(g, .JNoDyn, vars, short_name_k(g, b.name), define, 1)
		jump(g, done)
		bind(g, define)
		set_named(g, vars, b.name, v)
		bind(g, done)
	}
}

store_function :: proc(g: ^Gen, b: ^Binding, src: int) {
	if b.alias != nil { store_binding(g, b.alias, false, src, b.name); return }
	if b.in_eval_vars {
		mark := g.next
		o := temp(g)
		load_binding(g, g.fn.eval_vars, false, o)
		set_named(g, o, b.name, src)
		g.next = mark
		return
	}
	emit(g, .SetBox, b.reg, src)
}
