package day

frame_owner :: #force_inline proc "contextless" (r: [^]Value) -> ^Generator {
	return is_entry_frame(r) ? (^Generator)(uintptr(r[-4])) : nil
}

@(private="file")
gen_save :: #force_inline proc "contextless" (vm: ^VM, g: ^Generator, r: [^]Value) {
	regs := gen_regs(g)
	for i in 0 ..< int(g.n_regs) { regs[i] = r[i] }
	g.pc = vm.pc
	barrier(vm, g, from_cell(g))
}

@(private="file")
gen_new :: proc "contextless" (vm: ^VM, r: [^]Value, kind: Kind, proto: ^Object) -> ^Generator {
	code := frame_code(r)
	g := (^Generator)(new_object_kind(vm, kind, size_of(Generator) + 8 * int(code.nregs), proto))
	g.callee = frame_callee(r)
	g.n_regs = code.nregs
	return g
}

@(private="file")
gen_run :: proc "contextless" (vm: ^VM, g: ^Generator, kind: Gen_Resume, v: Value) -> (res: Value, ok: bool) {
	f := frame_open(vm, g.callee, from_cell(g)) or_return
	regs := gen_regs(g)
	for i in 0 ..< int(g.n_regs) { f[i] = regs[i] }
	pc := g.pc
	throwing := false
	if g.state != .Start {
		site := pc[-1]
		a := ins_a(site)
		if ins_op(site) == .Yield && ins_x(site) != 0 {
			f[a] = v
			f[a + 1] = from_int(i32(kind))
		} else {
			switch kind {
			case .Next: f[a] = v
			case .Throw:
				vm.exception = v
				throwing = true
			case .Return:
				f[a] = v
				pc = pc[ins_sc(site):]
			}
		}
	}
	g.state = .Running
	g.wait = .None
	g.raw = false
	res, ok = frame_run(vm, f, pc, throwing)
	if !ok { g.state = .Done }
	return
}

gen_step :: proc "contextless" (vm: ^VM, g: ^Generator, kind: Gen_Resume, v: Value) -> (res: Value, done: bool, ok: bool) {
	if g.state == .Running {
		throw_type(vm, "Generator is already running")
		return
	}
	if g.state == .Start && kind != .Next { g.state = .Done }
	if g.state == .Done {
		if kind == .Throw {
			throw_value(vm, v)
			return
		}
		return kind == .Return ? v : UNDEFINED, true, true
	}
	res = gen_run(vm, g, kind, v) or_return
	return res, g.state == .Done, true
}

gen_iter_step :: proc "contextless" (vm: ^VM, g: ^Generator) -> (v: Value, done: bool, ok: bool) {
	v, done = gen_step(vm, g, .Next, UNDEFINED) or_return
	if done { return UNDEFINED, true, true }
	if g.raw { return iter_unpack(vm, v) }
	return v, false, true
}

@(private="file")
generator_method :: proc($K: Gen_Resume) -> Native_Fn {
	return proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
		if !is_kind(this, .Generator) { return throw_type(vm, "Generator method called on incompatible receiver %s", this) }
		g := (^Generator)(as_object(this))
		v, done := gen_step(vm, g, K, arg(args, argc, 0)) or_return
		if !done && g.raw { return v, true }
		return iter_result(vm, v, done), true
	}
}

@(private="file")
gen_start :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (res: Value, ok: bool) {
	async := .Async in frame_code(r).cflags
	p := get(vm, r[-3], vm.names.prototype) or_return
	proto := is_object(p) ? as_object(p) : vm.protos[async ? .Async_Generator : .Generator]
	g := gen_new(vm, r, async ? .Async_Generator : .Generator, proto)
	gen_save(vm, g, r)
	return from_cell(g), true
}

@(private="file")
return_value :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64) -> Value {
	ret := ([^]Ins)(uintptr(r[-2]))
	site := ret[-1]
	caller := ([^]Value)(uintptr(r) - uintptr(8 * (ins_b(site) + 3)))
	caller[ins_a(site)] = Value(i)
	return #must_tail next(i, ret, caller, d, vm, ([^]Value)(uintptr(caller[-1])), t, m)
}

@(private="file")
op_gen_start :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64) -> Value {
	if .Generator not_in frame_code(r).cflags { return #must_tail next(i, pc, r, d, vm, k, t, m) }
	sync(vm, pc, r)
	v, ok := gen_start(vm, i, r, k)
	if !ok { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m) }
	return #must_tail return_value(Ins(v), pc, r, d, vm, k, t, m)
}

@(private="file")
async_op :: proc($F: Value_Op) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64) -> Value {
		sync(vm, pc, r)
		v, ok := F(vm, i, r, k)
		if !ok { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m) }
		if frame_owner(r) != nil { return v }
		return #must_tail return_value(Ins(v), pc, r, d, vm, k, t, m)
	}
}

@(private="file")
yield_leave :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (res: Value, ok: bool) {
	g := frame_owner(r)
	v := r[ins_b(i)]
	if g.kind == .Async_Generator {
		if ins_x(i) == 0 {
			p := await_target(vm, v) or_return
			gen_save(vm, g, r)
			g.wait = .Yield
			await_on(vm, p, v, g)
			return UNDEFINED, true
		}
		gen_save(vm, g, r)
		return v, true
	}
	gen_save(vm, g, r)
	g.state = .Suspended
	g.raw = ins_x(i) != 0
	return v, true
}

@(private="file")
await_leave :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (res: Value, ok: bool) {
	g := frame_owner(r)
	v := r[ins_b(i)]
	p := await_target(vm, v) or_return
	if g == nil {
		g = gen_new(vm, r, .Generator, nil)
		g.state = .Running
		owner := promise_new(vm)
		g.owner = owner
		barrier(vm, g, from_cell(owner))
	}
	gen_save(vm, g, r)
	g.wait = .Await
	await_on(vm, p, v, g)
	return from_cell(g.owner), true
}


@(private="file")
gen_return :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (res: Value, ok: bool) {
	v := r[ins_a(i)]
	if g := frame_owner(r); g != nil {
		g.state = .Done
		return v, true
	}
	p := promise_new(vm)
	promise_resolve(vm, p, v)
	return from_cell(p), true
}


unwind_async :: proc "contextless" (vm: ^VM, r: [^]Value) -> bool {
	code := frame_code(r)
	if .Async not_in code.cflags || .Generator in code.cflags || frame_owner(r) != nil { return false }
	reason := take_exception(vm)
	p := promise_new(vm)
	promise_reject(vm, p, reason)
	ret := ([^]Ins)(uintptr(r[-2]))
	site := ret[-1]
	caller := ([^]Value)(uintptr(r) - uintptr(8 * (ins_b(site) + 3)))
	caller[ins_a(site)] = from_cell(p)
	vm.pc, vm.base = ret, caller
	return true
}

async_resume :: proc "contextless" (vm: ^VM, g: ^Generator, v: Value, rejected: bool) -> bool {
	kind := rejected ? Gen_Resume.Throw : Gen_Resume.Next
	wait := g.wait
	g.wait = .None
	if g.kind == .Generator {
		res, ok := gen_run(vm, g, kind, v)
		if g.wait == .Await { return true }
		owner := (^Promise)(g.owner)
		if ok { promise_resolve(vm, owner, res) } else { promise_reject(vm, owner, take_exception(vm)) }
		return true
	}
	switch wait {
	case .Await: async_gen_run(vm, g, kind, v)
	case .Yield: if rejected { async_gen_run(vm, g, .Throw, v) } else { async_gen_yield(vm, g, v) }
	case .Return: async_gen_run(vm, g, rejected ? .Throw : .Return, v)
	case .Drain:
		async_gen_complete(vm, g, v, true, rejected)
		async_gen_drain(vm, g)
	case .None:
	}
	return true
}

@(private="file")
request_first :: #force_inline proc "contextless" (g: ^Generator) -> ^Gen_Request {
	return g.owner == nil ? nil : (^Gen_Request)(g.owner).next
}

@(private="file")
request_push :: proc "contextless" (vm: ^VM, g: ^Generator, kind: Gen_Resume, v: Value) -> ^Promise {
	p := promise_new(vm)
	q := (^Gen_Request)(alloc(vm, size_of(Gen_Request), .Internal))
	q.aux = u8(kind)
	q.value = v
	q.promise = p
	if tail := (^Gen_Request)(g.owner); tail == nil {
		q.next = q
	} else {
		q.next = tail.next
		tail.next = q
		barrier(vm, tail, from_cell(q))
	}
	g.owner = q
	barrier(vm, g, from_cell(q))
	return p
}

@(private="file")
async_gen_complete :: proc "contextless" (vm: ^VM, g: ^Generator, v: Value, done, rejected: bool) {
	q := request_first(g)
	if q == g.owner {
		g.owner = nil
	} else {
		tail := (^Gen_Request)(g.owner)
		tail.next = q.next
		barrier(vm, tail, from_cell(q.next))
	}
	if rejected { promise_reject(vm, q.promise, v) } else { promise_resolve(vm, q.promise, iter_result(vm, v, done)) }
}

@(private="file")
async_gen_yield :: proc "contextless" (vm: ^VM, g: ^Generator, v: Value) {
	async_gen_complete(vm, g, v, false, false)
	if q := request_first(g); q != nil {
		async_gen_resume(vm, g, Gen_Resume(q.aux), q.value)
	} else {
		g.state = .Suspended
	}
}

@(private="file")
async_gen_resume :: proc "contextless" (vm: ^VM, g: ^Generator, kind: Gen_Resume, v: Value) {
	if kind == .Return && g.state != .Start && ins_x(g.pc[-1]) == 0 {
		g.state = .Running
		p, ok := await_target(vm, v)
		if ok {
			g.wait = .Return
			await_on(vm, p, v, g)
		} else { async_gen_run(vm, g, .Throw, take_exception(vm)) }
		return
	}
	async_gen_run(vm, g, kind, v)
}

@(private="file")
async_gen_run :: proc "contextless" (vm: ^VM, g: ^Generator, kind: Gen_Resume, v: Value) {
	kind, v := kind, v
	for {
		res, ok := gen_run(vm, g, kind, v)
		if !ok || g.state == .Done {
			g.state = .Draining
			async_gen_complete(vm, g, ok ? res : take_exception(vm), true, !ok)
			async_gen_drain(vm, g)
			return
		}
		if g.wait != .None { return }
		async_gen_complete(vm, g, res, false, false)
		q := request_first(g)
		if q == nil {
			g.state = .Suspended
			return
		}
		kind, v = Gen_Resume(q.aux), q.value
	}
}

@(private="file")
async_gen_drain :: proc "contextless" (vm: ^VM, g: ^Generator) {
	g.state = .Draining
	for {
		q := request_first(g)
		if q == nil { break }
		switch Gen_Resume(q.aux) {
		case .Next: async_gen_complete(vm, g, UNDEFINED, true, false)
		case .Throw: async_gen_complete(vm, g, q.value, true, true)
		case .Return:
			p, ok := await_target(vm, q.value)
			if ok {
				g.wait = .Drain
				await_on(vm, p, q.value, g)
				return
			}
			async_gen_complete(vm, g, take_exception(vm), true, true)
		}
	}
	g.state = .Done
}

@(private="file")
async_generator_method :: proc($K: Gen_Resume) -> Native_Fn {
	return proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
		if !is_kind(this, .Async_Generator) {
			p := promise_new(vm)
			throw_type(vm, "AsyncGenerator method called on incompatible receiver %s", this)
			promise_reject(vm, p, take_exception(vm))
			return from_cell(p), true
		}
		g := (^Generator)(as_object(this))
		v := arg(args, argc, 0)
		if g.state == .Start && K != .Next { g.state = .Done }
		if g.state == .Done && K != .Return {
			p := promise_new(vm)
			if K == .Throw { promise_reject(vm, p, v) } else { promise_resolve(vm, p, iter_result(vm, UNDEFINED, true)) }
			return from_cell(p), true
		}
		p := request_push(vm, g, K, v)
		#partial switch g.state {
		case .Done: async_gen_drain(vm, g)
		case .Start, .Suspended: async_gen_resume(vm, g, K, v)
		}
		return from_cell(p), true
	}
}

async_from_sync_iterator :: proc "contextless" (vm: ^VM, iter, next: Value) -> (Value, Value, bool) {
	w := new_builtin_iterator(vm, .Async_From_Sync_Iterator, .Async_From_Sync, iter)
	w.b = next
	return from_cell(w), vm.builtins.async_from_sync_next, true
}

@(private="file")
reject_with_exception :: #force_inline proc "contextless" (vm: ^VM, p: ^Promise) -> (Value, bool) {
	promise_reject(vm, p, take_exception(vm))
	return from_cell(p), true
}

@(private="file")
from_sync_settled :: proc "contextless" (vm: ^VM, r: ^Reaction, v: Value, rejected: bool) -> bool {
	p := (^Promise)(r.target)
	if !rejected {
		promise_resolve(vm, p, iter_result(vm, v, r.b == TRUE))
		return true
	}
	vm.exception = v
	if r.a != UNDEFINED { iterator_close(vm, r.a, true) }
	promise_reject(vm, p, take_exception(vm))
	return true
}

@(private="file")
from_sync_continue :: proc "contextless" (vm: ^VM, p: ^Promise, result, iter: Value, close: bool) -> (ok: bool) {
	if !is_object(result) {
		throw_type(vm, "Iterator result %s is not an object", result)
		return false
	}
	d := get(vm, result, vm.names.done) or_return
	done := to_bool(d)
	v := get(vm, result, vm.names.value) or_return
	close := close && !done
	target, wrapped := await_target(vm, v)
	if !wrapped {
		if close { iterator_close(vm, iter, true) }
		return false
	}
	await_on(vm, target, v, new_reaction(vm, p, from_sync_settled, close ? iter : UNDEFINED, from_bool(done)))
	return true
}

@(private="file")
from_sync_next :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	it := (^Builtin_Iterator)(as_object(this))
	p := promise_new(vm)
	r, ok := call(vm, it.b, it.a, ..args[:min(argc, 1)])
	if !ok || !from_sync_continue(vm, p, r, it.a, true) { return reject_with_exception(vm, p) }
	return from_cell(p), true
}

@(private="file")
from_sync_return :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	it := (^Builtin_Iterator)(as_object(this))
	p := promise_new(vm)
	method, found := get_method(vm, it.a, vm.names.return_)
	if !found { return reject_with_exception(vm, p) }
	if method == UNDEFINED {
		promise_resolve(vm, p, iter_result(vm, arg(args, argc, 0), true))
		return from_cell(p), true
	}
	r, ok := call(vm, method, it.a, ..args[:min(argc, 1)])
	if !ok || !from_sync_continue(vm, p, r, it.a, false) { return reject_with_exception(vm, p) }
	return from_cell(p), true
}

@(private="file")
from_sync_throw :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	it := (^Builtin_Iterator)(as_object(this))
	p := promise_new(vm)
	method, found := get_method(vm, it.a, vm.names.throw)
	if !found { return reject_with_exception(vm, p) }
	if method == UNDEFINED {
		if iterator_close(vm, it.a) { throw_type(vm, "The iterator does not provide a 'throw' method") }
		return reject_with_exception(vm, p)
	}
	r, ok := call(vm, method, it.a, ..args[:min(argc, 1)])
	if !ok || !from_sync_continue(vm, p, r, it.a, true) { return reject_with_exception(vm, p) }
	return from_cell(p), true
}

register_async_ops :: proc(d: Dispatch) {
	d[Op.GenStart] = op_gen_start
	d[Op.Yield] = slow_leave(yield_leave)
	d[Op.Await] = async_op(await_leave)
	d[Op.GenReturn] = async_op(gen_return)
}

init_generator :: proc(vm: ^VM) {
	proto := vm.protos[.Generator]
	vm.builtins.generator_next = from_cell(def_fn(vm, proto, "next", 1, generator_method(.Next)))
	def_fn(vm, proto, "return", 1, generator_method(.Return))
	def_fn(vm, proto, "throw", 1, generator_method(.Throw))
	def_tag(vm, proto, "Generator")

	proto = vm.protos[.Async_Generator]
	def_fn(vm, proto, "next", 1, async_generator_method(.Next))
	def_fn(vm, proto, "return", 1, async_generator_method(.Return))
	def_fn(vm, proto, "throw", 1, async_generator_method(.Throw))
	def_tag(vm, proto, "AsyncGenerator")

	def_fn(vm, vm.protos[.Async_Iterator], "@@asyncIterator", 0, return_this)

	proto = new_object(vm, vm.protos[.Async_Iterator])
	vm.protos[.Async_From_Sync_Iterator] = proto
	vm.builtins.async_from_sync_next = from_cell(def_fn(vm, proto, "next", 1, from_sync_next))
	def_fn(vm, proto, "return", 1, from_sync_return)
	def_fn(vm, proto, "throw", 1, from_sync_throw)
}
