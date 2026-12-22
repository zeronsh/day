package day

import "base:runtime"

Bind_Kind :: enum u8 {
	Var, Param, Let, Const, Class, Function, Catch_Param, Fn_Name, Import,
	Arguments, This, New_Target, Callee, Scope_Object, Eval_Vars, Hidden,
}
LEXICAL_KINDS :: bit_set[Bind_Kind]{.Param, .Let, .Const, .Class, .Import, .This, .Catch_Param}

USE_WRITES :: Pos(1 << 31)

List :: struct($T: typeid) { data: [^]T, len, cap: u32 }

list_add :: proc(l: ^List($T), v: T) {
	if l.len == l.cap {
		cap := max(l.cap * 2, 4)
		if arena := arena_of(context.allocator); arena != nil {
			l.data = ([^]T)(arena_grow(arena, l.data, int(l.cap) * size_of(T), int(cap) * size_of(T), align_of(T)))
			if l.data == nil { panic_contextless("out of memory") }
		} else {
			bytes, _ := runtime.mem_resize(l.data, int(l.cap) * size_of(T), int(cap) * size_of(T), align_of(T))
			l.data = ([^]T)(raw_data(bytes))
		}
		l.cap = cap
	}
	l.data[l.len] = v
	l.len += 1
}

list_of :: #force_inline proc(l: List($T)) -> []T { return l.data[:l.len] }

Ref :: distinct uintptr
REF_TDZ :: Ref(1)
REF_DYNAMIC :: Ref(2)
Dynamic_Ref :: struct { b: ^Binding, scopes: []^Binding }

ref_to :: #force_inline proc "contextless" (b: ^Binding, tdz := false) -> Ref { return Ref(uintptr(b)) | (tdz ? REF_TDZ : 0) }
ref_dynamic :: #force_inline proc "contextless" (r: Ref) -> bool { return r & REF_DYNAMIC != 0 }
ref_tdz :: #force_inline proc "contextless" (r: Ref) -> bool { return r & REF_TDZ != 0 }
ref_binding :: #force_inline proc "contextless" (r: Ref) -> ^Binding {
	return ref_dynamic(r) ? (^Dynamic_Ref)(uintptr(r & ~(REF_TDZ | REF_DYNAMIC))).b : (^Binding)(uintptr(r & ~REF_TDZ))
}
ref_scopes :: #force_inline proc "contextless" (r: Ref) -> []^Binding {
	return ref_dynamic(r) ? (^Dynamic_Ref)(uintptr(r & ~(REF_TDZ | REF_DYNAMIC))).scopes : nil
}

Binding :: struct {
	name: string,
	kind: Bind_Kind,
	using flags: bit_field u32 {
		global: bool | 1, captured: bool | 1, boxed: bool | 1, early: bool | 1,
		self_ref: bool | 1, reassigned: bool | 1, touched: bool | 1, read: bool | 1,
		needs_undefined: bool | 1, creating: bool | 1, created: bool | 1, header_captured: bool | 1,
		annexb: bool | 1, exported: bool | 1, uninit_let: bool | 1, in_eval_vars: bool | 1, hoisted_out: bool | 1,
		absent: bool | 1, sorted: bool | 1,
	},
	pos: Pos,
	init_tick, last_assign, noted: i32,
	reg: int,
	env: ^Env,
	func: ^Func,
	self_fn: ^Fn,
	assign_loop: ^Loop,
	init_region, def_region: ^Region,
	uses: List(Pos),
	alias: ^Binding,
	literal: ^Expr,
}

Private_Name :: struct { name: string, kind: Prop_Kind, is_static: bool, key, method, getter, setter: ^Binding }

Region :: struct { parent, jump: ^Region, depth: int }
Loop :: struct { parent: ^Loop, start_tick: i32, hoist: List(^Binding) }
Env_Kind :: enum u8 { Scope, With, Eval_Vars, Fn_Top, Class, Header }
Creation :: struct { index: i32, b: ^Binding }
Env :: struct {
	parent: ^Env,
	fn: ^Fn,
	scope: ^Scope,
	obj: ^Binding,
	privates: ^map[string]^Private_Name,
	kind: Env_Kind,
	enter_tick, stmt_tick, stmt_index: i32,
	loop: ^Loop,
	region: ^Region,
	creations: List(Creation),
}

Class_Info :: struct {
	class: ^Class,
	env: ^Env,
	name_b, init_b, brand, static_brand: ^Binding,
	name_late, fields_inline, has_fields, has_static, fields_walked: bool,
	ctor, field_fn, static_fn: ^Fn,
	computed: map[^Property]^Binding,
}

Fn :: struct {
	func: ^Func,
	parent: ^Fn,
	create_tick, id: i32,
	create_loop: ^Loop,
	create_region: ^Region,
	create_header: ^Env,
	loop: ^Loop,
	region: ^Region,
	this_b, nt_b, callee_b, args_b, eval_vars, body_vars: ^Binding,
	class: ^Class_Info,
	top, body_env: ^Env,
	in_field_init, args_escape, default_ctor, args_counted: bool,
	waits: bool,
	waiting: i32,
	field_count, count_reads, pass_reads, args_reg: int,
	owned: List(^Binding),
	free: List(Free_Ref),
}
Free_Ref :: struct { b: ^Binding, noted: i32, tdz: bool }

Resolver :: struct {
	fn: ^Fn,
	env: ^Env,
	tick, functions: i32,
	header_env: ^Env,
	header_update: bool,
	notes: map[rawptr]rawptr,
	outer_env: ^Env,
	self_refs: [dynamic]^Binding,
	stack_floor: uintptr,
	too_deep, code_ran: bool,
	vm: ^VM,
	keep: runtime.Allocator,
	scratch: Arena,
	spare, gens: [dynamic]^Gen,
	lazy: ^Lazy_Scope,
	tree: u32,
	module, defers, again, waiting: bool,
}

fn_is_arrow :: #force_inline proc(f: ^Fn) -> bool { return f.func.kind == .Arrow }
fn_is_eval :: #force_inline proc(f: ^Fn) -> bool { return f.func.kind == .Eval }

new_binding :: proc(r: ^Resolver, name: string, kind: Bind_Kind, env: ^Env) -> ^Binding {
	context.allocator = r.keep
	b := new(Binding)
	b.name, b.kind, b.env = name, kind, env
	b.reg = -1
	list_add(&env.fn.owned, b)
	return b
}

initialised :: proc(r: ^Resolver, b: ^Binding) {
	r.tick += 1
	b.init_tick = r.tick
	b.init_region = r.fn.region
	if b.def_region == nil { b.def_region = r.fn.region }
}

region_push :: proc(r: ^Resolver) -> ^Region {
	old := r.fn.region
	if old == nil { r.fn.region = new(Region); return nil }
	jump, back := old, old.jump
	if back != nil && back.jump != nil && old.depth - back.depth == back.depth - back.jump.depth { jump = back.jump }
	r.fn.region = new_clone(Region{old, jump, old.depth + 1})
	return old
}

region_contains :: proc(outer, inner: ^Region) -> bool {
	if outer == nil { return false }
	x := inner
	for x != nil && x.depth > outer.depth { x = x.jump.depth >= outer.depth ? x.jump : x.parent }
	return x == outer
}

outer_loop :: proc(l: ^Loop, enter_tick: i32) -> ^Loop {
	found: ^Loop
	for x := l; x != nil && x.start_tick > enter_tick; x = x.parent { found = x }
	return found
}

push_env :: proc(r: ^Resolver, kind: Env_Kind, scope: ^Scope = nil) -> ^Env {
	e := new(Env)
	r.tick += 1
	e^ = Env{parent = r.env, kind = kind, fn = r.fn, scope = scope, enter_tick = r.tick, stmt_tick = r.tick, loop = r.fn.loop, region = r.fn.region}
	r.env = e
	if kind == .Class { e.privates = new(map[string]^Private_Name) }
	if scope != nil { scope.user = e }
	return e
}

declare_scope :: proc(r: ^Resolver, e: ^Env) {
	fk := e.fn.func.kind
	at_global := e.scope.kind == .Script || (e.scope.kind == .Eval && r.outer_env == nil && !e.fn.func.is_strict)
	for &d in e.scope.decls {
		kind: Bind_Kind
		switch d.kind {
		case .Var: kind = .Var
		case .Param: kind = d.fn != nil ? .Function : .Param
		case .Let: kind = .Let
		case .Const: kind = .Const
		case .Class: kind = .Class
		case .Function: kind = .Function
		case .Catch_Param: kind = .Catch_Param
		case .Fn_Name: kind = .Fn_Name
		case .Import: kind = .Import
		}
		b := new_binding(r, d.name, kind, e)
		b.pos, b.annexb = d.pos, d.annexb
		b.func = kind == .Function ? d.fn : nil
		if at_global && (e.scope.kind == .Script || kind == .Var || kind == .Function) && fk != .Module { b.global = true }
		if kind == .Fn_Name { b.self_fn = e.fn; b.init_tick = e.enter_tick; b.init_region = e.region }
		if kind == .Import {
			b.boxed, b.captured = true, true
		}
		d.user = b
	}
}

env_find :: proc(e: ^Env, name: string) -> ^Binding {
	if e.scope == nil { return nil }
	i := scope_find(e.scope, name)
	return i < 0 ? nil : (^Binding)(e.scope.decls[i].user)
}

new_resolver :: proc(vm: ^VM) -> ^Resolver {
	r := new(Resolver)
	r.keep = context.allocator
	r.vm, r.stack_floor = vm, shared_load(&vm.native_limit)
	r.tick = 1
	return r
}

resolve_program :: proc(vm: ^VM, func: ^Func, outer: ^Env) -> (fn: ^Fn, r: ^Resolver) {
	r = new_resolver(vm)
	arena := arena_of(r.keep)
	if arena != nil { arena.floor = &r.stack_floor }
	defer if arena != nil { arena.floor = nil }
	r.outer_env = outer
	r.defers = !ROUNDTRIP && !vm.compiler.whole && arena != nil && arena.tree != nil && func.end >= LAZY_SOURCE_MIN && func.end < AST_SPLIT_MIN
	r.module = func.kind == .Module
	r.env = outer
	fn = new(Fn)
	r.functions = 1
	fn.func, fn.id = func, 1
	func.user = fn
	if outer != nil {
		fn.parent = outer.fn
		fn.in_field_init = outer.fn.in_field_init
		fn.create_region, fn.create_tick = outer.fn.region, 1
	}
	r.fn = fn
	fn.region = new(Region)
	fn.top = push_env(r, .Fn_Top)
	fn.body_env = push_env(r, .Scope, func.body_scope)
	declare_scope(r, fn.body_env)
	if func.kind != .Module && !func.is_strict { drop_shadowed_functions(r, fn) }
	if outer != nil && !func.is_strict { bind_eval_vars(r, fn) }
	create_globals(r, fn.body_env)
	walk_body(r, fn.body_env, func.body, func.kind == .Module || (outer != nil && !func.is_strict))
	if func.kind == .Module { fix_module_bindings(r, fn) }
	for b in r.self_refs { if b.reassigned { b.captured, b.boxed = true, true } }
	return
}

drop_shadowed_functions :: proc(r: ^Resolver, fn: ^Fn) {
	for &d in fn.func.body_scope.decls {
		if !d.annexb { continue }
		b := (^Binding)(d.user)
		shadowed, reaches_global := hoist_conflicts(r.outer_env, d.name)
		if !shadowed && reaches_global {
			box, _ := global_lexical(r.vm, atom(r.vm, d.name))
			shadowed = box != nil
		}
		if shadowed { b.absent, b.global = true, false }
	}
}

bind_eval_vars :: proc(r: ^Resolver, fn: ^Fn) {
	for &d in fn.func.body_scope.decls {
		if d.kind != .Var && d.kind != .Function { continue }
		b := (^Binding)(d.user)
		if b.absent { continue }
		vars: ^Binding
		target: ^Binding
		separate_params := false
		search: for e := r.outer_env; e != nil; e = e.parent {
			if e.kind == .Eval_Vars {
				if d.name == "arguments" && !separate_params && has_arguments_object(e) { target = e.fn.args_b }
				vars = e.obj
				break
			}
			if e.scope == nil { continue }
			#partial switch e.scope.kind {
			case .Function_Body, .Function_Params:
				if e.scope.kind == .Function_Params { separate_params = true }
				if t := env_find(e, d.name); t != nil && t.kind != .Fn_Name { target = t; break search }
			}
		}
		b.global = target == nil && vars == nil
		b.alias = target
		b.in_eval_vars = target == nil && vars != nil
		b.hoisted_out = true
		if b.in_eval_vars { fn.eval_vars = vars; touch(r, vars, .Read, 0) }
	}
}

resolve_function :: proc(vm: ^VM, func: ^Func, outer: ^Env, parent: ^Fn, self: []^Binding) -> (fn: ^Fn, r: ^Resolver) {
	r = new_resolver(vm)
	arena := arena_of(r.keep)
	if arena != nil { arena.floor = &r.stack_floor }
	defer if arena != nil { arena.floor = nil }
	r.env, r.fn = outer, parent
	r.defers, r.again = true, true
	fn = new_fn(r, func)
	for b in self { b.self_fn = fn }
	walk_function(r, fn)
	for b in r.self_refs { if b.reassigned { b.captured, b.boxed = true, true } }
	return
}

fix_module_bindings :: proc(r: ^Resolver, fn: ^Fn) {
	for s in fn.func.body {
		x := as(s, S_Export) or_continue
		for spec in x.specs {
			if x.has_from { continue }
			if b := env_find(fn.body_env, spec.local); b != nil { export_binding(b) }
		}
		if x.decl != nil { for_each_declared(x.decl, fn.body_env, export_binding) }
	}
}

export_binding :: proc(b: ^Binding) {
	if b == nil { return }
	b.exported, b.boxed, b.captured, b.early, b.touched, b.read = true, true, true, true, true, true
}

for_each_declared :: proc(s: Stmt, e: ^Env, f: proc(b: ^Binding)) {
	#partial switch tag(s) {
	case .S_Func: d := (^S_Func)(s); f(env_find(e, d.fn.name))
	case .S_Class: d := (^S_Class)(s); f(env_find(e, d.class.name))
	case .S_Var: d := (^S_Var)(s); for x in d.decls { for_each_target(x.target, e, f) }
	}
}

for_each_target :: proc(p: Pattern, e: ^Env, f: proc(b: ^Binding)) {
	#partial switch tag(p) {
	case .None:
	case: t := p; if id, ok := as(t, E_Ident); ok { f(env_find(e, ident_name(id))) }
	case .P_Array:
		t := (^P_Array)(p)
		for el in t.elems { if v, ok := el.?; ok { for_each_target(v.target, e, f) } }
		if t.rest != nil { for_each_target(t.rest, e, f) }
	case .P_Object:
		t := (^P_Object)(p)
		for pr in t.props { for_each_target(pr.value.target, e, f) }
		if t.rest != nil { for_each_target(t.rest, e, f) }
	}
}

this_fn :: proc(f: ^Fn) -> ^Fn {
	x := f
	for fn_is_arrow(x) { x = x.parent }
	return x
}

this_binding :: proc(r: ^Resolver, f: ^Fn) -> ^Binding {
	t := this_fn(f)
	if fn_is_eval(t) && t.parent != nil { return this_binding(r, t.parent) }
	if t.this_b == nil {
		b := new_binding(r, "this", .This, t.top)
		t.this_b = b
		if t.func.kind != .Derived_Ctor {
			b.init_tick, b.init_region, b.def_region = t.top.enter_tick, t.top.region, t.top.region
			b.reg = 0
		}
	}
	return t.this_b
}

pseudo_binding :: proc(r: ^Resolver, f: ^Fn, kind: Bind_Kind) -> ^Binding {
	t := this_fn(f)
	if fn_is_eval(t) && t.parent != nil { return pseudo_binding(r, t.parent, kind) }
	slot := &t.nt_b
	name := "new.target"
	#partial switch kind {
	case .Callee: slot = &t.callee_b; name = "%callee"
	case .Arguments: slot = &t.args_b; name = "arguments"
	}
	if slot^ == nil {
		b := new_binding(r, name, kind, t.top)
		b.init_tick, b.init_region, b.def_region = t.top.enter_tick, t.top.region, t.top.region
		slot^ = b
	}
	return slot^
}

Use_Mode :: enum u8 { Read, Write, Capture_All }

touch :: proc(r: ^Resolver, b: ^Binding, mode: Use_Mode, pos: Pos) -> (tdz: bool) {
	b.touched = true
	if mode != .Write { b.read = true }
	if b.global {
		if r.fn != b.env.fn && (b.kind == .Const || (mode == .Write && r.fn.func.is_strict)) { note_free(r, b, false) }
		return false
	}
	if b.kind == .Function && b.func != nil { create_hoisted(r, b) }
	lexical := b.kind in LEXICAL_KINDS
	inner: ^Fn
	for f := r.fn; f != b.env.fn && f != nil; f = f.parent {
		if f == b.self_fn {
			if !b.self_ref { b.self_ref = true; append_one(&r.self_refs, b) }
			if mode != .Read { b.reassigned = true }
			if f != r.fn { capture_callee(r, f) }
			note_free(r, b, false)
			return false
		}
		inner = f
	}
	if b.kind == .Import {
		if inner != nil { note_free(r, b, true) }
		return true
	}
	if inner == nil && b.kind == .Fn_Name { return false }
	region := inner != nil ? inner.create_region : r.fn.region
	is_init := b.init_tick != 0 && region_contains(b.init_region, region)
	if inner != nil {
		b.captured = true
		if !is_init || b.init_tick > inner.create_tick {
			b.boxed = true
			if lexical { b.early = true; tdz = true }
		}
		if mode != .Read { b.boxed, b.reassigned = true, true }
		if b.last_assign > inner.create_tick { b.boxed = true }
		if b.assign_loop != nil && b.assign_loop == outer_loop(inner.create_loop, b.env.enter_tick) { b.boxed = true }
		if b.env == inner.create_header { b.header_captured = true }
		if (b.kind == .Var || b.uninit_let) && !region_contains(b.def_region, region) { b.needs_undefined = true }
		for f := r.fn; f != b.env.fn; f = f.parent {
			if f == r.fn && f.loop != nil {
				l := f.loop
				for l.parent != nil { l = l.parent }
				seen := false
				for x in list_of(l.hoist) { if x == b { seen = true; break } }
				if !seen { list_add(&l.hoist, b) }
			}
		}
		note_free(r, b, tdz)
		return
	}
	if !is_init && lexical { b.early = true; tdz = true }
	if !is_init && b.kind == .Hidden { b.early = true }
	list_add(&b.uses, mode == .Write ? pos | USE_WRITES : pos)
	if mode == .Write {
		b.reassigned = true
		if b.kind == .Var || b.uninit_let { if b.def_region == nil { b.def_region = region } else if !region_contains(b.def_region, region) { b.needs_undefined = true } }
		if r.header_update && b.env == r.header_env { if b.header_captured { b.boxed = true } } else {
			if b.captured { b.boxed = true }
			b.assign_loop = outer_loop(r.fn.loop, b.env.enter_tick)
			r.tick += 1
			b.last_assign = r.tick
		}
	} else if (b.kind == .Var || b.uninit_let) && !region_contains(b.def_region, region) { b.needs_undefined = true }
	return
}

note_free :: #force_inline proc(r: ^Resolver, b: ^Binding, tdz: bool) {
	if b.noted == r.fn.id || !r.defers { return }
	list_add(&r.fn.free, Free_Ref{b, b.noted, tdz})
	b.noted = r.fn.id
}

pass_free :: proc(r: ^Resolver, fn: ^Fn) {
	outer := fn.parent
	fn.waits = may_wait(r, fn)
	outer.waiting += fn.waits ? i32(fn.func.end) - i32(fn.func.pos) : fn.waiting
	for e in list_of(fn.free) {
		e.b.noted = e.noted
		if e.noted == outer.id || e.b.env.fn == outer { continue }
		list_add(&outer.free, e)
		e.b.noted = outer.id
	}
}

capture_callee :: proc(r: ^Resolver, f: ^Fn) {
	b := f.callee_b
	if b == nil {
		b = new_binding(r, "%callee", .Callee, f.top)
		b.init_tick, b.init_region, b.def_region = f.top.enter_tick, f.top.region, f.top.region
		f.callee_b = b
	}
	touch(r, b, .Read, 0)
}

ref_name :: proc(r: ^Resolver, name: string, mode: Use_Mode, pos: Pos) -> Ref {
	dyn: [dynamic]^Binding
	found: ^Binding
	search: for e := r.env; e != nil; e = e.parent {
		#partial switch e.kind {
		case .With, .Eval_Vars:
			touch(r, e.obj, .Read, pos)
			append_one(&dyn, e.obj)
			continue
		case .Fn_Top:
			if name == "arguments" && fn_has_arguments(e.fn) {
				found = pseudo_binding(r, e.fn, .Arguments)
				if mode == .Write { e.fn.args_escape = true }
				break search
			}
			continue
		}
		if b := env_find(e, name); b != nil {
			if b.hoisted_out || b.absent { continue }
			if b.kind == .Fn_Name && name == "arguments" && fn_has_arguments(e.fn) { continue }
			if vars := e.parent; b.kind == .Fn_Name && vars != nil && vars.kind == .Eval_Vars {
				touch(r, vars.obj, .Read, pos)
				append_one(&dyn, vars.obj)
			}
			if b.alias != nil {
				b = b.alias
				if b.kind == .Arguments && mode == .Write { b.env.fn.args_escape = true }
			}
			found = b
			break search
		}
	}
	if found != nil && found.kind == .Arguments { create_aliased_functions(r, found.env.fn) }
	if found == nil {
		if len(dyn) == 0 { return 0 }
		return Ref(uintptr(new_clone(Dynamic_Ref{scopes = dyn[:]}))) | REF_DYNAMIC
	}
	defined := found.def_region
	tdz := touch(r, found, mode, pos)
	if len(dyn) != 0 {
		found.def_region = defined
		return Ref(uintptr(new_clone(Dynamic_Ref{found, dyn[:]}))) | REF_DYNAMIC | (tdz ? REF_TDZ : 0)
	}
	return ref_to(found, tdz)
}

create_aliased_functions :: proc(r: ^Resolver, f: ^Fn) {
	if f.func.is_strict || !f.func.simple_params || f.body_env == nil { return }
	for p in f.func.params {
		b := env_find(f.body_env, ident_name(as(pattern_expr(p.target), E_Ident)))
		if b != nil && b.func != nil { b.touched = true; create_hoisted(r, b) }
	}
}

fn_has_arguments :: proc(f: ^Fn) -> bool {
	#partial switch f.func.kind {
	case .Normal, .Method, .Getter, .Setter, .Class_Ctor, .Derived_Ctor: return true
	}
	return false
}

create_hoisted :: proc(r: ^Resolver, b: ^Binding) {
	if b.creating || b.created { return }
	b.creating = true
	e := b.env
	saved_env, saved_fn, saved_header, saved_update := r.env, r.fn, r.header_env, r.header_update
	r.env, r.fn, r.header_env = e, e.fn, nil
	fn := new_fn(r, b.func)
	fn.create_tick, fn.create_loop, fn.create_region = e.stmt_tick, e.loop, e.region
	b.self_fn = fn
	walk_function(r, fn)
	list_add(&e.creations, Creation{e.stmt_index, b})
	b.init_tick, b.init_region, b.def_region = e.stmt_tick, e.region, e.region
	b.created, b.creating = true, false
	r.env, r.fn, r.header_env, r.header_update = saved_env, saved_fn, saved_header, saved_update
}

new_fn :: proc(r: ^Resolver, func: ^Func) -> ^Fn {
	fn := new(Fn)
	r.functions += 1
	fn.func, fn.parent, fn.id = func, r.fn, r.functions
	func.user = fn
	fn.create_tick, fn.create_loop, fn.create_region = r.tick, r.fn.loop, r.fn.region
	fn.create_header = r.header_env
	return fn
}

walk_closure :: proc(r: ^Resolver, func: ^Func, field_init := false) -> ^Fn {
	fn := new_fn(r, func)
	fn.in_field_init = field_init || (func.kind == .Arrow && r.fn.in_field_init)
	walk_function(r, fn)
	return fn
}

parameter_behind :: proc(fn: ^Fn, params: ^Env, name: string) -> ^Binding {
	if outer := env_find(params, name); outer != nil && outer.kind == .Param { return outer }
	return name == "arguments" ? fn.args_b : nil
}

known_literal :: #force_inline proc(x: ^E_Ident) -> Expr {
	if x.ref == 0 || ref_binding(x.ref) == nil || ref_tdz(x.ref) || ref_dynamic(x.ref) { return nil }
	return ref_binding(x.ref).literal == nil ? nil : ref_binding(x.ref).literal^
}

literal_of :: proc(e: Expr) -> Expr {
	#partial switch tag(e) {
	case .E_Num, .E_Str: return e
	case .E_Lit: x := (^E_Lit)(e); return x.kind == .This ? nil : e
	case .E_Paren: x := (^E_Paren)(e); return literal_of(x.x)
	case .E_Ident: x := (^E_Ident)(e); return known_literal(x)
	}
	n, ok := const_number(e)
	if !ok { return nil }
	literal := new_clone(make_node(E_Num, span(e)))
	literal.value = n
	return literal
}

push_eval_vars :: proc(r: ^Resolver) -> ^Binding {
	e := push_env(r, .Eval_Vars)
	e.obj = new_binding(r, "%vars", .Eval_Vars, e)
	initialised(r, e.obj)
	return e.obj
}

walk_function :: proc(r: ^Resolver, fn: ^Fn) {
	func := fn.func
	saved_env, saved_fn, saved_header := r.env, r.fn, r.header_env
	r.header_env = nil
	r.fn = fn
	fn.region = new(Region)
	fn.top = push_env(r, .Fn_Top)
	if func.kind == .Derived_Ctor { this_binding(r, fn) }
	if ci := fn.class; ci != nil && ci.fields_inline { walk_field_inits(r, ci) }
	if func.has_direct_eval && !func.is_strict {
		fn.eval_vars = push_eval_vars(r)
	}
	if func.has_direct_eval && fn_has_arguments(fn) { pseudo_binding(r, fn, .Arguments).read = true; fn.args_escape = true }
	param_env := push_env(r, .Scope, func.param_scope)
	declare_scope(r, param_env)
	if b := env_find(param_env, "arguments"); b != nil && b.kind == .Var && fn_has_arguments(fn) { b.alias = pseudo_binding(r, fn, .Arguments) }
	if func.simple_params {
		for p in func.params {
			id := as(pattern_expr(p.target), E_Ident)
			b := env_find(param_env, ident_name(id))
			if b.func == nil { b.init_tick, b.init_region, b.def_region = r.tick, fn.region, fn.region }
		}
	} else {
		for p in func.params {
			if p.init != nil { conditional_expr(r, p.init) }
			declare_pattern(r, p.target)
		}
		if func.rest != nil { declare_pattern(r, func.rest) }
	}
	fn.body_env = param_env
	if func.body_scope != func.param_scope && func.body_scope != nil {
		if fn.eval_vars != nil { fn.body_vars = push_eval_vars(r) }
		fn.body_env = push_env(r, .Scope, func.body_scope)
		declare_scope(r, fn.body_env)
		for &d in func.body_scope.decls {
			b := (^Binding)(d.user)
			if b.kind != .Var { continue }
			if b.name == "arguments" && fn_has_arguments(fn) { pseudo_binding(r, fn, .Arguments) }
			if outer := parameter_behind(fn, param_env, b.name); outer != nil {
				touch(r, outer, .Read, func.pos)
				b.init_tick, b.init_region, b.def_region = r.tick, fn.region, fn.region
				b.touched = true
			}
		}
	}
	if func.expr_body != nil { walk_expr(r, func.expr_body) } else { walk_body(r, fn.body_env, func.body, func.has_direct_eval) }
	r.env, r.fn, r.header_env = saved_env, saved_fn, saved_header
	pass_free(r, fn)
}

walk_body :: proc(r: ^Resolver, e: ^Env, body: []Stmt, hoist_all := false) {
	e.stmt_index = 0
	if hoist_all || (e.scope != nil && e.scope.has_direct_eval) { create_all(r, e) }
	for s, i in body {
		r.tick += 1
		e.stmt_index, e.stmt_tick = i32(i), r.tick
		walk_stmt(r, s)
	}
}

create_all :: proc(r: ^Resolver, e: ^Env) {
	if e.scope == nil { return }
	for &d in e.scope.decls {
		b := (^Binding)(d.user)
		if b.kind == .Function && b.func != nil && !b.global { b.touched = true; create_hoisted(r, b) }
	}
}

create_globals :: proc(r: ^Resolver, e: ^Env) {
	for &d in e.scope.decls {
		b := (^Binding)(d.user)
		if b.kind == .Function && b.func != nil && b.global {
			walk_closure(r, b.func)
			list_add(&e.creations, Creation{0, b})
		}
	}
}

walk_scoped :: proc(r: ^Resolver, scope: ^Scope, body: []Stmt) {
	saved := r.env
	if scope != nil && len(scope.decls) != 0 {
		e := push_env(r, .Scope, scope)
		declare_scope(r, e)
		walk_body(r, e, body)
	} else {
		for s in body { walk_stmt(r, s) }
	}
	r.env = saved
}

loop_open :: proc(r: ^Resolver) -> (l: ^Loop, region: ^Region) {
	r.tick += 1
	l = new_clone(Loop{parent = r.fn.loop, start_tick = r.tick})
	r.fn.loop = l
	r.tick += 1
	return l, region_push(r)
}

loop_close :: proc(r: ^Resolver, l: ^Loop, region: ^Region, node: rawptr) {
	r.tick += 1
	r.fn.loop = l.parent
	r.fn.region = region
	if l.hoist.len != 0 { r.notes[node] = l }
}

walk_branch :: proc(r: ^Resolver, s: Stmt) {
	if s == nil { return }
	old := region_push(r)
	walk_stmt(r, s)
	r.fn.region = old
}

conditional_expr :: proc(r: ^Resolver, e: Expr) {
	old := region_push(r)
	walk_expr(r, e)
	r.fn.region = old
}

runs_no_code :: proc(e: Expr) -> bool {
	#partial switch tag(e) {
	case .None, .E_Func, .E_Regex, .E_BigInt: return true
	case .E_Paren: x := (^E_Paren)(e); return runs_no_code(x.x)
	case .E_Array:
		x := (^E_Array)(e)
		for el in x.elems { if !runs_no_code(el) { return false } }
		return true
	case .E_Object:
		x := (^E_Object)(e)
		for p in x.props {
			if p.kind == .Spread || p.key.kind == .Computed || !runs_no_code(p.value) { return false }
		}
		return true
	}
	return literal_of(e) != nil
}

class_runs_no_code :: proc(c: ^Class) -> bool {
	if c.heritage != nil { return false }
	for m in c.members { if m.key.kind == .Computed || m.kind == .Static_Block || (m.is_static && m.value != nil && !runs_no_code(m.value)) { return false } }
	return true
}

assigns_plainly :: proc(vm: ^VM, name: string) -> bool {
	_, attrs, found := slot_find(vm, vm.global, atom(vm, name))
	return !found || (.Accessor not_in attrs && .Writable in attrs)
}

note_code_ran :: proc(r: ^Resolver, stmt: Stmt) {
	#partial switch tag(stmt) {
	case .S_Func, .S_Empty: return
	case .S_Var:
		s := (^S_Var)(stmt)
		if s.kind != .Var { return }
		plain := true
		for d in s.decls {
			id, simple := simple_target(d.target)
			plain &&= simple && runs_no_code(d.init) && assigns_plainly(r.vm, ident_name(id))
		}
		if plain { return }
	case .S_Class: s := (^S_Class)(stmt); if class_runs_no_code(s.class) { return }
	case .S_Expr: s := (^S_Expr)(stmt); if runs_no_code(s.x) { return }
	}
	r.code_ran = true
}

walk_stmt :: proc(r: ^Resolver, stmt: Stmt) {
	if !r.code_ran && r.env.scope != nil && r.env.scope.kind == .Script { note_code_ran(r, stmt) }
	#partial switch tag(stmt) {
	case .S_Expr: s := (^S_Expr)(stmt); walk_expr(r, s.x)
	case .S_Var:
		s := (^S_Var)(stmt)
		for d in s.decls {
			if d.init != nil { walk_expr(r, d.init) }
			if s.kind == .Var {
				if d.init != nil { assign_pattern(r, d.target) }
				continue
			}
			if d.init == nil {
				id := as(pattern_expr(d.target), E_Ident)
				b := env_find(r.env, ident_name(id))
				b.uninit_let = !b.global
				id.ref = ref_to(b)
				initialised(r, b)
				b.def_region = nil
				if b.captured { b.boxed, b.needs_undefined = true, true }
				continue
			}
			declare_pattern(r, d.target)
			id, simple := simple_target(d.target)
			if r.env.scope != nil && r.env.scope.kind == .Script && !(simple && runs_no_code(d.init)) { r.code_ran = true }
			if simple && s.kind == .Const && !(ref_binding(id.ref).global && r.code_ran) {
				if known := literal_of(d.init); known != nil { ref_binding(id.ref).literal = new_clone(known) }
			}
		}
	case .S_Func:
		s := (^S_Func)(stmt)
		if s.annexb_hoist {
			v := env_find(r.fn.body_env, s.fn.name)
			if v != nil && v.absent { s.annexb_hoist = false; return }
			b := env_find(r.env, s.fn.name)
			touch(r, b, .Read, s.pos)
			if v != nil && v.in_eval_vars {
				touch(r, r.fn.eval_vars, .Read, s.pos)
				r.notes[s] = rawptr(uintptr(new_clone(Dynamic_Ref{scopes = ([^]^Binding)(&r.fn.eval_vars)[:1]})) | uintptr(REF_DYNAMIC))
				return
			}
			if v != nil && v.hoisted_out {
				if v.alias != nil { v = v.alias }
				if v.kind == .Arguments { v.env.fn.args_escape = true }
				r.notes[s] = rawptr(ref_to(v, touch(r, v, .Write, s.pos)))
				return
			}
			saved := r.env
			r.env = r.fn.body_env
			r.notes[s] = rawptr(ref_name(r, s.fn.name, .Write, s.pos))
			r.env = saved
		}
	case .S_Class:
		s := (^S_Class)(stmt)
		walk_class(r, s.class)
		if s.class.name != "" { if b := env_find(r.env, s.class.name); b != nil { initialised(r, b) } }
	case .S_Block: s := (^S_Block)(stmt); walk_scoped(r, s.scope, s.body)
	case .S_If:
		s := (^S_If)(stmt)
		walk_expr(r, s.test)
		walk_branch(r, s.then)
		walk_branch(r, s.else_)
	case .S_For:
		s := (^S_For)(stmt)
		saved, saved_header, saved_update := r.env, r.header_env, r.header_update
		e: ^Env
		if s.scope != nil && len(s.scope.decls) != 0 {
			e = push_env(r, .Header, s.scope)
			declare_scope(r, e)
		}
		if e != nil { r.header_env = e }
		if s.init != nil { walk_stmt(r, s.init) }
		l, region := loop_open(r)
		if s.test != nil { walk_expr(r, s.test) }
		inner := region_push(r)
		r.header_env = saved_header
		walk_stmt(r, s.body)
		r.fn.region = inner
		if s.update != nil {
			inner = region_push(r)
			if e != nil { r.header_env, r.header_update = e, true }
			walk_expr(r, s.update)
			r.header_update = saved_update
			r.fn.region = inner
		}
		loop_close(r, l, region, s)
		if e != nil {
			for &d in s.scope.decls {
				b := (^Binding)(d.user)
				if b.header_captured && b.reassigned { b.boxed = true }
			}
		}
		r.env, r.header_env = saved, saved_header
	case .S_ForIn: s := (^S_ForIn)(stmt); walk_for_each(r, s, s.kind, s.target, s.init, s.x, s.body, s.scope)
	case .S_ForOf: s := (^S_ForOf)(stmt); walk_for_each(r, s, s.kind, s.target, nil, s.x, s.body, s.scope)
	case .S_While:
		s := (^S_While)(stmt)
		l, region := loop_open(r)
		walk_expr(r, s.test)
		walk_branch(r, s.body)
		loop_close(r, l, region, s)
	case .S_DoWhile:
		s := (^S_DoWhile)(stmt)
		l, region := loop_open(r)
		walk_branch(r, s.body)
		conditional_expr(r, s.test)
		loop_close(r, l, region, s)
	case .S_Return:
		s := (^S_Return)(stmt)
		if s.x != nil { walk_expr(r, s.x) }
		if r.fn.func.kind == .Derived_Ctor { touch(r, this_binding(r, r.fn), .Read, s.pos) }
	case .S_Break, .S_Continue, .S_Empty, .S_Debugger:
	case .S_Throw: s := (^S_Throw)(stmt); walk_expr(r, s.x)
	case .S_Try:
		s := (^S_Try)(stmt)
		walk_branch(r, s.block)
		if s.handler != nil {
			old := region_push(r)
			saved := r.env
			if s.param_scope != nil && len(s.param_scope.decls) != 0 {
				e := push_env(r, .Scope, s.param_scope)
				declare_scope(r, e)
			}
			if s.param != nil { declare_pattern(r, s.param) }
			walk_stmt(r, s.handler)
			r.env = saved
			r.fn.region = old
		}
		if s.finalizer != nil { walk_branch(r, s.finalizer) }
	case .S_Switch:
		s := (^S_Switch)(stmt)
		walk_expr(r, s.x)
		saved := r.env
		if s.scope != nil && len(s.scope.decls) != 0 {
			e := push_env(r, .Scope, s.scope)
			declare_scope(r, e)
			create_all(r, e)
		}
		for c in s.cases { if c.test != nil { conditional_expr(r, c.test) } }
		for c in s.cases {
			old := region_push(r)
			for x in c.body { walk_stmt(r, x) }
			r.fn.region = old
		}
		r.env = saved
	case .S_Labeled: s := (^S_Labeled)(stmt); walk_branch(r, s.body)
	case .S_With:
		s := (^S_With)(stmt)
		walk_expr(r, s.obj)
		saved := r.env
		e := push_env(r, .With)
		e.obj = new_binding(r, "%with", .Scope_Object, e)
		initialised(r, e.obj)
		r.notes[s] = e.obj
		walk_branch(r, s.body)
		r.env = saved
	case .S_Import:
	case .S_Export:
		s := (^S_Export)(stmt)
		if s.decl != nil {
			walk_stmt(r, s.decl)
			if c, ok := as(s.decl, S_Class); ok && c.class.name == "" { module_default(r) }
		}
		if s.default_expr != nil { walk_expr(r, s.default_expr); module_default(r) }
	}
}

module_default :: proc(r: ^Resolver) {
	if b := env_find(r.fn.body_env, "*default*"); b != nil { initialised(r, b) }
}

walk_for_each :: proc(r: ^Resolver, node: rawptr, kind: Maybe(Var_Kind), target: Pattern, init, x: Expr, body: Stmt, scope: ^Scope) {
	saved := r.env
	if init != nil { walk_expr(r, init); assign_pattern(r, target) }
	k, is_decl := kind.?
	lexical := is_decl && k != .Var && scope != nil && len(scope.decls) != 0
	if lexical {
		header := new_clone(scope^)
		header.decls = make([]Decl, len(scope.decls))
		copy(header.decls, scope.decls)
		e := push_env(r, .Header, header)
		declare_scope(r, e)
		walk_expr(r, x)
		for &d in header.decls { if (^Binding)(d.user).touched { r.notes[scope] = e } }
		r.env = saved
	} else { walk_expr(r, x) }
	l, region := loop_open(r)
	if lexical {
		e := push_env(r, .Scope, scope)
		declare_scope(r, e)
		declare_pattern(r, target)
	} else { assign_pattern(r, target) }
	walk_branch(r, body)
	r.env = saved
	loop_close(r, l, region, node)
}

declare_pattern :: proc(r: ^Resolver, p: Pattern) {
	#partial switch tag(p) {
	case .None:
	case:
		t := p
		id := as(t, E_Ident)
		b := env_find(r.env, ident_name(id))
		id.ref = ref_to(b)
		if b.captured && !b.boxed { b.boxed = true }
		initialised(r, b)
	case .P_Array:
		t := (^P_Array)(p)
		for el in t.elems {
			if v, ok := el.?; ok {
				if v.init != nil { conditional_expr(r, v.init) }
				declare_pattern(r, v.target)
			}
		}
		if t.rest != nil { declare_pattern(r, t.rest) }
	case .P_Object:
		t := (^P_Object)(p)
		for pr in t.props {
			if pr.key.kind == .Computed { walk_expr(r, pr.key.expr) }
			if pr.value.init != nil { conditional_expr(r, pr.value.init) }
			declare_pattern(r, pr.value.target)
		}
		if t.rest != nil { declare_pattern(r, t.rest) }
	}
}

assign_pattern :: proc(r: ^Resolver, p: Pattern) {
	#partial switch tag(p) {
	case .None:
	case:
		t := p
		x := strip_parens(t)
		if id, ok := as(x, E_Ident); ok { id.ref = ref_name(r, ident_name(id), .Write, id.pos) } else { args_written(r, x); walk_expr(r, x) }
	case .P_Array:
		t := (^P_Array)(p)
		for el in t.elems {
			if v, ok := el.?; ok {
				if v.init != nil { conditional_expr(r, v.init) }
				assign_pattern(r, v.target)
			}
		}
		if t.rest != nil { assign_pattern(r, t.rest) }
	case .P_Object:
		t := (^P_Object)(p)
		for pr in t.props {
			if pr.key.kind == .Computed { walk_expr(r, pr.key.expr) }
			if pr.value.init != nil { conditional_expr(r, pr.value.init) }
			assign_pattern(r, pr.value.target)
		}
		if t.rest != nil { assign_pattern(r, t.rest) }
	}
}

is_arguments :: proc(e: Expr) -> bool {
	id, ok := as(e, E_Ident)
	return ok && ident_name(id) == "arguments"
}

passes_arguments :: proc(e: ^E_Call) -> bool {
	callee, ok := as(e.callee, E_Member)
	return ok && !e.optional && !callee.optional && len(e.args) == 2 && is_arguments(e.args[1]) && member_name(callee) == "apply" && tag(e.args[0]) != .E_Spread && tag(callee.obj) != .E_Super
}

walk_arguments_read :: proc(r: ^Resolver, e: Expr, counts_only := false, passes := false) {
	id := as(e, E_Ident)
	was := false
	t := this_fn(r.fn)
	was = t.args_escape
	id.ref = ref_name(r, ident_name(id), .Read, id.pos)
	t.args_escape = was
	if t.args_b != nil && id.ref == ref_to(t.args_b) {
		if counts_only { t.count_reads += 1 }
		if passes { t.pass_reads += 1 }
	} else if passes { t.args_escape = true }
}

walk_exprs :: proc(r: ^Resolver, xs: []Expr) { for x in xs { if x != nil { walk_expr(r, x) } } }

walk_expr :: proc(r: ^Resolver, expr: Expr) {
	probe: u8
	if uintptr(&probe) < r.stack_floor { r.too_deep = true; return }
	#partial switch tag(expr) {
	case .None:
	case .E_Ident:
		e := (^E_Ident)(expr)
		if ident_name(e) == "undefined" && ref_name_is_global(r, ident_name(e)) { return }
		e.ref = ref_name(r, ident_name(e), .Read, e.pos)
		if e.ref != 0 && ref_binding(e.ref) != nil && ref_binding(e.ref).kind == .Arguments { ref_binding(e.ref).env.fn.args_escape = true }
	case .E_Num, .E_Str, .E_BigInt, .E_Regex:
	case .E_Template:
		e := (^E_Template)(expr)
		if e.tag != nil { walk_expr(r, e.tag) }
		walk_exprs(r, e.exprs)
	case .E_Lit: e := (^E_Lit)(expr); if e.kind == .This { e.tdz = touch_this(r, e.pos) }
	case .E_Array: e := (^E_Array)(expr); walk_exprs(r, e.elems)
	case .E_Object:
		e := (^E_Object)(expr)
		for &p in e.props {
			if p.key.kind == .Computed { walk_expr(r, p.key.expr) }
			if p.value != nil { walk_expr(r, p.value) }
		}
	case .E_Func: e := (^E_Func)(expr); walk_closure(r, e.fn)
	case .E_Class: e := (^E_Class)(expr); walk_class(r, e.class)
	case .E_Unary: e := (^E_Unary)(expr); if e.op == .Delete { args_written(r, e.x) }; walk_expr(r, e.x)
	case .E_Update:
		e := (^E_Update)(expr)
		walk_expr(r, e.x)
		x := strip_parens(e.x)
		if id, ok := as(x, E_Ident); ok {
			if id.ref != 0 && ref_binding(id.ref) != nil { touch(r, ref_binding(id.ref), .Write, id.pos) }
		} else { args_written(r, x) }
	case .E_Binary: e := (^E_Binary)(expr); walk_expr(r, e.l); walk_expr(r, e.r)
	case .E_Logical: e := (^E_Logical)(expr); walk_expr(r, e.l); conditional_expr(r, e.r)
	case .E_Assign:
		e := (^E_Assign)(expr)
		if t, ok := pattern_expr(e.target); ok {
			x := strip_parens(t)
			if id, is_id := as(x, E_Ident); is_id {
				if e.kind != .None { walk_expr(r, x) }
				if e.kind == .Logical {
					old := region_push(r)
					walk_expr(r, e.value)
					id.ref = ref_name(r, ident_name(id), .Write, id.pos)
					r.fn.region = old
				} else {
					walk_expr(r, e.value)
					ref := ref_name(r, ident_name(id), .Write, id.pos)
					id.ref = ref
				}
				return
			}
			walk_expr(r, x)
			args_written(r, x)
			if e.kind == .Logical { conditional_expr(r, e.value) } else { walk_expr(r, e.value) }
			return
		}
		walk_expr(r, e.value)
		assign_pattern(r, e.target)
	case .E_Cond: e := (^E_Cond)(expr); walk_expr(r, e.test); conditional_expr(r, e.then); conditional_expr(r, e.else_)
	case .E_Call:
		e := (^E_Call)(expr)
		if s, ok := as(e.callee, E_Super); ok { walk_super_call(r, e, s); return }
		walk_expr(r, e.callee)
		if e.optional { region_push(r) }
		if passes_arguments(e) {
			walk_expr(r, e.args[0])
			walk_arguments_read(r, e.args[1], passes = true)
			return
		}
		walk_exprs(r, e.args)
		if id, ok := as(strip_parens(e.callee), E_Ident); ok && ident_name(id) == "eval" && !e.optional { capture_everything(r, e) }
	case .E_New: e := (^E_New)(expr); walk_expr(r, e.callee); walk_exprs(r, e.args)
	case .E_Member: e := (^E_Member)(expr); if is_arguments(e.obj) { walk_arguments_read(r, e.obj, member_name(e) == "length") } else { walk_expr(r, e.obj) }; if e.optional { region_push(r) }
	case .E_Index:
		e := (^E_Index)(expr)
		if is_arguments(e.obj) { walk_arguments_read(r, e.obj) } else { walk_expr(r, e.obj) }
		if e.optional { region_push(r) }
		walk_expr(r, e.index)
	case .E_Priv: e := (^E_Priv)(expr); walk_expr(r, e.obj); if e.optional { region_push(r) }; e.ref = ref_private(r, e.name, e.pos)
	case .E_PrivIn: e := (^E_PrivIn)(expr); walk_expr(r, e.obj); e.ref = ref_private(r, e.name, e.pos)
	case .E_Chain: e := (^E_Chain)(expr); old := r.fn.region; walk_expr(r, e.x); r.fn.region = old
	case .E_Seq: e := (^E_Seq)(expr); walk_exprs(r, e.exprs)
	case .E_Spread: e := (^E_Spread)(expr); walk_expr(r, e.x)
	case .E_Yield: e := (^E_Yield)(expr); walk_expr(r, e.x)
	case .E_Await: e := (^E_Await)(expr); walk_expr(r, e.x)
	case .E_Meta: e := (^E_Meta)(expr); if e.kind == .New_Target && !r.fn.in_field_init { touch(r, pseudo_binding(r, r.fn, .New_Target), .Read, e.pos) }
	case .E_Import: e := (^E_Import)(expr); walk_expr(r, e.spec); walk_expr(r, e.options)
	case .E_Super: e := (^E_Super)(expr); e.tdz = touch_this(r, e.pos)
	case .E_Paren: e := (^E_Paren)(expr); walk_expr(r, e.x)
	}
}

args_written :: proc(r: ^Resolver, x: Expr) {
	#partial switch tag(x) {
	case .E_Paren: p := (^E_Paren)(x); args_written(r, p.x)
	case .E_Chain: c := (^E_Chain)(x); args_written(r, c.x)
	case .E_Index: m := (^E_Index)(x); if is_arguments(m.obj) { this_fn(r.fn).args_escape = true }
	case .E_Member: m := (^E_Member)(x); if is_arguments(m.obj) { this_fn(r.fn).args_escape = true }
	}
}

ref_name_is_global :: proc(r: ^Resolver, name: string) -> bool {
	for e := r.env; e != nil; e = e.parent {
		if e.kind == .With || e.kind == .Eval_Vars { return false }
		if env_find(e, name) != nil { return false }
	}
	return true
}

touch_this :: proc(r: ^Resolver, pos: Pos) -> bool {
	return touch(r, this_binding(r, r.fn), .Read, pos)
}

ref_private :: proc(r: ^Resolver, name: string, pos: Pos) -> ^Private_Name {
	for e := r.env; e != nil; e = e.parent {
		if e.privates == nil { continue }
		if p, ok := e.privates[name]; ok {
			for b in ([]^Binding{p.key, p.method, p.getter, p.setter}) { if b != nil { touch(r, b, .Read, pos) } }
			return p
		}
	}
	return nil
}

walk_super_call :: proc(r: ^Resolver, e: ^E_Call, s: ^E_Super) {
	t := this_fn(r.fn)
	touch(r, pseudo_binding(r, r.fn, .New_Target), .Read, e.pos)
	if t != r.fn || fn_is_eval(t) { touch(r, pseudo_binding(r, r.fn, .Callee), .Read, e.pos) }
	walk_exprs(r, e.args)
	b := this_binding(r, r.fn)
	direct := b.env.fn == r.fn
	ci := t.class
	dominating := direct && r.fn.region == t.top.region && r.fn.loop == nil && b.init_tick == 0 && !b.early
	b.touched = true
	if direct {
		if b.init_tick != 0 || b.captured || b.early || !dominating { b.early = true; s.tdz = true }
		if b.captured { b.boxed = true }
		initialised(r, b)
	} else {
		touch(r, b, .Write, e.pos)
		b.boxed, b.early, s.tdz = true, true, true
	}
	if ci != nil && ci.has_fields && !ci.fields_walked {
		if dominating {
			ci.fields_inline = true
			walk_field_inits(r, ci)
			r.notes[e] = ci
		}
		ci.fields_walked = true
	}
	if ci != nil && ci.has_fields && !ci.fields_inline { touch(r, ci.init_b, .Read, e.pos) }
}

capture_everything :: proc(r: ^Resolver, call: ^E_Call) {
	r.notes[call] = r.env
	for e := r.env; e != nil; e = e.parent {
		if e.obj != nil { eval_capture(r, e.obj) }
		if e.scope != nil {
			for &d in e.scope.decls {
				b := (^Binding)(d.user)
				if b.global || b.absent { continue }
				eval_capture(r, b)
			}
		}
		if e.privates != nil {
			for _, p in e.privates { for b in ([]^Binding{p.key, p.method, p.getter, p.setter}) { if b != nil { eval_capture(r, b) } } }
		}
	}
	t := this_fn(r.fn)
	for fn_is_eval(t) && t.parent != nil { t = this_fn(t.parent) }
	eval_capture(r, this_binding(r, t))
	if fn_has_arguments(t) || t.func.kind == .Field_Init || t.func.kind == .Static_Block {
		eval_capture(r, pseudo_binding(r, t, .New_Target))
		eval_capture(r, pseudo_binding(r, t, .Callee))
	}
	if fn_has_arguments(t) { eval_capture(r, pseudo_binding(r, t, .Arguments)) }
	if t.class != nil && t.class.has_fields && t.func.kind == .Derived_Ctor && !t.class.fields_inline { eval_capture(r, t.class.init_b) }
}

eval_capture :: proc(r: ^Resolver, b: ^Binding) {
	if b.kind == .This && b.env.fn.func.kind != .Derived_Ctor && b.env.fn == r.fn { b.touched = true; return }
	if r.outer_env != nil && b.env.fn == r.outer_env.fn && !b.boxed { touch(r, b, .Read, 0); return }
	if b.self_fn != nil && b.kind == .Fn_Name { b.self_fn = nil }
	touch(r, b, .Capture_All, 0)
	b.captured, b.boxed, b.reassigned = true, true, true
	if b.kind in LEXICAL_KINDS && b.init_tick == 0 { b.early = true }
	if b.kind == .Var || b.uninit_let { b.needs_undefined = b.def_region == nil || b.needs_undefined || !region_contains(b.def_region, b.env.region) }
}

is_field :: proc(m: ^Property) -> bool { return m.kind == .Field || m.kind == .Accessor_Field }

key_runs_no_code :: proc(e: Expr, class_name: string) -> bool {
	#partial switch tag(e) {
	case .E_Ident: x := (^E_Ident)(e); return ident_name(x) != class_name
	case .E_Str, .E_Num: return true
	case .E_Member: x := (^E_Member)(e); return key_runs_no_code(x.obj, class_name)
	case .E_Paren: x := (^E_Paren)(e); return key_runs_no_code(x.x, class_name)
	}
	return false
}

hidden_binding :: proc(r: ^Resolver, name: string, e: ^Env) -> ^Binding { return new_binding(r, name, .Hidden, e) }

declare_private :: proc(r: ^Resolver, ci: ^Class_Info, m: ^Property) {
	e := ci.env
	p, seen := e.privates[m.key.name]
	if !seen {
		p = new(Private_Name)
		p.name, p.kind, p.is_static = m.key.name, m.kind, m.is_static
		e.privates[m.key.name] = p
	}
	if is_field(m) {
		p.key = hidden_binding(r, m.key.name, e)
		initialised(r, p.key)
		return
	}
	brand := m.is_static ? &ci.static_brand : &ci.brand
	if brand^ == nil {
		brand^ = hidden_binding(r, m.key.name, e)
		initialised(r, brand^)
	}
	p.key = brand^
	b := hidden_binding(r, m.key.name, e)
	#partial switch m.kind {
	case .Get: p.getter = b
	case .Set: p.setter = b
	case: p.method = b
	}
	if m.is_static { ci.has_static = true } else { ci.has_fields = true }
}

walk_class :: proc(r: ^Resolver, c: ^Class) {
	ci := new(Class_Info)
	ci.class = c
	r.notes[c] = ci
	saved := r.env
	e := push_env(r, .Class, c.name_scope)
	ci.env = e
	declare_scope(r, e)
	if len(c.name_scope.decls) != 0 { ci.name_b = (^Binding)(c.name_scope.decls[0].user) }
	for &m in c.members {
		if is_field(&m) { if m.is_static { ci.has_static = true } else { ci.has_fields = true } }
		if m.kind == .Static_Block { ci.has_static = true; continue }
		if m.key.kind == .Private { declare_private(r, ci, &m) }
		if m.key.kind == .Computed && is_field(&m) { ci.computed[&m] = hidden_binding(r, "%key", e) }
		if m.key.kind == .Computed && !key_runs_no_code(m.key.expr, c.name) { ci.name_late = true }
	}
	if c.heritage != nil && len(e.privates) != 0 {
		outside := new_clone(e^)
		outside.privates = nil
		r.env = outside
	}
	walk_expr(r, c.heritage)
	r.env = e
	if ci.name_b != nil {
		ci.name_late |= ci.name_b.touched
		if !ci.name_late { initialised(r, ci.name_b) }
	}
	if ci.has_fields { ci.init_b = hidden_binding(r, "%fields", e) }
	if c.ctor != nil {
		fn := new_fn(r, c.ctor)
		ci.ctor, fn.class = fn, ci
		if ci.name_b != nil && !ci.name_late { ci.name_b.self_fn = fn }
		if c.heritage == nil && ci.has_fields { ci.fields_inline, ci.fields_walked = true, true }
		walk_function(r, fn)
	} else {
		ci.ctor = synthetic_fn(r, c, ci, c.heritage != nil ? .Derived_Ctor : .Class_Ctor)
		if ci.name_b != nil && !ci.name_late { ci.name_b.self_fn = ci.ctor }
		if ci.has_fields { ci.fields_inline, ci.fields_walked = true, true }
		walk_synthetic(r, ci.ctor, ci, false)
	}
	for &m in c.members {
		if m.key.kind == .Computed && m.kind != .Static_Block {
			walk_expr(r, m.key.expr)
			if is_field(&m) { initialised(r, ci.computed[&m]) }
		}
		#partial switch m.kind {
		case .Method, .Get, .Set:
			walk_closure(r, as(m.value, E_Func).fn)
			if m.key.kind == .Private {
				p := e.privates[m.key.name]
				initialised(r, m.kind == .Get ? p.getter : m.kind == .Set ? p.setter : p.method)
			}
		}
	}
	if ci.name_b != nil && ci.name_late { initialised(r, ci.name_b) }
	if ci.has_fields && !ci.fields_inline {
		ci.field_fn = synthetic_fn(r, c, ci, .Field_Init)
		walk_synthetic(r, ci.field_fn, ci, false)
		initialised(r, ci.init_b)
	}
	if ci.has_static {
		ci.static_fn = synthetic_fn(r, c, ci, .Static_Block)
		walk_synthetic(r, ci.static_fn, ci, true)
	}
	r.env = saved
}

synthetic_fn :: proc(r: ^Resolver, c: ^Class, ci: ^Class_Info, kind: Fn_Kind) -> ^Fn {
	func := new(Func)
	func.kind, func.name, func.is_strict, func.simple_params = kind, c.name, true, true
	func.pos, func.end = c.pos, c.end
	fn := new_fn(r, func)
	fn.class, fn.default_ctor = ci, kind == .Class_Ctor || kind == .Derived_Ctor
	return fn
}

walk_synthetic :: proc(r: ^Resolver, fn: ^Fn, ci: ^Class_Info, static: bool) {
	saved_env, saved_fn, saved_header := r.env, r.fn, r.header_env
	r.env, r.fn, r.header_env = ci.env, fn, nil
	fn.region = new(Region)
	fn.top = push_env(r, .Fn_Top)
	fn.body_env = fn.top
	if fn.func.kind == .Derived_Ctor {
		initialised(r, this_binding(r, fn))
	}
	if static {
		walk_static_inits(r, ci)
	} else if fn.func.kind == .Field_Init || ci.fields_inline { walk_field_inits(r, ci) }
	r.env, r.fn, r.header_env = saved_env, saved_fn, saved_header
	pass_free(r, fn)
}

walk_static_inits :: proc(r: ^Resolver, ci: ^Class_Info) {
	r.fn.in_field_init = true
	if ci.static_brand != nil { touch(r, ci.static_brand, .Read, 0) }
	for &m in ci.class.members {
		if !m.is_static && m.kind != .Static_Block { continue }
		if m.kind == .Static_Block {
			saved := r.env
			body := as(m.value, E_Func).fn
			e := push_env(r, .Scope, body.body_scope)
			declare_scope(r, e)
			outer_body := r.fn.body_env
			r.fn.body_env = e
			walk_body(r, e, body.body)
			r.fn.body_env = outer_body
			r.env = saved
		} else if is_field(&m) { walk_field(r, ci, &m) }
	}
}

walk_field :: proc(r: ^Resolver, ci: ^Class_Info, m: ^Property) {
	touch_this(r, m.pos)
	if m.key.kind == .Private { ref_private(r, m.key.name, m.pos) }
	if b, ok := ci.computed[m]; ok { touch(r, b, .Read, m.pos) }
	if m.value != nil { walk_expr(r, m.value) }
}

walk_field_inits :: proc(r: ^Resolver, ci: ^Class_Info) {
	saved, was := r.env, r.fn.in_field_init
	r.env, r.fn.in_field_init = ci.env, true
	r.fn.field_count = 0
	if ci.brand != nil { touch(r, ci.brand, .Read, 0); touch_this(r, 0) }
	for &m in ci.class.members { if !m.is_static && is_field(&m) { r.fn.field_count += 1; walk_field(r, ci, &m) } }
	r.env, r.fn.in_field_init = saved, was
}
