package day

Eval_Location :: enum u8 { None, Register, Upvalue, Constant }
Eval_Flag :: enum u8 { Strict, Field_Init, New_Target, Super_Prop, Super_Call }
Eval_Entry :: struct { name: Key, kind: Bind_Kind, location: Eval_Location, boxed, early: bool, index: u32 }
Eval_Private :: struct { name: Key, kind: Prop_Kind, is_static: bool, bindings: [4]i32 }
Eval_Env :: struct { kind: Env_Kind, scope_kind: Scope_Kind, has_scope: bool, object: i32, entries, privates: [2]u32 }
Eval_Scope :: struct {
	using cell: Cell,
	modes: bit_set[Eval_Flag; u32],
	this, new_target, callee, arguments, field_init: i32,
	envs: []Eval_Env,
	entries: []Eval_Entry,
	privates: []Eval_Private,
}

@(private = "file")
Scope_Writer :: struct { g: ^Gen, envs: [dynamic]Eval_Env, entries: [dynamic]Eval_Entry, privates: [dynamic]Eval_Private }

@(private = "file")
eval_key :: proc(g: ^Gen, name: string) -> Key { return Key(string_value_named(g, name)) }

@(private = "file")
add_entry :: proc(w: ^Scope_Writer, b: ^Binding) -> i32 {
	if b == nil { return -1 }
	g := w.g
	e := Eval_Entry{name = eval_key(g, b.name), kind = b.kind, boxed = b.boxed, early = b.early}
	root(g, Value(e.name))
	switch {
	case in_module_slot(b): e.location, e.index, e.boxed = .Constant, u32(module_pair(g, b)), true
	case b.env.fn == g.fn: e.location, e.index = .Register, u32(b.reg)
	case: e.location, e.index = .Upvalue, u32(upval_of(g, b))
	}
	append_one(&w.entries, e)
	return i32(len(w.entries) - 1)
}

eval_scope :: proc(g: ^Gen, env: ^Env) -> int {
	w := Scope_Writer{g = g}
	host := this_fn(g.fn)
	for fn_is_eval(host) && host.parent != nil { host = this_fn(host.parent) }
	for e := env; e != nil; e = e.parent {
		if e.kind == .Fn_Top && !fn_has_arguments(e.fn) { continue }
		out := Eval_Env{kind = e.kind, object = add_entry(&w, e.obj)}
		out.entries[0] = u32(len(w.entries))
		if e.scope != nil {
			out.has_scope, out.scope_kind = true, e.scope.kind
			for &d in e.scope.decls {
				b := (^Binding)(d.user)
				if b.global || b.alias != nil || b.in_eval_vars || b.absent { continue }
				add_entry(&w, b)
			}
		}
		out.entries[1] = u32(len(w.entries))
		out.privates[0] = u32(len(w.privates))
		if e.privates != nil do for name, p in e.privates {
			append_one(&w.privates, Eval_Private{
				name = eval_key(g, name), kind = p.kind, is_static = p.is_static,
				bindings = {add_entry(&w, p.key), add_entry(&w, p.method), add_entry(&w, p.getter), add_entry(&w, p.setter)},
			})
			root(g, Value(w.privates[len(w.privates) - 1].name))
		}
		out.privates[1] = u32(len(w.privates))
		append_one(&w.envs, out)
	}
	kind := host.func.kind
	flags: bit_set[Eval_Flag; u32]
	if g.strict { flags += {.Strict} }
	if g.fn.in_field_init { flags += {.Field_Init} }
	if fn_has_arguments(host) || g.fn.in_field_init { flags += {.New_Target} }
	if fn_has_arguments(host) && kind != .Normal || g.fn.in_field_init { flags += {.Super_Prop} }
	if kind == .Derived_Ctor && !g.fn.in_field_init { flags += {.Super_Call} }
	this := add_entry(&w, host.this_b)
	new_target := !g.fn.in_field_init && fn_has_arguments(host) ? add_entry(&w, host.nt_b) : -1
	callee := fn_has_arguments(host) ? add_entry(&w, host.callee_b) : -1
	arguments := fn_has_arguments(host) ? add_entry(&w, host.args_b) : -1
	init := i32(-1)
	if ci := host.class; ci != nil && ci.has_fields && !ci.fields_inline && .Super_Call in flags { init = add_entry(&w, ci.init_b) }
	size := size_of(Eval_Scope) + len(w.envs) * size_of(Eval_Env) + len(w.entries) * size_of(Eval_Entry) + len(w.privates) * size_of(Eval_Private) + 16
	s := (^Eval_Scope)(alloc(g.vm, size, .Internal))
	s.aux = u8(Constant.Eval_Scope)
	s.modes, s.this, s.new_target, s.callee, s.arguments, s.field_init = flags, this, new_target, callee, arguments, init
	at := uintptr(s) + size_of(Eval_Scope)
	s.entries = ([^]Eval_Entry)(at)[:len(w.entries)]
	at += uintptr(len(w.entries) * size_of(Eval_Entry))
	s.privates = ([^]Eval_Private)(at)[:len(w.privates)]
	at += uintptr(len(w.privates) * size_of(Eval_Private))
	s.envs = ([^]Eval_Env)(at)[:len(w.envs)]
	copy(s.entries, w.entries[:])
	copy(s.privates, w.privates[:])
	copy(s.envs, w.envs[:])
	return konst(g, from_cell(s))
}

@(private = "file")
decl_kind_of :: proc(k: Bind_Kind) -> Decl_Kind {
	#partial switch k {
	case .Param: return .Param
	case .Let: return .Let
	case .Const, .Import: return .Const
	case .Class: return .Class
	case .Function: return .Function
	case .Catch_Param: return .Catch_Param
	case .Fn_Name: return .Fn_Name
	}
	return .Var
}

@(private = "file")
rebuild_scope :: proc(vm: ^VM, s: ^Eval_Scope) -> ^Env {
	func := new(Func)
	func.is_strict = .Strict in s.modes
	switch {
	case s.arguments < 0: func.kind = .Script
	case .Super_Call in s.modes: func.kind = .Derived_Ctor
	case .Super_Prop in s.modes: func.kind = .Method
	case: func.kind = .Normal
	}
	fn := new(Fn)
	fn.func, fn.region = func, new(Region)
	fn.create_region, fn.in_field_init = fn.region, .Field_Init in s.modes
	bindings := make([]^Binding, len(s.entries))
	root_env := new(Env)
	root_env.fn = fn
	fn.top = root_env
	for e, i in s.entries {
		b := new(Binding)
		b.name, b.kind, b.env = str_to_utf8(vm, as_string(Value(e.name))), e.kind, root_env
		b.reg, b.boxed, b.captured, b.touched, b.created = i, e.boxed, true, true, true
		if b.kind == .Import { b.kind = .Const }
		lexical := b.kind in (bit_set[Bind_Kind]{.Let, .Const, .Class}) || (e.early && b.kind in (bit_set[Bind_Kind]{.Param, .Catch_Param}))
		if !lexical && !(b.kind == .This && e.boxed) { b.init_tick, b.init_region = 1, fn.region }
		b.def_region = fn.region
		bindings[i] = b
	}
	pick :: proc(all: []^Binding, i: i32) -> ^Binding { return i < 0 ? nil : all[i] }
	fn.this_b, fn.nt_b, fn.callee_b, fn.args_b = pick(bindings, s.this), pick(bindings, s.new_target), pick(bindings, s.callee), pick(bindings, s.arguments)
	if s.field_init >= 0 {
		fn.class = new(Class_Info)
		fn.class.has_fields, fn.class.fields_walked, fn.class.init_b = true, true, bindings[s.field_init]
	}
	outermost: ^Env
	#reverse for e in s.envs {
		env := new(Env)
		env.parent, env.kind, env.fn, env.region, env.obj = outermost, e.kind, fn, fn.region, pick(bindings, e.object)
		if e.has_scope {
			env.scope = new(Scope)
			env.scope.kind = e.scope_kind
			for i in e.entries[0] ..< e.entries[1] {
				b := bindings[i]
				b.env = env
				if e.scope_kind == .Module { b.env = root_env }
				at := scope_add(env.scope, b.name, decl_kind_of(b.kind), 0)
				env.scope.decls[at].user = b
			}
		}
		for i in e.privates[0] ..< e.privates[1] {
			p := &s.privates[i]
			record := new(Private_Name)
			record.name, record.kind, record.is_static = str_to_utf8(vm, as_string(Value(p.name))), p.kind, p.is_static
			record.key, record.method, record.getter, record.setter = pick(bindings, p.bindings[0]), pick(bindings, p.bindings[1]), pick(bindings, p.bindings[2]), pick(bindings, p.bindings[3])
			if env.privates == nil { env.privates = new(map[string]^Private_Name) }
			env.privates[record.name] = record
		}
		outermost = env
	}
	if outermost == nil { return root_env }
	return outermost
}

has_arguments_object :: proc(vars: ^Env) -> bool {
	return vars != nil && vars.kind == .Eval_Vars && vars.parent != nil && vars.parent.kind == .Fn_Top && vars.fn.args_b != nil
}

hoist_conflicts :: proc(outer: ^Env, name: string) -> (found, reaches_global: bool) {
	for e := outer; e != nil; e = e.parent {
		if e.kind == .Eval_Vars { return false, false }
		if e.scope == nil { continue }
		i := scope_find(e.scope, name)
		if e.scope.kind == .Function_Params {
			return i >= 0 && e.scope.decls[i].kind != .Fn_Name || name == "arguments" && has_arguments_object(e.parent), false
		}
		if i >= 0 {
			#partial switch e.scope.decls[i].kind {
			case .Let, .Const, .Class: return true, false
			case .Function: if e.scope.kind != .Function_Body { return true, false }
			}
		}
		#partial switch e.scope.kind {
		case .Function_Body, .Module: return false, false
		case .Script: return false, true
		}
	}
	return false, true
}

@(private = "file")
hoist_conflict :: proc(func: ^Func, outer: ^Env) -> string {
	if func.is_strict { return "" }
	for d in func.body_scope.decls {
		if (d.kind != .Var && d.kind != .Function) || d.annexb { continue }
		if found, _ := hoist_conflicts(outer, d.name); found { return d.name }
	}
	return ""
}

direct_eval :: proc "contextless" (vm: ^VM, base: [^]Value, scope: Value, source: Value) -> (res: Value, ok: bool) {
	if !is_string(source) { return source, true }
	eval_allowed(vm) or_return
	context = vm.ctx
	Job :: struct { vm: ^VM, src: ^Source, scope: ^Eval_Scope, arena: ^Arena, code: ^Code, conflict: string, err: Maybe(Syntax_Error) }
	s := (^Eval_Scope)(as_cell(scope))
	code: ^Code
	{
		src := source_new(vm, "eval", source_text(vm, as_string(source)) or_return, true)
		defer source_release(vm, src)
		tree: Tree
		tree_open(vm, &tree, len(src.text))
		defer tree_close(vm, &tree)
		caller := frame_code(base)
		src.module, src.referrer = caller.source.module, source_path(caller.source)
		job := Job{vm = vm, src = src, scope = s, arena = &tree.arena}
		ok = compile_attempt(vm, &tree.arena, &job, proc(data: rawptr) {
			job := (^Job)(data)
			s := job.scope
			context.allocator = arena_allocator(job.arena)
			outer := rebuild_scope(job.vm, s)
			names: [dynamic]string
			for e := outer; e != nil; e = e.parent { if e.privates != nil { for name in e.privates { append_one(&names, name) } } }
			func: ^Func
			func, job.err = parse(job.src, {
				goal = .Eval, strict = .Strict in s.modes, allow_new_target = .New_Target in s.modes, allow_super_prop = .Super_Prop in s.modes,
				allow_super_call = .Super_Call in s.modes, in_class_field = .Field_Init in s.modes, private_names = names[:],
			})
			if job.err != nil { return }
			job.conflict = hoist_conflict(func, outer)
			if job.conflict != "" { return }
			job.code, job.err = compile_in(job.vm, job.src, func, outer)
		})
		if !ok { return EXC, false }
		if job.conflict != "" { return throw_syntax(vm, "Identifier '%s' has already been declared", job.conflict) }
		if e, bad := job.err.?; bad {
			compile_failed(vm, "", "", e)
			return EXC, false
		}
		code = job.code
		for u in code.upvals { if u.from_parent_reg || int(u.index) >= len(s.entries) || u.boxed != s.entries[u.index].boxed { return throw_syntax(vm, "eval captures a variable that does not exist") } }
	}
	callee := frame_callee(base)
	f := new_closure(vm, code)
	up := fn_upvals(f)
	for u, i in code.upvals {
		e := s.entries[u.index]
		switch e.location {
		case .Register: up[i] = base[e.index]
		case .Upvalue: up[i] = fn_upvals(callee)[e.index]
		case .Constant: up[i] = callee.code.k[e.index]
		case .None: up[i] = UNDEFINED
		}
	}
	f.home = callee.home
	return call(vm, from_cell(f), UNDEFINED)
}
