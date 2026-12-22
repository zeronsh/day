package day

op_new_object :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64) -> Value {
	cap := int(ins_b(i))
	shape := vm.interp.empty_shapes[min(cap, MAX_CACHED_CAP)]
	o := (^Object)(alloc_fast(vm, 16 + 8 * cap, .Object))
	if shape == 0 || o == nil { return #must_tail op_new_object_slow(i, pc, r, d, vm, k, t, m) }
	(^u64)(o)^ = u64(shape) | u64(Kind.Object) << 32 | u64(cap) << 56
	o.bf = empty_elements()
	r[ins_a(i)] = from_cell(o)
	return #must_tail next(i, pc, r, d, vm, k, t, m)
}

op_new_object_slow :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64) -> Value {
	sync(vm, pc, r)
	cap := int(ins_b(i))
	o := new_object(vm, vm.protos[.Object], cap)
	if cap < MAX_CACHED_CAP && int(o.aux) == cap { vm.interp.empty_shapes[cap] = o.shape }
	r[ins_a(i)] = from_cell(o)
	return #must_tail next(i, pc, r, d, vm, k, t, m)
}

op_new_object_lit :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64) -> Value {
	template := (^Object_Template)(uintptr(k[ins_c(i)]))
	n := uintptr(template.n)
	if template.shape_id == 0 { return #must_tail op_new_object_lit_slow(i, pc, r, d, vm, k, t, m) }
	cap := (n + 1) &~ 1
	o := (^Object)(alloc_fast(vm, int(16 + 8 * cap), .Object))
	if o == nil { return #must_tail op_new_object_lit_slow(i, pc, r, d, vm, k, t, m) }
	(^u64)(o)^ = u64(template.shape_id) | u64(Kind.Object) << 32 | u64(cap) << 56
	o.bf = empty_elements()
	from, to := r[ins_b(i):], obj_inline(o)
	for j: uintptr = 0; j < n; j += 1 { to[j] = from[j] }
	r[ins_a(i)] = from_cell(o)
	return #must_tail next(i, pc, r, d, vm, k, t, m)
}

op_new_object_lit_slow :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64) -> Value {
	sync(vm, pc, r)
	r[ins_a(i)] = from_cell(object_from_template(vm, (^Object_Template)(uintptr(k[ins_c(i)])), r[ins_b(i):]))
	return #must_tail next(i, pc, r, d, vm, k, t, m)
}

MAX_CACHED_CAP :: 15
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
	if t.shape_id == 0 {
		id := shape_for(vm, vm.protos[.Object], cap)
		for j in 0 ..< n { id, _, _ = shape_add(vm, id, t.keys[j], ATTR_DEFAULT) }
		t.shape_id = id
	}
	o := (^Object)(alloc(vm, 16 + 8 * cap, .Object))
	o.shape = u32(t.shape_id)
	o.aux = u8(cap)
	o.bf = empty_elements()
	for j in 0 ..< n { obj_inline(o)[j] = vals[j] }
	return o
}

op_new_array :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> bool {
	r[ins_a(i)] = from_cell(new_array_from(vm, r[ins_b(i):][:ins_c(i)]))
	return true
}

op_new_array_k :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> bool {
	r[ins_a(i)] = from_cell(new_array_from(vm, k[ins_b(i):][:ins_c(i)]))
	return true
}

op_array_push :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> bool {
	a := as_object(r[ins_a(i)])
	for v in r[ins_b(i):][:ins_c(i)] { array_push(vm, a, v) }
	return true
}
