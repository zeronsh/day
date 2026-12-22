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

init_boolean :: proc(vm: ^VM) {
	proto := cast(^Wrapper)new_object_kind(vm, .Boolean, size_of(Wrapper), vm.protos[.Object])
	proto.value = FALSE
	def_ctor(vm, .Boolean, "Boolean", 1, boolean_call, boolean_construct, proto)
	def_fn(vm, proto, "toString", 0, boolean_proto_to_string)
	def_fn(vm, proto, "valueOf", 0, boolean_proto_value_of)
}
