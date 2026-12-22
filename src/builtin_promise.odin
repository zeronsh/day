package day

Promise_Guard :: struct {
	instance_shape, proto_shape, ctor_shape: u32,
	ctor_slot, then_slot, species_slot:      int,
	then, species:                           Value,
	resolve:                                 ^Object,
}
Absent_Then :: struct { shape, epoch: u32 }
Promise_State_VM :: struct {
	guard:  Promise_Guard,
	absent: [8]Absent_Then,
}

promise_new :: #force_inline proc "contextless" (vm: ^VM) -> ^Promise {
	return (^Promise)(new_object_kind(vm, .Promise, size_of(Promise), vm.protos[.Promise]))
}

take_exception :: #force_inline proc "contextless" (vm: ^VM) -> Value {
	e := vm.exception
	vm.exception = EMPTY
	return e
}

@(private="file")
guard_refresh :: #force_no_inline proc "contextless" (vm: ^VM) {
	g := &vm.builtins.promise.guard
	proto, ctor := vm.protos[.Promise], vm.ctors[.Promise]
	g.proto_shape, g.ctor_shape = proto.shape, ctor.shape
	found: bool
	attrs: Prop_Attrs
	g.ctor_slot, attrs, found = shape_find(vm, Shape_Id(proto.shape), vm.names.constructor)
	if !found || .Accessor in attrs { g.ctor_slot = -1 }
	g.then_slot, attrs, found = shape_find(vm, Shape_Id(proto.shape), vm.names.then)
	if !found || .Accessor in attrs { g.then_slot = -1 }
	g.species_slot, attrs, found = shape_find(vm, Shape_Id(ctor.shape), vm.names.Symbol_species)
	if !found { g.species_slot = -1 }
}

@(private="file")
proto_guard :: #force_inline proc "contextless" (vm: ^VM) -> (g: ^Promise_Guard, proto: ^Object) {
	g = &vm.builtins.promise.guard
	proto = vm.protos[.Promise]
	if proto.shape != g.proto_shape { guard_refresh(vm) }
	return
}

@(private="file")
proto_then_pristine :: #force_inline proc "contextless" (vm: ^VM) -> bool {
	g, proto := proto_guard(vm)
	return g.then_slot >= 0 && slot_ptr(proto, g.then_slot)^ == g.then
}

@(private="file")
proto_ctor_pristine :: #force_inline proc "contextless" (vm: ^VM) -> bool {
	g, proto := proto_guard(vm)
	return g.ctor_slot >= 0 && slot_ptr(proto, g.ctor_slot)^ == from_cell(vm.ctors[.Promise])
}

@(private="file")
species_pristine :: #force_inline proc "contextless" (vm: ^VM) -> bool {
	g := &vm.builtins.promise.guard
	ctor := vm.ctors[.Promise]
	if ctor.shape != g.ctor_shape { guard_refresh(vm) }
	return g.species_slot >= 0 && slot_ptr(ctor, g.species_slot)^ == g.species
}

@(private="file")
is_plain_promise :: #force_inline proc "contextless" (vm: ^VM, p: ^Object) -> bool {
	return p.shape == vm.builtins.promise.guard.instance_shape
}

@(private="file")
then_is_builtin :: #force_inline proc "contextless" (vm: ^VM, p: ^Object) -> bool {
	return is_plain_promise(vm, p) && proto_then_pristine(vm)
}

@(private="file")
derives_plain :: #force_inline proc "contextless" (vm: ^VM, p: ^Object) -> bool {
	return is_plain_promise(vm, p) && proto_ctor_pristine(vm) && species_pristine(vm)
}

then_absent :: proc "contextless" (vm: ^VM, o: ^Object) -> bool {
	e := &vm.builtins.promise.absent[o.shape & 7]
	if e.shape == o.shape && e.epoch == vm.proto_epoch && .Exotic not_in o.flags { return true }
	for p := o; p != nil; {
		if .Exotic in p.flags { return false }
		if _, _, found := shape_find(vm, Shape_Id(p.shape), vm.names.then); found { return false }
		p = obj_proto(vm, p)
		if p != nil { mark_proto_cached(vm, p) }
	}
	e^ = {o.shape, cache_epoch(vm)}
	return true
}

promise_drop_caches :: proc "contextless" (vm: ^VM) { vm.builtins.promise.absent = {} }

@(private="file")
reaction_next :: #force_inline proc "contextless" (c: ^Cell) -> ^^Cell {
	return c.kind == .Internal ? &(^Reaction)(c).next : &(^Generator)(c).next
}

promise_react :: proc "contextless" (vm: ^VM, p: ^Promise, r: ^Cell) {
	when QUICKJS { if p.state == .Rejected && !p.handled { vm.embed.compat.rejection(vm, p, true) } }
	p.handled = true
	switch p.state {
	case .Fulfilled: job_push(vm, .Fulfilled, r, p.value)
	case .Rejected:  job_push(vm, .Rejected, r, p.value)
	case .Pending:
		link := reaction_next(r)
		if p.value == EMPTY {
			link^ = r
		} else {
			tail := as_cell(p.value)
			last := reaction_next(tail)
			link^ = last^
			last^ = r
			barrier(vm, tail, from_cell(r))
		}
		barrier(vm, r, from_cell(link^))
		p.value = from_cell(r)
		barrier(vm, p, p.value)
	}
}

@(private="file")
promise_settle :: proc "contextless" (vm: ^VM, p: ^Promise, v: Value, state: Promise_State) {
	tail := p.value
	p.value = v
	p.state = state
	barrier(vm, p, v)
	if tail == EMPTY {
		if state == .Rejected && !p.handled { track_rejection(vm, p) }
		return
	}
	kind := state == .Fulfilled ? Job_Kind.Fulfilled : Job_Kind.Rejected
	last := as_cell(tail)
	c := reaction_next(last)^
	for {
		link := reaction_next(c)
		following := link^
		link^ = nil
		job_push(vm, kind, c, v)
		if c == last { break }
		c = following
	}
}

promise_fulfill :: #force_inline proc "contextless" (vm: ^VM, p: ^Promise, v: Value) { promise_settle(vm, p, v, .Fulfilled) }
promise_reject :: #force_inline proc "contextless" (vm: ^VM, p: ^Promise, reason: Value) { promise_settle(vm, p, reason, .Rejected) }

promise_resolve :: proc "contextless" (vm: ^VM, p: ^Promise, v: Value) {
	if !is_object(v) {
		promise_fulfill(vm, p, v)
		return
	}
	o := as_object(v)
	if o == p {
		throw_type(vm, "Chaining cycle detected for promise")
		promise_reject(vm, p, take_exception(vm))
		return
	}
	if o.kind == .Promise {
		if then_is_builtin(vm, o) {
			job_push(vm, .Adopt, p, v)
			return
		}
	} else if then_absent(vm, o) {
		promise_fulfill(vm, p, v)
		return
	}
	then, ok := get(vm, v, vm.names.then)
	if !ok {
		promise_reject(vm, p, take_exception(vm))
	} else if is_callable(then) {
		enqueue_job(vm, thenable_job, from_cell(p), v, then)
	} else {
		promise_fulfill(vm, p, v)
	}
}

@(private="file")
thenable_job :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	resolve, reject := new_resolvers(vm, (^Promise)(as_object(args[0])))
	if _, ok := call(vm, args[2], args[1], from_cell(resolve), from_cell(reject)); ok { return UNDEFINED, true }
	return call(vm, from_cell(reject), UNDEFINED, take_exception(vm))
}

new_reaction :: proc "contextless" (vm: ^VM, target: ^Cell, fn: Reaction_Fn, a, b: Value) -> ^Reaction {
	r := (^Reaction)(alloc(vm, size_of(Reaction), .Internal))
	r.target, r.fn, r.a, r.b = target, fn, a, b
	return r
}

promise_on :: proc "contextless" (vm: ^VM, p: ^Promise, fn: Reaction_Fn, a: Value = UNDEFINED, b: Value = UNDEFINED, target: ^Cell = nil) {
	promise_react(vm, p, new_reaction(vm, target, fn, a, b))
}

promise_perform_then :: proc "contextless" (vm: ^VM, p: ^Promise, on_fulfilled, on_rejected: Value) {
	promise_react(vm, p, new_reaction(vm, nil, nil, on_fulfilled, on_rejected))
}

promise_adopt :: proc "contextless" (vm: ^VM, target, source: ^Promise) -> bool {
	if derives_plain(vm, source) {
		promise_on(vm, source, adopt_settled, target = target)
		return true
	}
	_, ok := thenable_job(vm, UNDEFINED, raw_data([]Value{from_cell(target), from_cell(source), vm.builtins.promise.guard.then}), 3)
	return ok
}

@(private="file")
adopt_settled :: proc "contextless" (vm: ^VM, r: ^Reaction, v: Value, rejected: bool) -> bool {
	return capability_settle(vm, r.target, v, rejected)
}

run_reaction :: proc "contextless" (vm: ^VM, c: ^Cell, v: Value, rejected: bool) -> bool {
	if c.kind != .Internal { return async_resume(vm, (^Generator)(c), v, rejected) }
	r := (^Reaction)(c)
	if r.fn != nil { return r.fn(vm, r, v, rejected) }
	handler := rejected ? r.b : r.a
	if handler == EMPTY { return capability_settle(vm, r.target, v, rejected) }
	result, ok := call(vm, handler, UNDEFINED, v)
	if !ok { return capability_settle(vm, r.target, take_exception(vm), true) }
	return capability_settle(vm, r.target, result, false)
}

@(private="file")
resolver_take :: #force_inline proc "contextless" (vm: ^VM) -> ^Promise {
	f := (^Native_Function)(vm.callee)
	p := f.data[0]
	if p == EMPTY { return nil }
	f.data[0] = EMPTY
	(^Native_Function)(as_object(f.data[1])).data[0] = EMPTY
	return (^Promise)(as_object(p))
}

@(private="file")
resolver_resolve :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	if p := resolver_take(vm); p != nil { promise_resolve(vm, p, arg(args, argc, 0)) }
	return UNDEFINED, true
}

@(private="file")
resolver_reject :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	if p := resolver_take(vm); p != nil { promise_reject(vm, p, arg(args, argc, 0)) }
	return UNDEFINED, true
}

anonymous_native :: proc "contextless" (vm: ^VM, length: int, fn: Native_Fn, a: Value = UNDEFINED, b: Value = UNDEFINED) -> ^Native_Function {
	f := native_alloc(vm, (^String)(uintptr(vm.names.empty)), length, fn)
	f.data = {a, b}
	return f
}

new_resolvers :: proc "contextless" (vm: ^VM, p: ^Promise) -> (resolve, reject: ^Native_Function) {
	resolve = anonymous_native(vm, 1, resolver_resolve, from_cell(p))
	reject = anonymous_native(vm, 1, resolver_reject, from_cell(p), from_cell(resolve))
	resolve.data[1] = from_cell(reject)
	barrier(vm, resolve, resolve.data[1])
	return
}

@(private="file")
capability_executor :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	c := (^Capability)(as_cell((^Native_Function)(vm.callee).data[0]))
	if c.resolve != UNDEFINED || c.reject != UNDEFINED { return throw_type(vm, "Promise executor has already been invoked with non-undefined arguments") }
	c.resolve, c.reject = arg(args, argc, 0), arg(args, argc, 1)
	barrier(vm, c, c.resolve)
	barrier(vm, c, c.reject)
	return UNDEFINED, true
}

new_capability :: proc "contextless" (vm: ^VM, ctor: Value) -> (target: ^Cell, ok: bool) {
	if ctor == from_cell(vm.ctors[.Promise]) { return promise_new(vm), true }
	if !is_constructor(ctor) {
		throw_type(vm, "Promise capability constructor is not a constructor")
		return
	}
	c := (^Capability)(alloc(vm, size_of(Capability), .Internal))
	c.promise, c.resolve, c.reject = UNDEFINED, UNDEFINED, UNDEFINED
	executor := anonymous_native(vm, 2, capability_executor, from_cell(c))
	promise := construct(vm, ctor, ctor, from_cell(executor)) or_return
	if !is_callable(c.resolve) || !is_callable(c.reject) {
		throw_type(vm, "Promise resolve or reject function is not callable")
		return
	}
	c.promise = promise
	barrier(vm, c, promise)
	return c, true
}

capability_promise :: #force_inline proc "contextless" (c: ^Cell) -> Value {
	return c.kind == .Promise ? from_cell(c) : (^Capability)(c).promise
}

capability_settle :: proc "contextless" (vm: ^VM, c: ^Cell, v: Value, rejected: bool) -> bool {
	if c == nil { return true }
	if c.kind == .Promise {
		if rejected { promise_reject(vm, (^Promise)(c), v) } else { promise_resolve(vm, (^Promise)(c), v) }
		return true
	}
	cap := (^Capability)(c)
	_, ok := call(vm, rejected ? cap.reject : cap.resolve, UNDEFINED, v)
	return ok
}

@(private="file")
capability_abrupt :: proc "contextless" (vm: ^VM, c: ^Cell) -> (res: Value, ok: bool) {
	capability_settle(vm, c, take_exception(vm), true) or_return
	return capability_promise(c), true
}

promise_of :: proc "contextless" (vm: ^VM, v: Value) -> (p: ^Promise, ok: bool) {
	if is_kind(v, .Promise) {
		if is_plain_promise(vm, as_object(v)) && proto_ctor_pristine(vm) { return (^Promise)(as_object(v)), true }
		c := get(vm, v, vm.names.constructor) or_return
		if c == from_cell(vm.ctors[.Promise]) { return (^Promise)(as_object(v)), true }
	}
	p = promise_new(vm)
	promise_resolve(vm, p, v)
	return p, true
}

await_target :: #force_inline proc "contextless" (vm: ^VM, v: Value) -> (p: ^Promise, ok: bool) {
	if !is_object(v) || (as_cell(v).kind != .Promise && then_absent(vm, as_object(v))) { return nil, true }
	return promise_of(vm, v)
}

await_on :: #force_inline proc "contextless" (vm: ^VM, p: ^Promise, v: Value, r: ^Cell) {
	if p == nil { job_push(vm, .Fulfilled, r, v) } else { promise_react(vm, p, r) }
}

promise_resolve_with :: proc "contextless" (vm: ^VM, ctor: Value, v: Value) -> (res: Value, ok: bool) {
	if ctor == from_cell(vm.ctors[.Promise]) {
		p := promise_of(vm, v) or_return
		return from_cell(p), true
	}
	if is_kind(v, .Promise) {
		c := get(vm, v, vm.names.constructor) or_return
		if c == ctor { return v, true }
	}
	c := new_capability(vm, ctor) or_return
	capability_settle(vm, c, v, false) or_return
	return capability_promise(c), true
}

promise_then :: proc "contextless" (vm: ^VM, p: ^Promise, on_fulfilled, on_rejected: Value) -> (res: Value, ok: bool) {
	target: ^Cell
	if derives_plain(vm, p) {
		target = promise_new(vm)
	} else {
		ctor := species_constructor(vm, p, vm.ctors[.Promise]) or_return
		target = new_capability(vm, from_cell(ctor)) or_return
	}
	r := new_reaction(vm, target, nil, is_callable(on_fulfilled) ? on_fulfilled : EMPTY, is_callable(on_rejected) ? on_rejected : EMPTY)
	promise_react(vm, p, r)
	return capability_promise(target), true
}

@(private="file")
invoke_then :: proc "contextless" (vm: ^VM, v: Value, handlers: ..Value) -> (res: Value, ok: bool) {
	if is_kind(v, .Promise) && then_is_builtin(vm, as_object(v)) {
		return promise_then(vm, (^Promise)(as_object(v)), handlers[0], len(handlers) > 1 ? handlers[1] : UNDEFINED)
	}
	then := get(vm, v, vm.names.then) or_return
	return call(vm, then, v, ..handlers)
}

@(private="file")
promise_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	executor := arg(args, argc, 0)
	if !is_callable(executor) { return throw_type(vm, "Promise resolver is not a function") }
	proto := proto_from_ctor(vm, this, .Promise) or_return
	p := (^Promise)(new_object_kind(vm, .Promise, size_of(Promise), proto))
	resolve, reject := new_resolvers(vm, p)
	if _, called := call(vm, executor, UNDEFINED, from_cell(resolve), from_cell(reject)); !called {
		call(vm, from_cell(reject), UNDEFINED, take_exception(vm)) or_return
	}
	return from_cell(p), true
}

@(private="file")
promise_proto_then :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	if !is_kind(this, .Promise) { return throw_type(vm, "Promise.prototype.then called on incompatible receiver") }
	return promise_then(vm, (^Promise)(as_object(this)), arg(args, argc, 0), arg(args, argc, 1))
}

@(private="file")
promise_proto_catch :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return invoke_then(vm, this, UNDEFINED, arg(args, argc, 0))
}

@(private="file")
finally_return :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return (^Native_Function)(vm.callee).data[0], true
}

@(private="file")
finally_throw :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return throw_value(vm, (^Native_Function)(vm.callee).data[0])
}

@(private="file")
finally_run :: #force_inline proc "contextless" (vm: ^VM, v: Value, thunk: Native_Fn) -> (res: Value, ok: bool) {
	f := (^Native_Function)(vm.callee)
	r := call(vm, f.data[0], UNDEFINED) or_return
	p := promise_resolve_with(vm, f.data[1], r) or_return
	return invoke_then(vm, p, from_cell(anonymous_native(vm, 0, thunk, v)))
}

@(private="file")
finally_fulfilled :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return finally_run(vm, arg(args, argc, 0), finally_return)
}

@(private="file")
finally_rejected :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return finally_run(vm, arg(args, argc, 0), finally_throw)
}

@(private="file")
promise_proto_finally :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	if !is_object(this) { return throw_type(vm, "Promise.prototype.finally called on a non-object") }
	ctor := species_constructor(vm, as_object(this), vm.ctors[.Promise]) or_return
	f := arg(args, argc, 0)
	if !is_callable(f) { return invoke_then(vm, this, f, f) }
	on_fulfilled := anonymous_native(vm, 1, finally_fulfilled, f, from_cell(ctor))
	on_rejected := anonymous_native(vm, 1, finally_rejected, f, from_cell(ctor))
	return invoke_then(vm, this, from_cell(on_fulfilled), from_cell(on_rejected))
}

@(private="file")
promise_static_resolve :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	if !is_object(this) { return throw_type(vm, "Promise.resolve called on a non-object") }
	return promise_resolve_with(vm, this, arg(args, argc, 0))
}

@(private="file")
promise_static_reject :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	c := new_capability(vm, this) or_return
	capability_settle(vm, c, arg(args, argc, 0), true) or_return
	return capability_promise(c), true
}

@(private="file")
promise_static_try :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	if !is_object(this) { return throw_type(vm, "Promise.try called on a non-object") }
	v, called := call(vm, arg(args, argc, 0), UNDEFINED, ..args[min(1, argc):argc])
	if called { return promise_resolve_with(vm, this, v) }
	reason := take_exception(vm)
	c := new_capability(vm, this) or_return
	capability_settle(vm, c, reason, true) or_return
	return capability_promise(c), true
}

@(private="file")
promise_static_with_resolvers :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	c := new_capability(vm, this) or_return
	resolve, reject: Value
	if c.kind == .Promise {
		a, b := new_resolvers(vm, (^Promise)(c))
		resolve, reject = from_cell(a), from_cell(b)
	} else { resolve, reject = (^Capability)(c).resolve, (^Capability)(c).reject }
	o := new_object(vm, vm.protos[.Object])
	put(vm, o, vm.names.promise, capability_promise(c))
	put(vm, o, vm.names.resolve, resolve)
	put(vm, o, vm.names.reject, reject)
	return from_cell(o), true
}

@(private="file")
Combinator :: enum u8 { All, All_Settled, Any, Race }

@(private="file")
Aggregate :: struct {
	using cell: Cell,
	target:     ^Cell,
	values:     ^Object,
	remaining:  int,
	kind_of:    Combinator,
	finished:   bool,
	resolve_fn: Value,
	reject_fn:  Value,
}

@(private="file")
Element :: struct { using cell: Cell, owner: ^Aggregate, index: int, called: bool }

@(private="file")
aggregate_finish :: proc "contextless" (vm: ^VM, a: ^Aggregate, v: Value, rejected: bool) -> bool {
	if a.target.kind == .Promise {
		if a.finished { return true }
		a.finished = true
	}
	return capability_settle(vm, a.target, v, rejected)
}

@(private="file")
aggregate_abrupt :: proc "contextless" (vm: ^VM, a: ^Aggregate) -> (res: Value, ok: bool) {
	aggregate_finish(vm, a, take_exception(vm), true) or_return
	return capability_promise(a.target), true
}

@(private="file")
aggregate_release :: proc "contextless" (vm: ^VM, a: ^Aggregate) -> bool {
	a.remaining -= 1
	if a.remaining > 0 { return true }
	if a.kind_of != .Any { return aggregate_finish(vm, a, from_cell(a.values), false) }
	e := new_error(vm, vm.protos[.Aggregate_Error], from_cell(str_from_utf8(vm, "All promises were rejected")))
	put(vm, e, vm.names.errors, from_cell(a.values), ATTR_HIDDEN)
	return aggregate_finish(vm, a, from_cell(e), true)
}

@(private="file")
aggregate_element :: proc "contextless" (vm: ^VM, a: ^Aggregate, index: int, v: Value, rejected: bool) -> bool {
	v := v
	switch a.kind_of {
	case .Race: return aggregate_finish(vm, a, v, rejected)
	case .All: if rejected { return aggregate_finish(vm, a, v, true) }
	case .Any: if !rejected { return aggregate_finish(vm, a, v, false) }
	case .All_Settled:
		o := new_object(vm, vm.protos[.Object], 2)
		put(vm, o, vm.names.status, Value(rejected ? vm.names.rejected : vm.names.fulfilled))
		put(vm, o, rejected ? vm.names.reason : vm.names.value, v)
		v = from_cell(o)
	}
	a.values.bf[index] = v
	barrier(vm, a.values, v)
	return aggregate_release(vm, a)
}

@(private="file")
aggregate_reaction :: proc "contextless" (vm: ^VM, r: ^Reaction, v: Value, rejected: bool) -> bool {
	return aggregate_element(vm, (^Aggregate)(r.target), int(as_int(r.a)), v, rejected)
}

@(private="file")
aggregate_element_fn :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	f := (^Native_Function)(vm.callee)
	e := (^Element)(as_cell(f.data[0]))
	if e.called { return UNDEFINED, true }
	e.called = true
	return UNDEFINED, aggregate_element(vm, e.owner, e.index, arg(args, argc, 0), f.data[1] == TRUE)
}

@(private="file")
aggregate_finish_fn :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	f := (^Native_Function)(vm.callee)
	return UNDEFINED, aggregate_finish(vm, (^Aggregate)(as_cell(f.data[0])), arg(args, argc, 0), f.data[1] == TRUE)
}

@(private="file")
aggregate_settler :: proc "contextless" (vm: ^VM, a: ^Aggregate, rejected: bool) -> Value {
	if a.target.kind != .Promise { return rejected ? (^Capability)(a.target).reject : (^Capability)(a.target).resolve }
	slot := rejected ? &a.reject_fn : &a.resolve_fn
	if slot^ == EMPTY {
		slot^ = from_cell(anonymous_native(vm, 1, aggregate_finish_fn, from_cell(a), from_bool(rejected)))
		barrier(vm, a, slot^)
	}
	return slot^
}

@(private="file")
combine_item :: proc "contextless" (vm: ^VM, a: ^Aggregate, ctor, resolve, item: Value, index: int) -> (ok: bool) {
	if ctor == from_cell(vm.ctors[.Promise]) && resolve == from_cell(vm.builtins.promise.guard.resolve) && proto_then_pristine(vm) && proto_ctor_pristine(vm) && species_pristine(vm) {
		p := await_target(vm, item) or_return
		if p == nil || is_plain_promise(vm, p) {
			await_on(vm, p, item, new_reaction(vm, a, aggregate_reaction, from_int(i32(index)), UNDEFINED))
			return true
		}
		return combine_generic(vm, a, from_cell(p), index)
	}
	p := call(vm, resolve, ctor, item) or_return
	return combine_generic(vm, a, p, index)
}

@(private="file")
combine_generic :: proc "contextless" (vm: ^VM, a: ^Aggregate, p: Value, index: int) -> (ok: bool) {
	on_fulfilled, on_rejected: Value
	if a.kind_of == .Race {
		on_fulfilled, on_rejected = aggregate_settler(vm, a, false), aggregate_settler(vm, a, true)
	} else {
		e := (^Element)(alloc(vm, size_of(Element), .Internal))
		e.owner, e.index = a, index
		on_fulfilled = a.kind_of == .Any ? aggregate_settler(vm, a, false) : from_cell(anonymous_native(vm, 1, aggregate_element_fn, from_cell(e), FALSE))
		on_rejected = a.kind_of == .All ? aggregate_settler(vm, a, true) : from_cell(anonymous_native(vm, 1, aggregate_element_fn, from_cell(e), TRUE))
	}
	invoke_then(vm, p, on_fulfilled, on_rejected) or_return
	return true
}

@(private="file")
promise_combine :: proc "contextless" (vm: ^VM, ctor, iterable: Value, kind: Combinator) -> (res: Value, ok: bool) {
	target := new_capability(vm, ctor) or_return
	resolve, found := get(vm, ctor, vm.names.resolve)
	if found && !is_callable(resolve) { _, found = throw_type(vm, "Promise resolve or reject function is not callable") }
	if !found { return capability_abrupt(vm, target) }
	it, opened := iter_open(vm, iterable)
	if !opened { return capability_abrupt(vm, target) }
	a := (^Aggregate)(alloc(vm, size_of(Aggregate), .Internal))
	a.target, a.kind_of, a.remaining = target, kind, 1
	values := new_array(vm, 0)
	a.values = values
	barrier(vm, a, from_cell(values))
	for index := 0;; index += 1 {
		item, done, stepped := iter_next(vm, &it)
		if !stepped { return aggregate_abrupt(vm, a) }
		if done { break }
		if kind != .Race {
			array_append(vm, values, UNDEFINED) or_return
			a.remaining += 1
		}
		if !combine_item(vm, a, ctor, resolve, item, index) {
			iter_close(vm, &it, true)
			return aggregate_abrupt(vm, a)
		}
		heap_ok(vm) or_return
	}
	if kind != .Race && !aggregate_release(vm, a) { return aggregate_abrupt(vm, a) }
	return capability_promise(target), true
}

@(private="file")
promise_static_combine :: proc "contextless" ($K: Combinator) -> Native_Fn {
	return proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
		return promise_combine(vm, this, arg(args, argc, 0), K)
	}
}

@(private="file")
build_promise_ctor :: proc "contextless" (vm: ^VM, o: ^Object) {
	ctor_open(vm, o, 9)
	def_fn(vm, o, "all", 1, promise_static_combine(.All))
	def_fn(vm, o, "allSettled", 1, promise_static_combine(.All_Settled))
	def_fn(vm, o, "any", 1, promise_static_combine(.Any))
	def_fn(vm, o, "race", 1, promise_static_combine(.Race))
	def_fn(vm, o, "reject", 1, promise_static_reject)
	vm.builtins.promise.guard.resolve = def_fn(vm, o, "resolve", 1, promise_static_resolve)
	def_fn(vm, o, "try", 1, promise_static_try)
	def_fn(vm, o, "withResolvers", 0, promise_static_with_resolvers)
	def_species(vm, o)
	slot, _, _ := slot_find(vm, o, vm.names.Symbol_species)
	vm.builtins.promise.guard.species = slot^
}

@(private="file")
build_promise_proto :: proc "contextless" (vm: ^VM, o: ^Object) {
	proto_open(vm, o, 4)
	vm.builtins.promise.guard.then = from_cell(def_fn(vm, o, "then", 2, promise_proto_then))
	def_fn(vm, o, "catch", 1, promise_proto_catch)
	def_fn(vm, o, "finally", 1, promise_proto_finally)
	def_tag(vm, o, "Promise")
}

init_promise :: proc(vm: ^VM) {
	proto := object_lazy(vm, vm.protos[.Object], build_promise_proto, .Promise)
	ctor_global(vm, .Promise, "Promise", 1, nil, promise_construct, build_promise_ctor)
	vm.builtins.promise.guard.instance_shape = u32(shape_id(vm, shape_root(vm, proto, .Promise, 0)))
}
