package quickjs

import day "../../src"

CLASS_OBJECT :: JSClassID(1)
CLASS_FIRST :: JSClassID(100)

Exotic_Methods :: struct {
	get_own_property:       proc "c" (ctx: ^Context, out: ^Property_Descriptor, v: JSValue, a: JSAtom) -> i32,
	get_own_property_names: proc "c" (ctx: ^Context, table: ^[^]Property_Enum, count: ^u32, v: JSValue) -> i32,
	delete_property:        proc "c" (ctx: ^Context, v: JSValue, a: JSAtom) -> i32,
	define_own_property:    proc "c" (ctx: ^Context, v: JSValue, a: JSAtom, value, getter, setter: JSValue, flags: i32) -> i32,
	has_property:           proc "c" (ctx: ^Context, v: JSValue, a: JSAtom) -> i32,
	get_property:           proc "c" (ctx: ^Context, v: JSValue, a: JSAtom, receiver: JSValue) -> JSValue,
	set_property:           proc "c" (ctx: ^Context, v: JSValue, a: JSAtom, value, receiver: JSValue, flags: i32) -> i32,
}
Class_Call :: #type proc "c" (ctx: ^Context, fn, this: JSValue, argc: i32, argv: [^]JSValue, flags: i32) -> JSValue
Class_Def :: struct {
	name:      cstring,
	finalizer: proc "c" (rt: ^Runtime, v: JSValue),
	gc_mark:   proc "c" (rt: ^Runtime, v: JSValue, mark: rawptr),
	call:      Class_Call,
	exotic:    ^Exotic_Methods,
}
Class :: struct { def: Class_Def, id: JSClassID, name: Key, call: Class_Call, exotic: Exotic_Methods }
Class_Cell :: struct { using obj: Object, class: ^Class, opaque: rawptr, self: ^Object }
Class_Function :: struct { using native: day.Native_Function, ctx: ^Context }

class_of :: proc "contextless" (o: ^Object) -> ^Class_Cell {
	if o == nil { return nil }
	#partial switch o.kind {
	case .Host: return (^Class_Cell)(o)
	case .Native_Function: if (^day.Native_Function)(o).call == class_called { return (^Class_Cell)(day.as_cell((^day.Native_Function)(o).data[0])) }
	case .Proxy: if p := (^day.Proxy)(o); p.target != nil && p.target.kind == .Host && (^Class_Cell)(p.target).self == o { return (^Class_Cell)(p.target) }
	}
	return nil
}

class_get :: proc "contextless" (rt: ^Runtime, id: JSClassID) -> ^Class { return int(id) < len(rt.classes) ? rt.classes[id] : nil }

@(export, link_name = "JS_NewClassID")
new_class_id :: proc "c" (rt: ^Runtime, id: ^JSClassID) -> JSClassID {
	if id^ == 0 {
		id^ = rt.class_next
		rt.class_next += 1
	}
	return id^
}

@(export, link_name = "JS_GetClassID")
get_class_id :: proc "c" (v: JSValue) -> JSClassID {
	o := object_of(v)
	if o == nil { return 0 }
	c := class_of(o)
	return c != nil ? c.class.id : o.kind == .Object ? CLASS_OBJECT : JSClassID(o.kind)
}

@(export, link_name = "JS_IsRegisteredClass") is_registered_class :: proc "c" (rt: ^Runtime, id: JSClassID) -> bool { return class_get(rt, id) != nil }

@(export, link_name = "JS_GetClassName")
get_class_name :: proc "c" (rt: ^Runtime, id: JSClassID) -> JSAtom {
	c := class_get(rt, id)
	return c == nil ? ATOM_NULL : atom_own(rt, c.name)
}

@(export, link_name = "JS_NewClass")
new_class :: proc "c" (rt: ^Runtime, id: JSClassID, def: ^Class_Def) -> i32 {
	context = rt.vm.ctx
	if id >= 1 << 16 || class_get(rt, id) != nil { return -1 }
	enter(rt); defer leave(rt)
	c := (^Class)(calloc_rt(rt, 1, size_of(Class)))
	if c == nil { return -1 }
	c.def, c.id = def^, id
	c.name = day.atom(rt.vm, string(def.name))
	dup_atom_rt(rt, atom_own(rt, c.name))
	if def.exotic != nil { c.exotic = def.exotic^ }
	for len(rt.classes) <= int(id) { append(&rt.classes, nil) }
	rt.classes[id] = c
	return 0
}

@(export, link_name = "JS_SetClassProto")
set_class_proto :: proc "c" (ctx: ^Context, id: JSClassID, proto: JSValue) {
	context = ctx.vm.ctx
	for len(ctx.protos) <= int(id) { append(&ctx.protos, JS_NULL) }
	release(ctx.rt, ctx.protos[id])
	ctx.protos[id] = proto
}

@(export, link_name = "JS_GetClassProto")
get_class_proto :: proc "c" (ctx: ^Context, id: JSClassID) -> JSValue {
	if int(id) >= len(ctx.protos) { return id == CLASS_OBJECT ? own(ctx, day.from_cell(ctx.vm.protos[.Object])) : JS_NULL }
	return dup_value(ctx, ctx.protos[id])
}

@(export, link_name = "JS_GetFunctionProto") get_function_proto :: proc "c" (ctx: ^Context) -> JSValue { return own(ctx, day.from_cell(ctx.vm.protos[.Function])) }

@(export, link_name = "JS_NewObjectClass")
new_object_class :: proc "c" (ctx: ^Context, id: JSClassID) -> JSValue {
	proto := int(id) < len(ctx.protos) ? ctx.protos[id] : JS_NULL
	if class_get(ctx.rt, id) == nil { return id == CLASS_OBJECT ? new_object(ctx) : new_object_proto(ctx, proto) }
	return new_object_proto_class(ctx, proto, id)
}

@(export, link_name = "JS_NewObjectProtoClass")
new_object_proto_class :: proc "c" (ctx: ^Context, proto: JSValue, id: JSClassID) -> JSValue {
	class := class_get(ctx.rt, id)
	if class == nil { return new_object_proto(ctx, proto) }
	enter(ctx.rt); defer leave(ctx.rt)
	vm := ctx.vm
	if class.def.finalizer != nil { pressure_note(ctx.rt) }
	p := object_of(proto)
	c := (^Class_Cell)(day.new_object_kind(vm, .Host, size_of(Class_Cell), class.def.call == nil ? p : nil))
	c.class, c.opaque, c.self = class, nil, c
	if class.def.call != nil {
		f := (^Class_Function)(function_alloc(vm, size_of(Class_Function), p, class_called, day.str_empty(vm), 0))
		f.flags -= {.Exotic}
		f.construct = class_constructed
		f.ctx = ctx
		f.data[0] = day.from_cell(c)
		c.self = f
		day.barrier_cell(vm, f)
		day.barrier_cell(vm, c)
	} else if class.def.exotic != nil {
		c.self = exotic_new(ctx, c)
		day.barrier_cell(vm, c)
	}
	if class.def.finalizer != nil { day.gc_finalizer(vm, c, class_finalize) }
	if class.def.gc_mark != nil { day.vec_push(&ctx.rt.traced, c) }
	return own(ctx, day.from_cell(c.self))
}

class_called :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return class_invoke(vm, this, args, argc, 0) }
class_constructed :: proc "contextless" (vm: ^VM, target: Value, args: [^]Value, argc: int) -> (Value, bool) { return class_invoke(vm, target, args, argc, 1) }

class_invoke :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int, flags: i32) -> (Value, bool) {
	if day.native_stack_low(vm) { return day.throw_stack_overflow(vm) }
	f := (^Class_Function)(vm.callee)
	c := (^Class_Cell)(day.as_cell(f.data[0]))
	inline: [ARGUMENTS_INLINE]JSValue = ---
	argv, heaped, ok := arguments_open(vm, &inline, args, argc, argc)
	if !ok { return day.EXC, false }
	r := c.class.def.call(f.ctx, JSValue{u64(uintptr(f)), TAG_OBJECT}, to_js(this), i32(argc), argv, flags)
	if heaped { free(argv) }
	return returned(f.ctx, r)
}

@(export, link_name = "JS_SetOpaque")
set_opaque :: proc "c" (v: JSValue, opaque: rawptr) -> i32 {
	c := class_of(object_of(v))
	if c == nil { return -1 }
	c.opaque = opaque
	return 0
}

@(export, link_name = "JS_GetOpaque")
get_opaque :: proc "c" (v: JSValue, id: JSClassID) -> rawptr {
	o := object_of(v)
	if o == nil { return nil }
	c := o.kind == .Host ? (^Class_Cell)(o) : class_of(o)
	return c != nil && c.class.id == id ? c.opaque : nil
}

@(export, link_name = "JS_GetOpaque2")
get_opaque_checked :: proc "c" (ctx: ^Context, v: JSValue, id: JSClassID) -> rawptr {
	p := get_opaque(v, id)
	if p == nil {
		enter(ctx.rt); defer leave(ctx.rt)
		c := class_get(ctx.rt, id)
		if c == nil { day.throw_type(ctx.vm, "invalid class") } else { day.throw_type(ctx.vm, "%s object expected", c.name) }
	}
	return p
}

@(export, link_name = "JS_GetAnyOpaque")
get_any_opaque :: proc "c" (v: JSValue, id: ^JSClassID) -> rawptr {
	c := class_of(object_of(v))
	id^ = c == nil ? get_class_id(v) : c.class.id
	return c == nil ? nil : c.opaque
}

Exotic_Function :: struct { using native: day.Native_Function, ctx: ^Context }

exotic_new :: proc "contextless" (ctx: ^Context, c: ^Class_Cell) -> ^Object {
	vm := ctx.vm
	handler := day.new_object(vm, nil)
	e := &c.class.exotic
	trap :: proc "contextless" (ctx: ^Context, handler: ^Object, name: string, fn: day.Native_Fn) {
		f := (^Exotic_Function)(function_alloc(ctx.vm, size_of(Exotic_Function), ctx.vm.protos[.Function], fn, day.str_empty(ctx.vm), 0))
		f.ctx = ctx
		day.put(ctx.vm, handler, day.atom(ctx.vm, name), day.from_cell(f))
	}
	if e.get_property != nil || e.get_own_property != nil { trap(ctx, handler, "get", exotic_get) }
	if e.set_property != nil { trap(ctx, handler, "set", exotic_set) }
	if e.has_property != nil || e.get_own_property != nil { trap(ctx, handler, "has", exotic_has) }
	if e.delete_property != nil { trap(ctx, handler, "deleteProperty", exotic_delete) }
	if e.get_own_property != nil { trap(ctx, handler, "getOwnPropertyDescriptor", exotic_get_own) }
	if e.get_own_property_names != nil { trap(ctx, handler, "ownKeys", exotic_keys) }
	if e.define_own_property != nil { trap(ctx, handler, "defineProperty", exotic_define) }
	p, _ := day.proxy_create(vm, day.from_cell(c), day.from_cell(handler))
	return p
}

exotic_open :: proc "contextless" (vm: ^VM, args: [^]Value, argc: int) -> (ctx: ^Context, c: ^Class_Cell, self: JSValue, a: JSAtom) {
	ctx = (^Exotic_Function)(vm.callee).ctx
	c = (^Class_Cell)(day.as_cell(args[0]))
	self = {u64(uintptr(c.self)), TAG_OBJECT}
	if argc > 1 { a = atom_own(ctx.rt, day.to_key(vm, args[1]) or_else vm.names.empty) }
	return
}

exotic_status :: proc "contextless" (vm: ^VM, n: i32) -> (Value, bool) {
	if n < 0 && vm.exception == day.EMPTY { return day.throw_type(vm, "exotic method failed") }
	return n < 0 ? day.EXC : day.from_bool(n != 0), n >= 0
}

exotic_own :: proc "contextless" (ctx: ^Context, c: ^Class_Cell, self: JSValue, a: JSAtom, d: ^Property_Descriptor) -> i32 {
	d^ = {0, JS_UNDEFINED, JS_UNDEFINED, JS_UNDEFINED}
	return c.class.exotic.get_own_property(ctx, d, self, a)
}

exotic_get :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ctx, c, self, a := exotic_open(vm, args, argc)
	defer free_atom(ctx, a)
	receiver := day.arg(args, argc, 2)
	if c.class.exotic.get_property != nil { return returned(ctx, c.class.exotic.get_property(ctx, self, a, to_js(receiver))) }
	d: Property_Descriptor
	n := exotic_own(ctx, c, self, a, &d)
	if n < 0 { return exotic_status(vm, n) }
	if n == 0 { return day.get_from(vm, c, atom_key(ctx.rt, a), receiver) }
	getter, _, value := take(ctx, d.getter), take(ctx, d.setter), take(ctx, d.value)
	if d.flags & PROP_GETSET == 0 { return value, true }
	if getter == day.UNDEFINED { return day.UNDEFINED, true }
	return day.call(vm, getter, receiver)
}

exotic_set :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	ctx, c, self, a := exotic_open(vm, args, argc)
	defer free_atom(ctx, a)
	return exotic_status(vm, c.class.exotic.set_property(ctx, self, a, own(ctx, args[2]), to_js(day.arg(args, argc, 3)), 0))
}

exotic_has :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	ctx, c, self, a := exotic_open(vm, args, argc)
	defer free_atom(ctx, a)
	if c.class.exotic.has_property != nil { return exotic_status(vm, c.class.exotic.has_property(ctx, self, a)) }
	n := c.class.exotic.get_own_property(ctx, nil, self, a)
	if n != 0 { return exotic_status(vm, n) }
	has, ok := day.has_prop(vm, c, atom_key(ctx.rt, a))
	return day.from_bool(has), ok
}

exotic_delete :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	ctx, c, self, a := exotic_open(vm, args, argc)
	defer free_atom(ctx, a)
	return exotic_status(vm, c.class.exotic.delete_property(ctx, self, a))
}

exotic_define :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ctx, c, self, a := exotic_open(vm, args, argc)
	defer free_atom(ctx, a)
	value := day.get(vm, args[2], vm.names.value) or_return
	return exotic_status(vm, c.class.exotic.define_own_property(ctx, self, a, to_js(value), JS_UNDEFINED, JS_UNDEFINED, PROP_HAS_VALUE | PROP_ATTRIBUTES))
}

exotic_get_own :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	ctx, c, self, a := exotic_open(vm, args, argc)
	defer free_atom(ctx, a)
	d: Property_Descriptor
	n := exotic_own(ctx, c, self, a, &d)
	if n < 0 { return exotic_status(vm, n) }
	if n == 0 { return day.UNDEFINED, true }
	getter, setter, value := take(ctx, d.getter), take(ctx, d.setter), take(ctx, d.value)
	out := day.new_object(vm, vm.protos[.Object])
	if d.flags & PROP_GETSET != 0 {
		day.put(vm, out, vm.names.get, getter)
		day.put(vm, out, vm.names.set, setter)
	} else {
		day.put(vm, out, vm.names.value, value)
		day.put(vm, out, vm.names.writable, day.from_bool(d.flags & PROP_WRITABLE != 0))
	}
	day.put(vm, out, vm.names.enumerable, day.from_bool(d.flags & PROP_ENUMERABLE != 0))
	day.put(vm, out, vm.names.configurable, day.TRUE)
	return day.from_cell(out), true
}

exotic_keys :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	ctx, c, self, _ := exotic_open(vm, args, 1)
	table: [^]Property_Enum
	count: u32
	if c.class.exotic.get_own_property_names(ctx, &table, &count, self) < 0 { return exotic_status(vm, -1) }
	out := day.new_array(vm, 0)
	for i in 0 ..< count { day.array_push(vm, out, atom_value(ctx.rt, table[i].atom)) }
	free_property_enum(ctx, table, count)
	return day.from_cell(out), true
}
