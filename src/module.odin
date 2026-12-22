package day

import "core:strings"

Module_Host :: struct {
	resolve: proc(vm: ^VM, specifier, referrer: string) -> (name: string, ok: bool),
	load:    proc(vm: ^VM, name, type: string) -> (text: string, m: ^Module, ok: bool),
	meta:    proc(vm: ^VM, name: string, meta: ^Object),
}

Module_State :: struct {
	host:     Module_Host,
	roots:    ^Object,
	all:      [dynamic]^Module,
	registry: map[Module_Id]^Module,
	order:    int,
	walk:     int,
}
Module_Id :: struct { name, type: string }

Module_Status :: enum u8 { Unlinked, Linking, Linked, Evaluating, Evaluating_Async, Evaluated }
ORDER_UNSET :: 0
ORDER_DONE :: -1

Resolution_Status :: enum u8 { Missing, Ambiguous, Found }
Resolution :: struct { box: ^Box, status: Resolution_Status }

Module :: struct {
	id:            Module_Id,
	index, walk:   int,
	info:          ^Module_Info,
	requested:     []^Module,
	status:        Module_Status,
	loaded, failed, has_await: bool,
	body:          ^Function,
	value:         Value,
	namespace:     ^Object,
	namespace_box: ^Box,
	meta:          ^Object,
	resolved:      map[Key]Resolution,
	dfs_index, dfs_ancestor: int,
	cycle_root:    ^Module,
	async_order:   int,
	pending:       int,
	async_parents: [dynamic]^Module,
	capability:    ^Promise,
	error:         Value,
	native:        Module_Native,
}
Module_Native_Info :: struct { run: proc(vm: ^VM, m: ^Module) -> bool, init: rawptr, private: Value }
when QUICKJS { Module_Native :: Module_Native_Info } else { Module_Native :: struct {} }

module_root :: proc "contextless" (vm: ^VM, v: Value) {
	if vm.modules.roots == nil { vm.modules.roots = new_array(vm, 0) }
	array_keep(vm, vm.modules.roots, v)
}

module_add :: proc(vm: ^VM, id: Module_Id, info: ^Module_Info) -> ^Module {
	m := new(Module)
	m.id = {strings.clone(id.name), strings.clone(id.type)}
	m.info = info
	m.value, m.error = UNDEFINED, UNDEFINED
	m.index = len(vm.modules.all)
	append_one(&vm.modules.all, m)
	return m
}

module_create :: proc(vm: ^VM, name: string, src: ^Source, info: ^Module_Info, code: ^Code) -> ^Module {
	m := module_add(vm, {name = name}, info)
	src.module = m
	m.has_await = code.cflags & {.Async, .Generator} == {.Async}
	m.requested = make([]^Module, len(info.requests))
	m.body = new_closure(vm, code)
	module_root(vm, from_cell(m.body))
	return m
}

module_from_source :: proc(vm: ^VM, name, text: string) -> (m: ^Module, ok: bool) {
	context = vm.ctx
	src := source_new(vm, strings.clone(name), text, true)
	src.named = true
	defer source_release(vm, src)
	heap_ok(vm) or_return
	tree: Tree
	tree_open(vm, &tree, len(text))
	defer tree_close(vm, &tree)
	Job :: struct { vm: ^VM, src: ^Source, arena: ^Arena, info: ^Module_Info, code: ^Code, err: Maybe(Syntax_Error) }
	job := Job{vm = vm, src = src, arena = &tree.arena}
	compile_attempt(vm, &tree.arena, &job, proc(data: rawptr) {
		job := (^Job)(data)
		context.allocator = arena_allocator(job.arena)
		fn: ^Func
		fn, job.err = parse(job.src, {goal = .Module})
		if job.err != nil { return }
		job.info = module_scan(job.vm, fn)
		fn.module = job.info
		job.code, job.err = compile(job.vm, job.src, fn)
		delete(job.info.members)
		job.info.members = nil
	}) or_return
	if e, bad := job.err.?; bad {
		compile_failed(vm, name, text, e)
		return nil, false
	}
	when ROUNDTRIP {
		_, m = image_again(vm, job.code, job.info)
		return m, m != nil
	}
	return module_create(vm, name, src, job.info, job.code), true
}

module_synthetic :: proc(vm: ^VM, id: Module_Id, value: Value) -> ^Module {
	context = vm.ctx
	info := new(Module_Info)
	slot := module_slot(vm, info, DEFAULT_BINDING)
	module_slot_const(info, slot)
	info.exported[vm.names.default_] = 0
	append_one(&info.exports, Module_Export{kind = .Local, name = vm.names.default_, slot = slot})
	m := module_add(vm, id, info)
	m.value = value
	module_root(vm, value)
	m.status, m.loaded = .Linked, true
	return m
}

@(private = "file") request_type :: proc(attrs: [][2]string) -> (type: string, unsupported: string) {
	for a in attrs {
		if a[0] != "type" { return "", a[0] }
		type = a[1]
	}
	return
}

module_fetch :: proc(vm: ^VM, specifier, referrer, type: string) -> (m: ^Module, ok: bool) {
	context = vm.ctx
	if native_stack_low(vm) {
		throw_stack_overflow(vm)
		return
	}
	s := &vm.modules
	host := s.host
	if host.resolve == nil {
		throw_type(vm, "Cannot load module '%s': no module loader", specifier)
		return
	}
	name, found := host.resolve(vm, specifier, referrer)
	if !found {
		if vm.exception == EMPTY { throw_type(vm, "Cannot resolve module '%s' imported from '%s'", specifier, referrer) }
		return
	}
	defer delete(name)
	if known, hit := s.registry[{name, type}]; hit { return known, true }
	if type != "" && type != "json" && type != "text" {
		throw_type(vm, "Unsupported module type '%s'", type)
		return
	}
	text, given, read := host.load(vm, name, type)
	if !read {
		if vm.exception == EMPTY { throw_type(vm, "Cannot find module '%s' imported from '%s'", name, referrer) }
		return
	}
	defer if type != "" { delete(text) }
	if known, hit := s.registry[{name, type}]; hit {
		if type == "" { delete(text) }
		return known, true
	}
	if given != nil {
		if given.id in s.registry { throw_type(vm, "Module '%s' was loaded before as '%s'", name, given.id.name); return }
		delete(given.id.name)
		given.id.name = strings.clone(name)
		s.registry[given.id] = given
		return given, true
	}
	switch type {
	case "json":
		value := json_parse_source(vm, str_from_utf8(vm, strings.trim_prefix(text, "\ufeff"))) or_return
		m = module_synthetic(vm, {name, type}, value)
	case "text":
		m = module_synthetic(vm, {name, type}, from_cell(str_from_utf8(vm, strings.trim_prefix(text, "\ufeff"))))
	case:
		m = module_from_source(vm, name, text) or_return
	}
	s.registry[m.id] = m
	return m, true
}

module_load :: proc(vm: ^VM, root: ^Module) -> bool {
	Edge :: struct { from: ^Module, request: int }
	if root.loaded { return true }
	vm.modules.walk += 1
	walk := vm.modules.walk
	work: [dynamic]Edge
	visited: [dynamic]^Module
	defer { delete(work); delete(visited) }
	expand :: proc(work: ^[dynamic]Edge, visited: ^[dynamic]^Module, m: ^Module, walk: int) {
		m.walk = walk
		append_one(visited, m)
		#reverse for _, i in m.info.requests { append_one(work, Edge{m, i}) }
	}
	expand(&work, &visited, root, walk)
	for len(work) > 0 {
		e := pop(&work)
		m := e.from.requested[e.request]
		if m == nil {
			r := e.from.info.requests[e.request]
			ok: bool
			when QUICKJS { m, ok = vm.embed.compat.fetch(vm, r.specifier, e.from.id.name, r.attrs) } else {
				type, bad := request_type(r.attrs)
				ok = bad == ""
				if ok { m, ok = module_fetch(vm, r.specifier, e.from.id.name, type) } else { throw_syntax(vm, "Unsupported import attribute '%s'", bad) }
			}
			if !ok { return false }
			e.from.requested[e.request] = m
		}
		if !m.loaded && m.walk != walk { expand(&work, &visited, m, walk) }
	}
	for v in visited { v.loaded = true }
	return true
}

@(private = "file") Visit :: struct { module: ^Module, name: Key }

module_resolve :: proc(vm: ^VM, m: ^Module, name: Key) -> (r: Resolution) {
	if i, found := m.info.exported[name]; found {
		if e := m.info.exports[i]; e.kind == .Local { return {m.info.slots[e.slot].box, .Found} }
	}
	if known, found := m.resolved[name]; found { return known }
	visited: map[Visit]struct {}
	work: [dynamic]Visit
	defer { delete(visited); delete(work) }
	append_one(&work, Visit{m, name})
	for len(work) > 0 && r.status != .Ambiguous {
		x := resolve_step(vm, pop(&work), &visited, &work)
		if x.status == .Missing { continue }
		r = r.status == .Found && r.box != x.box ? {nil, .Ambiguous} : x
	}
	m.resolved[name] = r
	return
}

@(private = "file") resolve_step :: proc(vm: ^VM, v: Visit, visited: ^map[Visit]struct {}, work: ^[dynamic]Visit) -> Resolution {
	info := v.module.info
	i, named := info.exported[v.name]
	if named && info.exports[i].kind == .Local { return {info.slots[info.exports[i].slot].box, .Found} }
	if known, found := v.module.resolved[v.name]; found { return known }
	if v in visited { return {} }
	visited[v] = {}
	if named {
		e := info.exports[i]
		target := v.module.requested[e.request]
		if e.kind == .Namespace { return {module_namespace_box(vm, target), .Found} }
		append_one(work, Visit{target, e.import_name})
	} else if v.name != vm.names.default_ {
		for e in info.exports { if e.kind == .Star { append_one(work, Visit{v.module.requested[e.request], v.name}) } }
	}
	return {}
}

@(private = "file") module_namespace_box :: proc(vm: ^VM, m: ^Module) -> ^Box {
	if m.namespace_box == nil {
		m.namespace_box = new_box(vm, EMPTY)
		m.namespace_box.aux |= BOX_CONST
		module_root(vm, from_cell(m.namespace_box))
	}
	return m.namespace_box
}

@(private = "file") exported_names :: proc(m: ^Module, names: ^map[Key]struct {}, default_name: Key) {
	seen: map[^Module]struct {}
	work: [dynamic]^Module
	defer { delete(seen); delete(work) }
	append_one(&work, m)
	for len(work) > 0 {
		x := pop(&work)
		if x in seen { continue }
		seen[x] = {}
		for e in x.info.exports {
			if e.kind == .Star {
				append_one(&work, x.requested[e.request])
			} else if x == m || e.name != default_name {
				names[e.name] = {}
			}
		}
	}
}

module_namespace :: proc(vm: ^VM, m: ^Module) -> ^Object {
	if m.namespace != nil { return m.namespace }
	names: map[Key]struct {}
	defer delete(names)
	exported_names(m, &names, vm.names.default_)
	texts := new_array(vm, 0)
	entries := make([dynamic]Namespace_Entry, 0, len(names))
	defer delete(entries)
	for name in names {
		r := module_resolve(vm, m, name)
		if r.status != .Found { continue }
		text := key_to_value(vm, name)
		array_keep(vm, texts, text)
		append_one(&entries, Namespace_Entry{as_string(text), name, r.box})
	}
	sort_stable(entries[:], vm, proc "contextless" (ctx: rawptr, a, b: ^Namespace_Entry) -> bool { return str_cmp((^VM)(ctx), a.text, b.text) > 0 })
	m.namespace = namespace_create(vm, entries[:])
	module_root(vm, from_cell(m.namespace))
	box_store(vm, module_namespace_box(vm, m), from_cell(m.namespace))
	return m.namespace
}

@(private = "file") import_error :: proc(vm: ^VM, m: ^Module, request: int, name: Key, r: Resolution) -> bool {
	from := m.info.requests[request].specifier
	if r.status == .Ambiguous {
		throw_syntax(vm, "The requested module '%s' contains conflicting star exports for name '%s'", from, name)
	} else {
		throw_syntax(vm, "The requested module '%s' does not provide an export named '%s'", from, name)
	}
	return false
}

@(private = "file") module_bind :: proc(vm: ^VM, m: ^Module) -> bool {
	info := m.info
	for e in info.exports {
		#partial switch e.kind {
		case .Indirect:
			if r := module_resolve(vm, m, e.name); r.status != .Found { return import_error(vm, m, e.request, e.import_name, r) }
		case .Namespace:
			module_namespace(vm, m.requested[e.request])
		}
	}
	for i in info.imports {
		target := m.requested[i.request]
		slot := &info.slots[i.slot]
		if i.name == NAMESPACE_IMPORT {
			box_store(vm, slot.box, from_cell(module_namespace(vm, target)))
			continue
		}
		r := module_resolve(vm, target, i.name)
		if r.status != .Found {
			if i.pos != NO_IMPORT_POS { return import_error(vm, m, i.request, i.name, r) }
			r.box = new_box(vm, UNDEFINED)
			r.box.aux |= BOX_CONST
			module_root(vm, from_cell(r.box))
		}
		slot.box = r.box
	}
	for r in info.refs {
		v := from_cell(info.slots[r.slot].box)
		r.code.k[r.k] = v
		barrier(vm, r.code, v)
	}
	for s in info.slots {
		if s.code != nil { box_store(vm, s.box, from_cell(new_closure(vm, s.code))) }
	}
	return true
}

@(private = "file") Walk :: struct { stack: [dynamic]^Module, index: int }

@(private = "file") walk_enter :: proc(vm: ^VM, w: ^Walk, m: ^Module, status: Module_Status) -> bool {
	m.status = status
	m.dfs_index, m.dfs_ancestor = w.index, w.index
	w.index += 1
	append_one(&w.stack, m)
	if !native_stack_low(vm) { return true }
	throw_stack_overflow(vm)
	return false
}

module_link :: proc(vm: ^VM, m: ^Module) -> bool {
	w: Walk
	defer delete(w.stack)
	if link_inner(vm, &w, m) { return true }
	for x in w.stack { x.status = .Unlinked }
	return false
}

@(private = "file") link_inner :: proc(vm: ^VM, w: ^Walk, m: ^Module) -> bool {
	if m.status != .Unlinked { return true }
	walk_enter(vm, w, m, .Linking) or_return
	for r in m.requested {
		link_inner(vm, w, r) or_return
		if r.status == .Linking { m.dfs_ancestor = min(m.dfs_ancestor, r.dfs_ancestor) }
	}
	module_bind(vm, m) or_return
	if m.dfs_ancestor == m.dfs_index {
		for {
			x := pop(&w.stack)
			x.status = .Linked
			if x == m { break }
		}
	}
	return true
}

module_evaluate :: proc(vm: ^VM, m: ^Module) -> ^Promise {
	m := m
	if m.status >= .Evaluating_Async && m.cycle_root != nil { m = m.cycle_root }
	if m.capability != nil { return m.capability }
	promise := promise_new(vm)
	m.capability = promise
	module_root(vm, from_cell(promise))
	w: Walk
	defer delete(w.stack)
	if !evaluate_inner(vm, &w, m) {
		error := take_exception(vm)
		for x in w.stack { module_fail(vm, x, error) }
		promise_reject(vm, promise, error)
	} else if m.status == .Evaluated {
		promise_resolve(vm, promise, UNDEFINED)
	}
	return promise
}

@(private = "file") module_fail :: proc(vm: ^VM, m: ^Module, error: Value) {
	m.status, m.failed, m.error = .Evaluated, true, error
	module_root(vm, error)
}

@(private = "file") module_execute :: proc(vm: ^VM, m: ^Module) -> (Value, bool) {
	if m.body == nil {
		when QUICKJS { if m.native.run != nil { return UNDEFINED, m.native.run(vm, m) } }
		box_store(vm, m.info.slots[0].box, m.value)
		return UNDEFINED, true
	}
	return call(vm, from_cell(m.body), UNDEFINED)
}

@(private = "file") evaluate_inner :: proc(vm: ^VM, w: ^Walk, m: ^Module) -> bool {
	if m.failed {
		vm.exception = m.error
		return false
	}
	if m.status >= .Evaluating { return true }
	walk_enter(vm, w, m, .Evaluating) or_return
	m.pending = 0
	for requested in m.requested {
		r := requested
		evaluate_inner(vm, w, r) or_return
		if r.status == .Evaluating {
			m.dfs_ancestor = min(m.dfs_ancestor, r.dfs_ancestor)
		} else {
			r = r.cycle_root
			if r.failed {
				vm.exception = r.error
				return false
			}
		}
		if r.async_order > ORDER_UNSET {
			m.pending += 1
			append_one(&r.async_parents, m)
		}
	}
	if m.pending > 0 || m.has_await {
		vm.modules.order += 1
		m.async_order = vm.modules.order
		if m.pending == 0 { execute_async(vm, m) }
	} else {
		module_execute(vm, m) or_return
	}
	if m.dfs_ancestor == m.dfs_index {
		for {
			x := pop(&w.stack)
			x.status = x.async_order == ORDER_UNSET ? .Evaluated : .Evaluating_Async
			x.cycle_root = m
			if x == m { break }
		}
	}
	return true
}

@(private = "file") execute_async :: proc(vm: ^VM, m: ^Module) {
	v, ok := module_execute(vm, m)
	if !ok {
		p := promise_new(vm)
		promise_reject(vm, p, take_exception(vm))
		v = from_cell(p)
	}
	promise_perform_then(vm, (^Promise)(as_object(v)), module_callback(vm, m, async_fulfilled), module_callback(vm, m, async_rejected))
}

@(private = "file") module_callback :: proc "contextless" (vm: ^VM, m: ^Module, fn: Native_Fn, promise: Value = UNDEFINED) -> Value {
	f := native_alloc(vm, empty_string(vm), 1, fn)
	f.data = {from_int(i32(m.index)), promise}
	return from_cell(f)
}

@(private = "file") callback_module :: proc "contextless" (vm: ^VM) -> (m: ^Module, promise: ^Promise) {
	f := (^Native_Function)(vm.callee)
	return vm.modules.all[as_int(f.data[0])], is_object(f.data[1]) ? (^Promise)(as_object(f.data[1])) : nil
}

@(private = "file") async_rejected :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	context = vm.ctx
	m, _ := callback_module(vm)
	async_reject(vm, m, arg(args, argc, 0))
	return UNDEFINED, true
}

@(private = "file") async_reject :: proc(vm: ^VM, m: ^Module, error: Value) {
	work: [dynamic]^Module
	defer delete(work)
	append_one(&work, m)
	for len(work) > 0 {
		x := pop(&work)
		if x.status == .Evaluated { continue }
		module_fail(vm, x, error)
		x.async_order = ORDER_DONE
		if x.capability != nil { promise_reject(vm, x.capability, error) }
		#reverse for p in x.async_parents { append_one(&work, p) }
	}
}

@(private = "file") async_finish :: proc(vm: ^VM, m: ^Module) {
	m.async_order = ORDER_DONE
	m.status = .Evaluated
	if m.capability != nil { promise_resolve(vm, m.capability, UNDEFINED) }
}

@(private = "file") gather_ancestors :: proc(m: ^Module, ready: ^[dynamic]^Module) {
	x := m
	for next := 0;; next += 1 {
		if x == m || !x.has_await {
			for p in x.async_parents {
				if p.pending == 0 || p.failed || p.cycle_root == nil || p.cycle_root.failed { continue }
				p.pending -= 1
				if p.pending == 0 { append_one(ready, p) }
			}
		}
		if next == len(ready) { return }
		x = ready[next]
	}
}

@(private = "file") async_fulfilled :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	context = vm.ctx
	m, _ := callback_module(vm)
	if m.status == .Evaluated { return UNDEFINED, true }
	async_finish(vm, m)
	ready: [dynamic]^Module
	defer delete(ready)
	gather_ancestors(m, &ready)
	sort_stable(ready[:], nil, proc "contextless" (ctx: rawptr, a, b: ^^Module) -> bool { return a^.async_order > b^.async_order })
	for p in ready {
		if p.status == .Evaluated { continue }
		if p.has_await {
			execute_async(vm, p)
		} else if _, ok := module_execute(vm, p); ok {
			async_finish(vm, p)
		} else {
			async_reject(vm, p, take_exception(vm))
		}
	}
	return UNDEFINED, true
}

module_run :: proc(vm: ^VM, m: ^Module) -> (promise: ^Promise, ok: bool) {
	context = vm.ctx
	module_load(vm, m) or_return
	module_link(vm, m) or_return
	return module_evaluate(vm, m), true
}

module_import :: proc(vm: ^VM, m: ^Module) -> (promise: ^Promise, ok: bool) {
	context = vm.ctx
	if m.id not_in vm.modules.registry { vm.modules.registry[m.id] = m }
	done := module_run(vm, m) or_return
	promise = promise_new(vm)
	promise_perform_then(vm, done, module_callback(vm, m, import_fulfilled, from_cell(promise)), module_callback(vm, m, import_rejected, from_cell(promise)))
	return promise, true
}

module_function :: proc "contextless" (vm: ^VM, m: ^Module) -> Value {
	f := native_alloc(vm, empty_string(vm), 0, module_start)
	f.data = {from_int(i32(m.index)), UNDEFINED}
	return from_cell(f)
}

module_of :: proc "contextless" (vm: ^VM, v: Value) -> ^Module {
	if !is_kind(v, .Native_Function) { return nil }
	f := (^Native_Function)(as_object(v))
	return f.call == module_start ? vm.modules.all[as_int(f.data[0])] : nil
}

@(private = "file") module_start :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	context = vm.ctx
	promise, ok := module_import(vm, module_of(vm, from_cell(vm.callee)))
	return from_cell(promise), ok
}

module_main :: proc(vm: ^VM, name: string) -> (promise: ^Promise, ok: bool) {
	context = vm.ctx
	m := module_fetch(vm, name, "", "") or_return
	return module_run(vm, m)
}

import_meta :: proc "contextless" (vm: ^VM, code: ^Code) -> (Value, bool) {
	m := code.source.module
	if m == nil { return throw_syntax(vm, "Cannot use 'import.meta' outside a module") }
	if m.meta == nil {
		context = vm.ctx
		m.meta = new_object(vm, nil)
		module_root(vm, from_cell(m.meta))
		if vm.modules.host.meta != nil { vm.modules.host.meta(vm, m.id.name, m.meta) }
	}
	return from_cell(m.meta), true
}

import_dynamic :: proc "contextless" (vm: ^VM, referrer: ^Code, specifier, options: Value) -> (Value, bool) {
	context = vm.ctx
	promise := promise_new(vm)
	m, ok := import_begin(vm, referrer, specifier, options)
	if !ok {
		promise_reject(vm, promise, take_exception(vm))
	} else if module_load(vm, m) {
		enqueue_job(vm, import_continue, from_int(i32(m.index)), from_cell(promise))
	} else {
		enqueue_job(vm, import_load_failed, from_cell(promise), take_exception(vm))
	}
	return from_cell(promise), true
}

when QUICKJS {
	@(private = "file") import_attributes :: proc(vm: ^VM, options: Value) -> (with: ^Object, ok: bool) {
		if options == UNDEFINED { return nil, true }
		if !is_object(options) {
			throw_type(vm, "The second argument of import() must be an object")
			return
		}
		v := get(vm, options, atom(vm, "with")) or_return
		if v == UNDEFINED { return nil, true }
		if !is_object(v) {
			throw_type(vm, "The 'with' option of import() must be an object")
			return
		}
		return as_object(v), true
	}
}

@(private = "file") import_type :: proc(vm: ^VM, options: Value) -> (type: ^String, ok: bool) {
	if options == UNDEFINED { return nil, true }
	if !is_object(options) {
		throw_type(vm, "The second argument of import() must be an object")
		return
	}
	with := get(vm, options, atom(vm, "with")) or_return
	if with == UNDEFINED { return nil, true }
	if !is_object(with) {
		throw_type(vm, "The 'with' option of import() must be an object")
		return
	}
	keys := own_keys(vm, as_object(with), .Strings) or_return
	unsupported: ^String
	for i in 0 ..< int(elem_hdr(keys).len) {
		name := as_string(keys.bf[i])
		key := key_from_str(vm, name)
		p := get_own(vm, as_object(with), key) or_return
		if !p.found || .Enumerable not_in p.attrs { continue }
		v := get(vm, with, key) or_return
		if !is_string(v) {
			throw_type(vm, "Import attribute values must be strings")
			return
		}
		if str_eq_ascii(vm, name, "type") { type = as_string(v) } else if unsupported == nil { unsupported = name }
	}
	if unsupported != nil {
		throw_type(vm, "Unsupported import attribute '%s'", unsupported)
		return
	}
	return type, true
}

source_path :: proc "contextless" (s: ^Source) -> string {
	if s.module != nil { return s.module.id.name }
	return s.referrer != "" ? s.referrer : s.name
}

@(private = "file") import_begin :: proc(vm: ^VM, referrer: ^Code, specifier, options: Value) -> (m: ^Module, ok: bool) {
	name := to_str(vm, specifier) or_return
	when QUICKJS {
		with := import_attributes(vm, options) or_return
		text := str_to_utf8(vm, name)
		defer delete(text)
		return vm.embed.compat.fetch(vm, text, source_path(referrer.source), with)
	}
	type := import_type(vm, options) or_return
	path := str_to_utf8(vm, name)
	kind := type == nil ? "" : str_to_utf8(vm, type)
	defer { delete(path); delete(kind) }
	from := referrer.source
	return module_fetch(vm, path, source_path(from), kind)
}

@(private = "file") import_load_failed :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	promise_reject(vm, (^Promise)(as_object(args[0])), args[1])
	return UNDEFINED, true
}

@(private = "file") import_continue :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	context = vm.ctx
	m := vm.modules.all[as_int(args[0])]
	promise := args[1]
	if !module_link(vm, m) {
		promise_reject(vm, (^Promise)(as_object(promise)), take_exception(vm))
		return UNDEFINED, true
	}
	done := module_evaluate(vm, m)
	promise_perform_then(vm, done, module_callback(vm, m, import_fulfilled, promise), module_callback(vm, m, import_rejected, promise))
	return UNDEFINED, true
}

@(private = "file") import_fulfilled :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	context = vm.ctx
	m, promise := callback_module(vm)
	promise_resolve(vm, promise, from_cell(module_namespace(vm, m)))
	return UNDEFINED, true
}

@(private = "file") import_rejected :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	_, promise := callback_module(vm)
	promise_reject(vm, promise, arg(args, argc, 0))
	return UNDEFINED, true
}
