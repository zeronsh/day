package day

Dispose_Call :: enum i32 { Method, Method_Ignore_Result, Adopted, Deferred, Await_Only }

Disposable_Stack :: struct {
	using obj: Object,
	resources: ^Object,
	disposed:  bool,
	async:     bool,
}

DISPOSE_KIND, DISPOSE_VALUE, DISPOSE_METHOD, DISPOSE_SLOTS :: 0, 1, 2, 3

@(private="file")
stack_create :: proc "contextless" (vm: ^VM, proto: ^Object, async: bool) -> ^Disposable_Stack {
	s := (^Disposable_Stack)(new_object_kind(vm, .Disposable_Stack, size_of(Disposable_Stack), proto))
	s.async = async
	list := new_array(vm, 0)
	s.resources = list
	barrier(vm, s, from_cell(list))
	return s
}

@(private="file")
stack_construct :: proc "contextless" (vm: ^VM, new_target: Value, p: Proto) -> (res: Value, ok: bool) {
	proto := proto_from_ctor(vm, new_target, p) or_return
	return from_cell(stack_create(vm, proto, p == .Async_Disposable_Stack)), true
}

disposable_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return stack_construct(vm, this, .Disposable_Stack) }
async_disposable_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return stack_construct(vm, this, .Async_Disposable_Stack) }

@(private="file")
stack_brand :: proc "contextless" (vm: ^VM, this: Value, async: bool) -> (s: ^Disposable_Stack, ok: bool) {
	if is_kind(this, .Disposable_Stack) {
		s = (^Disposable_Stack)(as_object(this))
		if s.async == async { return s, true }
	}
	throw_type(vm, "%s is not %s", this, async ? "an AsyncDisposableStack" : "a DisposableStack")
	return nil, false
}

@(private="file")
stack_active :: proc "contextless" (vm: ^VM, this: Value, async: bool) -> (s: ^Disposable_Stack, ok: bool) {
	s = stack_brand(vm, this, async) or_return
	if s.disposed { throw_reference(vm, "Stack has already been disposed"); return nil, false }
	return s, true
}

@(private="file")
resource_push :: proc "contextless" (vm: ^VM, s: ^Disposable_Stack, kind: Dispose_Call, value, method: Value) {
	array_push(vm, s.resources, from_int(i32(kind)))
	array_push(vm, s.resources, value)
	array_push(vm, s.resources, method)
}

@(private="file")
stack_use :: proc "contextless" (vm: ^VM, this, value: Value, async: bool) -> (res: Value, ok: bool) {
	s := stack_active(vm, this, async) or_return
	if is_nullish(value) {
		if async { resource_push(vm, s, .Await_Only, UNDEFINED, UNDEFINED) }
		return value, true
	}
	if !is_object(value) { return throw_type(vm, "%s is not an object", value) }
	kind := Dispose_Call.Method
	method := UNDEFINED
	if async { method = get_method(vm, value, vm.names.Symbol_asyncDispose) or_return }
	if method == UNDEFINED {
		if async { kind = .Method_Ignore_Result }
		method = get_method(vm, value, vm.names.Symbol_dispose) or_return
	}
	if method == UNDEFINED { return throw_type(vm, "%s is not disposable", value) }
	resource_push(vm, s, kind, value, method)
	return value, true
}

@(private="file")
stack_adopt :: proc "contextless" (vm: ^VM, this, value, fn: Value, async: bool) -> (res: Value, ok: bool) {
	s := stack_active(vm, this, async) or_return
	require_callable(vm, fn) or_return
	resource_push(vm, s, .Adopted, value, fn)
	return value, true
}

@(private="file")
stack_defer :: proc "contextless" (vm: ^VM, this, fn: Value, async: bool) -> (res: Value, ok: bool) {
	s := stack_active(vm, this, async) or_return
	require_callable(vm, fn) or_return
	resource_push(vm, s, .Deferred, UNDEFINED, fn)
	return UNDEFINED, true
}

@(private="file")
stack_move :: proc "contextless" (vm: ^VM, this: Value, async: bool) -> (res: Value, ok: bool) {
	s := stack_active(vm, this, async) or_return
	moved := stack_create(vm, vm.protos[async ? .Async_Disposable_Stack : .Disposable_Stack], async)
	s.resources, moved.resources = moved.resources, s.resources
	barrier(vm, s, from_cell(s.resources))
	barrier(vm, moved, from_cell(moved.resources))
	s.disposed = true
	return from_cell(moved), true
}

resource_pop :: proc "contextless" (list: ^Object) -> (kind: Dispose_Call, value, method: Value, found: bool) {
	h := elem_hdr(list)
	if h.len == 0 { return }
	r := list.bf[h.len - DISPOSE_SLOTS:]
	kind, value, method = Dispose_Call(as_int(r[DISPOSE_KIND])), r[DISPOSE_VALUE], r[DISPOSE_METHOD]
	for i in 0 ..< DISPOSE_SLOTS { r[i] = EMPTY }
	h.len -= DISPOSE_SLOTS
	return kind, value, method, true
}

resource_dispose :: proc "contextless" (vm: ^VM, kind: Dispose_Call, value, method: Value) -> (Value, bool) {
	switch kind {
	case .Method, .Method_Ignore_Result: return call(vm, method, value)
	case .Adopted:    return call(vm, method, UNDEFINED, value)
	case .Deferred:   return call(vm, method, UNDEFINED)
	case .Await_Only:
	}
	return UNDEFINED, true
}

take_exception :: proc "contextless" (vm: ^VM) -> Value {
	e := vm.exception
	vm.exception = EMPTY
	return e
}

disposable_dispose :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	s := stack_brand(vm, this, false) or_return
	if s.disposed { return UNDEFINED, true }
	s.disposed = true
	pending := EMPTY
	for {
		kind, value, method, found := resource_pop(s.resources)
		if !found { break }
		if _, called := resource_dispose(vm, kind, value, method); !called {
			e := take_exception(vm)
			pending = pending == EMPTY ? e : new_suppressed_error(vm, e, pending)
		}
	}
	if pending != EMPTY { return throw_value(vm, pending) }
	return UNDEFINED, true
}

disposable_use :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return stack_use(vm, this, arg(args, argc, 0), false) }
disposable_adopt :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return stack_adopt(vm, this, arg(args, argc, 0), arg(args, argc, 1), false) }
disposable_defer :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return stack_defer(vm, this, arg(args, argc, 0), false) }
disposable_move :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return stack_move(vm, this, false) }
disposable_disposed :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	s := stack_brand(vm, this, false) or_return
	return from_bool(s.disposed), true
}

async_disposable_use :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return stack_use(vm, this, arg(args, argc, 0), true) }
async_disposable_adopt :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return stack_adopt(vm, this, arg(args, argc, 0), arg(args, argc, 1), true) }
async_disposable_defer :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return stack_defer(vm, this, arg(args, argc, 0), true) }
async_disposable_move :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return stack_move(vm, this, true) }
async_disposable_disposed :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	s := stack_brand(vm, this, true) or_return
	return from_bool(s.disposed), true
}

init_disposable :: proc(vm: ^VM) {
	def_ctor(vm, .Disposable_Stack, "DisposableStack", 0, nil, disposable_construct, nil)
	proto := vm.protos[.Disposable_Stack]
	def_fn(vm, proto, "adopt", 2, disposable_adopt)
	def_fn(vm, proto, "defer", 1, disposable_defer)
	dispose := def_fn(vm, proto, "dispose", 0, disposable_dispose)
	def_fn(vm, proto, "move", 0, disposable_move)
	def_fn(vm, proto, "use", 1, disposable_use)
	def_getter(vm, proto, "disposed", disposable_disposed)
	def_value(vm, proto, "@@dispose", from_cell(dispose))
	def_tag(vm, proto, "DisposableStack")

	def_ctor(vm, .Async_Disposable_Stack, "AsyncDisposableStack", 0, nil, async_disposable_construct, nil)
	proto = vm.protos[.Async_Disposable_Stack]
	def_fn(vm, proto, "adopt", 2, async_disposable_adopt)
	def_fn(vm, proto, "defer", 1, async_disposable_defer)
	def_fn(vm, proto, "move", 0, async_disposable_move)
	def_fn(vm, proto, "use", 1, async_disposable_use)
	def_getter(vm, proto, "disposed", async_disposable_disposed)
	def_tag(vm, proto, "AsyncDisposableStack")
}
