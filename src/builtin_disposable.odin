package day

Dispose_Call :: enum i32 { Method, Method_Sync, Method_Ignore_Result, Adopted, Deferred, Await_Only }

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
resource_push :: proc "contextless" (vm: ^VM, list: ^Object, kind: Dispose_Call, value, method: Value) {
	array_push_all(vm, list, from_int(i32(kind)), value, method)
}

@(private="file")
resource_add :: proc "contextless" (vm: ^VM, list: ^Object, value: Value, async: bool) -> (ok: bool) {
	if is_nullish(value) {
		if async { resource_push(vm, list, .Await_Only, UNDEFINED, UNDEFINED) }
		return true
	}
	if !is_object(value) { throw_type(vm, "%s is not an object", value); return false }
	kind := async ? Dispose_Call.Method : .Method_Sync
	method := UNDEFINED
	if async { method = get_method(vm, value, vm.names.Symbol_asyncDispose) or_return }
	if method == UNDEFINED {
		if async { kind = .Method_Ignore_Result }
		method = get_method(vm, value, vm.names.Symbol_dispose) or_return
	}
	if method == UNDEFINED { throw_type(vm, "%s is not disposable", value); return false }
	resource_push(vm, list, kind, value, method)
	return true
}

@(private="file")
stack_use :: proc "contextless" (vm: ^VM, this, value: Value, async: bool) -> (res: Value, ok: bool) {
	s := stack_active(vm, this, async) or_return
	resource_add(vm, s.resources, value, async) or_return
	return value, true
}

@(private="file")
stack_adopt :: proc "contextless" (vm: ^VM, this, value, fn: Value, async: bool) -> (res: Value, ok: bool) {
	s := stack_active(vm, this, async) or_return
	require_callable(vm, fn) or_return
	resource_push(vm, s.resources, .Adopted, value, fn)
	return value, true
}

@(private="file")
stack_defer :: proc "contextless" (vm: ^VM, this, fn: Value, async: bool) -> (res: Value, ok: bool) {
	s := stack_active(vm, this, async) or_return
	require_callable(vm, fn) or_return
	resource_push(vm, s.resources, .Deferred, UNDEFINED, fn)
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
	case .Method, .Method_Sync, .Method_Ignore_Result: return call(vm, method, value)
	case .Adopted:    return call(vm, method, UNDEFINED, value)
	case .Deferred:   return call(vm, method, UNDEFINED)
	case .Await_Only:
	}
	return UNDEFINED, true
}

@(private="file")
dispose_suppress :: proc "contextless" (vm: ^VM, pending, error: Value) -> Value {
	return pending == EMPTY ? error : new_suppressed_error(vm, error, pending)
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
			pending = dispose_suppress(vm, pending, e)
		}
	}
	if pending != EMPTY { return throw_value(vm, pending) }
	return UNDEFINED, true
}

@(private="file")
dispose_await :: proc "contextless" (vm: ^VM, p: ^Promise, list: ^Object, pending, v: Value) -> (ok: bool) {
	target := await_target(vm, v) or_return
	await_on(vm, target, v, new_reaction(vm, p, dispose_resume, pending, from_cell(list)))
	return true
}

@(private="file")
dispose_resume :: proc "contextless" (vm: ^VM, r: ^Reaction, v: Value, rejected: bool) -> bool {
	pending := rejected ? dispose_suppress(vm, r.a, v) : r.a
	dispose_advance(vm, (^Promise)(r.target), as_object(r.b), pending, true)
	return true
}

@(private="file")
dispose_advance :: proc "contextless" (vm: ^VM, p: ^Promise, list: ^Object, pending: Value, awaited: bool) {
	pending := pending
	needs_await := false
	for {
		kind, value, method, found := resource_pop(list)
		if !found { break }
		if kind == .Await_Only { needs_await = true; continue }
		result, ok := resource_dispose(vm, kind, value, method)
		if kind == .Method_Ignore_Result {
			result = ok ? UNDEFINED : dispose_rejected(vm, take_exception(vm))
			ok = true
		}
		if ok && dispose_await(vm, p, list, pending, result) { return }
		pending = dispose_suppress(vm, pending, take_exception(vm))
	}
	if needs_await && !awaited {
		dispose_await(vm, p, list, pending, UNDEFINED)
		return
	}
	if pending == EMPTY { promise_resolve(vm, p, UNDEFINED) } else { promise_reject(vm, p, pending) }
}

async_disposable_dispose :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	p := promise_new(vm)
	s, ok := stack_brand(vm, this, true)
	switch {
	case !ok:        promise_reject(vm, p, take_exception(vm))
	case s.disposed: promise_resolve(vm, p, UNDEFINED)
	case:
		s.disposed = true
		dispose_advance(vm, p, s.resources, EMPTY, false)
	}
	return from_cell(p), true
}

@(private="file")
async_iterator_disposed :: proc "contextless" (vm: ^VM, r: ^Reaction, v: Value, rejected: bool) -> bool {
	p := (^Promise)(r.target)
	if rejected { promise_reject(vm, p, v) } else { promise_resolve(vm, p, UNDEFINED) }
	return true
}

@(private="file")
async_iterator_return :: proc "contextless" (vm: ^VM, p: ^Promise, this: Value) -> (ok: bool) {
	fn := get_method(vm, this, vm.names.return_) or_return
	if fn == UNDEFINED { promise_resolve(vm, p, UNDEFINED); return true }
	v := call(vm, fn, this) or_return
	target := await_target(vm, v) or_return
	await_on(vm, target, v, new_reaction(vm, p, async_iterator_disposed, UNDEFINED, UNDEFINED))
	return true
}

async_iterator_dispose :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	p := promise_new(vm)
	if !async_iterator_return(vm, p, this) { promise_reject(vm, p, take_exception(vm)) }
	return from_cell(p), true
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

USING_LIST, USING_ERROR, USING_AWAIT :: 0, 1, 2
Using_Await :: enum i32 { None, Needed, Done }

op_using_open :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> bool {
	s := r[ins_a(i):]
	s[USING_LIST], s[USING_ERROR], s[USING_AWAIT] = from_cell(new_array(vm, 0)), EMPTY, from_int(i32(Using_Await.None))
	return true
}

op_using_add :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> bool {
	return resource_add(vm, as_object(r[ins_a(i)]), r[ins_b(i)], ins_x(i) != 0)
}

op_using_fail :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> bool {
	s := r[ins_a(i):]
	s[USING_ERROR] = dispose_suppress(vm, s[USING_ERROR], r[ins_b(i)])
	return true
}

op_using_step :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (offset: int, ok: bool) {
	s := r[ins_a(i):]
	list := as_object(s[USING_LIST])
	for {
		n := elem_hdr(list).len
		needed := Using_Await(as_int(s[USING_AWAIT])) == .Needed
		if needed && (n == 0 || Dispose_Call(as_int(list.bf[n - DISPOSE_SLOTS + DISPOSE_KIND])) == .Method_Sync) {
			s[USING_AWAIT] = from_int(i32(Using_Await.None))
			r[ins_b(i)] = UNDEFINED
			return ins_sc(i), true
		}
		kind, value, method, found := resource_pop(list)
		if !found { break }
		if kind == .Await_Only {
			if Using_Await(as_int(s[USING_AWAIT])) == .None { s[USING_AWAIT] = from_int(i32(Using_Await.Needed)) }
			continue
		}
		result, called := resource_dispose(vm, kind, value, method)
		if !called && kind != .Method_Ignore_Result {
			s[USING_ERROR] = dispose_suppress(vm, s[USING_ERROR], take_exception(vm))
			continue
		}
		if kind == .Method_Sync { continue }
		if kind == .Method_Ignore_Result { result = called ? UNDEFINED : dispose_rejected(vm, take_exception(vm)) }
		s[USING_AWAIT] = from_int(i32(Using_Await.Done))
		r[ins_b(i)] = result
		return ins_sc(i), true
	}
	if s[USING_ERROR] != EMPTY {
		throw_value(vm, s[USING_ERROR])
		return 0, false
	}
	return 0, true
}

@(private="file")
dispose_rejected :: proc "contextless" (vm: ^VM, reason: Value) -> Value {
	p := promise_new(vm)
	promise_reject(vm, p, reason)
	return from_cell(p)
}

register_using_ops :: proc(d: Dispatch) {
	d[Op.UsingOpen] = slow(op_using_open, 0)
	d[Op.UsingAdd] = slow(op_using_add, 0)
	d[Op.UsingFail] = slow(op_using_fail, 0)
	d[Op.UsingStep] = slow_jump(op_using_step, 0)
}

@(private = "file")
build_disposable :: proc "contextless" (vm: ^VM, o: ^Object) {
	proto_open(vm, o, 8)
	def_fn(vm, o, "adopt", 2, disposable_adopt)
	def_fn(vm, o, "defer", 1, disposable_defer)
	dispose := def_fn(vm, o, "dispose", 0, disposable_dispose)
	def_fn(vm, o, "move", 0, disposable_move)
	def_fn(vm, o, "use", 1, disposable_use)
	def_getter(vm, o, "disposed", disposable_disposed)
	def_value(vm, o, "@@dispose", from_cell(dispose))
	def_tag(vm, o, "DisposableStack")
}

@(private = "file")
build_async_disposable :: proc "contextless" (vm: ^VM, o: ^Object) {
	proto_open(vm, o, 8)
	def_fn(vm, o, "adopt", 2, async_disposable_adopt)
	def_fn(vm, o, "defer", 1, async_disposable_defer)
	dispose := def_fn(vm, o, "disposeAsync", 0, async_disposable_dispose)
	def_fn(vm, o, "move", 0, async_disposable_move)
	def_fn(vm, o, "use", 1, async_disposable_use)
	def_getter(vm, o, "disposed", async_disposable_disposed)
	def_value(vm, o, "@@asyncDispose", from_cell(dispose))
	def_tag(vm, o, "AsyncDisposableStack")
}

init_disposable :: proc(vm: ^VM) {
	object_lazy(vm, vm.protos[.Object], build_disposable, .Disposable_Stack)
	ctor_global(vm, .Disposable_Stack, "DisposableStack", 0, nil, disposable_construct)
	object_lazy(vm, vm.protos[.Object], build_async_disposable, .Async_Disposable_Stack)
	ctor_global(vm, .Async_Disposable_Stack, "AsyncDisposableStack", 0, nil, async_disposable_construct)
}
