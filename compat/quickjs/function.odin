package quickjs

import day "../../src"

C_Kind :: enum i32 { Generic, Generic_Magic, Constructor, Constructor_Magic, Constructor_Or_Func, Constructor_Or_Func_Magic, F_F, F_F_F, Getter, Setter, Getter_Magic, Setter_Magic, Iterator_Next, Data, Closure }

C_Generic :: #type proc "c" (ctx: ^Context, this: JSValue, argc: i32, argv: [^]JSValue) -> JSValue
C_Generic_Magic :: #type proc "c" (ctx: ^Context, this: JSValue, argc: i32, argv: [^]JSValue, magic: i32) -> JSValue
C_F_F :: #type proc "c" (f: f64) -> f64
C_F_F_F :: #type proc "c" (a, b: f64) -> f64
C_Getter :: #type proc "c" (ctx: ^Context, this: JSValue) -> JSValue
C_Setter :: #type proc "c" (ctx: ^Context, this, value: JSValue) -> JSValue
C_Getter_Magic :: #type proc "c" (ctx: ^Context, this: JSValue, magic: i32) -> JSValue
C_Setter_Magic :: #type proc "c" (ctx: ^Context, this, value: JSValue, magic: i32) -> JSValue
C_Iterator_Next :: #type proc "c" (ctx: ^Context, this: JSValue, argc: i32, argv: [^]JSValue, done: ^i32, magic: i32) -> JSValue
C_Data :: #type proc "c" (ctx: ^Context, this: JSValue, argc: i32, argv: [^]JSValue, magic: i32, data: [^]JSValue) -> JSValue
C_Closure :: #type proc "c" (ctx: ^Context, this: JSValue, argc: i32, argv: [^]JSValue, magic: i32, opaque: rawptr) -> JSValue
C_Closure_Finalizer :: #type proc "c" (opaque: rawptr)

C_Function :: struct {
	using native: day.Native_Function,
	ctx:          ^Context,
	fn:           rawptr,
	opaque:       rawptr,
	finalizer:    C_Closure_Finalizer,
	magic:        i32,
	ckind:        C_Kind,
}
Data_Cell :: struct { using cell: Cell, values: [0]JSValue }

ARGUMENTS_INLINE :: 8

function_alloc :: proc "contextless" (vm: ^VM, size: int, proto: ^Object, call: day.Native_Fn, name: ^day.String, length: i32) -> ^day.Native_Function {
	shape := day.shape_root(vm, proto, .Native_Function, 0)
	f := (^day.Native_Function)(day.alloc_uninit(vm, size))
	day.cell_set_header(f, shape.header)
	f.bf = day.empty_elements()
	f.call, f.name, f.length = call, name, u16(clamp(length, 0, i32(max(u16))))
	f.data = {day.UNDEFINED, day.UNDEFINED}
	f.flags += {.Callable, .Exotic}
	return f
}

arguments_open :: #force_inline proc "contextless" (vm: ^VM, inline: ^[ARGUMENTS_INLINE]JSValue, args: [^]Value, argc, slots: int) -> (argv: [^]JSValue, heaped, ok: bool) {
	argv = ([^]JSValue)(inline)
	if slots > ARGUMENTS_INLINE {
		argv, heaped = ([^]JSValue)(malloc(uint(slots) * size_of(JSValue))), true
		if argv == nil {
			day.throw_range(vm, "Out of memory")
			return nil, false, false
		}
	}
	for i in 0 ..< argc { argv[i] = to_js(args[i]) }
	for i in argc ..< slots { argv[i] = JS_UNDEFINED }
	return argv, heaped, true
}

returned :: #force_inline proc "contextless" (ctx: ^Context, v: JSValue) -> (Value, bool) {
	if tag_of(v) == TAG_EXCEPTION { return failed(ctx) }
	return take(ctx, v), true
}

failed :: #force_no_inline proc "contextless" (ctx: ^Context) -> (Value, bool) {
	vm := ctx.vm
	if vm.exception == day.EMPTY { vm.exception = day.UNDEFINED }
	if is_uncatchable(vm.exception) && !vm.embed.stopping { vm.embed.stopping, vm.embed.stopped = true, vm.exception }
	return day.EXC, false
}

c_called :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	f := (^C_Function)(vm.callee)
	if f.ckind == .Constructor || f.ckind == .Constructor_Magic { return day.throw_type(vm, "must be called with new") }
	return c_invoke(vm, f, f.ckind == .Constructor_Or_Func || f.ckind == .Constructor_Or_Func_Magic ? JS_UNDEFINED : to_js(this), args, argc)
}

c_constructed :: proc "contextless" (vm: ^VM, target: Value, args: [^]Value, argc: int) -> (Value, bool) { return c_invoke(vm, (^C_Function)(vm.callee), to_js(target), args, argc) }

c_invoke :: #force_inline proc "contextless" (vm: ^VM, f: ^C_Function, this: JSValue, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	if day.native_stack_low(vm) { return day.throw_stack_overflow(vm) }
	inline: [ARGUMENTS_INLINE]JSValue = ---
	argv, heaped := arguments_open(vm, &inline, args, argc, max(argc, int(f.length))) or_return
	ctx, n := f.ctx, i32(argc)
	r: JSValue
	switch f.ckind {
	case .Generic, .Constructor, .Constructor_Or_Func: r = C_Generic(f.fn)(ctx, this, n, argv)
	case .Generic_Magic, .Constructor_Magic, .Constructor_Or_Func_Magic: r = C_Generic_Magic(f.fn)(ctx, this, n, argv, f.magic)
	case .Data: r = C_Data(f.fn)(ctx, this, n, argv, f.magic, ([^]JSValue)(uintptr(f.data[0]) + size_of(Cell) * 2))
	case .Closure: r = C_Closure(f.fn)(ctx, this, n, argv, f.magic, f.opaque)
	case .Getter: r = C_Getter(f.fn)(ctx, this)
	case .Getter_Magic: r = C_Getter_Magic(f.fn)(ctx, this, f.magic)
	case .Setter: r = C_Setter(f.fn)(ctx, this, argc > 0 ? argv[0] : JS_UNDEFINED)
	case .Setter_Magic: r = C_Setter_Magic(f.fn)(ctx, this, argc > 0 ? argv[0] : JS_UNDEFINED, f.magic)
	case .F_F, .F_F_F:
		a, b := transmute(f64)u64(0x7ff8_0000_0000_0000), transmute(f64)u64(0x7ff8_0000_0000_0000)
		if heaped { free(argv) }
		if argc > 0 { a = day.to_number(vm, args[0]) or_return }
		if f.ckind == .F_F { return day.from_f64(C_F_F(f.fn)(a)), true }
		if argc > 1 { b = day.to_number(vm, args[1]) or_return }
		return day.from_f64(C_F_F_F(f.fn)(a, b)), true
	case .Iterator_Next:
		done: i32
		r = C_Iterator_Next(f.fn)(ctx, this, n, argv, &done, f.magic)
		if heaped { free(argv) }
		v := returned(ctx, r) or_return
		if done == 2 { return v, true }
		out := day.new_object(vm, vm.protos[.Object])
		day.put(vm, out, vm.names.value, v)
		day.put(vm, out, vm.names.done, day.from_bool(done != 0))
		return day.from_cell(out), true
	}
	if heaped { free(argv) }
	return returned(ctx, r)
}

c_function_new :: proc "contextless" (ctx: ^Context, fn: rawptr, name: string, length, magic: i32, kind: C_Kind, proto: ^Object) -> ^C_Function {
	vm := ctx.vm
	text := (^day.String)(uintptr(day.atom(vm, name)))
	if day.key_is_index(day.atom(vm, name)) { text = day.str_from_utf8(vm, name) }
	f := (^C_Function)(function_alloc(vm, size_of(C_Function), proto, c_called, text, length))
	f.ctx, f.fn, f.magic, f.ckind = ctx, fn, magic, kind
	f.construct, f.opaque, f.finalizer = nil, nil, nil
	if kind >= .Constructor && kind <= .Constructor_Or_Func_Magic {
		f.construct = c_constructed
		f.flags += {.Constructor}
	}
	day.barrier_cell(vm, f)
	return f
}

name_of :: proc "contextless" (name: cstring) -> string { return name == nil ? "" : string(name) }

@(export, link_name = "JS_NewCFunction2")
new_c_function :: proc "c" (ctx: ^Context, fn: rawptr, name: cstring, length: i32, kind: C_Kind, magic: i32) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	return own(ctx, day.from_cell(c_function_new(ctx, fn, name_of(name), length, magic, kind, ctx.vm.protos[.Function])))
}

@(export, link_name = "JS_NewCFunction3")
new_c_function_proto :: proc "c" (ctx: ^Context, fn: rawptr, name: cstring, length: i32, kind: C_Kind, magic: i32, proto: JSValue, fields: i32) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	return own(ctx, day.from_cell(c_function_new(ctx, fn, name_of(name), length, magic, kind, object_of(proto))))
}

@(export, link_name = "JS_NewCFunctionData2")
new_c_function_data_named :: proc "c" (ctx: ^Context, fn: rawptr, name: cstring, length, magic, count: i32, data: [^]JSValue) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	vm := ctx.vm
	held := day.alloc(vm, size_of(Cell) * 2 + int(count) * size_of(JSValue), .Internal)
	values := ([^]JSValue)(uintptr(held) + size_of(Cell) * 2)
	for i in 0 ..< count { values[i] = data[i] }
	f := c_function_new(ctx, fn, name_of(name), length, magic, .Data, vm.protos[.Function])
	f.data[0] = day.from_cell(held)
	day.barrier(vm, f, f.data[0])
	return own(ctx, day.from_cell(f))
}

@(export, link_name = "JS_NewCFunctionData")
new_c_function_data :: proc "c" (ctx: ^Context, fn: rawptr, length, magic, count: i32, data: [^]JSValue) -> JSValue { return new_c_function_data_named(ctx, fn, nil, length, magic, count, data) }

closure_finalize :: proc "contextless" (vm: ^VM, cell: ^Cell) {
	f := (^C_Function)(cell)
	f.finalizer(f.opaque)
}

@(export, link_name = "JS_NewCClosure")
new_c_closure :: proc "c" (ctx: ^Context, fn: rawptr, name: cstring, finalizer: C_Closure_Finalizer, length, magic: i32, opaque: rawptr) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	f := c_function_new(ctx, fn, name_of(name), length, magic, .Closure, ctx.vm.protos[.Function])
	f.opaque, f.finalizer = opaque, finalizer
	if finalizer != nil { day.gc_finalizer(ctx.vm, f, closure_finalize) }
	return own(ctx, day.from_cell(f))
}

@(export, link_name = "JS_SetConstructor")
set_constructor :: proc "c" (ctx: ^Context, fn, proto: JSValue) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	vm := ctx.vm
	f, p := object_of(fn), object_of(proto)
	if f == nil { return -1 }
	day.define_own(vm, f, vm.names.prototype, {mask = day.ATTR_DEFAULT, value = from_js(vm, proto), get = day.EMPTY, set = day.EMPTY}, false)
	if p != nil { day.define_own(vm, p, vm.names.constructor, {mask = day.ATTR_DEFAULT, attrs = day.ATTR_HIDDEN, value = day.from_cell(f), get = day.EMPTY, set = day.EMPTY}, false) }
	return 0
}

called :: proc "contextless" (ctx: ^Context, fn, this, target: JSValue, argc: i32, argv: [^]JSValue, $construct: bool) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	vm := ctx.vm
	top := vm.top
	args := top
	if day.stack_low(vm, args[argc:]) { return thrown(ctx, day.throw_stack_overflow(vm)) }
	for i in 0 ..< argc { args[i] = from_js(vm, argv[i]) }
	vm.top = args[argc:]
	when construct {
		r, ok := day.construct_ptr(vm, from_js(vm, fn), from_js(vm, target), args, int(argc))
	} else {
		r, ok := day.call_ptr(vm, from_js(vm, fn), from_js(vm, this), args, int(argc))
	}
	vm.top = top
	return own_result(ctx, r, ok)
}

@(export, link_name = "JS_Call")
call :: proc "c" (ctx: ^Context, fn, this: JSValue, argc: i32, argv: [^]JSValue) -> JSValue { return called(ctx, fn, this, JS_UNDEFINED, argc, argv, false) }

@(export, link_name = "JS_CallConstructor2")
call_constructor_target :: proc "c" (ctx: ^Context, fn, target: JSValue, argc: i32, argv: [^]JSValue) -> JSValue { return called(ctx, fn, JS_UNDEFINED, target, argc, argv, true) }

@(export, link_name = "JS_CallConstructor")
call_constructor :: proc "c" (ctx: ^Context, fn: JSValue, argc: i32, argv: [^]JSValue) -> JSValue { return called(ctx, fn, JS_UNDEFINED, fn, argc, argv, true) }

@(export, link_name = "JS_Invoke")
invoke :: proc "c" (ctx: ^Context, this: JSValue, a: JSAtom, argc: i32, argv: [^]JSValue) -> JSValue {
	fn := get_property(ctx, this, a)
	if tag_of(fn) == TAG_EXCEPTION { return fn }
	defer free_value(ctx, fn)
	return call(ctx, fn, this, argc, argv)
}

List_Entry :: struct {
	name:  cstring,
	flags: u8,
	kind:  u8,
	magic: i16,
	u:     struct #raw_union {
		func:   struct { length, kind: u8, fn: rawptr },
		getset: struct { get, set: rawptr },
		alias:  struct { name: cstring, base: i32 },
		list:   struct { entries: [^]List_Entry, count: i32 },
		text:   cstring,
		i32:    i32,
		i64:    i64,
		u64:    u64,
		f64:    f64,
	},
}

list_value :: proc "contextless" (ctx: ^Context, o: ^Object, e: ^List_Entry) -> (value, get, set: Value, ok: bool) {
	vm := ctx.vm
	value, get, set, ok = day.UNDEFINED, day.EMPTY, day.EMPTY, true
	switch e.kind {
	case 0: value = day.from_cell(c_function_new(ctx, e.u.func.fn, string(e.name), i32(e.u.func.length), i32(e.magic), C_Kind(e.u.func.kind), vm.protos[.Function]))
	case 1, 2:
		get, set = day.UNDEFINED, day.UNDEFINED
		if e.u.getset.get != nil { get = day.from_cell(c_function_new(ctx, e.u.getset.get, string(e.name), 0, i32(e.magic), e.kind == 1 ? .Getter : .Getter_Magic, vm.protos[.Function])) }
		if e.u.getset.set != nil { set = day.from_cell(c_function_new(ctx, e.u.getset.set, string(e.name), 1, i32(e.magic), e.kind == 1 ? .Setter : .Setter_Magic, vm.protos[.Function])) }
	case 3: value = day.from_cell(day.str_from_utf8(vm, string(e.u.text)))
	case 4: value = day.from_int(e.u.i32)
	case 5: value = day.from_i64(e.u.i64)
	case 6: value = day.from_f64(e.u.f64)
	case 7: value = day.UNDEFINED
	case 8:
		list := day.new_object(vm, vm.protos[.Object])
		ok = list_apply(ctx, list, e.u.list.entries, e.u.list.count)
		value = day.from_cell(list)
	case 9:
		from := day.from_cell(e.u.alias.base == 0 ? vm.global : o)
		if e.u.alias.base == 1 { from = day.from_cell(vm.protos[.Array]) }
		value, ok = day.get(vm, from, day.atom(vm, string(e.u.alias.name)))
	case 11: value = day.from_bool(e.u.i32 != 0)
	}
	return
}

list_key :: proc "contextless" (vm: ^VM, name: string) -> Key {
	if len(name) < 3 || name[:2] != "@@" && !(len(name) > 8 && name[:7] == "Symbol.") { return day.atom(vm, name) }
	symbol := day.get(vm, day.from_cell(vm.global), vm.names.Symbol) or_else day.UNDEFINED
	v := day.get(vm, symbol, day.atom(vm, name[:2] == "@@" ? name[2:] : name[7:])) or_else day.UNDEFINED
	return day.is_symbol(v) ? Key(v) : day.atom(vm, name)
}

list_apply :: proc "contextless" (ctx: ^Context, o: ^Object, entries: [^]List_Entry, count: i32) -> bool {
	for i in 0 ..< count {
		e := &entries[i]
		value, get, set := list_value(ctx, o, e) or_return
		d := day.Prop_Desc{mask = day.ATTR_DEFAULT, attrs = attributes_of(i32(e.flags)), value = value, get = get, set = set}
		if get != day.EMPTY { d.value, d.mask = day.EMPTY, {.Enumerable, .Configurable} }
		_ = day.define_own(ctx.vm, o, list_key(ctx.vm, string(e.name)), d, true) or_return
	}
	return true
}

@(export, link_name = "JS_SetPropertyFunctionList")
set_property_function_list :: proc "c" (ctx: ^Context, v: JSValue, entries: [^]List_Entry, count: i32) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	o := object_required(ctx, v)
	return o != nil && list_apply(ctx, o, entries, count) ? 0 : -1
}
