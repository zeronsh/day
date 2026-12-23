package day

import "base:intrinsics"

op_new_object :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	cap := uintptr(ins_b(i))
	if cap >= MAX_CACHED_CAP { return #must_tail op_new_object_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	shape := vm.interp.empty_shapes[cap]
	if shape == 0 { return #must_tail op_new_object_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	o := (^Object)(alloc_bump(vm, 16 + 8 * cap))
	if o == nil { return #must_tail op_new_object_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	(^u64)(o)^ = u64(shape) | u64(Kind.Object) << 32 | u64(cap) << 56
	o.bf = empty_elements()
	r[ins_a(i)] = from_cell(o)
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_new_object_slow :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	sync(vm, pc, r)
	cap := int(ins_b(i))
	o := new_object(vm, ins_x(i) != 0 ? nil : vm.protos[.Object], cap)
	if cap < MAX_CACHED_CAP && int(o.aux) == cap { vm.interp.empty_shapes[cap] = o.shape }
	r[ins_a(i)] = from_cell(o)
	if heap_spent(vm) { return #must_tail op_heap_exhausted(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	return #must_tail next(i, pc, r, d, vm, k, t, m, 0, EMPTY)
}

copy_pair :: #force_inline proc "contextless" (to, from: [^]Value) {
	a, b := intrinsics.volatile_load(&from[0]), intrinsics.volatile_load(&from[1])
	to[0], to[1] = a, b
}

op_new_object_lit :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	template := (^Object_Template)(uintptr(k[ins_c(i)]))
	head := template.head
	if head == 0 { return #must_tail op_new_object_lit_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	cap := uintptr(head >> 56)
	size := size_of(Object) + cap * size_of(Value)
	run := (^Free_Run)(uintptr(&vm.heap.bump) + size)
	o := (^Object)(run.cur)
	if uintptr(o) + size > run.end { return #must_tail op_new_object_lit_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	run.cur = uintptr(o) + size
	asan_unpoison(uintptr(o), int(size))
	(^u64)(o)^ = head
	o.bf = empty_elements()
	from, to := r[ins_b(i):], obj_inline(o)
	copy_pair(to, from)
	for j: uintptr = 2; intrinsics.expect(j < cap, false); j += 2 { copy_pair(to[j:], from[j:]) }
	if template.n & 1 != 0 { to[cap - 1] = EMPTY }
	r[ins_a(i)] = from_cell(o)
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_new_object_lit_slow :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	sync(vm, pc, r)
	r[ins_a(i)] = from_cell(object_from_template(vm, (^Object_Template)(uintptr(k[ins_c(i)])), r[ins_b(i):]))
	if heap_spent(vm) { return #must_tail op_heap_exhausted(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	return #must_tail next(i, pc, r, d, vm, k, t, m, 0, EMPTY)
}

MAX_CACHED_CAP :: 15
#assert(16 + 8 * (MAX_CACHED_CAP - 1) <= SMALL_DIRECT_MAX)
TEMPLATE_INLINE_MAX :: 62

@(private = "file")
object_from_template :: proc "contextless" (vm: ^VM, t: ^Object_Template, vals: [^]Value) -> ^Object {
	n := int(t.n)
	cap := (n + 1) &~ 1
	if n > TEMPLATE_INLINE_MAX {
		o := new_object(vm, vm.protos[.Object], TEMPLATE_INLINE_MAX)
		for j in 0 ..< n { put(vm, o, t.keys[j], vals[j]) }
		return o
	}
	s: ^Shape
	if t.shape_id == 0 {
		s = shape_root(vm, vm.protos[.Object], .Object, u8(cap))
		for j in 0 ..< n { s = shape_extend(vm, s, t.keys[j], ATTR_DEFAULT) }
	} else { s = shape_ptr(vm, t.shape_id) }
	o := (^Object)(alloc(vm, 16 + 8 * cap, .Object))
	cell_set_header(o, s.header)
	t.shape_id = shape_id(vm, s)
	if n > 0 && size_of(Object) + cap * size_of(Value) <= SMALL_DIRECT_MAX { t.head = u64(t.shape_id) | u64(Kind.Object) << 32 | u64(cap) << 56 }
	o.bf = empty_elements()
	for j in 0 ..< n { obj_inline(o)[j] = vals[j] }
	return o
}

op_new_array :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	n := uintptr(ins_c(i))
	h := vm.interp.array_header
	if n == 0 { return #must_tail op_new_array_empty(i, pc, r, d, vm, k, t, m, acc, prev) }
	cap := n | 1
	if h == 0 || ARRAY_BF_OFFSET + cap * 8 > SMALL_DIRECT_MAX { return #must_tail op_new_array_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	a := (^Object)(alloc_bump(vm, ARRAY_BF_OFFSET + cap * 8))
	if a == nil { return #must_tail op_new_array_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	(^u64)(a)^ = h
	from, to := r[ins_b(i):], ([^]Value)(uintptr(a) + ARRAY_BF_OFFSET)
	a.bf = to
	elem_hdr(a)^ = {u32(n), u32(cap)}
	to[0] = from[0]
	for j: uintptr = 1; intrinsics.expect(j < cap, false); j += 2 { copy_pair(to[j:], from[j:]) }
	if n & 1 == 0 { to[n] = EMPTY }
	r[ins_a(i)] = from_cell(a)
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_new_array_empty :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	h := vm.interp.array_header
	if h == 0 { return #must_tail op_new_array_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	a := (^Object)(alloc_bump(vm, size_of(Object)))
	if a == nil { return #must_tail op_new_array_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	(^u64)(a)^ = h
	a.bf = empty_elements()
	r[ins_a(i)] = from_cell(a)
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_new_array_slow :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	sync(vm, pc, r)
	a := new_array_from(vm, r[ins_b(i):][:ins_c(i)])
	vm.interp.array_header = vm.shapes.array.header
	r[ins_a(i)] = from_cell(a)
	if heap_spent(vm) { return #must_tail op_heap_exhausted(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	return #must_tail next(i, pc, r, d, vm, k, t, m, 0, EMPTY)
}

op_new_array_k :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	n := uintptr(ins_c(i))
	h := vm.interp.array_header
	size := ARRAY_BF_OFFSET + (n | 1) * 8
	if h == 0 || n == 0 || size > SMALL_DIRECT_MAX { return #must_tail op_new_array_k_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	a := (^Object)(alloc_bump(vm, size))
	if a == nil { return #must_tail op_new_array_k_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	(^u64)(a)^ = h
	from, to := k[ins_b(i):], ([^]Value)(uintptr(a) + ARRAY_BF_OFFSET)
	a.bf = to
	elem_hdr(a)^ = {u32(n), u32(n | 1)}
	to[0] = from[0]
	for j := n & 1; j < n; j += 2 { copy_pair(to[j:], from[j:]) }
	if n & 1 == 0 { to[n] = EMPTY }
	r[ins_a(i)] = from_cell(a)
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_new_array_k_slow :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	sync(vm, pc, r)
	a := new_array_from(vm, k[ins_b(i):][:ins_c(i)])
	vm.interp.array_header = vm.shapes.array.header
	r[ins_a(i)] = from_cell(a)
	if heap_spent(vm) { return #must_tail op_heap_exhausted(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	return #must_tail next(i, pc, r, d, vm, k, t, m, 0, EMPTY)
}

op_array_push :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	o := as_object(r[ins_a(i)])
	e := elem_hdr(o)
	n := e.len
	if ins_c(i) != 1 || i32(n) >= i32(e.cap) { return #must_tail op_array_push_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	o.bf[n] = r[ins_b(i)]
	e.len = n + 1
	if intrinsics.expect(header(o) & HEADER_BLACK != 0, false) { return #must_tail op_barrier_at(Ins(from_cell(o)), pc, r, d, vm, o.bf[n:], t, m, acc, prev) }
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_array_push_slow :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	sync(vm, pc, r)
	a := as_object(r[ins_a(i)])
	for v in r[ins_b(i):][:ins_c(i)] { array_push(vm, a, v) }
	if heap_spent(vm) { return #must_tail op_heap_exhausted(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	return #must_tail next(i, pc, r, d, vm, k, t, m, 0, EMPTY)
}
