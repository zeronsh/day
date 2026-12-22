package day

@(private="file")
this_bigint :: proc "contextless" (vm: ^VM, this: Value) -> (b: ^BigInt, ok: bool) {
	if is_bigint(this) { return as_bigint(this), true }
	if is_kind(this, .BigInt_Object) { return as_bigint((^Wrapper)(uintptr(this)).value), true }
	throw_type(vm, "not a BigInt")
	return
}

bigint_call :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	p := to_primitive(vm, arg(args, argc, 0), .Number) or_return
	if is_number(p) {
		f := as_num(p)
		if f - f != 0 || f != f64_trunc(f) { return throw_range(vm, "The number %s cannot be converted to a BigInt because it is not an integer", p) }
		return from_cell(big_from_f64(vm, f)), true
	}
	b := to_bigint(vm, p) or_return
	return from_cell(b), true
}

@(private="file")
bigint_wrap :: proc "contextless" (vm: ^VM, args: [^]Value, argc: int, signed: bool) -> (res: Value, ok: bool) {
	bits := to_index(vm, arg(args, argc, 0)) or_return
	b := to_bigint(vm, arg(args, argc, 1)) or_return
	r := big_wrap(vm, b, int(bits), signed) or_return
	return from_cell(r), true
}

bigint_as_int_n :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return bigint_wrap(vm, args, argc, true) }
bigint_as_uint_n :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return bigint_wrap(vm, args, argc, false) }

radix_arg :: proc "contextless" (vm: ^VM, v: Value) -> (radix: int, ok: bool) {
	if is_undefined(v) { return 10, true }
	r := to_integer(vm, v) or_return
	if r < 2 || r > 36 {
		throw_range(vm, "toString() radix must be between 2 and 36")
		return
	}
	return int(r), true
}

bigint_proto_to_string :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	b := this_bigint(vm, this) or_return
	radix := radix_arg(vm, arg(args, argc, 0)) or_return
	return from_cell(big_to_text(vm, b, radix) or_return), true
}

bigint_proto_to_locale_string :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	b := this_bigint(vm, this) or_return
	v := str_view(vm, big_to_text(vm, b) or_return)
	sb: Str_Builder
	sb_init(vm, &sb, v.len + v.len / 3)
	for i in 0 ..< v.len {
		c := u8(view_at(v, i))
		sb_byte(&sb, c)
		if left := v.len - 1 - i; left != 0 && left % 3 == 0 && c != '-' { sb_byte(&sb, ',') }
	}
	s := sb_finish(&sb) or_return
	return from_cell(s), true
}

bigint_proto_value_of :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	b := this_bigint(vm, this) or_return
	return from_cell(b), true
}

@(private="file")
build_bigint_ctor :: proc "contextless" (vm: ^VM, o: ^Object) {
	ctor_open(vm, o, 2)
	def_fn(vm, o, "asIntN", 2, bigint_as_int_n)
	def_fn(vm, o, "asUintN", 2, bigint_as_uint_n)
}

@(private="file")
build_bigint_proto :: proc "contextless" (vm: ^VM, o: ^Object) {
	proto_open(vm, o, 4)
	def_fn(vm, o, "toString", 0, bigint_proto_to_string)
	def_fn(vm, o, "valueOf", 0, bigint_proto_value_of)
	def_fn(vm, o, "toLocaleString", 0, bigint_proto_to_locale_string)
	def_tag(vm, o, "BigInt")
}

init_bigint :: proc(vm: ^VM) {
	object_lazy(vm, vm.protos[.Object], build_bigint_proto, .BigInt)
	ctor_global(vm, .BigInt, "BigInt", 1, bigint_call, bigint_construct, build_bigint_ctor)
}

@(private="file")
bigint_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return throw_type(vm, "BigInt is not a constructor")
}
