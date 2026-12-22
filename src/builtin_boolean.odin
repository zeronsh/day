package day

@(private="file")
this_boolean :: proc "contextless" (vm: ^VM, this: Value) -> (v: Value, ok: bool) {
	if is_bool(this) { return this, true }
	if is_kind(this, .Boolean) { return (^Wrapper)(uintptr(this)).value, true }
	return throw_type(vm, "not a boolean")
}

boolean_call :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return from_bool(to_bool(arg(args, argc, 0))), true
}

boolean_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	proto := proto_from_ctor(vm, this, .Boolean) or_return
	w := cast(^Wrapper)new_object_kind(vm, .Boolean, size_of(Wrapper), proto)
	w.value = from_bool(to_bool(arg(args, argc, 0)))
	return from_cell(w), true
}

boolean_proto_to_string :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	v := this_boolean(vm, this) or_return
	s := to_str(vm, v) or_return
	return from_cell(s), true
}

boolean_proto_value_of :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return this_boolean(vm, this)
}

@(private="file")
build_boolean_proto :: proc "contextless" (vm: ^VM, o: ^Object) {
	proto_open(vm, o, 2)
	def_fn(vm, o, "toString", 0, boolean_proto_to_string)
	def_fn(vm, o, "valueOf", 0, boolean_proto_value_of)
}

init_boolean :: proc(vm: ^VM) {
	wrapper_lazy(vm, .Boolean, .Boolean, FALSE, build_boolean_proto)
	ctor_global(vm, .Boolean, "Boolean", 1, boolean_call, boolean_construct)
}
