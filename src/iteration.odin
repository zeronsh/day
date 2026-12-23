package day

import "base:intrinsics"

Iter :: struct { iter, next: Value, index: int }

Iter_Guard :: struct {
	epoch:       u32,
	has_return:  bool,
	array_shape: u32,
	iter_slot:   ^Value,
	next_slot:   ^Value,
	iter_fn:     Value,
	next_fn:     Value,
}

@(private = "file")
guarded_slot :: proc "contextless" (vm: ^VM, o: ^Object, key: Key, missing: ^Value) -> ^Value {
	mark_proto_cached(vm, o)
	slot, attrs, found := shape_find(vm, Shape_Id(o.shape), key)
	return found && .Accessor not_in attrs ? slot_ptr(o, slot) : missing
}

iter_guard_refresh :: #force_no_inline proc "contextless" (vm: ^VM) {
	@(static, rodata) missing := UNDEFINED
	g := &vm.interp.iter
	g.iter_slot, g.next_slot = &missing, &missing
	g.iter_slot = guarded_slot(vm, vm.protos[.Array], vm.names.Symbol_iterator, &missing)
	g.next_slot = guarded_slot(vm, vm.protos[.Array_Iterator], vm.names.next, &missing)
	g.has_return = false
	for o := vm.protos[.Array_Iterator]; o != nil; o = obj_proto(vm, o) {
		if o.kind == .Proxy { g.has_return = true; break }
		mark_proto_cached(vm, o)
		if _, _, found := shape_find(vm, Shape_Id(o.shape), vm.names.return_); found { g.has_return = true; break }
	}
	g.epoch = cache_epoch(vm)
}

iter_guard_holds :: #force_inline proc "contextless" (vm: ^VM) -> bool {
	g := &vm.interp.iter
	return g.epoch == vm.proto_epoch && g.iter_slot^ == g.iter_fn && g.next_slot^ == g.next_fn
}

array_iteration_pristine :: proc "contextless" (vm: ^VM) -> bool {
	if vm.interp.iter.epoch != vm.proto_epoch { iter_guard_refresh(vm) }
	return iter_guard_holds(vm)
}

is_pristine_array :: proc "contextless" (vm: ^VM, v: Value) -> bool {
	if !is_kind(v, .Array) || !array_iteration_pristine(vm) { return false }
	o := as_object(v)
	if o.shape == vm.interp.iter.array_shape { return true }
	if obj_proto(vm, o) != vm.protos[.Array] { return false }
	_, _, own := shape_find(vm, Shape_Id(o.shape), vm.names.Symbol_iterator)
	return !own
}

iter_open :: #force_inline proc "contextless" (vm: ^VM, iterable: Value) -> (it: Iter, ok: bool) {
	if is_pristine_array(vm, iterable) { return {iterable, EMPTY, 0}, true }
	it.iter, it.next = iter_get(vm, iterable) or_return
	return it, true
}

iter_open_with :: proc "contextless" (vm: ^VM, iterable, method: Value) -> (it: Iter, ok: bool) {
	if method == vm.interp.iter.iter_fn && is_kind(iterable, .Array) && array_iteration_pristine(vm) { return {iterable, EMPTY, 0}, true }
	it.iter, it.next = iter_from_method(vm, iterable, method) or_return
	return it, true
}

iter_get :: proc "contextless" (vm: ^VM, iterable: Value) -> (iter, next: Value, ok: bool) {
	if is_nullish(iterable) { throw_type(vm, "%s is not iterable", iterable); return }
	method := get_known(vm, iterable, vm.names.Symbol_iterator) or_return
	if !is_callable(method) { throw_type(vm, "%s is not iterable", iterable); return }
	return iter_from_method(vm, iterable, method)
}

iter_from_method :: proc "contextless" (vm: ^VM, iterable, method: Value) -> (iter, next: Value, ok: bool) {
	iter = call(vm, method, iterable) or_return
	if !is_object(iter) { throw_type(vm, "Result of the Symbol.iterator method is not an object"); return }
	next = get_known(vm, iter, vm.names.next) or_return
	return iter, next, true
}

@(private = "file")
array_next :: proc "contextless" (vm: ^VM, a: Value, i: int) -> (v: Value, done: bool, ok: bool) {
	o := as_object(a)
	elems_settle(vm, o)
	if .Slow_Elements not_in o.flags && i < int(elem_hdr(o).len) && o.bf[i] != EMPTY { return o.bf[i], false, true }
	n := length_of(vm, o) or_return
	if i64(i) >= n { return UNDEFINED, true, true }
	v = get_index(vm, a, i64(i)) or_return
	return v, false, true
}

iter_next :: proc "contextless" (vm: ^VM, it: ^Iter) -> (v: Value, done: bool, ok: bool) {
	if it.next != EMPTY { return iter_step(vm, it.iter, it.next) }
	if o := as_object(it.iter); .Slow_Elements not_in o.flags && u64(it.index) < u64(elem_hdr(o).len) && o.bf[it.index] != EMPTY {
		it.index += 1
		return o.bf[it.index - 1], false, true
	}
	if it.index < 0 { return UNDEFINED, true, true }
	v, done, ok = array_next(vm, it.iter, it.index)
	it.index = done ? -1 : it.index + 1
	return
}

@(private = "file")
array_close :: #force_no_inline proc "contextless" (vm: ^VM, a: Value, index: int, throwing: bool) -> bool {
	if vm.interp.iter.epoch != vm.proto_epoch { iter_guard_refresh(vm) }
	if !vm.interp.iter.has_return { return !throwing }
	it := new_builtin_iterator(vm, .Array_Iterator, .Array_Values, a)
	it.index = i64(index)
	return iterator_close(vm, from_cell(it), throwing)
}

iter_close :: proc "contextless" (vm: ^VM, it: ^Iter, throwing: bool) -> bool {
	if it.next == EMPTY { return array_close(vm, it.iter, it.index, throwing) }
	return iterator_close(vm, it.iter, throwing)
}

op_get_iter :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	v := r[ins_b(i)]
	g := &vm.interp.iter
	if ins_x(i) == 0 && u64(v) & m == 0 && v != EMPTY && as_cell(v).shape == g.array_shape && iter_guard_holds(vm) {
		s := r[ins_a(i):]
		s[0], s[1], s[2] = v, EMPTY, Value(t)
		return #must_tail next(i, pc, r, d, vm, k, t, m, acc)
	}
	return #must_tail op_get_iter_cold(i, pc, r, d, vm, k, t, m, acc)
}

get_iter :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	v := r[ins_b(i)]
	s := r[ins_a(i):]
	if ins_x(i) == 0 && is_pristine_array(vm, v) {
		s[0], s[1], s[2] = v, EMPTY, from_int(0)
		return true
	}
	iter, method: Value
	if ins_x(i) == 1 {
		if is_nullish(v) { throw_type(vm, "%s is not async iterable", v); return false }
		f := get(vm, v, vm.names.Symbol_asyncIterator) or_return
		if is_nullish(f) {
			iter, method = iter_get(vm, v) or_return
			iter, method = async_from_sync_iterator(vm, iter, method) or_return
		} else {
			if !is_callable(f) { throw_type(vm, "%s is not async iterable", v); return false }
			iter, method = iter_from_method(vm, v, f) or_return
		}
	} else {
		iter, method = iter_get(vm, v) or_return
	}
	s[0], s[1], s[2] = iter, method, from_int(0)
	return true
}

op_iter_next :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	s := r[at_b(i, pc):]
	if s[1] == EMPTY && s[0] != EMPTY {
		o := as_object(s[0])
		at := u32(s[2])
		if .Slow_Elements not_in o.flags && at < elem_hdr(o).len {
			v := o.bf[at]
			if v != EMPTY {
				s[2] = Value(t | u64(at + 1))
				r[ins_a(i)] = v
				if ins_x(i) != 0 { return #must_tail next(i, pc, r, d, vm, k, t, m, acc) }
				return #must_tail next(i, pc[ins_sc(i):], r, d, vm, k, t, m, acc)
			}
		}
	}
	if s[0] != EMPTY && is_kind(s[0], .Iterator) { return #must_tail op_iterate_builtin(i, pc, r, d, vm, k, t, m, acc) }
	if ins_x(i) == 2 { return #must_tail op_iter_next_op_cold(i, pc, r, d, vm, k, t, m, acc) }
	if can_resume_inline(vm, s[0], s[1]) { return #must_tail op_gen_iterate(i, pc, r, d, vm, k, t, m, acc) }
	if s[0] != EMPTY && is_kind(s[1], .Function) { return #must_tail op_iterate_call(i, pc, r, d, vm, k, t, m, acc) }
	return #must_tail op_iter_next_op_cold(i, pc, r, d, vm, k, t, m, acc)
}

RESULT_SHAPES :: 4
Result_Shape :: struct { shape, value, done: u32 }

is_iterate_frame :: #force_inline proc "contextless" (r: [^]Value) -> bool { return uintptr(r[F_RET]) == uintptr(&builtin_code[0][1]) }

iterate_abandon :: proc "contextless" (r: [^]Value, site: Ins) {
	if ins_x(site) != 0 { r[ins_b(site)] = EMPTY }
}

op_iterate_call :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	s := r[ins_b(i):]
	fn := (^Function)(uintptr(s[1]))
	code := fn.code
	f := r[frame_code(r).nregs + ENTRY_SLOTS:]
	if .Class_Ctor in fn.flags || uintptr(f) > uintptr(shared_load(&vm.stack_limit)) { return #must_tail op_iter_next_op_cold(i, pc, r, d, vm, k, t, m, acc) }
	f[F_LINK_BASE] = Value(uintptr(r))
	f[F_LINK_PC] = Value(uintptr(pc))
	f[F_OWNER] = EMPTY
	f[F_CALLEE] = s[1]
	f[F_RET] = Value(uintptr(&builtin_code[0][1]))
	f[F_BASE] = Value(uintptr(&f[F_LINK_BASE]))
	f[-1] = Value(uintptr(code.k))
	f[0] = s[0]
	for j: u64 = 1; j <= u64(code.nparams); j += 1 { f[j] = UNDEFINED }
	return #must_tail next(i, code.start, f, d, vm, code.k, t, m, acc)
}

op_iter_result :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	v := r[2]
	if u64(v) & m == 0 {
		shape := as_cell(v).shape
		c := &vm.interp.result_shapes[shape % RESULT_SHAPES]
		if c.shape == shape && (^Value)(uintptr(v) + uintptr(c.done))^ == FALSE {
			back := ([^]Ins)(uintptr(r[1]))
			base := ([^]Value)(uintptr(r[0]))
			site := back[-1]
			base[ins_a(site)] = (^Value)(uintptr(v) + uintptr(c.value))^
			base_k := ([^]Value)(uintptr(base[-1]))
			if ins_x(site) != 0 { return #must_tail next(i, back, base, d, vm, base_k, t, m, acc) }
			return #must_tail next(i, back[ins_sc(site):], base, d, vm, base_k, t, m, acc)
		}
	}
	return #must_tail op_iter_result_slow(i, pc, r, d, vm, k, t, m, acc)
}

@(private = "file")
op_iter_result_slow :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	res := r[2]
	back := ([^]Ins)(uintptr(r[1]))
	base := ([^]Value)(uintptr(r[0]))
	base_k := ([^]Value)(uintptr(base[-1]))
	site := back[-1]
	sync(vm, back, base)
	result_shape_learn(vm, res)
	v, done, ok := iter_unpack(vm, res)
	if !ok || done {
		iterate_abandon(base, site)
		if !ok { return #must_tail op_unwind(i, back, base, d, vm, base_k, t, m, 0) }
		base[ins_a(site)] = UNDEFINED
		return #must_tail next(i, back, base, d, vm, base_k, t, m, 0)
	}
	base[ins_a(site)] = v
	return #must_tail next(i, ins_x(site) != 0 ? back : back[ins_sc(site):], base, d, vm, base_k, t, m, 0)
}

@(private = "file")
result_shape_learn :: proc "contextless" (vm: ^VM, res: Value) {
	if !is_kind(res, .Object) { return }
	o := as_object(res)
	done, done_attrs, has_done := shape_find(vm, Shape_Id(o.shape), vm.names.done)
	value, value_attrs, has_value := shape_find(vm, Shape_Id(o.shape), vm.names.value)
	if !has_done || !has_value || .Accessor in (done_attrs | value_attrs) || max(done, value) >= int(o.aux) { return }
	vm.interp.result_shapes[o.shape % RESULT_SHAPES] = {o.shape, u32(slot_offset(o, value)), u32(slot_offset(o, done))}
}

@(private = "file")
iter_skip :: proc "contextless" (vm: ^VM, iter, next: Value) -> (done: bool, ok: bool) {
	r := call(vm, next, iter) or_return
	if !is_object(r) { throw_type(vm, "Iterator result %s is not an object", r); return }
	return to_bool(get(vm, r, vm.names.done) or_return), true
}

iter_next_op :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (offset: int, ok: bool) {
	s := r[ins_b(i):]
	destructuring := ins_x(i) != 0
	if s[0] == EMPTY { r[ins_a(i)] = UNDEFINED; return 0, true }
	v: Value
	done: bool
	if s[1] == EMPTY {
		at := int(as_int(s[2]))
		v, done, ok = array_next(vm, s[0], at)
		s[2] = from_int(i32(at + 1))
	} else if ins_x(i) == 2 && !is_kind(s[0], .Iterator) {
		done, ok = iter_skip(vm, s[0], s[1])
	} else {
		v, done, ok = iter_step(vm, s[0], s[1])
	}
	if !ok || done {
		if destructuring { s[0] = EMPTY }
		if !ok { return 0, false }
		r[ins_a(i)] = UNDEFINED
		return 0, true
	}
	r[ins_a(i)] = v
	return destructuring ? 0 : ins_sc(i), true
}

op_iter_close :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	s := r[ins_a(i):]
	g := &vm.interp.iter
	if s[0] == EMPTY || (s[1] == EMPTY && g.epoch == vm.proto_epoch && !g.has_return) { return #must_tail next(i, pc, r, d, vm, k, t, m, acc) }
	return #must_tail op_iter_close_op_cold(i, pc, r, d, vm, k, t, m, acc)
}

iter_close_op :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> bool {
	s := r[ins_a(i):]
	throwing := ins_x(i) != 0
	it := Iter{s[0], s[1], s[1] == EMPTY ? int(as_int(s[2])) : 0}
	return iter_close(vm, &it, throwing) || throwing
}

iter_rest :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	s := r[ins_b(i):]
	list := new_array(vm, 0)
	it := Iter{s[0], s[1], s[1] == EMPTY ? int(as_int(s[2])) : 0}
	s[0] = EMPTY
	if it.iter != EMPTY { iter_append(vm, list, &it) or_return }
	r[ins_a(i)] = from_cell(list)
	return true
}

array_extend :: proc "contextless" (vm: ^VM, list: ^Object, vals: []Value) -> (ok: bool) {
	if len(vals) == 0 { return true }
	at := int(elem_hdr(list).len)
	n := at + len(vals)
	if !is_dense(list) || n > DENSE_MAX {
		for v in vals { array_append(vm, list, v == EMPTY ? UNDEFINED : v) or_return }
		return true
	}
	if !elems_reserve(vm, list, n, at == 0) {
		heap_refuse(vm)
		return heap_ok(vm)
	}
	intrinsics.mem_copy_non_overlapping(list.bf[at:], raw_data(vals), len(vals) * size_of(Value))
	fill_holes(list.bf[at:n])
	elem_hdr(list).len = u32(n)
	barrier_cell(vm, list)
	return heap_ok(vm)
}

array_open :: proc "contextless" (vm: ^VM, list: ^Object, n: int) -> [^]Value {
	at := int(elem_hdr(list).len)
	if n <= 0 || at + n > DENSE_MAX || !is_dense(list) || !elems_reserve(vm, list, at + n, at == 0) { return nil }
	return list.bf[at:]
}

array_close_at :: proc "contextless" (vm: ^VM, list: ^Object, end: [^]Value) {
	elem_hdr(list).len = u32((uintptr(end) - uintptr(list.bf)) / size_of(Value))
	barrier_cell(vm, list)
}

array_extend_chars :: proc "contextless" (vm: ^VM, list: ^Object, chars: []u8) -> (ok: bool) {
	to := array_open(vm, list, len(chars))
	if to == nil {
		for c in chars { array_append(vm, list, from_cell(vm.atoms.chars[c])) or_return }
		return true
	}
	for c, i in chars { to[i] = from_cell(vm.atoms.chars[c]) }
	array_close_at(vm, list, to[len(chars):])
	return true
}

@(private = "file")
iter_append_known :: proc "contextless" (vm: ^VM, list: ^Object, it: ^Builtin_Iterator) -> (ok: bool) {
	if it.a == UNDEFINED { return true }
	at := it.index
	#partial switch it.sub {
	case .Array_Keys:
		o := as_object(it.a)
		first, n := int(elem_hdr(list).len), int(elem_hdr(o).len) - int(at)
		if o.kind != .Array || n <= 0 || first + n > DENSE_MAX || !is_dense(list) { return true }
		if !elems_reserve(vm, list, first + n, first == 0) { return true }
		for j in 0 ..< n { list.bf[first + j] = from_int(i32(int(at) + j)) }
		elem_hdr(list).len = u32(first + n)
		it.index = i64(elem_hdr(o).len)
	case .Array_Values:
		o := as_object(it.a)
		elems_settle(vm, o)
		if o.kind == .Typed_Array {
			ta := (^Typed_Array)(o)
			typed_sync(vm, ta)
			first, n := int(elem_hdr(list).len), ta.len - int(at)
			if elem_is_big(ta.elem) || n <= 0 || first + n > DENSE_MAX || !is_dense(list) { return true }
			if !elems_reserve(vm, list, first + n, first == 0) {
				heap_refuse(vm)
				return heap_ok(vm)
			}
			elems_to_values(vm, list.bf[first:], ta.data[int(at) << ta.shift:], ta.elem, n)
			elem_hdr(list).len = u32(first + n)
			it.index = i64(ta.len)
		} else if o.kind == .Array && is_dense(o) && !indexed_protos(vm) && at < i64(elem_hdr(o).len) {
			it.index = i64(elem_hdr(o).len)
			return array_extend(vm, list, o.bf[at:it.index])
		}
	case .Set_Values, .Map_Keys, .Map_Values:
		c := (^Collection)(as_object(it.a))
		if uintptr(it.b) != uintptr(c.table) { return true }
		width := it.sub == .Set_Values ? 1 : 2
		from := ([^]Value)(c.entries)
		value := it.sub == .Map_Values ? 1 : 0
		if to := array_open(vm, list, min(int(c.size), int(c.table.used) - int(it.index))); to != nil {
			for ; it.index < i64(c.table.used); it.index += 1 {
				e := from[int(it.index) * width:]
				if e[0] == EMPTY { continue }
				to[0] = e[value]
				to = to[1:]
			}
			array_close_at(vm, list, to)
			return true
		}
		for ; it.index < i64(c.table.used); it.index += 1 {
			e := from[int(it.index) * width:]
			if e[0] != EMPTY { array_append(vm, list, e[value]) or_return }
		}
	case .Map_Entries, .Set_Entries:
		c := (^Collection)(as_object(it.a))
		if uintptr(it.b) != uintptr(c.table) { return true }
		width := it.sub == .Set_Entries ? 1 : 2
		from := ([^]Value)(c.entries)
		if first, n := int(elem_hdr(list).len), int(c.size); is_dense(list) && first + n <= DENSE_MAX { elems_reserve(vm, list, first + n, first == 0) }
		for ; it.index < i64(c.table.used); it.index += 1 {
			e := from[int(it.index) * width:]
			if e[0] != EMPTY { array_append(vm, list, pair(vm, e[0], e[width - 1])) or_return }
		}
	case .String:
		at := int(it.index)
		it.index = i64(as_string(it.a).len)
		return array_extend_text(vm, list, str_view(vm, as_string(it.a)), at)
	}
	return true
}

@(private = "file")
array_extend_text :: proc "contextless" (vm: ^VM, list: ^Object, v: Str_View, from: int) -> (ok: bool) {
	if v.l1 != nil { return array_extend_chars(vm, list, v.l1[from:v.len]) }
	if first := int(elem_hdr(list).len); is_dense(list) && first + v.len - from <= DENSE_MAX { elems_reserve(vm, list, first + v.len - from, first == 0) }
	for i := from; i < v.len; {
		cp, n := view_code_point(v, i)
		i += n
		array_append(vm, list, from_cell(str_code_point(vm, cp))) or_return
	}
	return true
}

known_source :: proc "contextless" (vm: ^VM, v: Value) -> (kind: Iterator_Kind, known: bool) {
	if !is_cell(v) { return }
	proto: Proto
	want: Value
	#partial switch as_cell(v).kind {
	case .String: kind, proto = .String, .String_Iterator
	case .Set: kind, proto, want = .Set_Values, .Set_Iterator, vm.builtins.set_values
	case .Map: kind, proto, want = .Map_Entries, .Map_Iterator, vm.builtins.map_entries
	case: return
	}
	method := known_slot(vm, v, vm.names.Symbol_iterator)
	if method == nil || (kind == .String ? !is_native(method^, string_iterator) : method^ != want) { return }
	next := known_slot(vm, from_cell(vm.protos[proto]), vm.names.next)
	return kind, next != nil && next^ == vm.builtins.iter_methods[kind].next
}

append_directly :: proc "contextless" (vm: ^VM, list: ^Object, v: Value) -> (done, ok: bool) {
	kind, known := known_source(vm, v)
	if !known { return false, true }
	if kind == .String { return true, array_extend_text(vm, list, str_view(vm, as_string(v)), 0) }
	t := (^Collection)(as_object(v)).table
	it := Builtin_Iterator{sub = kind, a = v, b = table_value(t), index = i64(t.first)}
	return true, table_is_static(t) || iter_append_known(vm, list, &it)
}

iter_append :: proc "contextless" (vm: ^VM, list: ^Object, it: ^Iter) -> (ok: bool) {
	if it.next == EMPTY {
		o := as_object(it.iter)
		elems_settle(vm, o)
		if it.index >= 0 && is_dense(o) && !indexed_protos(vm) {
			n := int(elem_hdr(o).len)
			from := it.index
			it.index = -1
			return from >= n || array_extend(vm, list, o.bf[from:n])
		}
	} else if is_kind(it.iter, .Iterator) {
		known := (^Builtin_Iterator)(as_object(it.iter))
		if vm.builtins.iter_methods[known.sub].next == it.next { iter_append_known(vm, list, known) or_return }
	} else if is_kind(it.iter, .Generator) && it.next == vm.builtins.generator_next { return gen_collect(vm, (^Generator)(as_object(it.iter)), list) }
	for {
		v, done := iter_next(vm, it) or_return
		if done { return true }
		array_append(vm, list, v) or_return
	}
}

array_spread :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	list := as_object(r[ins_a(i)])
	v := r[ins_b(i)]
	if is_pristine_array(vm, v) && .Slow_Elements not_in as_object(v).flags {
		from := as_object(v)
		if !indexed_protos(vm) { return array_extend(vm, list, elements(from)) }
		for j := 0; j < int(elem_hdr(from).len); j += 1 {
			x := EMPTY
			if .Slow_Elements not_in from.flags { x = from.bf[j] }
			if x == EMPTY { x = get_index(vm, v, i64(j)) or_return }
			array_append(vm, list, x) or_return
		}
		return true
	}
	if append_directly(vm, list, v) or_return { return true }
	it := iter_open(vm, v) or_return
	return iter_append(vm, list, &it)
}

op_jump_iter_pristine :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	if iter_guard_holds(vm) && !vm.interp.iter.has_return { return #must_tail next(i, pc[ins_bc(i):], r, d, vm, k, t, m, acc) }
	return #must_tail op_jump_iter_pristine_cold(i, pc, r, d, vm, k, t, m, acc)
}

@(private = "file")
jump_iter_pristine :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (offset: int, ok: bool) {
	return array_iteration_pristine(vm) && !vm.interp.iter.has_return ? ins_bc(i) : 0, true
}

@(private = "file")
op_get_iter_cold :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	sync(vm, pc, r)
	if !get_iter(vm, i, r, k) { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0) }
	return #must_tail next(i, pc, r, d, vm, k, t, m, 0)
}

op_iter_next_op_cold :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	sync(vm, pc, r)
	offset, ok := iter_next_op(vm, i, r, k)
	if !ok { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0) }
	return #must_tail next(i, pc[offset:], r, d, vm, k, t, m, 0)
}

@(private = "file")
op_iter_close_op_cold :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	sync(vm, pc, r)
	if !iter_close_op(vm, i, r, k) { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0) }
	return #must_tail next(i, pc, r, d, vm, k, t, m, 0)
}

@(private = "file")
op_jump_iter_pristine_cold :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	sync(vm, pc, r)
	offset, ok := jump_iter_pristine(vm, i, r, k)
	if !ok { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0) }
	return #must_tail next(i, pc[offset:], r, d, vm, k, t, m, 0)
}

@(private = "file")
op_for_in_next_cold :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	sync(vm, pc, r)
	offset, ok := for_in_next(vm, i, r, k)
	if !ok { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0) }
	return #must_tail next(i, pc[offset:], r, d, vm, k, t, m, 0)
}

ENUM_CACHE_SIZE :: 64

Enum_Cache_Entry :: struct { shape: u32, epoch: u32, keys: ^Object }

For_In :: struct {
	using cell: Cell,
	object:     ^Object,
	keys:       ^Object,
	at:         u32,
	n:          u32,
	own_from:   u32,
	own_to:     u32,
	layout:     ^Shape,
}

@(private = "file")
enum_list_add :: proc "contextless" (vm: ^VM, list: ^Object, key: Value, seen: ^Object) -> bool {
	if seen != nil {
		k, _ := to_key(vm, key)
		if own, ok := get_own(vm, seen, k); ok && own.found { return true }
	}
	return array_append(vm, list, key)
}

@(private = "file")
chain_enumerates_nothing :: proc "contextless" (vm: ^VM, o: ^Object) -> bool {
	for p := obj_proto(vm, o); p != nil; p = obj_proto(vm, p) {
		if p.kind == .Proxy || p.kind == .String_Object || p.kind == .Typed_Array || p.kind == .Module_Namespace || p.kind == .Global || p.kind == .Arguments { return false }
		if .Slow_Elements in p.flags || elem_hdr(p).len != 0 { return false }
		mark_proto_cached(vm, p)
		keys, ok := own_keys(vm, p, .Strings)
		if !ok { vm.exception = EMPTY; return false }
		for key in keys.bf[:elem_hdr(keys).len] {
			k, _ := to_key(vm, key)
			own, got := get_own(vm, p, k)
			if !got { vm.exception = EMPTY; return false }
			if own.found && .Enumerable in own.attrs { return false }
		}
	}
	return true
}

@(private = "file")
enum_collect :: proc "contextless" (vm: ^VM, o: ^Object, list: ^Object, seen: ^Object, last: bool) -> (ok: bool) {
	keys := own_keys(vm, o, .Strings) or_return
	for i in 0 ..< int(elem_hdr(keys).len) {
		key := keys.bf[i]
		k := to_key(vm, key) or_return
		listed := o.kind == .Proxy
		if !listed {
			own := get_own(vm, o, k) or_return
			if !own.found { continue }
			listed = .Enumerable in own.attrs
		}
		if listed { enum_list_add(vm, list, key, seen) or_return }
		if !last { put(vm, seen, k, TRUE) }
	}
	return true
}

for_in_prep :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	v := r[ins_b(i)]
	s := r[ins_a(i):]
	if is_nullish(v) { s[0] = EMPTY; return true }
	o := to_object(vm, v) or_return
	st := (^For_In)(alloc(vm, size_of(For_In), .Internal))
	st.object = o
	s[0] = from_cell(st)
	plain := (o.kind == .Object || o.kind == .Array) && .Slow_Elements not_in o.flags
	cacheable := plain && elem_hdr(o).len == 0
	entry := &vm.interp.enum_cache[o.shape % ENUM_CACHE_SIZE]
	keys: ^Object
	if cacheable && entry.shape == o.shape && entry.epoch == vm.proto_epoch && entry.keys != nil {
		keys = entry.keys
		st.own_to = elem_hdr(keys).len
	} else {
		keys = new_array(vm, 0)
		if (plain || o.kind == .Function) && chain_enumerates_nothing(vm, o) {
			enum_collect(vm, o, keys, nil, true) or_return
			st.own_to = elem_hdr(keys).len
			for st.own_from < st.own_to {
				key, _ := to_key(vm, keys.bf[st.own_from])
				if !key_is_index(key) { break }
				st.own_from += 1
			}
			shape_find(vm, Shape_Id(o.shape), vm.names.empty)
			if cacheable { entry^ = {o.shape, cache_epoch(vm), keys} }
		} else {
			seen := new_object(vm, nil, 0)
			for p := o; p != nil; {
				enum_collect(vm, p, keys, seen, p.kind != .Proxy && obj_proto(vm, p) == nil) or_return
				p = get_prototype_of(vm, p) or_return
			}
		}
	}
	st.shape = o.shape
	st.layout = obj_shape(vm, o)
	st.keys = keys
	st.n = elem_hdr(keys).len
	barrier_cell(vm, st)
	return true
}

op_for_in_next :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	v := r[ins_b(i)]
	if v != EMPTY {
		st := (^For_In)(uintptr(v))
		at := st.at
		if at >= st.own_from && at < st.own_to && st.object.shape == st.shape {
			r[ins_a(i)] = st.keys.bf[at]
			st.at = at + 1
			return #must_tail next(i, pc[ins_sc(i):], r, d, vm, k, t, m, acc)
		}
		if at < st.n { return #must_tail op_for_in_next_cold(i, pc, r, d, vm, k, t, m, acc) }
	}
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc)
}

@(private = "file")
still_enumerable :: proc "contextless" (vm: ^VM, o: ^Object, key: Key) -> (yes: bool, ok: bool) {
	for p := o; p != nil; p = get_prototype_of(vm, p) or_return {
		own := get_own(vm, p, key) or_return
		if own.found { return .Enumerable in own.attrs, true }
	}
	return false, true
}

for_in_next :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (offset: int, ok: bool) {
	st := (^For_In)(uintptr(r[ins_b(i)]))
	for st.at < st.n {
		v := st.keys.bf[st.at]
		st.at += 1
		key := to_key(vm, v) or_return
		present := still_enumerable(vm, st.object, key) or_return
		if present {
			r[ins_a(i)] = v
			return ins_sc(i), true
		}
	}
	return 0, true
}

_ :: intrinsics
