package day

MAX_SPREAD_ARGS :: 65535

array_like_to_list :: proc "contextless" (vm: ^VM, v: Value) -> (list: ^Object, ok: bool) {
	if !is_object(v) { throw_type(vm, "CreateListFromArrayLike called on non-object"); return }
	o := as_object(v)
	n := i64(elem_hdr(o).len)
	if (o.kind == .Array || arguments_untouched(vm, o) && slot_ptr(o, ARGS_LENGTH)^ == from_i64(n)) && .Slow_Elements not_in o.flags {
		dense := true
		for i in 0 ..< n { if o.bf[i] == EMPTY { dense = false; break } }
		if dense { return o, true }
	}
	n = length_of(vm, o) or_return
	if n > MAX_SPREAD_ARGS { throw_range(vm, "Too many arguments in function call"); return }
	list = new_array(vm, 0, u32(n))
	if ta := (^Typed_Array)(o); o.kind == .Typed_Array && !elem_is_big(ta.elem) && 0 < n && n <= i64(min(ta.len, int(elem_hdr(list).cap))) {
		for i in 0 ..< int(n) { list.bf[i] = elem_load(vm, ta.data[i << ta.shift:], ta.elem) }
		elem_hdr(list).len = u32(n)
		return list, true
	}
	for i in 0 ..< n {
		x := get_index(vm, v, i) or_return
		array_append(vm, list, x) or_return
	}
	return list, true
}

@(private="file")
list_to_stack :: proc "contextless" (vm: ^VM, list: ^Object) -> (args: [^]Value, n: int, ok: bool) {
	n = int(elem_hdr(list).len)
	args = vm.top
	if stack_low(vm, args[n:]) { throw_stack_overflow(vm); return }
	for i in 0 ..< n { args[i] = list.bf[i] }
	vm.top = args[n:]
	return args, n, true
}

call_with_list :: proc "contextless" (vm: ^VM, fn, this: Value, list: ^Object) -> (res: Value, ok: bool) {
	if is_kind(fn, .Function) { return call_ptr(vm, fn, this, list.bf, int(elem_hdr(list).len)) }
	saved := vm.top
	args, n := list_to_stack(vm, list) or_return
	res, ok = call_ptr(vm, fn, this, args, n)
	vm.top = saved
	return
}

construct_with_list :: proc "contextless" (vm: ^VM, fn, new_target: Value, list: ^Object) -> (res: Value, ok: bool) {
	saved := vm.top
	args, n := list_to_stack(vm, list) or_return
	res, ok = construct_ptr(vm, fn, new_target, args, n)
	vm.top = saved
	return
}

@(private="file")
reflect_target :: proc "contextless" (vm: ^VM, args: [^]Value, argc: int) -> (o: ^Object, ok: bool) {
	v := arg(args, argc, 0)
	if !is_object(v) { throw_type(vm, "Reflect method called on non-object"); return }
	return as_object(v), true
}

reflect_apply :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	fn := arg(args, argc, 0)
	if !is_callable(fn) { return throw_type(vm, "%s is not a function", fn) }
	list := array_like_to_list(vm, arg(args, argc, 2)) or_return
	return call_with_list(vm, fn, arg(args, argc, 1), list)
}

reflect_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	fn := arg(args, argc, 0)
	if !is_constructor(fn) { return throw_type(vm, "%s is not a constructor", fn) }
	new_target := fn
	if argc > 2 {
		new_target = args[2]
		if !is_constructor(new_target) { return throw_type(vm, "%s is not a constructor", new_target) }
	}
	list := array_like_to_list(vm, arg(args, argc, 1)) or_return
	return construct_with_list(vm, fn, new_target, list)
}

reflect_define_property :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := reflect_target(vm, args, argc) or_return
	key := to_key(vm, arg(args, argc, 1)) or_return
	d := to_prop_desc(vm, arg(args, argc, 2)) or_return
	done := define_own(vm, o, key, d, false) or_return
	return from_bool(done), true
}

reflect_delete_property :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := reflect_target(vm, args, argc) or_return
	key := to_key(vm, arg(args, argc, 1)) or_return
	deleted := delete_prop(vm, o, key) or_return
	return from_bool(deleted), true
}

reflect_get :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := reflect_target(vm, args, argc) or_return
	key := to_key(vm, arg(args, argc, 1)) or_return
	return get_from(vm, o, key, argc > 2 ? args[2] : args[0])
}

reflect_get_own_property_descriptor :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := reflect_target(vm, args, argc) or_return
	key := to_key(vm, arg(args, argc, 1)) or_return
	p := get_own(vm, o, key) or_return
	return from_own_prop(vm, p), true
}

reflect_get_prototype_of :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := reflect_target(vm, args, argc) or_return
	p := get_prototype_of(vm, o) or_return
	return object_or_null(p), true
}

reflect_has :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := reflect_target(vm, args, argc) or_return
	key := to_key(vm, arg(args, argc, 1)) or_return
	has := has_prop(vm, o, key) or_return
	return from_bool(has), true
}

reflect_is_extensible :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := reflect_target(vm, args, argc) or_return
	yes := is_extensible(vm, o) or_return
	return from_bool(yes), true
}

reflect_own_keys :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := reflect_target(vm, args, argc) or_return
	keys := own_keys(vm, o, .All) or_return
	return from_cell(keys), true
}

reflect_prevent_extensions :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := reflect_target(vm, args, argc) or_return
	done := prevent_extensions(vm, o) or_return
	return from_bool(done), true
}

reflect_set :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := reflect_target(vm, args, argc) or_return
	key := to_key(vm, arg(args, argc, 1)) or_return
	done := set_on(vm, o, key, arg(args, argc, 2), argc > 3 ? args[3] : args[0]) or_return
	return from_bool(done), true
}

reflect_set_prototype_of :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := reflect_target(vm, args, argc) or_return
	p := arg(args, argc, 1)
	if !is_object(p) && p != NULL { return throw_type(vm, "Object prototype may only be an Object or null: %s", p) }
	changed := set_prototype_of(vm, o, p == NULL ? nil : as_object(p)) or_return
	return from_bool(changed), true
}

@(rodata)
REFLECT_FUNCTIONS := [?]Fn_Spec{
	{"apply", 3, reflect_apply},
	{"construct", 2, reflect_construct},
	{"defineProperty", 3, reflect_define_property},
	{"deleteProperty", 2, reflect_delete_property},
	{"get", 2, reflect_get},
	{"getOwnPropertyDescriptor", 2, reflect_get_own_property_descriptor},
	{"getPrototypeOf", 1, reflect_get_prototype_of},
	{"has", 2, reflect_has},
	{"isExtensible", 1, reflect_is_extensible},
	{"ownKeys", 1, reflect_own_keys},
	{"preventExtensions", 1, reflect_prevent_extensions},
	{"set", 3, reflect_set},
	{"setPrototypeOf", 2, reflect_set_prototype_of},
}

@(private = "file")
build_reflect :: proc "contextless" (vm: ^VM, o: ^Object) {
	build_open(vm, o, len(REFLECT_FUNCTIONS) + 1)
	def_fns(vm, o, REFLECT_FUNCTIONS[:])
	def_tag(vm, o, "Reflect")
}

init_reflect :: proc(vm: ^VM) { global_lazy(vm, "Reflect", build_reflect) }
