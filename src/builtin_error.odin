package day

@(private="file")
error_kind :: proc "contextless" (vm: ^VM) -> Proto { return Proto(as_int((^Native_Function)(vm.callee).data[0])) }

@(private="file")
error_allocate :: #force_inline proc "contextless" (vm: ^VM, new_target: Value) -> (o: ^Object, ok: bool) {
	proto := proto_from_ctor(vm, new_target, error_kind(vm)) or_return
	return new_error_object(vm, proto), true
}

@(private="file")
error_install_message :: #force_inline proc "contextless" (vm: ^VM, o: ^Object, message: Value) -> (ok: bool) {
	if message == UNDEFINED { return true }
	s := to_str(vm, message) or_return
	put(vm, o, vm.names.message, from_cell(s), ATTR_HIDDEN)
	return true
}

@(private="file")
error_install_cause :: #force_inline proc "contextless" (vm: ^VM, o: ^Object, options: Value) -> (ok: bool) {
	if !is_object(options) { return true }
	has := has_prop(vm, as_object(options), vm.names.cause) or_return
	if !has { return true }
	cause := get(vm, options, vm.names.cause) or_return
	put(vm, o, vm.names.cause, cause, ATTR_HIDDEN)
	return true
}

error_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	callee := vm.callee
	new_target := is_object(this) ? this : from_cell(callee)
	o := error_allocate(vm, new_target) or_return
	error_install_message(vm, o, arg(args, argc, 0)) or_return
	error_install_cause(vm, o, arg(args, argc, 1)) or_return
	error_capture_stack(vm, o, callee)
	return from_cell(o), true
}

error_call :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return error_construct(vm, UNDEFINED, args, argc)
}

iterable_to_list :: proc "contextless" (vm: ^VM, iterable: Value) -> (list: ^Object, ok: bool) {
	list = new_array(vm, 0)
	it := iter_open(vm, iterable) or_return
	for {
		v, done := iter_next(vm, &it) or_return
		if done { return list, true }
		array_append(vm, list, v) or_return
	}
}

aggregate_error_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	callee := vm.callee
	new_target := is_object(this) ? this : from_cell(callee)
	o := error_allocate(vm, new_target) or_return
	error_install_message(vm, o, arg(args, argc, 1)) or_return
	error_install_cause(vm, o, arg(args, argc, 2)) or_return
	list := iterable_to_list(vm, arg(args, argc, 0)) or_return
	put(vm, o, vm.names.errors, from_cell(list), ATTR_HIDDEN)
	error_capture_stack(vm, o, callee)
	return from_cell(o), true
}

aggregate_error_call :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return aggregate_error_construct(vm, UNDEFINED, args, argc)
}

suppressed_error_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	callee := vm.callee
	new_target := is_object(this) ? this : from_cell(callee)
	o := error_allocate(vm, new_target) or_return
	error_install_message(vm, o, arg(args, argc, 2)) or_return
	put(vm, o, vm.names.error, arg(args, argc, 0), ATTR_HIDDEN)
	put(vm, o, vm.names.suppressed, arg(args, argc, 1), ATTR_HIDDEN)
	error_capture_stack(vm, o, callee)
	return from_cell(o), true
}

suppressed_error_call :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return suppressed_error_construct(vm, UNDEFINED, args, argc)
}

new_suppressed_error :: proc "contextless" (vm: ^VM, error, suppressed: Value) -> Value {
	o := new_error_object(vm, vm.protos[.Suppressed_Error])
	put(vm, o, vm.names.error, error, ATTR_HIDDEN)
	put(vm, o, vm.names.suppressed, suppressed, ATTR_HIDDEN)
	error_capture_stack(vm, o, nil)
	return from_cell(o)
}

error_is_error :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return from_bool(is_kind(arg(args, argc, 0), .Error)), true
}

error_proto_to_string :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	if !is_object(this) { return throw_type(vm, "Error.prototype.toString requires that 'this' be an Object") }
	name, message := str_from_utf8(vm, "Error"), empty_string(vm)
	v := get(vm, this, vm.names.name) or_return
	if v != UNDEFINED { name = to_str(vm, v) or_return }
	v = get(vm, this, vm.names.message) or_return
	if v != UNDEFINED { message = to_str(vm, v) or_return }
	if name.len == 0 { return from_cell(message), true }
	if message.len == 0 { return from_cell(name), true }
	sb: Str_Builder
	sb_init(vm, &sb)
	sb_str(&sb, name)
	sb_ascii(&sb, ": ")
	sb_str(&sb, message)
	s := sb_finish(&sb) or_return
	return from_cell(s), true
}

@(private="file")
build_error_ctor :: proc "contextless" (vm: ^VM, o: ^Object) {
	ctor_open(vm, o, 3)
	def_fn(vm, o, "isError", 1, error_is_error)
	def_fn(vm, o, "captureStackTrace", 2, error_capture_stack_trace)
	put(vm, o, vm.names.stackTraceLimit, from_int(STACK_TRACE_LIMIT), ATTR_DEFAULT)
}

@(private="file")
build_error_proto :: proc "contextless" (vm: ^VM, o: ^Object) {
	is_base := o == vm.protos[.Error]
	p := proto_open(vm, o, is_base ? 4 : 2)
	put(vm, o, vm.names.name, from_cell((^Native_Function)(vm.ctors[p]).name), ATTR_HIDDEN)
	put(vm, o, vm.names.message, from_cell(empty_string(vm)), ATTR_HIDDEN)
	if !is_base { return }
	def_fn(vm, o, "toString", 0, error_proto_to_string)
	def_getter(vm, o, "stack", error_stack_get, error_stack_set)
}

@(private="file")
init_error_type :: proc(vm: ^VM, p: Proto, name: string, length: int, call_fn, construct_fn: Native_Fn) {
	is_base := p == .Error
	object_lazy(vm, is_base ? vm.protos[.Object] : vm.protos[.Error], build_error_proto, p)
	f := ctor_global(vm, p, name, length, call_fn, construct_fn, is_base ? build_error_ctor : build_ctor, is_base ? nil : vm.ctors[.Error])
	f.data[0] = from_int(i32(p))
}

init_error :: proc(vm: ^VM) {
	init_error_type(vm, .Error, "Error", 1, error_call, error_construct)
	init_error_type(vm, .Type_Error, "TypeError", 1, error_call, error_construct)
	init_error_type(vm, .Range_Error, "RangeError", 1, error_call, error_construct)
	init_error_type(vm, .Syntax_Error, "SyntaxError", 1, error_call, error_construct)
	init_error_type(vm, .Reference_Error, "ReferenceError", 1, error_call, error_construct)
	init_error_type(vm, .Eval_Error, "EvalError", 1, error_call, error_construct)
	init_error_type(vm, .URI_Error, "URIError", 1, error_call, error_construct)
	init_error_type(vm, .Aggregate_Error, "AggregateError", 2, aggregate_error_call, aggregate_error_construct)
	init_error_type(vm, .Suppressed_Error, "SuppressedError", 3, suppressed_error_call, suppressed_error_construct)
}
