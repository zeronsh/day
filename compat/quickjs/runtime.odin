package quickjs

import "base:intrinsics"
import "base:runtime"
import "core:sys/posix"
import day "../../src"

Malloc_Functions :: struct {
	calloc:      proc "c" (opaque: rawptr, count, size: uint) -> rawptr,
	malloc:      proc "c" (opaque: rawptr, size: uint) -> rawptr,
	free:        proc "c" (opaque: rawptr, p: rawptr),
	realloc:     proc "c" (opaque: rawptr, p: rawptr, size: uint) -> rawptr,
	usable_size: proc "c" (p: rawptr) -> uint,
}
Runtime_Finalizer :: struct { fn: proc "c" (rt: ^Runtime, data: rawptr), data: rawptr }

Runtime :: struct {
	vm:            ^VM,
	base:          uintptr,
	counts:        [^]u16,
	depth:         int,
	thread:        rawptr,
	high:          uintptr,
	listed:        day.Vec(u32),
	listed_old:    int,
	traced:        day.Vec(^Class_Cell),
	traced_old:    int,
	borrowed:      day.Vec(u32),
	spilled:       map[u32]int,
	marking:       Mark_Mode,
	asked:         bool,
	threshold:     uint,
	memory_limit:  uint,
	atoms:         [ATOMS_MAX]Key,
	atoms_known:   map[Key]JSAtom,
	functions:     Malloc_Functions,
	alloc_opaque:  rawptr,
	ballast:       rawptr,
	ballast_bytes: uint,
	opaque:        rawptr,
	classes:       [dynamic]^Class,
	class_next:    JSClassID,
	contexts:      [dynamic]^Context,
	finalizers:    [dynamic]Runtime_Finalizer,
	internal_error: ^Object,
	loader:        Loader,
	tracker:       Tracker,
	hook:          Promise_Hook,
	handler:       Interrupt_Handler,
	handler_data:  rawptr,
	ticker:        Ticker,
	outer:         ^Runtime,
	stack_size:    uint,
	finalized:     int,
}

Context :: struct {
	rt:       ^Runtime,
	vm:       ^VM,
	refs:     int,
	opaque:   rawptr,
	protos:   [dynamic]JSValue,
}

@(thread_local) current: ^Runtime
STACK_WINDOW :: 4096

enter :: #force_inline proc "contextless" (rt: ^Runtime) {
	if rt.depth == 0 { enter_outermost(rt) }
	rt.depth += 1
}

leave :: #force_inline proc "contextless" (rt: ^Runtime) {
	rt.depth -= 1
	if rt.depth == 0 && (rt.handler != nil || rt.outer != nil) { leave_outermost(rt) }
}

enter_outermost :: #force_inline proc "contextless" (rt: ^Runtime) {
	probe: u8 = ---
	if intrinsics.expect(current != rt || rt.thread != rawptr(&current), false) { thread_changed(rt) }
	rt.vm.heap.stack_base = min(uintptr(&probe) + STACK_WINDOW, rt.high)
	if rt.handler != nil { ticker_start(rt) }
}

thread_changed :: #force_no_inline proc "contextless" (rt: ^Runtime) {
	if current != rt && current != nil && current.depth > 0 { rt.outer = current }
	current = rt
	rt.thread = &current
	day.running_vm = rt.vm
	stack_bound(rt)
	if !rt.vm.heap.exhausted { day.stack_limits_reset(rt.vm) }
}

stack_bound :: proc "contextless" (rt: ^Runtime) {
	probe: u8 = ---
	day.stack_override = {}
	low, high := day.native_stack_bounds()
	if rt.stack_size != 0 { day.stack_override = {max(low, uintptr(&probe) - uintptr(rt.stack_size)), high} }
	rt.high = high
}

leave_outermost :: #force_no_inline proc "contextless" (rt: ^Runtime) {
	e := &rt.vm.embed
	if rt.outer != nil {
		current, rt.outer = rt.outer, nil
		day.running_vm = current.vm
		stack_bound(current)
		if rt.handler == nil { return }
	}
	intrinsics.atomic_store_explicit(&rt.ticker.active, false, .Relaxed)
	if intrinsics.atomic_load(&e.arming) == 0 && !intrinsics.atomic_load(&e.armed) && !e.stopping { return }
	intrinsics.atomic_store(&e.compat.polling, false)
	day.interrupt_end(rt.vm)
}

libc_calloc :: proc "c" (opaque: rawptr, count, size: uint) -> rawptr { return calloc(count, size) }
libc_malloc :: proc "c" (opaque: rawptr, size: uint) -> rawptr { return malloc(size) }
libc_free :: proc "c" (opaque: rawptr, p: rawptr) { free(p) }
libc_realloc :: proc "c" (opaque: rawptr, p: rawptr, size: uint) -> rawptr { return realloc(p, size) }
libc_usable :: proc "c" (p: rawptr) -> uint { return usable(p) }

foreign import libc "system:c"
foreign libc {
	calloc :: proc "c" (count, size: uint) -> rawptr ---
	malloc :: proc "c" (size: uint) -> rawptr ---
	free :: proc "c" (p: rawptr) ---
	realloc :: proc "c" (p: rawptr, size: uint) -> rawptr ---
}
when ODIN_OS == .Darwin {
	foreign libc { @(link_name = "malloc_size") usable :: proc "c" (p: rawptr) -> uint --- }
} else {
	foreign libc { @(link_name = "malloc_usable_size") usable :: proc "c" (p: rawptr) -> uint --- }
}

@(export, link_name = "JS_NewRuntime")
new_runtime :: proc "c" () -> ^Runtime {
	functions := Malloc_Functions{libc_calloc, libc_malloc, libc_free, libc_realloc, libc_usable}
	return new_runtime_with(&functions, nil)
}

@(export, link_name = "JS_NewRuntime2")
new_runtime_with :: proc "c" (functions: ^Malloc_Functions, opaque: rawptr) -> ^Runtime {
	context = runtime.default_context()
	rt := (^Runtime)(functions.calloc(opaque, 1, size_of(Runtime)))
	if rt == nil { return nil }
	counts := rawptr(day.pages_map(COUNTS_BYTES))
	vm := counts == nil ? nil : day.vm_create()
	if vm == nil {
		if counts != nil { day.pages_unmap(uintptr(counts), COUNTS_BYTES) }
		functions.free(opaque, rt)
		return nil
	}
	context = vm.ctx
	rt.vm, rt.base, rt.counts = vm, vm.heap.base, ([^]u16)(counts)
	rt.functions, rt.alloc_opaque = functions^, opaque
	if rt.functions.usable_size == nil { rt.functions.usable_size = libc_usable }
	rt.class_next = CLASS_FIRST
	rt.threshold = 256 << 10
	rt.spilled = make(map[u32]int)
	rt.atoms_known = make(map[Key]JSAtom)
	rt.classes = make([dynamic]^Class)
	rt.contexts = make([dynamic]^Context)
	rt.finalizers = make([dynamic]Runtime_Finalizer)
	c := &vm.embed.compat
	c.rt, c.roots, c.swept, c.collected, c.poll, c.rejection, c.fetch = rt, gc_roots, gc_swept, gc_collected, interrupt_polled, rejection_track, module_requested
	day.gc_hooks(vm, .Host, {class_trace, nil})
	enter(rt); defer leave(rt)
	atoms_fill(rt)
	errors_init(rt)
	return rt
}

@(export, link_name = "JS_FreeRuntime")
free_runtime :: proc "c" (rt: ^Runtime) {
	vm := rt.vm
	context = vm.ctx
	enter(rt)
	ticker_stop(rt)
	#reverse for f in rt.finalizers { f.fn(rt, f.data) }
	rt.handler = nil
	rt.tracker, rt.hook = {}, {}
	leave(rt)
	classes := rt.classes
	contexts := rt.contexts
	for c in contexts { context_drop(c) }
	functions, opaque := rt.functions, rt.alloc_opaque
	if rt.ballast != nil { functions.free(opaque, rt.ballast) }
	counts := rt.counts
	vm.heap.collecting = true
	for i in 0 ..< vm.heap.finals.n { vm.heap.finals.p[i].fn(vm, vm.heap.finals.p[i].cell) }
	vm.heap.finals.n = 0
	vm.heap.collecting = false
	runtime.heap_free(rt.listed.p)
	runtime.heap_free(rt.traced.p)
	runtime.heap_free(rt.borrowed.p)
	for c in classes { if c != nil { functions.free(opaque, c) } }
	for c in contexts { functions.free(opaque, c) }
	rt.listed, rt.traced = {}, {}
	day.vm_destroy(vm)
	day.pages_unmap(uintptr(counts), COUNTS_BYTES)
	if current == rt { current, day.running_vm = nil, nil }
	functions.free(opaque, rt)
}

@(export, link_name = "JS_AddRuntimeFinalizer")
add_runtime_finalizer :: proc "c" (rt: ^Runtime, fn: proc "c" (rt: ^Runtime, data: rawptr), data: rawptr) -> i32 {
	context = rt.vm.ctx
	append(&rt.finalizers, Runtime_Finalizer{fn, data})
	return 0
}

@(export, link_name = "JS_SetRuntimeOpaque") set_runtime_opaque :: proc "c" (rt: ^Runtime, opaque: rawptr) { rt.opaque = opaque }
@(export, link_name = "JS_GetRuntimeOpaque") get_runtime_opaque :: proc "c" (rt: ^Runtime) -> rawptr { return rt.opaque }
@(export, link_name = "JS_SetRuntimeInfo") set_runtime_info :: proc "c" (rt: ^Runtime, info: cstring) {}
@(export, link_name = "JS_SetDumpFlags") set_dump_flags :: proc "c" (rt: ^Runtime, flags: u64) {}
@(export, link_name = "JS_GetDumpFlags") get_dump_flags :: proc "c" (rt: ^Runtime) -> u64 { return 0 }
@(export, link_name = "JS_SetCanBlock") set_can_block :: proc "c" (rt: ^Runtime, can_block: bool) {}
@(export, link_name = "JS_SetMaxStackSize") set_max_stack_size :: proc "c" (rt: ^Runtime, bytes: uint) { rt.stack_size, rt.thread = bytes, nil }

@(export, link_name = "JS_UpdateStackTop")
update_stack_top :: proc "c" (rt: ^Runtime) { if current != rt || rt.thread != rawptr(&current) { thread_changed(rt) } }

@(export, link_name = "JS_NewContextRaw")
new_context_raw :: proc "c" (rt: ^Runtime) -> ^Context {
	ctx := (^Context)(rt.functions.calloc(rt.alloc_opaque, 1, size_of(Context)))
	if ctx == nil { return nil }
	context = rt.vm.ctx
	ctx.rt, ctx.vm, ctx.refs = rt, rt.vm, 1
	ctx.protos = make([dynamic]JSValue)
	append(&rt.contexts, ctx)
	if len(rt.contexts) == 1 {
		size := rt.stack_size
		set_max_stack_size(rt, 0)
		done := evaluate(ctx, day.UNDEFINED, raw_data(PRELUDE), len(PRELUDE), "<prelude>", 0)
		set_max_stack_size(rt, size)
		free_value(ctx, done)
		ballast_set(rt, int(rt.vm.heap.live + rt.vm.heap.external + rt.vm.heap.young))
		if done.tag == TAG_EXCEPTION || rt.ballast == nil {
			free_value(ctx, get_exception(ctx))
			rt.vm.heap.refused = false
			intrinsics.atomic_store(&rt.vm.heap.exhausted, false)
			day.stack_limits_reset(rt.vm)
			pop(&rt.contexts)
			delete(ctx.protos)
			rt.functions.free(rt.alloc_opaque, ctx)
			return nil
		}
	}
	return ctx
}
PRELUDE :: #load("prelude.js", string)

@(export, link_name = "JS_NewContext")
new_context :: proc "c" (rt: ^Runtime) -> ^Context { return new_context_raw(rt) }

@(export, link_name = "JS_DupContext")
dup_context :: proc "c" (ctx: ^Context) -> ^Context {
	ctx.refs += 1
	return ctx
}

@(export, link_name = "JS_FreeContext")
free_context :: proc "c" (ctx: ^Context) {
	ctx.refs -= 1
	if ctx.refs == 0 { context_drop(ctx) }
}

context_drop :: proc "contextless" (ctx: ^Context) {
	for v in ctx.protos { release(ctx.rt, v) }
	context = ctx.vm.ctx
	clear(&ctx.protos)
}

context_first :: proc "contextless" (rt: ^Runtime) -> ^Context {
	for c in rt.contexts { if c.refs > 0 { return c } }
	return nil
}

@(export, link_name = "JS_GetRuntime") get_runtime :: proc "c" (ctx: ^Context) -> ^Runtime { return ctx.rt }
@(export, link_name = "JS_SetContextOpaque") set_context_opaque :: proc "c" (ctx: ^Context, opaque: rawptr) { ctx.opaque = opaque }
@(export, link_name = "JS_GetContextOpaque") get_context_opaque :: proc "c" (ctx: ^Context) -> rawptr { return ctx.opaque }
@(export, link_name = "JS_GetGlobalObject") get_global_object :: proc "c" (ctx: ^Context) -> JSValue { return own(ctx, day.from_cell(ctx.vm.global)) }

@(export, link_name = "JS_AddIntrinsicBaseObjects") add_base_objects :: proc "c" (ctx: ^Context) -> i32 { return 0 }
@(export, link_name = "JS_AddIntrinsicDate") add_date :: proc "c" (ctx: ^Context) -> i32 { return 0 }
@(export, link_name = "JS_AddIntrinsicEval") add_eval :: proc "c" (ctx: ^Context) -> i32 { return 0 }
@(export, link_name = "JS_AddIntrinsicRegExpCompiler") add_regexp_compiler :: proc "c" (ctx: ^Context) {}
@(export, link_name = "JS_AddIntrinsicRegExp") add_regexp :: proc "c" (ctx: ^Context) -> i32 { return 0 }
@(export, link_name = "JS_AddIntrinsicJSON") add_json :: proc "c" (ctx: ^Context) -> i32 { return 0 }
@(export, link_name = "JS_AddIntrinsicProxy") add_proxy :: proc "c" (ctx: ^Context) -> i32 { return 0 }
@(export, link_name = "JS_AddIntrinsicMapSet") add_map_set :: proc "c" (ctx: ^Context) -> i32 { return 0 }
@(export, link_name = "JS_AddIntrinsicTypedArrays") add_typed_arrays :: proc "c" (ctx: ^Context) -> i32 { return 0 }
@(export, link_name = "JS_AddIntrinsicPromise") add_promise :: proc "c" (ctx: ^Context) -> i32 { return 0 }
@(export, link_name = "JS_AddIntrinsicBigInt") add_bigint :: proc "c" (ctx: ^Context) -> i32 { return 0 }
@(export, link_name = "JS_AddIntrinsicWeakRef") add_weak_ref :: proc "c" (ctx: ^Context) -> i32 { return 0 }
@(export, link_name = "JS_AddPerformance") add_performance :: proc "c" (ctx: ^Context) -> i32 { return 0 }
@(export, link_name = "JS_AddIntrinsicDOMException") add_dom_exception :: proc "c" (ctx: ^Context) -> i32 { return 0 }
@(export, link_name = "JS_AddIntrinsicAToB") add_atob :: proc "c" (ctx: ^Context) -> i32 { return 0 }

@(export, link_name = "js_malloc_rt") malloc_rt :: proc "c" (rt: ^Runtime, size: uint) -> rawptr { return rt.functions.malloc(rt.alloc_opaque, size) }
@(export, link_name = "js_calloc_rt") calloc_rt :: proc "c" (rt: ^Runtime, count, size: uint) -> rawptr { return rt.functions.calloc(rt.alloc_opaque, count, size) }
@(export, link_name = "js_mallocz_rt") mallocz_rt :: proc "c" (rt: ^Runtime, size: uint) -> rawptr { return rt.functions.calloc(rt.alloc_opaque, 1, size) }
@(export, link_name = "js_realloc_rt") realloc_rt :: proc "c" (rt: ^Runtime, p: rawptr, size: uint) -> rawptr { return rt.functions.realloc(rt.alloc_opaque, p, size) }
@(export, link_name = "js_free_rt") free_rt :: proc "c" (rt: ^Runtime, p: rawptr) { rt.functions.free(rt.alloc_opaque, p) }
@(export, link_name = "js_malloc_usable_size_rt") usable_rt :: proc "c" (rt: ^Runtime, p: rawptr) -> uint { return rt.functions.usable_size(p) }

allocated :: proc "contextless" (ctx: ^Context, p: rawptr, size: uint) -> rawptr {
	if p == nil && size != 0 { throw_out_of_memory(ctx) }
	return p
}

@(export, link_name = "js_malloc") js_malloc :: proc "c" (ctx: ^Context, size: uint) -> rawptr { return allocated(ctx, malloc_rt(ctx.rt, size), size) }
@(export, link_name = "js_calloc") js_calloc :: proc "c" (ctx: ^Context, count, size: uint) -> rawptr { return allocated(ctx, calloc_rt(ctx.rt, count, size), count * size) }
@(export, link_name = "js_mallocz") js_mallocz :: proc "c" (ctx: ^Context, size: uint) -> rawptr { return allocated(ctx, mallocz_rt(ctx.rt, size), size) }
@(export, link_name = "js_realloc") js_realloc :: proc "c" (ctx: ^Context, p: rawptr, size: uint) -> rawptr { return allocated(ctx, realloc_rt(ctx.rt, p, size), size) }
@(export, link_name = "js_free") js_free :: proc "c" (ctx: ^Context, p: rawptr) { free_rt(ctx.rt, p) }
@(export, link_name = "js_malloc_usable_size") js_usable :: proc "c" (ctx: ^Context, p: rawptr) -> uint { return usable_rt(ctx.rt, p) }

@(export, link_name = "js_strndup")
js_strndup :: proc "c" (ctx: ^Context, s: [^]u8, n: uint) -> cstring {
	out := ([^]u8)(js_malloc(ctx, n + 1))
	if out == nil { return nil }
	day.copy_bytes(out, s, int(n))
	out[n] = 0
	return cstring(out)
}

@(export, link_name = "js_strdup")
js_strdup :: proc "c" (ctx: ^Context, s: cstring) -> cstring { return js_strndup(ctx, ([^]u8)(s), uint(len(s))) }

Interrupt_Handler :: #type proc "c" (rt: ^Context, opaque: rawptr) -> i32

TICK_NS :: 4_000_000
TICKS_IDLE :: 250

Ticker :: struct {
	thread:  posix.pthread_t,
	started: bool,
	active:  bool,
	asleep:  bool,
	quit:    bool,
	lock:    day.Lock,
	wake:    day.Signal,
}

ticker_start :: #force_inline proc "contextless" (rt: ^Runtime) {
	intrinsics.atomic_store(&rt.ticker.active, true)
	if intrinsics.expect(intrinsics.atomic_load(&rt.ticker.asleep), false) { ticker_wake(rt) }
}

ticker_wake :: #force_no_inline proc "contextless" (rt: ^Runtime) {
	t := &rt.ticker
	day.lock(&t.lock)
	intrinsics.atomic_store(&t.asleep, false)
	day.signal_all(&t.wake)
	day.unlock(&t.lock)
}

ticker_main :: proc "c" (data: rawptr) -> rawptr {
	rt := (^Runtime)(data)
	t := &rt.ticker
	idle := 0
	for !intrinsics.atomic_load(&t.quit) {
		day.lock(&t.lock)
		if !intrinsics.atomic_load(&t.quit) { day.signal_wait(&t.wake, &t.lock, TICK_NS) }
		day.unlock(&t.lock)
		if intrinsics.atomic_load(&t.active) {
			idle = 0
			day.interrupt_poll(rt.vm)
			continue
		}
		idle += 1
		if idle < TICKS_IDLE { continue }
		idle = 0
		day.lock(&t.lock)
		intrinsics.atomic_store(&t.asleep, true)
		for intrinsics.atomic_load(&t.asleep) && !intrinsics.atomic_load(&t.quit) && !intrinsics.atomic_load(&t.active) { day.signal_wait(&t.wake, &t.lock, 0) }
		intrinsics.atomic_store(&t.asleep, false)
		day.unlock(&t.lock)
	}
	return nil
}

ticker_stop :: proc "contextless" (rt: ^Runtime) {
	t := &rt.ticker
	if !t.started { return }
	intrinsics.atomic_store(&t.quit, true)
	ticker_wake(rt)
	posix.pthread_join(t.thread, nil)
	t.started = false
}

interrupt_polled :: proc "contextless" (vm: ^VM) -> bool {
	rt := runtime_of(vm)
	if rt.handler == nil || vm.embed.stopping || vm.heap.collecting { return false }
	if rt.handler(context_first(rt), rt.handler_data) == 0 { return false }
	vm.embed.stopping = true
	vm.embed.stopped = day.from_cell(uncatchable_new(rt, "interrupted"))
	return true
}

@(export, link_name = "JS_SetInterruptHandler")
set_interrupt_handler :: proc "c" (rt: ^Runtime, handler: Interrupt_Handler, data: rawptr) {
	rt.handler, rt.handler_data = handler, data
	t := &rt.ticker
	if handler == nil || t.started { return }
	t.quit, t.asleep = false, false
	t.started = posix.pthread_create(&t.thread, nil, ticker_main, rt) == nil
	if rt.depth > 0 { ticker_start(rt) }
}

@(export, link_name = "JS_GetVersion")
get_version :: proc "c" () -> cstring { return ENGINE_VERSION }
ENGINE_VERSION :: #config(QUICKJS_VERSION, "0.18.0")
