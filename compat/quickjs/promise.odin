package quickjs

import day "../../src"

Tracker :: struct { fn: proc "c" (ctx: ^Context, promise, reason: JSValue, handled: bool, opaque: rawptr), opaque: rawptr }
Promise_Hook :: struct { fn: rawptr, opaque: rawptr }
Job_Func :: #type proc "c" (ctx: ^Context, argc: i32, argv: [^]JSValue) -> JSValue

rejection_track :: proc "contextless" (vm: ^VM, p: ^day.Promise, handled: bool) {
	rt := runtime_of(vm)
	if rt.tracker.fn == nil || is_uncatchable(p.value) { return }
	thrown := vm.exception
	vm.exception = day.EMPTY
	rt.tracker.fn(context_first(rt), JSValue{u64(uintptr(p)), TAG_OBJECT}, to_js(p.value), handled, rt.tracker.opaque)
	vm.exception = thrown
}

@(export, link_name = "JS_SetHostPromiseRejectionTracker")
set_rejection_tracker :: proc "c" (rt: ^Runtime, fn: proc "c" (ctx: ^Context, promise, reason: JSValue, handled: bool, opaque: rawptr), opaque: rawptr) { rt.tracker = {fn, opaque} }

@(export, link_name = "JS_SetPromiseHook")
set_promise_hook :: proc "c" (rt: ^Runtime, fn, opaque: rawptr) { rt.hook = {fn, opaque} }

@(export, link_name = "JS_NewPromiseCapability")
new_promise_capability :: proc "c" (ctx: ^Context, functions: [^]JSValue) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	p := day.promise_new(ctx.vm)
	resolve, reject := day.new_resolvers(ctx.vm, p)
	functions[0], functions[1] = own(ctx, day.from_cell(resolve)), own(ctx, day.from_cell(reject))
	return own(ctx, day.from_cell(p))
}

promise_in :: proc "contextless" (v: JSValue) -> ^day.Promise { return is_promise(v) ? (^day.Promise)(object_of(v)) : nil }

@(export, link_name = "JS_PromiseState")
promise_state :: proc "c" (ctx: ^Context, v: JSValue) -> i32 {
	p := promise_in(v)
	return p == nil ? -1 : i32(p.state)
}

@(export, link_name = "JS_PromiseResult")
promise_result :: proc "c" (ctx: ^Context, v: JSValue) -> JSValue {
	p := promise_in(v)
	return p == nil || p.state == .Pending ? JS_UNDEFINED : own(ctx, p.value)
}

@(export, link_name = "JS_PromiseThen")
promise_then :: proc "c" (ctx: ^Context, v, fulfilled, rejected: JSValue) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	p := promise_in(v)
	if p == nil { return thrown(ctx, day.throw_type(ctx.vm, "not a promise")) }
	return own_result(ctx, day.promise_then(ctx.vm, p, from_js(ctx.vm, fulfilled), from_js(ctx.vm, rejected)))
}

@(export, link_name = "JS_PromiseMarkAsHandled")
promise_mark_handled :: proc "c" (ctx: ^Context, v: JSValue) {
	p := promise_in(v)
	if p == nil || p.handled { return }
	if p.state == .Rejected { rejection_track(ctx.vm, p, true) }
	p.handled = true
}

@(export, link_name = "JS_NewSettledPromise")
new_settled_promise :: proc "c" (ctx: ^Context, rejects: bool, v: JSValue) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	p := day.promise_new(ctx.vm)
	if rejects { day.promise_reject(ctx.vm, p, from_js(ctx.vm, v)) } else { day.promise_resolve(ctx.vm, p, from_js(ctx.vm, v)) }
	return own(ctx, day.from_cell(p))
}

host_job :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	fn, ctx := transmute(Job_Func)word_of(args[0]), transmute(^Context)word_of(args[1])
	inline: [ARGUMENTS_INLINE]JSValue = ---
	argv, heaped, ok := arguments_open(vm, &inline, args[2:], argc - 2, argc - 2)
	if !ok { return day.EXC, false }
	r := fn(ctx, i32(argc - 2), argv)
	if heaped { free(argv) }
	return returned(ctx, r)
}

value_of_word :: proc "contextless" (p: rawptr) -> Value { return day.box_double(f64(uintptr(p))) }
word_of :: proc "contextless" (v: Value) -> uintptr { return uintptr(day.as_double(v)) }

@(export, link_name = "JS_EnqueueJob")
enqueue_job :: proc "c" (ctx: ^Context, fn: Job_Func, argc: i32, argv: [^]JSValue) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	vm := ctx.vm
	top := vm.top
	if day.stack_low(vm, top[argc + 2:]) {
		day.throw_stack_overflow(vm)
		return -1
	}
	top[0], top[1] = value_of_word(rawptr(fn)), value_of_word(ctx)
	for i in 0 ..< argc { top[2 + i] = from_js(vm, argv[i]) }
	vm.top = top[argc + 2:]
	day.enqueue_job(vm, host_job, ..top[:argc + 2])
	vm.top = top
	return 0
}

@(export, link_name = "JS_IsJobPending") is_job_pending :: proc "c" (rt: ^Runtime) -> bool { return rt.vm.jobs.head != rt.vm.jobs.tail }

@(export, link_name = "JS_GetPendingJobContext") get_pending_job_context :: proc "c" (rt: ^Runtime) -> ^Context { return is_job_pending(rt) ? context_first(rt) : nil }

@(export, link_name = "JS_ExecutePendingJob")
execute_pending_job :: proc "c" (rt: ^Runtime, out: ^^Context) -> i32 {
	ctx := context_first(rt)
	if out != nil { out^ = ctx }
	if !is_job_pending(rt) {
		day.gc_clear_kept(rt.vm)
		return 0
	}
	enter(rt); defer leave(rt)
	return day.run_job(rt.vm) ? 1 : -1
}
