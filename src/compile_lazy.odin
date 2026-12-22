package day

import "base:runtime"

LAZY_NEST :: 4
TREE_VISITS :: 16
SCRATCH_FROM :: 3
LAZY_SOURCE_MIN :: #config(DAY_LAZY_SOURCE, 4 << 10)

Tree :: struct { arena: Arena, r: ^Resolver, id, visits: u32, bytes: int }

Lazy_Flag :: enum u8 { Boxed, Tdz, Reassigned, Literal, Self, Global, Module }
Lazy_Entry :: struct { kind: Bind_Kind, flags: bit_set[Lazy_Flag; u8], upval: u16 }
Lazy_Head :: struct { fn: ^Fn, tree, params_pos, n, bytes: u32, host: Fn_Kind, named, module: bool }
Lazy_Scope :: struct { code: ^Code, upvals: []^Binding, again: bool }
NO_UPVAL :: max(u16)

tree_open :: proc(vm: ^VM, t: ^Tree, size: int) {
	if size >= LAZY_SOURCE_MIN {
		vm.compiler.sources += 1
		tree_drop(vm)
	}
	t.arena = {vm = vm, tree = t, backing = vm.ctx.allocator}
}

tree_close :: proc(vm: ^VM, t: ^Tree) {
	if t.r == nil {
		arena_destroy(&t.arena)
		return
	}
	tree_drop(vm)
	for c := t.arena.chunk; c != nil; c = c.prev { t.bytes += int(c.size) }
	vm.heap.young = max(vm.heap.young - t.bytes, 0)
	kept := &vm.compiler.kept
	kept^ = t^
	kept.arena.tree = kept
	kept.r.keep = arena_allocator(&kept.arena)
}

tree_drop :: #force_no_inline proc "contextless" (vm: ^VM) {
	t := &vm.compiler.kept
	if t.r == nil { return }
	context = vm.ctx
	vm.heap.young += t.bytes
	arena_destroy(&t.arena)
	t^ = {}
}

compile_holds :: #force_inline proc "contextless" (vm: ^VM) -> bool { return vm.compiler.kept.r != nil || vm.compiler.block != nil || vm.compiler.scratch }

compile_visit :: proc "contextless" (vm: ^VM) {
	vm.compiler.kept.visits += 1
	if vm.compiler.kept.visits >= TREE_VISITS { compile_rest(vm) } else if vm.compiler.compiled < SCRATCH_FROM && vm.compiler.active == 0 { scratch_drop(vm) }
}

compile_rest :: proc "contextless" (vm: ^VM) {
	if vm.compiler.active != 0 { return }
	tree_drop(vm)
	block_drop(vm)
	scratch_drop(vm)
	vm.compiler.kept.visits = 0
	vm.compiler.compiled = 0
}

@(private = "file")
scratch_drop :: proc "contextless" (vm: ^VM) {
	c := &vm.compiler
	if !c.scratch { return }
	context = vm.ctx
	for &g in c.gens { if g != nil { free_gen(g); g = nil } }
	for &chunk in c.chunks {
		if chunk == nil { continue }
		asan_unpoison(uintptr(chunk), int(chunk.size))
		free(chunk)
		chunk = nil
	}
	stacks_free(&c.stacks)
	c.stacks = {}
	c.scratch = false
}

may_wait :: proc(r: ^Resolver, fn: ^Fn) -> bool {
	func := fn.func
	size := int(func.end) - int(func.pos)
	if !r.defers || r.again && int(fn.waiting) * LAZY_NEST > size || func.called || fn.class != nil || fn.in_field_init || func.param_scope.has_direct_eval { return false }
	#partial switch func.kind {
	case .Normal, .Method, .Getter, .Setter:
	case .Arrow: if func.uses_super { return false }
	case: return false
	}
	for e in list_of(fn.free) { if e.b.in_eval_vars || e.b.alias != nil || e.b.kind == .Hidden || e.b.kind == .Scope_Object || e.b.kind == .Eval_Vars { return false } }
	return fn.free.len < 1 << 12
}

@(private = "file")
self_of :: proc(fn: ^Fn, b: ^Binding) -> ^Fn {
	if b.self_fn == nil || b.reassigned || b.kind == .Fn_Name { return nil }
	for f := fn; f != nil && f != b.env.fn; f = f.parent { if f == b.self_fn { return f } }
	return nil
}

@(private = "file")
Noted :: struct { b, up: ^Binding, using entry: Lazy_Entry }

@(private = "file")
note_entries :: proc(g: ^Gen, fn: ^Fn) -> (noted: []Noted, extra, n_up: int) {
	noted = make([]Noted, fn.free.len)
	n := 0
	for e in list_of(fn.free) { e.b.noted = 0 }
	for e in list_of(fn.free) {
		b := e.b
		if b.kind == .Callee || b.noted == fn.id { continue }
		b.noted = fn.id
		x := Noted{b = b, up = b, entry = {kind = b.kind, upval = NO_UPVAL}}
		if e.tdz { x.flags += {.Tdz} }
		if b.reassigned { x.flags += {.Reassigned} }
		self := self_of(fn, b)
		switch {
		case self == fn: x.up = nil; x.flags += {.Self}
		case self != nil: x.up = self.callee_b; x.flags += {.Self}
		case b.literal != nil && !e.tdz: x.up = nil; x.flags += {.Literal}; extra += 1
		}
		if b.global { x.up = nil; x.flags += {.Global} } else if x.up == b && in_module_slot(b) { x.up = nil; x.flags += {.Module}; extra += 1 }
		if x.up != nil {
			if g != nil && x.up.reg >= MAX_UPVALS { fail(g, "Function has too many variables") }
			if x.up.boxed { x.flags += {.Boxed} }
			x.upval = u16(n_up)
			n_up += 1
		}
		noted[n] = x
		n += 1
	}
	return noted[:n], extra, n_up
}

lazy_code :: proc(g: ^Gen, fn: ^Fn, name: string) -> (out: ^Code, ok: bool) {
	if !fn.waits { return }
	func, vm := fn.func, g.vm
	noted, extra, n_up := note_entries(g, fn)
	n := len(noted)
	out = code_new(vm, g.src, g.roots)
	rooted := elem_hdr(g.roots).len
	label := root(g, string_value_named(g, func.name != "" ? func.name : name))
	bytes := size_of(Lazy_Head) + (n + extra) * size_of(Value) + n * size_of(Lazy_Entry) + n_up * size_of(Upval_Desc)
	block, _ := runtime.mem_alloc_bytes(bytes, 16, vm.ctx.allocator)
	head := (^Lazy_Head)(raw_data(block))
	named := false
	if at := scope_find(func.param_scope, func.name); func.name != "" && at >= 0 { named = func.param_scope.decls[at].kind == .Fn_Name }
	host := this_fn(fn)
	for fn_is_eval(host) && host.parent != nil { host = this_fn(host.parent) }
	again := g.r.lazy != nil && g.r.lazy.again
	head^ = {fn = fn, tree = again ? 0 : g.r.tree, params_pos = u32(func.params_pos), n = u32(n), bytes = u32(bytes), host = host.func.kind, named = named, module = g.r.module}
	func.module = g.module
	g.r.waiting = true
	k := ([^]Value)(uintptr(head) + size_of(Lazy_Head))
	entries := ([^]Lazy_Entry)(k[n + extra:])
	upvals := ([^]Upval_Desc)(entries[n:])
	at := n
	n_up = 0
	for &x, i in noted {
		entries[i] = x.entry
		k[i] = UNDEFINED
		#partial switch x.kind {
		case .This, .New_Target, .Arguments:
		case: k[i] = root(g, string_value_named(g, x.b.name))
		}
		if x.up != nil { upvals[n_up] = upval_desc(g, x.up); n_up += 1 }
		if .Literal in x.flags {
			v, _ := const_value(g, x.b.literal^)
			k[at] = root(g, v)
			at += 1
		} else if .Module in x.flags {
			k[at] = root(g, module_box(g, x.b, out, at))
			at += 1
		}
	}
	out.block, out.k, out.n_k = head, k, u32(n + extra)
	out.ins = raw_data(&unloaded_code)
	out.upvals = upvals[:n_up]
	if n_up != 0 { out.upvals[n_up - 1].last = true }
	describe_code(g, fn, out, as_string(label))
	out.nregs = 1 + u32(out.nparams)
	out.cflags += {.Lazy}
	gc_external(vm, bytes)
	for v in k[:n + extra] { if is_cell(v) { barrier(vm, out, v) } }
	if out.name != nil { barrier(vm, out, from_cell(out.name)) }
	elem_hdr(g.roots).len = rooted
	return out, true
}

@(private = "file")
rebuild_outer :: proc(vm: ^VM, code: ^Code, self: ^[dynamic]^Binding) -> (env: ^Env, parent: ^Fn, upvals: []^Binding) {
	head := (^Lazy_Head)(code.block)
	entries := ([^]Lazy_Entry)(code.k[code.n_k:])
	fake :: proc(parent: ^Fn, kind: Fn_Kind, region: ^Region) -> ^Fn {
		fn := new(Fn)
		fn.func, fn.parent, fn.region, fn.create_region, fn.create_tick = new(Func), parent, region, region, 1
		fn.func.kind = kind
		fn.top = new(Env)
		fn.top.kind, fn.top.fn, fn.top.region = .Fn_Top, fn, region
		return fn
	}
	region := new(Region)
	base := fake(nil, head.host, region)
	parent = base
	outside := new(Env)
	outside.fn, outside.region, outside.scope = base, region, new(Scope)
	outside.scope.kind = .Module
	base.top.parent = outside
	env = new(Env)
	env.fn, env.region, env.scope, env.parent = base, region, new(Scope), base.top
	env.scope.kind = .Function_Body
	upvals = make([]^Binding, len(code.upvals))
	at := int(head.n)
	for e, i in entries[:head.n] {
		b := new(Binding)
		b.kind, b.env, b.def_region, b.reg = e.kind, env, region, NO_REG
		b.captured, b.touched, b.created = true, true, true
		b.boxed, b.reassigned, b.global = .Boxed in e.flags, .Reassigned in e.flags, .Global in e.flags
		if .Tdz not_in e.flags { b.init_tick, b.init_region = 1, region }
		up := b
		#partial switch e.kind {
		case .This: b.name, b.env, base.this_b = "this", base.top, b
		case .New_Target: b.name, b.env, base.nt_b = "%nt", base.top, b
		case .Arguments: b.name, b.env, base.args_b = "arguments", base.top, b
		case:
			b.name = str_to_utf8(vm, as_string(code.k[i]))
			if .Module in e.flags { b.env = outside }
			decl := scope_add(b.env.scope, b.name, .Var, 0)
			b.env.scope.decls[decl].user = b
		}
		if .Self in e.flags {
			b.boxed = false
			if e.upval == NO_UPVAL { append_one(self, b) } else {
				parent = fake(parent, .Arrow, region)
				b.self_fn = parent
				up = new(Binding)
				up^ = {name = "%callee", kind = .Callee, env = parent.top, init_tick = 1, init_region = region, def_region = region, reg = NO_REG}
				up.captured, up.touched, up.boxed = true, true, .Boxed in e.flags
				parent.callee_b = up
			}
		}
		if e.upval != NO_UPVAL { upvals[e.upval] = up }
		if .Module in e.flags { b.reg = at; at += 1 }
		if .Literal in e.flags { b.literal = new_clone(literal_node(vm, code.k[at])); at += 1 }
	}
	return
}

@(private = "file")
literal_node :: proc(vm: ^VM, v: Value) -> Expr {
	if is_string(v) {
		x := make_node(E_Str, 0, 0)
		x.value = str_to_utf8(vm, as_string(v))
		return new_clone(x)
	}
	if is_number(v) {
		x := make_node(E_Num, 0, 0)
		x.value = as_num(v)
		return new_clone(x)
	}
	x := make_node(E_Lit, 0, 0)
	x.kind = v == NULL ? .Null : v == TRUE ? .True : v == FALSE ? .False : .Undefined
	return new_clone(x)
}

compile_lazy :: proc "contextless" (vm: ^VM, code: ^Code) -> bool {
	if native_stack_low(vm) {
		throw_stack_overflow(vm)
		return false
	}
	context = vm.ctx
	heap_ok(vm) or_return
	head := (^Lazy_Head)(code.block)
	Job :: struct { vm: ^VM, code: ^Code, arena: ^Arena, err: Maybe(Syntax_Error) }
	job := Job{vm = vm, code = code}
	if t := &vm.compiler.kept; t.r != nil && t.id == head.tree {
		t.visits = 0
		if !compile_attempt(vm, nil, &job, proc(data: rawptr) { job := (^Job)(data); job.err = compile_kept(job.vm, job.code) }) {
			tree_drop(vm)
			return false
		}
	} else {
		arena := Arena{vm = vm}
		defer arena_destroy(&arena)
		job.arena = &arena
		compile_attempt(vm, &arena, &job, proc(data: rawptr) { job := (^Job)(data); job.err = compile_again(job.vm, job.code, job.arena) }) or_return
	}
	if e, bad := job.err.?; bad {
		compile_failed(vm, "", "", e)
		return false
	}
	gc_external(vm, -int(head.bytes))
	free(head)
	return true
}

@(private = "file")
compile_kept :: proc(vm: ^VM, code: ^Code) -> (err: Maybe(Syntax_Error)) {
	t := &vm.compiler.kept
	fn := (^Lazy_Head)(code.block).fn
	context.allocator = arena_allocator(&t.arena)
	noted, _, _ := note_entries(nil, fn)
	upvals := make([]^Binding, len(code.upvals))
	for x in noted { if x.up != nil { upvals[x.upval] = x.up } }
	scope := Lazy_Scope{code = code, upvals = upvals}
	t.r.lazy = &scope
	defer t.r.lazy = nil
	_, err = generate(vm, code.source, t.r, fn, str_to_utf8(vm, code.name))
	return
}

@(private = "file")
compile_again :: proc(vm: ^VM, code: ^Code, arena: ^Arena) -> (err: Maybe(Syntax_Error)) {
	head := (^Lazy_Head)(code.block)
	context.allocator = arena_allocator(arena)
	form := Function_Form{
		kind = .Arrow in code.cflags ? .Arrow : .Method in code.cflags ? .Method : .Normal,
		name = str_to_utf8(vm, code.name),
		is_async = .Async in code.cflags, is_generator = .Generator in code.cflags, strict = .Strict in code.cflags,
		module = head.module, named_expression = head.named,
		pos = Pos(code.pos), params_pos = Pos(head.params_pos), end = Pos(code.end),
	}
	func: ^Func
	func, err = parse(code.source, {}, &form)
	if err != nil { return }
	self: [dynamic]^Binding
	env, parent, upvals := rebuild_outer(vm, code, &self)
	fn, r := resolve_function(vm, func, env, parent, self[:])
	scope := Lazy_Scope{code, upvals, true}
	r.lazy, r.module = &scope, head.module
	defer r.lazy = nil
	if r.too_deep { return Syntax_Error{pos = func.pos, msg = TOO_DEEP} }
	_, err = generate(vm, code.source, r, fn, form.name)
	return
}
