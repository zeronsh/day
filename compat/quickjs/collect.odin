package quickjs

import "base:intrinsics"
import day "../../src"

Mark_Mode :: enum u8 { Trace, Subtract, Restore }

runtime_of :: #force_inline proc "contextless" (vm: ^VM) -> ^Runtime { return (^Runtime)(vm.embed.compat.rt) }

@(export, link_name = "JS_MarkValue")
mark_value :: proc "c" (rt: ^Runtime, v: JSValue, mark: rawptr) {
	if !is_counted(v) { return }
	g := granule_of(rt, uintptr(v.u))
	switch rt.marking {
	case .Trace: day.mark_cell(&rt.vm.heap, rawptr(uintptr(v.u)))
	case .Subtract: if rt.counts[g] <= COUNT_ZERO { day.vec_push(&rt.borrowed, g) } else { release_granule(rt, g) }
	case .Restore:
		for i in 0 ..< rt.borrowed.n {
			if rt.borrowed.p[i] != g { continue }
			rt.borrowed.n -= 1
			rt.borrowed.p[i] = rt.borrowed.p[rt.borrowed.n]
			return
		}
		retain_granule(rt, g)
	}
}

class_mark :: proc "contextless" (rt: ^Runtime, c: ^Class_Cell) {
	if c.opaque == nil { return }
	c.class.def.gc_mark(rt, JSValue{u64(uintptr(c.self)), TAG_OBJECT}, rawptr(mark_context))
}

mark_context :: proc "c" (rt: ^Runtime, p: rawptr) {}

class_trace :: proc "contextless" (vm: ^VM, o: ^Object, weak: bool) {
	c := (^Class_Cell)(o)
	day.mark_cell(&vm.heap, c.self)
	if c.class.def.gc_mark != nil && vm.heap.full { class_mark(runtime_of(vm), c) }
}

roots_marked :: proc "contextless" (rt: ^Runtime, from: int) {
	for i in from ..< rt.listed.n {
		g := rt.listed.p[i]
		if rt.counts[g] > COUNT_ZERO { day.mark_cell(&rt.vm.heap, cell_at(rt, g)) }
	}
}

gc_roots :: proc "contextless" (vm: ^VM) {
	rt := runtime_of(vm)
	for k in rt.atoms { if k != 0 && !day.key_is_index(k) { day.mark_cell(&vm.heap, rawptr(uintptr(k))) } }
	if !vm.heap.full {
		roots_marked(rt, rt.listed_old)
		return
	}
	rt.marking = .Subtract
	for i in 0 ..< rt.traced.n { class_mark(rt, rt.traced.p[i]) }
	roots_marked(rt, 0)
	rt.marking = .Restore
	for i in 0 ..< rt.traced.n { class_mark(rt, rt.traced.p[i]) }
	rt.marking = .Trace
	rt.borrowed.n = 0
	for i in 0 ..< rt.traced.n { if c := rt.traced.p[i]; day.gc_is_marked(vm, c) { class_mark(rt, c) } }
}

gc_swept :: proc "contextless" (vm: ^VM) {
	rt := runtime_of(vm)
	h := &vm.heap
	keep := h.full ? 0 : rt.listed_old
	for i in keep ..< rt.listed.n {
		g := rt.listed.p[i]
		if rt.counts[g] == COUNT_ZERO {
			rt.counts[g] = COUNT_FREE
			continue
		}
		c := cell_at(rt, g)
		if !day.gc_is_marked(vm, c) {
			c.kind = .Bytes
			day.mark_only(h, c)
		}
		rt.listed.p[keep] = g
		keep += 1
	}
	rt.listed.n, rt.listed_old = keep, keep
	keep = h.full ? 0 : rt.traced_old
	for i in keep ..< rt.traced.n {
		c := rt.traced.p[i]
		if c.kind != .Host || !day.gc_is_marked(vm, c) { continue }
		rt.traced.p[keep] = c
		keep += 1
	}
	rt.traced.n, rt.traced_old = keep, keep
}

gc_collected :: proc "contextless" (vm: ^VM) {
	rt := runtime_of(vm)
	if !rt.asked { rt.threshold = threshold_after(vm) }
	ballast_set(rt, vm.heap.live + vm.heap.external)
}

threshold_after :: proc "contextless" (vm: ^VM) -> uint { return uint(vm.heap.live + vm.heap.external) / 2 * 3 &~ 1 }

BALLAST_STEP :: 64 << 10

ballast_set :: proc "contextless" (rt: ^Runtime, bytes: int) {
	want := uint(bytes + BALLAST_STEP - 1) &~ (BALLAST_STEP - 1)
	if want == rt.ballast_bytes { return }
	if rt.ballast != nil { rt.functions.free(rt.alloc_opaque, rt.ballast) }
	rt.ballast = rt.functions.malloc(rt.alloc_opaque, want)
	rt.ballast_bytes = rt.ballast == nil ? 0 : want
	if rt.ballast != nil {
		day_quickjs_unback(rt.ballast, want)
		return
	}
	h := &rt.vm.heap
	h.young_limit = min(h.young_limit, day.HEAP_STEP)
	if h.full { day.heap_refuse(rt.vm) } else { h.limit_at = 0 }
}

class_finalize :: proc "contextless" (vm: ^VM, cell: ^Cell) {
	c := (^Class_Cell)(cell)
	runtime_of(vm).finalized += 1
	runtime_of(vm).finalizers_run += 1
	if c.class.def.finalizer != nil { c.class.def.finalizer(runtime_of(vm), JSValue{u64(uintptr(c.self)), TAG_OBJECT}) }
	c.opaque = nil
}

@(export, link_name = "JS_RunGC")
run_gc :: proc "c" (rt: ^Runtime) {
	vm := rt.vm
	if vm.heap.collecting { return }
	outermost := rt.depth == 0
	enter(rt)
	if outermost {
		vm.callee, vm.new_target = nil, day.UNDEFINED
		vm.heap.stack_base = 0
		day.gc_clear_kept(vm)
	}
	rt.asked = true
	for round := 0; round < 4 && (round == 0 || rt.finalized > 0); round += 1 {
		rt.finalized = 0
		day.gc_collect(vm, true)
	}
	rt.asked = false
	leave(rt)
}

@(export, link_name = "JS_IsLiveObject")
is_live_object :: proc "c" (rt: ^Runtime, v: JSValue) -> bool {
	o := object_of(v)
	return o != nil && o.kind >= .Object && (!rt.vm.heap.collecting || day.gc_is_marked(rt.vm, o))
}

@(export, link_name = "JS_SetGCThreshold")
set_gc_threshold :: proc "c" (rt: ^Runtime, bytes: uint) { rt.threshold = bytes }

@(export, link_name = "JS_GetGCThreshold")
get_gc_threshold :: proc "c" (rt: ^Runtime) -> uint { return rt.threshold }

@(export, link_name = "JS_SetMemoryLimit")
set_memory_limit :: proc "c" (rt: ^Runtime, bytes: uint) {
	rt.memory_limit = bytes
	day.heap_set_limit(rt.vm, bytes == 0 || bytes > uint(max(int)) ? day.HEAP_LIMIT_DEFAULT : int(bytes))
}

Memory_Usage :: struct {
	malloc_size, malloc_limit, memory_used_size, malloc_count, memory_used_count: i64,
	atom_count, atom_size, str_count, str_size, obj_count, obj_size, prop_count, prop_size, shape_count, shape_size: i64,
	js_func_count, js_func_size, js_func_code_size, js_func_pc2line_count, js_func_pc2line_size: i64,
	c_func_count, array_count, fast_array_count, fast_array_elements, binary_object_count, binary_object_size: i64,
}

@(export, link_name = "JS_ComputeMemoryUsage")
compute_memory_usage :: proc "c" (rt: ^Runtime, out: ^Memory_Usage) {
	h := &rt.vm.heap
	run_gc(rt)
	out^ = {}
	out.malloc_size = i64(h.live + h.external + h.young)
	out.memory_used_size = out.malloc_size
	out.malloc_limit = rt.memory_limit == 0 ? -1 : i64(rt.memory_limit)
	out.atom_count = i64(rt.vm.atoms.count)
	out.malloc_count = i64(rt.listed.n)
	out.memory_used_count = out.malloc_count
	for i in 1 ..< h.n_blocks {
		if h.blocks[i].state != .Small { continue }
		for word, w in h.taken[int(i) * day.BLOCK_MARK_WORDS:][:day.BLOCK_MARK_WORDS] {
			for bits := word; bits != 0; bits &= bits - 1 {
				g := int(i) * day.BLOCK_GRANULES + w * 64 + int(intrinsics.count_trailing_zeros(bits))
				if cell_at(rt, u32(g)).kind >= .Object { out.obj_count += 1 }
			}
		}
	}
}

when #config(DAY_HOST_STATS, false) {
	@(export, link_name = "host_gc_stats")
	host_gc_stats :: proc "c" (rt: ^Runtime, count, total, longest: ^u64) {
		s := &rt.vm.heap.stats
		count^, total^, longest^ = u64(s.minor + s.major), u64(s.total_ns), u64(s.max_ns)
	}
}
