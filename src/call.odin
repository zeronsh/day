package day

is_constructor :: #force_inline proc "contextless" (v: Value) -> bool { return is_object(v) && .Constructor in as_cell(v).flags }

new_closure :: proc "contextless" (vm: ^VM, code: ^Code) -> ^Function {
	kind := Proto.Function
	if .Generator in code.cflags {
		kind = .Async in code.cflags ? .Async_Generator_Function : .Generator_Function
	} else if .Async in code.cflags { kind = .Async_Function }
	f := (^Function)(new_object_kind(vm, .Function, size_of(Function) + 8 * int(code.n_upvals), vm.protos[kind]))
	f.code = code
	f.flags += {.Callable, .Exotic}
	if .No_Construct not_in code.cflags { f.flags += {.Constructor} }
	return f
}

call :: proc "contextless" (vm: ^VM, fn: Value, this: Value, args: ..Value) -> (Value, bool) {
	return call_ptr(vm, fn, this, raw_data(args), len(args))
}

call_ptr :: proc "contextless" (vm: ^VM, fn: Value, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	if !is_callable(fn) { return throw_type(vm, "%s is not a function", type_of(vm, fn)) }
	#partial switch as_cell(fn).kind {
	case .Function:
		f := (^Function)(as_object(fn))
		if .Class_Ctor in f.flags { return throw_type(vm, "Class constructor %s cannot be invoked without 'new'", f.code.name) }
		return call_js(vm, f, this, args, argc)
	case .Native_Function:
		f := (^Native_Function)(as_object(fn))
		if native_stack_low(vm) { return throw_range(vm, "Maximum call stack size exceeded") }
		saved := vm.callee
		vm.callee = f
		v, ok := f.call(vm, this, args, argc)
		vm.callee = saved
		return v, ok
	}
	return throw_type(vm, "not callable")
}

call_js :: proc "contextless" (vm: ^VM, fn: ^Function, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	f := frame_open(vm, fn, EMPTY) or_return
	if uintptr(f[argc:]) > uintptr(vm.stack_limit) { return throw_range(vm, "Maximum call stack size exceeded") }
	f[0] = this
	for j in 0 ..< argc { f[1 + j] = args[j] }
	for j in argc ..< int(fn.code.nparams) { f[1 + j] = UNDEFINED }
	vm.argc = argc
	return frame_run(vm, f, fn.code.ins)
}

construct :: proc "contextless" (vm: ^VM, fn: Value, new_target: Value, args: ..Value) -> (Value, bool) { todo("construct") }
