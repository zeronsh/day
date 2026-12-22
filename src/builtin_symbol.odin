package day

@(private = "file") this_symbol :: proc "contextless" (vm: ^VM, this: Value) -> (ret: Value, ok: bool) {
	if is_symbol(this) { return this, true }
	if is_kind(this, .Symbol_Object) { return (^Wrapper)(as_cell(this)).value, true }
	return throw_type(vm, "not a symbol")
}

@(private = "file") symbol_call :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	desc := arg(args, argc, 0)
	if !is_undefined(desc) { desc = from_cell(to_str(vm, desc) or_return) }
	return from_cell(new_symbol(vm, desc)), true
}

@(private = "file") symbol_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return throw_type(vm, "Symbol is not a constructor")
}

SYMBOL_REGISTERED :: u8(1)

@(private = "file") symbol_for :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	s := to_str(vm, arg(args, argc, 0)) or_return
	if vm.atoms.registry == nil { vm.atoms.registry = new_object(vm, nil, 0) }
	key := key_from_str(vm, s)
	found := get_own(vm, vm.atoms.registry, key) or_return
	if found.found { return found.value, true }
	sym := new_symbol(vm, from_cell(s))
	sym.aux |= SYMBOL_REGISTERED
	put(vm, vm.atoms.registry, key, from_cell(sym))
	return from_cell(sym), true
}

symbol_is_registered :: proc "contextless" (v: Value) -> bool { return is_symbol(v) && as_cell(v).aux & SYMBOL_REGISTERED != 0 }

@(private = "file") symbol_key_for :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	v := arg(args, argc, 0)
	if !is_symbol(v) { return throw_type(vm, "%s is not a symbol", v) }
	return symbol_is_registered(v) ? (^Symbol)(as_cell(v)).desc : UNDEFINED, true
}

@(private = "file") symbol_to_string :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	v := this_symbol(vm, this) or_return
	return from_cell(symbol_descriptive_string(vm, (^Symbol)(as_cell(v))) or_return), true
}

@(private = "file") symbol_value_of :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return this_symbol(vm, this) }

@(private = "file") symbol_description :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	v := this_symbol(vm, this) or_return
	return (^Symbol)(as_cell(v)).desc, true
}

@(private = "file")
build_symbol_ctor :: proc "contextless" (vm: ^VM, o: ^Object) {
	names := [?]string{"asyncDispose", "asyncIterator", "dispose", "hasInstance", "isConcatSpreadable", "iterator", "match", "matchAll",
		"replace", "search", "species", "split", "toPrimitive", "toStringTag", "unscopables"}
	ctor_open(vm, o, 2 + len(names))
	def_fn(vm, o, "for", 1, symbol_for)
	def_fn(vm, o, "keyFor", 1, symbol_key_for)
	for name in names {
		buf: [32]u8
		copy(buf[:], "@@")
		copy(buf[2:], name)
		key, _ := well_known_symbol(vm, string(buf[:2 + len(name)]))
		def_value(vm, o, name, from_cell(rawptr(uintptr(key))), {})
	}
}

@(private = "file")
build_symbol_proto :: proc "contextless" (vm: ^VM, o: ^Object) {
	proto_open(vm, o, 5)
	def_fn(vm, o, "toString", 0, symbol_to_string)
	def_fn(vm, o, "valueOf", 0, symbol_value_of)
	def_getter(vm, o, "description", symbol_description)
	put(vm, o, vm.names.Symbol_toPrimitive, from_cell(native_alloc(vm, str_from_utf8(vm, "[Symbol.toPrimitive]"), 1, symbol_value_of)), {.Configurable})
	def_tag(vm, o, "Symbol")
}

init_symbol :: proc(vm: ^VM) {
	object_lazy(vm, vm.protos[.Object], build_symbol_proto, .Symbol)
	ctor_global(vm, .Symbol, "Symbol", 0, symbol_call, symbol_construct, build_symbol_ctor)
}
