package day

import "core:time"

Builtin_State :: struct {
	host_roots:       ^Object,
	join_top:         ^Join_Frame,
	array_shape:      u32,
	array_ctor_guard: Slot_Guard,
	array_species_guard: Slot_Guard,
	date:             Date_Guards,
	array_values:     ^Object,
	set_values:       Value,
	map_entries:      Value,
	array_to_string:  ^Object,
	object_to_string: ^Object,
	throw_type_error: ^Object,
	parse_float:      Value,
	parse_int:        Value,
	typed:            Typed_State,
	waits:            Wait_State,
	eval:             ^Object,
	eval_denied:      bool,
	array_from_async: ^Object,
	prepare_stack:    ^Object,
	preparing_stack:  bool,
	iter_result:      ^Object,
	desc_epoch:       u32,
	plain_epoch:      u32,
	sets:             Set_Guard,
	generator_next:   Value,
	async_from_sync_next: Value,
	promise:          Promise_State_VM,
	iter_methods:     [Iterator_Kind]Iter_Method,
	json:             Json_Cache,
	json_writer:      Json_Writer_Cache,
	start:            time.Tick,
	random:           [2]u64,
	regexp:           Regexp_State,
}

Fn_Spec :: struct { name: string, length: int, fn: Native_Fn }

realm_init :: proc(vm: ^VM) {
	vm.shapes.booting = true
	defer vm.shapes.booting = false
	vm.builtins.start = time.tick_now()
	object_proto := object_lazy(vm, nil, build_object_proto, .Object)
	function_proto := native_lazy(vm, empty_string(vm), 0, return_undefined, nil, object_proto, build_function_proto)
	vm.protos[.Function] = function_proto
	array_proto := object_bare(vm, .Array, size_of(Object))
	object_unbuilt(vm, array_proto, object_proto, build_array_proto)
	vm.protos[.Array] = array_proto
	vm.global = new_object_kind(vm, .Global, size_of(Object), object_proto)
	vm.global.flags += {.Exotic}
	boot_reserve(vm, vm.global, 80)
	put(vm, vm.global, vm.names.globalThis, from_cell(vm.global), ATTR_HIDDEN)
	put(vm, vm.global, atom(vm, "undefined"), UNDEFINED, {})
	put(vm, vm.global, atom(vm, "NaN"), from_f64(transmute(f64)u64(0x7ff8_0000_0000_0000)), {})
	put(vm, vm.global, atom(vm, "Infinity"), from_f64(transmute(f64)u64(0x7ff0_0000_0000_0000)), {})
	vm.builtins.host_roots = new_array(vm, 0)
	jobs_init(vm)

	init_function(vm)
	init_object(vm)
	init_error(vm)
	init_symbol(vm)
	init_string(vm)
	init_iterator(vm)
	init_generator(vm)
	init_promise(vm)
	init_disposable(vm)
	init_boolean(vm)
	init_number(vm)
	init_bigint(vm)
	init_math(vm)
	init_date(vm)
	init_array(vm)
	init_collections(vm)
	init_array_buffer(vm)
	init_typed_array(vm)
	init_data_view(vm)
	init_atomics(vm)
	init_reflect(vm)
	init_proxy(vm)
	init_json(vm)
	init_global(vm)
	init_regexp(vm)
	init_console(vm)
	intrinsics_init(vm)
}

empty_string :: proc "contextless" (vm: ^VM) -> ^String { return str_from_latin1(vm, nil) }

return_undefined :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return UNDEFINED, true }
return_this :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return this, true }

well_known_symbol :: proc "contextless" (vm: ^VM, name: string) -> (key: Key, display: string) {
	switch name {
	case "@@iterator":           return vm.names.Symbol_iterator, "[Symbol.iterator]"
	case "@@asyncIterator":      return vm.names.Symbol_asyncIterator, "[Symbol.asyncIterator]"
	case "@@hasInstance":        return vm.names.Symbol_hasInstance, "[Symbol.hasInstance]"
	case "@@toPrimitive":        return vm.names.Symbol_toPrimitive, "[Symbol.toPrimitive]"
	case "@@toStringTag":        return vm.names.Symbol_toStringTag, "[Symbol.toStringTag]"
	case "@@species":            return vm.names.Symbol_species, "[Symbol.species]"
	case "@@isConcatSpreadable": return vm.names.Symbol_isConcatSpreadable, "[Symbol.isConcatSpreadable]"
	case "@@unscopables":        return vm.names.Symbol_unscopables, "[Symbol.unscopables]"
	case "@@match":              return vm.names.Symbol_match, "[Symbol.match]"
	case "@@matchAll":           return vm.names.Symbol_matchAll, "[Symbol.matchAll]"
	case "@@replace":            return vm.names.Symbol_replace, "[Symbol.replace]"
	case "@@search":             return vm.names.Symbol_search, "[Symbol.search]"
	case "@@split":              return vm.names.Symbol_split, "[Symbol.split]"
	case "@@dispose":            return vm.names.Symbol_dispose, "[Symbol.dispose]"
	case "@@asyncDispose":       return vm.names.Symbol_asyncDispose, "[Symbol.asyncDispose]"
	}
	panic_contextless("unknown well-known symbol")
}

builtin_key :: proc "contextless" (vm: ^VM, name: string) -> (key: Key, display: ^String) {
	if len(name) > 2 && name[0] == '@' {
		text: string
		key, text = well_known_symbol(vm, name)
		return key, str_from_utf8(vm, text)
	}
	key = atom(vm, name)
	if key_is_index(key) { return key, str_from_utf8(vm, name) }
	return key, (^String)(uintptr(key))
}

native_alloc :: proc "contextless" (vm: ^VM, name: ^String, length: int, fn: Native_Fn) -> ^Native_Function {
	s := vm.shapes.native
	if s == nil {
		s = shape_root(vm, vm.protos[.Function], .Native_Function, 0)
		vm.shapes.native = s
	}
	f := (^Native_Function)(alloc_uninit(vm, size_of(Native_Function)))
	cell_set_header(f, s.header)
	f.bf = empty_elements()
	f.call = fn
	f.name = name
	f.length = u16(length)
	f.data = {UNDEFINED, UNDEFINED}
	f.flags += {.Callable, .Exotic}
	return f
}

new_native :: proc "contextless" (vm: ^VM, name: Key, length: int, fn: Native_Fn) -> ^Native_Function {
	return native_alloc(vm, function_name_string(vm, name, ""), length, fn)
}

function_name_string :: proc "contextless" (vm: ^VM, name: Key, prefix: string) -> ^String {
	if prefix == "" && !key_is_index(name) && !key_is_symbol(name) { return (^String)(uintptr(name)) }
	sb: Str_Builder
	sb_init(vm, &sb)
	if prefix != "" {
		sb_ascii(&sb, prefix)
		sb_unit(&sb, ' ')
	}
	if key_is_symbol(name) {
		desc := (^Symbol)(uintptr(name)).desc
		if is_string(desc) {
			sb_unit(&sb, '[')
			sb_str(&sb, as_string(desc))
			sb_unit(&sb, ']')
		}
	} else {
		sb_str(&sb, as_string(key_to_value(vm, name)))
	}
	s, ok := sb_finish(&sb)
	if ok { return s }
	vm.exception = EMPTY
	return key_is_symbol(name) ? as_string((^Symbol)(uintptr(name)).desc) : as_string(key_to_value(vm, name))
}

def_fn :: proc "contextless" (vm: ^VM, o: ^Object, name: string, length: int, fn: Native_Fn, intrinsic := Intrinsic.None) -> ^Native_Function {
	key, display := builtin_key(vm, name)
	f := native_alloc(vm, display, length, fn)
	f.intrinsic = intrinsic
	put(vm, o, key, from_cell(f), ATTR_HIDDEN)
	return f
}

def_fns :: proc "contextless" (vm: ^VM, o: ^Object, specs: []Fn_Spec) {
	boot_reserve(vm, o, len(specs))
	for s in specs { def_fn(vm, o, s.name, s.length, s.fn) }
}

def_getter :: proc "contextless" (vm: ^VM, o: ^Object, name: string, get: Native_Fn, set: Native_Fn = nil) {
	key, _ := builtin_key(vm, name)
	d := Prop_Desc{mask = {.Enumerable, .Configurable}, attrs = {.Configurable}, value = EMPTY, get = UNDEFINED, set = UNDEFINED}
	if get != nil { d.get = from_cell(native_alloc(vm, function_name_string(vm, key, "get"), 0, get)) }
	if set != nil { d.set = from_cell(native_alloc(vm, function_name_string(vm, key, "set"), 1, set)) }
	define_own(vm, o, key, d, false)
}

def_tag :: proc "contextless" (vm: ^VM, o: ^Object, tag: string) {
	put(vm, o, vm.names.Symbol_toStringTag, from_cell(str_from_utf8(vm, tag)), {.Configurable})
}

def_value :: proc "contextless" (vm: ^VM, o: ^Object, name: string, v: Value, attrs := ATTR_HIDDEN) {
	key, _ := builtin_key(vm, name)
	put(vm, o, key, v, attrs)
}

def_species :: proc "contextless" (vm: ^VM, ctor: ^Object) { def_getter(vm, ctor, "@@species", return_this) }

call_without_new :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return throw_type(vm, "Constructor %s requires 'new'", (^Native_Function)(vm.callee).name)
}

object_bare :: proc "contextless" (vm: ^VM, kind: Kind, size: int) -> ^Object {
	o := (^Object)(alloc(vm, size, kind))
	o.bf = empty_elements()
	return o
}

object_lazy :: proc "contextless" (vm: ^VM, parent: ^Object, build: Builder, as: Maybe(Proto) = nil) -> ^Object {
	o := object_bare(vm, .Object, size_of(Object))
	object_unbuilt(vm, o, parent, build)
	if p, named := as.?; named { vm.protos[p] = o }
	return o
}

wrapper_lazy :: proc "contextless" (vm: ^VM, p: Proto, kind: Kind, v: Value, build: Builder) {
	o := object_bare(vm, kind, size_of(Wrapper))
	(^Wrapper)(o).value = v
	object_unbuilt(vm, o, vm.protos[.Object], build)
	vm.protos[p] = o
}

global_lazy :: proc "contextless" (vm: ^VM, name: string, build: Builder) {
	put(vm, vm.global, atom(vm, name), from_cell(object_lazy(vm, vm.protos[.Object], build)), ATTR_HIDDEN)
}

native_lazy :: proc "contextless" (vm: ^VM, name: ^String, length: int, call_fn, construct_fn: Native_Fn, parent: ^Object, build: Builder) -> ^Native_Function {
	f := (^Native_Function)(object_bare(vm, .Native_Function, size_of(Native_Function)))
	f.call = call_fn != nil ? call_fn : call_without_new
	f.construct = construct_fn
	f.name = name
	f.length = u16(length)
	f.data = {UNDEFINED, UNDEFINED}
	object_unbuilt(vm, f, parent, build)
	f.flags += construct_fn != nil ? {.Callable, .Constructor} : {.Callable}
	return f
}

ctor_lazy :: proc "contextless" (vm: ^VM, p: Proto, name: string, length: int, call_fn, construct_fn: Native_Fn, build: Builder = build_ctor, parent: ^Object = nil) -> ^Native_Function {
	f := native_lazy(vm, (^String)(uintptr(atom(vm, name))), length, call_fn, construct_fn, parent == nil ? vm.protos[.Function] : parent, build)
	vm.ctors[p] = f
	return f
}

ctor_global :: proc "contextless" (vm: ^VM, p: Proto, name: string, length: int, call_fn, construct_fn: Native_Fn, build: Builder = build_ctor, parent: ^Object = nil) -> ^Native_Function {
	f := ctor_lazy(vm, p, name, length, call_fn, construct_fn, build, parent)
	put(vm, vm.global, atom(vm, name), from_cell(f), ATTR_HIDDEN)
	return f
}

proto_of_ctor :: proc "contextless" (vm: ^VM, f: ^Object) -> ^Object {
	for c, p in vm.ctors { if c == f { return vm.protos[p] } }
	return nil
}

ctor_open :: proc "contextless" (vm: ^VM, o: ^Object, n: int) {
	f, proto := (^Native_Function)(o), proto_of_ctor(vm, o)
	build_open(vm, o, n + (proto != nil ? 3 : 2))
	put(vm, o, vm.names.length, from_int(i32(f.length)), {.Configurable})
	put(vm, o, vm.names.name, from_cell(f.name), {.Configurable})
	if proto != nil { put(vm, o, vm.names.prototype, from_cell(proto), {}) }
}

build_ctor :: proc "contextless" (vm: ^VM, o: ^Object) { ctor_open(vm, o, 0) }

proto_open :: proc "contextless" (vm: ^VM, o: ^Object, n: int) -> (p: Proto) {
	for proto, i in vm.protos { if proto == o { p = i } }
	build_open(vm, o, n + 1)
	put(vm, o, vm.names.constructor, from_cell(vm.ctors[p]), ATTR_HIDDEN)
	return p
}

proto_from_ctor :: proc "contextless" (vm: ^VM, new_target: Value, fallback: Proto) -> (proto: ^Object, ok: bool) {
	if !is_object(new_target) || as_object(new_target) == vm.ctors[fallback] { return vm.protos[fallback], true }
	p := get_known(vm, new_target, vm.names.prototype) or_return
	if is_object(p) { return as_object(p), true }
	o := as_object(new_target)
	for {
		#partial switch o.kind {
		case .Bound_Function: o = (^Bound_Function)(o).target
		case .Proxy:
			if (^Proxy)(o).handler == nil {
				throw_type(vm, "Cannot construct through a proxy that has been revoked")
				return nil, false
			}
			o = (^Proxy)(o).target
		case: return vm.protos[fallback], true
		}
	}
}

arg :: #force_inline proc "contextless" (args: [^]Value, argc, i: int) -> Value { return i < argc ? args[i] : UNDEFINED }
