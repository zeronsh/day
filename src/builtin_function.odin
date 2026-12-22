package day


fn_materialize :: proc "contextless" (vm: ^VM, o: ^Object) {
	if .Exotic not_in o.flags { return }
	o.flags -= {.Exotic}
	#partial switch o.kind {
	case .Native_Function:
		f := (^Native_Function)(o)
		put(vm, o, vm.names.length, from_int(i32(f.length)), {.Configurable})
		put(vm, o, vm.names.name, from_cell(f.name), {.Configurable})
	case .Bound_Function:
		f := (^Bound_Function)(o)
		put(vm, o, vm.names.length, f.length, {.Configurable})
		name, fits := str_concat(vm, str_from_latin1(vm, transmute([]u8)string("bound ")), f.name)
		if !fits && vm.heap.str_max - int(f.name.len) >= 6 {
			take_exception(vm)
			memory_refuse(vm)
		}
		put(vm, o, vm.names.name, from_cell(fits ? name : f.name), {.Configurable})
	case .Function:
		code := (^Function)(o).code
		put(vm, o, vm.names.length, from_int(i32(code.length)), {.Configurable})
		name := code.name
		if name == nil { name = empty_string(vm) }
		put(vm, o, vm.names.name, from_cell(name), {.Configurable})
		if .Class_Ctor in code.cflags { return }
		if .Generator in code.cflags {
			proto := vm.protos[.Async in code.cflags ? .Async_Generator : .Generator]
			put(vm, o, vm.names.prototype, from_cell(new_object(vm, proto, 0)), {.Writable})
		} else if .Constructor in o.flags {
			proto := new_object(vm, vm.protos[.Object])
			put(vm, proto, vm.names.constructor, from_cell(o), ATTR_HIDDEN)
			put(vm, o, vm.names.prototype, from_cell(proto), {.Writable})
		}
	}
}

Dynamic_Kind :: enum u8 { Normal, Generator, Async, Async_Generator }

@(rodata)
DYNAMIC_PREFIX := [Dynamic_Kind]string{
	.Normal          = "function anonymous(",
	.Generator       = "function* anonymous(",
	.Async           = "async function anonymous(",
	.Async_Generator = "async function* anonymous(",
}

@(rodata)
DYNAMIC_PROTO := [Dynamic_Kind]Proto{
	.Normal          = .Function,
	.Generator       = .Generator_Function,
	.Async           = .Async_Function,
	.Async_Generator = .Async_Generator_Function,
}

create_dynamic_function :: proc "contextless" (vm: ^VM, new_target: Value, args: [^]Value, argc: int, kind: Dynamic_Kind) -> (res: Value, ok: bool) {
	new_target := new_target
	if !is_object(new_target) { new_target = from_cell(vm.callee) }
	eval_allowed(vm) or_return
	sb: Str_Builder
	sb_init(vm, &sb)
	for i in 0 ..< argc - 1 {
		if i > 0 { sb_unit(&sb, ',') }
		s := to_str(vm, args[i]) or_return
		sb_str(&sb, s)
	}
	params_str := sb_finish(&sb) or_return
	body_str := empty_string(vm)
	if argc > 0 { body_str = to_str(vm, args[argc - 1]) or_return }

	context = vm.ctx
	heap_require(vm, int(params_str.len + body_str.len) * 4) or_return
	params, body := str_view(vm, params_str), str_view(vm, body_str)
	parts := [?]string{DYNAMIC_PREFIX[kind], "\n) {\n", "\n}"}
	params_at := len(parts[0])
	body_at := params_at + view_utf8_len(params) + len(parts[1])
	end := body_at + view_utf8_len(body)
	text := make_or_throw(vm, u8, end + len(parts[2])) or_return
	copy(text, parts[0])
	view_utf8_fill(params, raw_data(text[params_at:]))
	copy(text[body_at - len(parts[1]):], parts[1])
	view_utf8_fill(body, raw_data(text[body_at:]))
	copy(text[end:], parts[2])
	params_end := Pos(body_at - len(parts[1]) + 1)
	code := compile_source(vm, "anonymous", string(text), {goal = .Function_Body, params_end = params_end}, true) or_return
	fn := call(vm, from_cell(new_closure(vm, code)), UNDEFINED) or_return
	proto := proto_from_ctor(vm, new_target, DYNAMIC_PROTO[kind]) or_return
	if proto != vm.protos[DYNAMIC_PROTO[kind]] { set_prototype_of(vm, as_object(fn), proto) or_return }
	return fn, true
}

function_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return create_dynamic_function(vm, this, args, argc, .Normal)
}
function_call :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return create_dynamic_function(vm, UNDEFINED, args, argc, .Normal)
}
generator_function_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return create_dynamic_function(vm, this, args, argc, .Generator)
}
generator_function_call :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return create_dynamic_function(vm, UNDEFINED, args, argc, .Generator)
}
async_function_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return create_dynamic_function(vm, this, args, argc, .Async)
}
async_function_call :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return create_dynamic_function(vm, UNDEFINED, args, argc, .Async)
}
async_generator_function_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return create_dynamic_function(vm, this, args, argc, .Async_Generator)
}
async_generator_function_call :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return create_dynamic_function(vm, UNDEFINED, args, argc, .Async_Generator)
}

eval_allowed :: proc "contextless" (vm: ^VM) -> bool {
	if vm.builtins.eval_denied { throw_eval(vm, "Code generation from strings is not allowed here") }
	return !vm.builtins.eval_denied
}

indirect_eval :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	v := arg(args, argc, 0)
	if !is_string(v) { return v, true }
	eval_allowed(vm) or_return
	context = vm.ctx
	text := source_text(vm, as_string(v)) or_return
	code := compile_source(vm, "eval", text, {goal = .Eval}, true) or_return
	return call(vm, from_cell(new_closure(vm, code)), UNDEFINED)
}

function_proto_call :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	if !is_callable(this) { return throw_type(vm, "Function.prototype.call was called on %s, which is not a function", this) }
	if argc == 0 { return call(vm, this, UNDEFINED) }
	return call(vm, this, args[0], ..args[1:argc])
}

function_proto_apply :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	if !is_callable(this) { return throw_type(vm, "Function.prototype.apply was called on %s, which is not a function", this) }
	list_arg := arg(args, argc, 1)
	if is_nullish(list_arg) { return call(vm, this, arg(args, argc, 0)) }
	list := array_like_to_list(vm, list_arg) or_return
	return call_with_list(vm, this, arg(args, argc, 0), list)
}

function_proto_bind :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	if !is_callable(this) { return throw_type(vm, "Bind must be called on a function") }
	target := as_object(this)
	proto := get_prototype_of(vm, target) or_return
	n := max(argc - 1, 0)
	bound := cast(^Bound_Function)new_object_kind(vm, .Bound_Function, size_of(Bound_Function) + n * size_of(Value), proto)
	bound.target = target
	bound.this = arg(args, argc, 0)
	bound.length = from_int(0)
	bound.n_args = n
	for i in 0 ..< n { bound_args(bound)[i] = args[i + 1] }
	bound.name = empty_string(vm)
	bound.flags += {.Callable, .Exotic} + (target.flags & {.Constructor})
	if target.kind == .Function && .Exotic in target.flags {
		code := (^Function)(target).code
		bound.length = from_int(i32(max(int(code.length) - n, 0)))
		if code.name != nil { bound.name = code.name }
		return from_cell(bound), true
	}
	has := has_own(vm, target, vm.names.length) or_return
	if has {
		v := get_from(vm, target, vm.names.length, this) or_return
		if is_number(v) {
			length := to_integer(vm, v) or_return
			bound.length = from_f64(max(length - f64(n), 0))
		}
	}
	name := get_from(vm, target, vm.names.name, this) or_return
	if is_string(name) { bound.name = as_string(name) }
	barrier(vm, bound, from_cell(bound.name))
	return from_cell(bound), true
}

@(private="file")
is_property_name :: proc "contextless" (vm: ^VM, name: ^String) -> bool {
	view := str_view(vm, name)
	if view.l1 == nil || view.len == 0 { return false }
	text := string(view.l1[:view.len])
	if len(text) > 4 && (text[:4] == "get " || text[:4] == "set ") { text = text[4:] }
	if text[0] == '[' { return text[len(text) - 1] == ']' }
	if text[0] >= '0' && text[0] <= '9' { return false }
	for i in 0 ..< len(text) {
		switch text[i] {
		case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '_', '$':
		case: return false
		}
	}
	return true
}

function_proto_to_string :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	if !is_callable(this) { return throw_type(vm, "Function.prototype.toString requires that 'this' be a Function") }
	o := as_object(this)
	if o.kind == .Function {
		code := (^Function)(o).code
		if code.source != nil && code.end > code.pos {
			return from_cell(str_from_utf8(vm, code.source.text[code.pos:code.end])), true
		}
	}
	sb: Str_Builder
	sb_init(vm, &sb)
	sb_ascii(&sb, "function ")
	name := o.kind == .Native_Function ? (^Native_Function)(o).name : o.kind == .Function ? (^Function)(o).code.name : nil
	if name != nil && is_property_name(vm, name) { sb_str(&sb, name) }
	sb_ascii(&sb, "() { [native code] }")
	s := sb_finish(&sb) or_return
	return from_cell(s), true
}

ordinary_has_instance :: proc "contextless" (vm: ^VM, c: Value, v: Value) -> (yes: bool, ok: bool) {
	if !is_callable(c) { return false, true }
	if as_object(c).kind == .Bound_Function {
		if native_stack_low(vm) { throw_stack_overflow(vm); return }
		return instance_of(vm, v, from_cell((^Bound_Function)(as_object(c)).target))
	}
	if !is_object(v) { return false, true }
	proto := get(vm, c, vm.names.prototype) or_return
	if !is_object(proto) {
		throw_type(vm, "Function has non-object prototype in instanceof check")
		return false, false
	}
	o := as_object(v)
	for {
		o = get_prototype_of(vm, o) or_return
		if o == nil { return false, true }
		if o == as_object(proto) { return true, true }
	}
}

instance_of :: proc "contextless" (vm: ^VM, v, c: Value) -> (yes: bool, ok: bool) {
	if !is_object(c) {
		throw_type(vm, "Right-hand side of 'instanceof' is not an object")
		return false, false
	}
	method := get(vm, c, vm.names.Symbol_hasInstance) or_return
	if !is_nullish(method) {
		if !is_callable(method) {
			throw_type(vm, "Symbol.hasInstance is not a function")
			return false, false
		}
		r := call(vm, method, c, v) or_return
		return to_bool(r), true
	}
	if !is_callable(c) {
		throw_type(vm, "Right-hand side of 'instanceof' is not callable")
		return false, false
	}
	return ordinary_has_instance(vm, c, v)
}

function_proto_has_instance :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	yes := ordinary_has_instance(vm, this, arg(args, argc, 0)) or_return
	return from_bool(yes), true
}

throw_restricted :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	if is_kind(this, .Function) && (^Function)(as_object(this)).code.cflags & {.Strict, .Arrow, .Method, .Generator, .Async, .Class_Ctor} == {} { return UNDEFINED, true }
	return throw_type(vm, "'caller', 'callee', and 'arguments' properties may not be accessed on strict mode functions or the arguments objects for calls to them")
}

@(private="file", rodata)
dynamic_kinds := [?]struct { proto, instance: Proto, has_instance: bool, name: string } {
	{.Generator_Function, .Generator, true, "GeneratorFunction"},
	{.Async_Function, .Object, false, "AsyncFunction"},
	{.Async_Generator_Function, .Async_Generator, true, "AsyncGeneratorFunction"},
}

@(private="file")
build_dynamic_proto :: proc "contextless" (vm: ^VM, o: ^Object) {
	for kind in dynamic_kinds {
		if vm.protos[kind.proto] != o { continue }
		build_open(vm, o, kind.has_instance ? 3 : 2)
		put(vm, o, vm.names.constructor, from_cell(vm.ctors[kind.proto]), {.Configurable})
		if kind.has_instance { put(vm, o, vm.names.prototype, from_cell(vm.protos[kind.instance]), {.Configurable}) }
		def_tag(vm, o, kind.name)
	}
}

build_function_proto :: proc "contextless" (vm: ^VM, o: ^Object) {
	build_open(vm, o, 10)
	put(vm, o, vm.names.length, from_int(0), {.Configurable})
	put(vm, o, vm.names.name, from_cell(empty_string(vm)), {.Configurable})
	put(vm, o, vm.names.constructor, from_cell(vm.ctors[.Function]), ATTR_HIDDEN)
	def_fn(vm, o, "apply", 2, function_proto_apply)
	def_fn(vm, o, "bind", 1, function_proto_bind)
	def_fn(vm, o, "call", 1, function_proto_call)
	def_fn(vm, o, "toString", 0, function_proto_to_string)
	has_instance := native_alloc(vm, str_from_utf8(vm, "[Symbol.hasInstance]"), 1, function_proto_has_instance)
	put(vm, o, vm.names.Symbol_hasInstance, from_cell(has_instance), {})

	thrower := native_alloc(vm, empty_string(vm), 0, throw_restricted)
	thrower.flags -= {.Exotic}
	put(vm, thrower, vm.names.length, from_int(0), {})
	put(vm, thrower, vm.names.name, from_cell(empty_string(vm)), {})
	prevent_extensions(vm, thrower)
	vm.builtins.throw_type_error = thrower
	restricted := Prop_Desc{mask = {.Enumerable, .Configurable}, attrs = {.Configurable}, value = EMPTY, get = from_cell(thrower), set = from_cell(thrower)}
	define_own(vm, o, vm.names.caller, restricted, false)
	define_own(vm, o, vm.names.arguments, restricted, false)
}

init_function :: proc(vm: ^VM) {
	base := ctor_global(vm, .Function, "Function", 1, function_call, function_construct)
	object_lazy(vm, vm.protos[.Object], build_iterator_proto, .Iterator)
	object_lazy(vm, vm.protos[.Object], build_async_iterator_proto, .Async_Iterator)
	object_lazy(vm, vm.protos[.Iterator], build_generator_proto, .Generator)
	object_lazy(vm, vm.protos[.Async_Iterator], build_async_generator_proto, .Async_Generator)
	for kind in dynamic_kinds { object_lazy(vm, vm.protos[.Function], build_dynamic_proto, kind.proto) }
	ctor_lazy(vm, .Generator_Function, "GeneratorFunction", 1, generator_function_call, generator_function_construct, parent = base)
	ctor_lazy(vm, .Async_Function, "AsyncFunction", 1, async_function_call, async_function_construct, parent = base)
	ctor_lazy(vm, .Async_Generator_Function, "AsyncGeneratorFunction", 1, async_generator_function_call, async_generator_function_construct, parent = base)
	vm.builtins.eval = def_fn(vm, vm.global, "eval", 1, indirect_eval)
}
