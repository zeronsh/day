package day

import "base:intrinsics"

MAX_SAFE_LENGTH :: i64(1) << 53 - 1
MAX_EAGER_LENGTH :: 1 << 25
MAX_COPY_LENGTH :: 1 << 27
TRIM_MIN_LENGTH :: 16

Slot_Guard :: struct { object: ^Object, shape: u32, slot: int, value: Value }

slot_guard :: proc "contextless" (vm: ^VM, o: ^Object, key: Key) -> Slot_Guard {
	slot, _, _ := shape_find(vm, Shape_Id(o.shape), key)
	return {o, o.shape, slot, slot_ptr(o, slot)^}
}

guard_holds :: #force_inline proc "contextless" (g: ^Slot_Guard) -> bool {
	return g.object.shape == g.shape && slot_ptr(g.object, g.slot)^ == g.value
}

is_dense :: #force_inline proc "contextless" (o: ^Object) -> bool { return .Slow_Elements not_in o.flags }

prototypes_have_no_elements :: #force_inline proc "contextless" (vm: ^VM, o: ^Object) -> bool {
	if !indexed_protos(vm) { return true }
	for p := obj_proto(vm, o); p != nil; p = obj_proto(vm, p) {
		if .Slow_Elements in p.flags || elem_hdr(p).len != 0 { return false }
	}
	return true
}

is_plain_array :: #force_inline proc "contextless" (vm: ^VM, o: ^Object) -> bool {
	return o.kind == .Array && is_dense(o) && prototypes_have_no_elements(vm, o)
}

is_growable_array :: #force_inline proc "contextless" (vm: ^VM, o: ^Object) -> bool {
	return is_plain_array(vm, o) && o.flags & {.Non_Extensible, .Is_Proto} == {}
}

elements :: #force_inline proc "contextless" (o: ^Object) -> []Value { return o.bf[:elem_hdr(o).len] }

barrier_range :: #force_inline proc "contextless" (vm: ^VM, o: ^Object, vals: []Value) {
	if o.gc & GC_BLACK == 0 { return }
	for v in vals { if is_cell(v) { barrier(vm, o, v) } }
}

array_length :: #force_inline proc "contextless" (vm: ^VM, o: ^Object) -> (i64, bool) {
	if o.kind == .Array && is_dense(o) { return i64(elem_hdr(o).len), true }
	return length_of(vm, o)
}

this_array :: #force_inline proc "contextless" (vm: ^VM, this: Value) -> (o: ^Object, len: i64, ok: bool) {
	o = is_object(this) ? as_object(this) : to_object(vm, this) or_return
	len = array_length(vm, o) or_return
	return o, len, true
}

index_key :: #force_inline proc "contextless" (vm: ^VM, i: i64) -> Key {
	if i < i64(max(u32)) { return key_from_index(u32(i)) }
	return key_from_str(vm, num_to_str(vm, f64(i)))
}

reads_as_absent :: #force_inline proc "contextless" (vm: ^VM, o: ^Object, i: i64) -> bool {
	return is_dense(o) && !indexed_protos(vm) && i < i64(max(u32))
}

element_get :: #force_inline proc "contextless" (vm: ^VM, o: ^Object, i: i64) -> (Value, bool) {
	if is_dense(o) && i < i64(elem_hdr(o).len) {
		v := o.bf[i]
		if v != EMPTY { return v, true }
	}
	if reads_as_absent(vm, o, i) { return UNDEFINED, true }
	return element_get_slow(vm, o, i)
}

element_get_slow :: #force_no_inline proc "contextless" (vm: ^VM, o: ^Object, i: i64) -> (v: Value, ok: bool) {
	heap_ok(vm) or_return
	return get_index(vm, from_cell(o), i)
}

element_if_present :: #force_inline proc "contextless" (vm: ^VM, o: ^Object, i: i64) -> (Value, bool) {
	if is_dense(o) && i < i64(elem_hdr(o).len) {
		v := o.bf[i]
		if v != EMPTY { return v, true }
	}
	if reads_as_absent(vm, o, i) { return EMPTY, true }
	return element_if_present_slow(vm, o, i)
}

element_if_present_slow :: #force_no_inline proc "contextless" (vm: ^VM, o: ^Object, i: i64) -> (v: Value, ok: bool) {
	heap_ok(vm) or_return
	key := index_key(vm, i)
	has := has_prop(vm, o, key) or_return
	if !has { return EMPTY, true }
	return get_from(vm, o, key, from_cell(o))
}

element_delete :: proc "contextless" (vm: ^VM, o: ^Object, i: i64) -> (ok: bool) {
	deleted := delete_prop(vm, o, index_key(vm, i)) or_return
	if !deleted { throw_type(vm, "Cannot delete property '%s' of %s", num_to_str(vm, f64(i)), from_cell(o)) }
	return deleted
}

relative_index :: proc "contextless" (vm: ^VM, v: Value, len: i64, fallback: i64) -> (i64, bool) {
	if v == UNDEFINED { return fallback, true }
	if is_int(v) {
		i := i64(as_int(v))
		return i < 0 ? max(len + i, 0) : min(i, len), true
	}
	return relative_index_slow(vm, v, len)
}

relative_index_slow :: proc "contextless" (vm: ^VM, v: Value, len: i64) -> (i: i64, ok: bool) {
	f := to_integer(vm, v) or_return
	if f < 0 { return i64(max(f64(len) + f, 0)), true }
	return i64(min(f, f64(len))), true
}

require_callable :: #force_inline proc "contextless" (vm: ^VM, fn: Value) -> bool {
	if is_callable(fn) { return true }
	throw_type(vm, "%s is not a function", fn)
	return false
}

array_with_length :: proc "contextless" (vm: ^VM, n: i64) -> (a: ^Object, ok: bool) {
	if n > i64(max(u32)) {
		throw_range(vm, "Invalid array length")
		return nil, false
	}
	if n <= MAX_EAGER_LENGTH { return new_array(vm, u32(n)), true }
	a = new_array(vm, 0)
	set_length(vm, a, n) or_return
	return a, true
}

grow_dense :: proc "contextless" (vm: ^VM, a: ^Object, len: i64) -> bool {
	if .Fixed_Length in obj_shape(vm, a).sflags { return set_length(vm, a, len) }
	if !elems_reserve(vm, a, int(len), true) { heap_refuse(vm) }
	heap_ok(vm) or_return
	if len > 0 { elem_hdr(a).len = u32(len) }
	return true
}

new_dense :: proc "contextless" (vm: ^VM, len: int) -> (a: ^Object, ok: bool) {
	if len <= DENSE_MAX { return new_array_dense(vm, len) }
	a = new_array(vm, 0)
	grow_dense(vm, a, i64(len)) or_return
	return a, true
}

species_is_pristine :: #force_inline proc "contextless" (vm: ^VM, o: ^Object) -> bool {
	return (o.shape == vm.builtins.array_shape || inherits_constructor(vm, o)) && guard_holds(&vm.builtins.array_ctor_guard) && guard_holds(&vm.builtins.array_species_guard)
}

@(private = "file")
inherits_constructor :: #force_no_inline proc "contextless" (vm: ^VM, o: ^Object) -> bool {
	if o.kind != .Array || shape_proto(vm, Shape_Id(o.shape)) != vm.protos[.Array] { return false }
	_, _, own := shape_find(vm, Shape_Id(o.shape), vm.names.constructor)
	return !own
}

species_create :: proc "contextless" (vm: ^VM, o: ^Object, n: i64, room := 0) -> (a: ^Object, fresh: bool, ok: bool) {
	if species_is_pristine(vm, o) {
		if room > 0 { return new_array(vm, 0, u32(min(room, DENSE_MAX))), true, true }
		a = array_with_length(vm, n) or_return
		return a, true, true
	}
	array := is_array(vm, from_cell(o)) or_return
	c := UNDEFINED
	if array {
		c = get_from(vm, o, vm.names.constructor, from_cell(o)) or_return
		if is_object(c) {
			c = get(vm, c, vm.names.Symbol_species) or_return
			if c == NULL { c = UNDEFINED }
		}
	}
	if c == UNDEFINED || c == from_cell(vm.ctors[.Array]) {
		a = array_with_length(vm, n) or_return
		return a, true, true
	}
	if !is_constructor(c) {
		throw_type(vm, "object.constructor[Symbol.species] is not a constructor")
		return
	}
	r := construct(vm, c, c, from_i64(n)) or_return
	return as_object(r), false, true
}

species_constructor :: proc "contextless" (vm: ^VM, o: ^Object, fallback: ^Object) -> (ctor: ^Object, ok: bool) {
	c := get_from(vm, o, vm.names.constructor, from_cell(o)) or_return
	if c == UNDEFINED { return fallback, true }
	if !is_object(c) {
		throw_type(vm, "The .constructor property is not an object")
		return
	}
	s := get(vm, c, vm.names.Symbol_species) or_return
	if is_nullish(s) { return fallback, true }
	if !is_constructor(s) {
		throw_type(vm, "object.constructor[Symbol.species] is not a constructor")
		return
	}
	return as_object(s), true
}

store_result :: #force_inline proc "contextless" (vm: ^VM, a: ^Object, fresh: bool, i: i64, v: Value) -> bool {
	if fresh && is_dense(a) && i < i64(elem_hdr(a).len) {
		a.bf[i] = v
		barrier_at(vm, a, &a.bf[i], v)
		return true
	}
	return create_data(vm, a, index_key(vm, i), v)
}

append_result :: #force_inline proc "contextless" (vm: ^VM, a: ^Object, fresh: bool, i: i64, v: Value) -> bool {
	if fresh { return array_append(vm, a, v) }
	return create_data(vm, a, index_key(vm, i), v)
}

copy_values :: #force_inline proc "contextless" (vm: ^VM, owner: ^Object, dst: [^]Value, src: [^]Value, n: int) {
	intrinsics.mem_copy(dst, src, n * size_of(Value))
	barrier_range(vm, owner, dst[:n])
}

find_pattern :: #force_inline proc "contextless" (vals: []Value, patterns: [3]Value) -> int {
	LANES :: 8
	V :: #simd[LANES]u64
	p0, p1, p2 := V(u64(patterns[0])), V(u64(patterns[1])), V(u64(patterns[2]))
	i := 0
	for ; i + LANES <= len(vals); i += LANES {
		chunk := intrinsics.unaligned_load((^V)(&vals[i]))
		hit := intrinsics.simd_lanes_eq(chunk, p0) | intrinsics.simd_lanes_eq(chunk, p1) | intrinsics.simd_lanes_eq(chunk, p2)
		if intrinsics.simd_reduce_or(hit) != 0 { break }
	}
	for ; i < len(vals); i += 1 {
		v := vals[i]
		if v == patterns[0] || v == patterns[1] || v == patterns[2] { return i }
	}
	return -1
}

has_no_holes :: #force_no_inline proc "contextless" (vals: []Value) -> bool { return find_pattern(vals, {EMPTY, EMPTY, EMPTY}) < 0 }

number_patterns :: proc "contextless" (needle: Value) -> [3]Value {
	f := as_num(needle)
	normal, raw := from_f64(f), box_double(f == 0 ? 0 : f)
	if f == 0 { return {from_int(0), raw, box_double(transmute(f64)(u64(1) << 63))} }
	if f != f { return {normal, normal, normal} }
	return {normal, raw, raw}
}

find_last_pattern :: proc "contextless" (vals: []Value, patterns: [3]Value) -> int {
	LANES :: 8
	V :: #simd[LANES]u64
	p0, p1, p2 := V(u64(patterns[0])), V(u64(patterns[1])), V(u64(patterns[2]))
	n := len(vals)
	for ; n >= LANES; n -= LANES {
		chunk := intrinsics.unaligned_load((^V)(&vals[n - LANES]))
		hit := intrinsics.simd_lanes_eq(chunk, p0) | intrinsics.simd_lanes_eq(chunk, p1) | intrinsics.simd_lanes_eq(chunk, p2)
		if intrinsics.simd_reduce_or(hit) != 0 { break }
	}
	for i := n - 1; i >= 0; i -= 1 {
		v := vals[i]
		if v == patterns[0] || v == patterns[1] || v == patterns[2] { return i }
	}
	return -1
}

@(private="file")
find_flat_string :: proc "contextless" (vm: ^VM, vals: []Value, s: ^String) -> int {
	FLAT :: STR_LATIN1 | STR_ROPE | STR_SLICE
	n := int(s.len)
	mask := n >= 8 ? ~u64(0) : u64(1) << uint(8 * n) - 1
	head := load_pair_past_end(str_bytes(s))[0] & mask
	i := 0
	for ; i < len(vals); i += 1 {
		v := vals[i]
		if !is_string(v) {
			LANES :: 8
			V :: #simd[LANES]u64
			for i + LANES < len(vals) && intrinsics.simd_reduce_or(intrinsics.simd_lanes_eq(intrinsics.unaligned_load((^V)(&vals[i + 1])) & V(NOT_CELL_MASK), V(0))) == 0 { i += LANES }
			continue
		}
		e := as_string(v)
		if e.len != s.len { continue }
		if str_flags(e) & FLAT == STR_LATIN1 {
			if load_pair_past_end(str_bytes(e))[0] & mask != head { continue }
			if n <= 8 || bytes_equal(str_bytes(e), str_bytes(s), n) { return i }
		} else {
			if str_eq(vm, e, s) { return i }
			if heap_spent(vm) { break }
		}
	}
	return -1
}

find_value :: proc "contextless" (vm: ^VM, vals: []Value, needle: Value) -> int {
	if is_number(needle) { return find_pattern(vals, number_patterns(needle)) }
	if is_string(needle) {
		s := as_string(needle)
		if s.len > 0 && str_flags(s) & (STR_LATIN1 | STR_ROPE | STR_SLICE) == STR_LATIN1 { return find_flat_string(vm, vals, s) }
		for v, i in vals {
			if v == needle { return i }
			if !is_string(v) || as_string(v).len != s.len { continue }
			if str_eq(vm, as_string(v), s) { return i }
			if heap_spent(vm) { break }
		}
		return -1
	}
	if is_bigint(needle) {
		for v, i in vals { if v == needle || (is_bigint(v) && strict_eq(vm, v, needle)) { return i } }
		return -1
	}
	return find_pattern(vals, {needle, needle, needle})
}

is_nan :: #force_inline proc "contextless" (v: Value) -> bool { return is_double(v) && as_double(v) != as_double(v) }

array_index_of :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o, len := this_array(vm, this) or_return
	if len == 0 { return from_int(-1), true }
	needle := arg(args, argc, 0)
	from := relative_index(vm, arg(args, argc, 1), len, 0) or_return
	if is_nan(needle) && is_plain_array(vm, o) { return from_int(-1), true }
	i := from
	if is_plain_array(vm, o) {
		n := min(len, i64(elem_hdr(o).len))
		if i >= n { return from_int(-1), true }
		at := find_value(vm, o.bf[i:n], needle)
		return from_i64(at < 0 ? -1 : i + i64(at)), true
	}
	w: Hole_Walk
	for ; i < len; i += 1 {
		v := element_if_present(vm, o, i) or_return
		if v == EMPTY { i = skip_holes(vm, &w, o, i, len); continue }
		if strict_eq(vm, v, needle) { return from_i64(i), true }
		if heap_spent(vm) { break }
	}
	return from_int(-1), true
}

array_includes :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o, len := this_array(vm, this) or_return
	if len == 0 { return FALSE, true }
	needle := arg(args, argc, 0)
	from := relative_index(vm, arg(args, argc, 1), len, 0) or_return
	if is_plain_array(vm, o) && len == i64(elem_hdr(o).len) {
		if from >= len { return FALSE, true }
		vals := o.bf[from:len]
		if needle == UNDEFINED { return from_bool(find_pattern(vals, {UNDEFINED, EMPTY, EMPTY}) >= 0), true }
		return from_bool(find_value(vm, vals, needle) >= 0), true
	}
	w: Hole_Walk
	for i := from; i < len; i += 1 {
		v := element_get(vm, o, i) or_return
		if same_value_zero(vm, v, needle) { return TRUE, true }
		if heap_spent(vm) { break }
		if v == UNDEFINED { i = skip_holes(vm, &w, o, i, len) }
	}
	return FALSE, true
}

array_last_index_of :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o, len := this_array(vm, this) or_return
	if len == 0 { return from_int(-1), true }
	needle := arg(args, argc, 0)
	from := len - 1
	if argc > 1 {
		f := to_integer(vm, args[1]) or_return
		from = f < 0 ? i64(max(f64(len) + f, -1)) : i64(min(f, f64(len - 1)))
	}
	if from >= 0 && !is_string(needle) && !is_bigint(needle) && is_plain_array(vm, o) && from < i64(elem_hdr(o).len) {
		if is_nan(needle) { return from_int(-1), true }
		return from_int(i32(find_last_pattern(o.bf[:from + 1], is_number(needle) ? number_patterns(needle) : {needle, needle, needle}))), true
	}
	w: Hole_Walk
	for i := from; i >= 0; i -= 1 {
		v := element_if_present(vm, o, i) or_return
		if v == EMPTY { i = skip_holes_down(vm, &w, o, i); continue }
		if strict_eq(vm, v, needle) { return from_i64(i), true }
		if heap_spent(vm) { break }
	}
	return from_int(-1), true
}

array_at :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o, len := this_array(vm, this) or_return
	v := arg(args, argc, 0)
	i: f64
	if is_int(v) { i = f64(as_int(v)) } else { i = to_integer(vm, v) or_return }
	if i < 0 { i += f64(len) }
	if i < 0 || i >= f64(len) { return UNDEFINED, true }
	return element_get(vm, o, i64(i))
}

array_for_each :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o, len := this_array(vm, this) or_return
	require_callable(vm, arg(args, argc, 0)) or_return
	cb: Callback = ---
	callback_init(vm, &cb, args[0], arg(args, argc, 1), 3) or_return
	defer callback_end(vm, &cb)
	w: Hole_Walk
	for i := i64(0); i < len; i += 1 {
		v := element_if_present(vm, o, i) or_return
		if v == EMPTY { i = skip_holes(vm, &w, o, i, len); continue }
		callback_element(vm, &cb, v, i, o) or_return
	}
	return UNDEFINED, true
}

array_map :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o, len := this_array(vm, this) or_return
	require_callable(vm, arg(args, argc, 0)) or_return
	a, fresh := species_create(vm, o, len) or_return
	cb: Callback = ---
	callback_init(vm, &cb, args[0], arg(args, argc, 1), 3) or_return
	defer callback_end(vm, &cb)
	w: Hole_Walk
	for i := i64(0); i < len; i += 1 {
		v := element_if_present(vm, o, i) or_return
		if v == EMPTY { i = skip_holes(vm, &w, o, i, len); continue }
		r := callback_element(vm, &cb, v, i, o) or_return
		store_result(vm, a, fresh, i, r) or_return
	}
	return from_cell(a), true
}

array_filter :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o, len := this_array(vm, this) or_return
	require_callable(vm, arg(args, argc, 0)) or_return
	a, fresh := species_create(vm, o, 0) or_return
	cb: Callback = ---
	callback_init(vm, &cb, args[0], arg(args, argc, 1), 3) or_return
	defer callback_end(vm, &cb)
	to := i64(0)
	w: Hole_Walk
	for i := i64(0); i < len; i += 1 {
		v := element_if_present(vm, o, i) or_return
		if v == EMPTY { i = skip_holes(vm, &w, o, i, len); continue }
		r := callback_element(vm, &cb, v, i, o) or_return
		if r == FALSE || (r != TRUE && !to_bool(r)) { continue }
		append_result(vm, a, fresh, to, v) or_return
		to += 1
	}
	return from_cell(a), true
}

array_some :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o, len := this_array(vm, this) or_return
	require_callable(vm, arg(args, argc, 0)) or_return
	cb: Callback = ---
	callback_init(vm, &cb, args[0], arg(args, argc, 1), 3) or_return
	defer callback_end(vm, &cb)
	w: Hole_Walk
	for i := i64(0); i < len; i += 1 {
		v := element_if_present(vm, o, i) or_return
		if v == EMPTY { i = skip_holes(vm, &w, o, i, len); continue }
		r := callback_element(vm, &cb, v, i, o) or_return
		if to_bool(r) { return TRUE, true }
	}
	return FALSE, true
}

array_every :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o, len := this_array(vm, this) or_return
	require_callable(vm, arg(args, argc, 0)) or_return
	cb: Callback = ---
	callback_init(vm, &cb, args[0], arg(args, argc, 1), 3) or_return
	defer callback_end(vm, &cb)
	w: Hole_Walk
	for i := i64(0); i < len; i += 1 {
		v := element_if_present(vm, o, i) or_return
		if v == EMPTY { i = skip_holes(vm, &w, o, i, len); continue }
		r := callback_element(vm, &cb, v, i, o) or_return
		if !to_bool(r) { return FALSE, true }
	}
	return TRUE, true
}

@(private="file")
find_with :: #force_inline proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int, $backward, $want_index: bool) -> (res: Value, ok: bool) {
	o, len := this_array(vm, this) or_return
	require_callable(vm, arg(args, argc, 0)) or_return
	cb: Callback = ---
	callback_init(vm, &cb, args[0], arg(args, argc, 1), 3) or_return
	defer callback_end(vm, &cb)
	for n := i64(0); n < len; n += 1 {
		i := backward ? len - 1 - n : n
		v := element_get(vm, o, i) or_return
		r := callback_element(vm, &cb, v, i, o) or_return
		if to_bool(r) { return want_index ? from_i64(i) : v, true }
	}
	return want_index ? from_int(-1) : UNDEFINED, true
}

array_find :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return find_with(vm, this, args, argc, false, false) }
array_find_index :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return find_with(vm, this, args, argc, false, true) }
array_find_last :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return find_with(vm, this, args, argc, true, false) }
array_find_last_index :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return find_with(vm, this, args, argc, true, true) }

@(private="file")
reduce_with :: #force_inline proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int, $backward: bool) -> (res: Value, ok: bool) {
	o, len := this_array(vm, this) or_return
	require_callable(vm, arg(args, argc, 0)) or_return
	n := i64(0)
	acc := EMPTY
	if argc > 1 { acc = args[1] }
	w: Hole_Walk
	for ; acc == EMPTY && n < len; n += 1 {
		i := backward ? len - 1 - n : n
		acc = element_if_present(vm, o, i) or_return
		if acc == EMPTY { n = backward ? len - 1 - skip_holes_down(vm, &w, o, i) : skip_holes(vm, &w, o, i, len) }
	}
	if acc == EMPTY { return throw_type(vm, "Reduce of empty array with no initial value") }
	cb: Callback = ---
	callback_init(vm, &cb, args[0], UNDEFINED, 4) or_return
	defer callback_end(vm, &cb)
	for ; n < len; n += 1 {
		i := backward ? len - 1 - n : n
		v := element_if_present(vm, o, i) or_return
		if v == EMPTY { n = backward ? len - 1 - skip_holes_down(vm, &w, o, i) : skip_holes(vm, &w, o, i, len); continue }
		cb.frame[1], cb.frame[2], cb.frame[3], cb.frame[4] = acc, v, from_i64(i), from_cell(o)
		acc = callback_run(vm, &cb) or_return
	}
	return acc, true
}

array_reduce :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return reduce_with(vm, this, args, argc, false) }
array_reduce_right :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return reduce_with(vm, this, args, argc, true) }

array_push_method :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o, len := this_array(vm, this) or_return
	if is_growable_array(vm, o) && len + i64(argc) < i64(max(u32)) {
		if argc > 4 { return from_i64(len + i64(argc)), array_extend(vm, o, args[:argc]) }
		for i in 0 ..< argc { array_push(vm, o, args[i]) }
		return from_i64(len + i64(argc)), true
	}
	if len + i64(argc) > MAX_SAFE_LENGTH { return throw_type(vm, "Pushing %s elements on an array-like of length %s is disallowed", from_i64(i64(argc)), from_i64(len)) }
	for i in 0 ..< argc { set_index(vm, from_cell(o), len + i64(i), args[i]) or_return }
	set_length(vm, o, len + i64(argc)) or_return
	return from_i64(len + i64(argc)), true
}

array_pop :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o, len := this_array(vm, this) or_return
	if is_growable_array(vm, o) {
		if len == 0 { return UNDEFINED, true }
		v := o.bf[len - 1]
		o.bf[len - 1] = EMPTY
		elem_hdr(o).len = u32(len - 1)
		return v == EMPTY ? UNDEFINED : v, true
	}
	if len == 0 {
		set_length(vm, o, 0) or_return
		return UNDEFINED, true
	}
	v := element_get(vm, o, len - 1) or_return
	element_delete(vm, o, len - 1) or_return
	set_length(vm, o, len - 1) or_return
	return v, true
}

move_element :: #force_inline proc "contextless" (vm: ^VM, o: ^Object, from, to: i64) -> (hole, ok: bool) {
	v := element_if_present(vm, o, from) or_return
	if v == EMPTY { return true, element_delete(vm, o, to) }
	return false, set_index(vm, from_cell(o), to, v)
}

move_range :: proc "contextless" (vm: ^VM, o: ^Object, from, to, count: i64, down: bool) -> (ok: bool) {
	if count > 0 && from != to && from + count <= i64(max(u32)) && sparse_is_movable(vm, o) { return sparse_move(vm, o, from, to, count) }
	a, b: Hole_Walk
	if down {
		for k := count - 1; k >= 0; k -= 1 {
			hole := move_element(vm, o, from + k, to + k) or_return
			if hole { k = max(skip_holes_down(vm, &a, o, from + k) - from, skip_holes_down(vm, &b, o, to + k) - to) }
		}
	} else {
		for k := i64(0); k < count; k += 1 {
			hole := move_element(vm, o, from + k, to + k) or_return
			if hole { k = min(skip_holes(vm, &a, o, from + k, from + count) - from, skip_holes(vm, &b, o, to + k, to + count) - to) }
		}
	}
	return true
}

array_shift :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o, len := this_array(vm, this) or_return
	if is_growable_array(vm, o) {
		if len == 0 { return UNDEFINED, true }
		v := o.bf[0]
		if len >= TRIM_MIN_LENGTH && elems_trim_front(vm, o) { return v == EMPTY ? UNDEFINED : v, true }
		intrinsics.mem_copy(&o.bf[0], &o.bf[1], int(len - 1) * size_of(Value))
		barrier_moved(vm, o)
		o.bf[len - 1] = EMPTY
		elem_hdr(o).len = u32(len - 1)
		return v == EMPTY ? UNDEFINED : v, true
	}
	if len == 0 {
		set_length(vm, o, 0) or_return
		return UNDEFINED, true
	}
	first := element_get(vm, o, 0) or_return
	move_range(vm, o, 1, 0, len - 1, false) or_return
	element_delete(vm, o, len - 1) or_return
	set_length(vm, o, len - 1) or_return
	return first, true
}

array_unshift :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o, len := this_array(vm, this) or_return
	n := i64(argc)
	if is_growable_array(vm, o) && len + n < MAX_EAGER_LENGTH {
		if n == 0 { return from_i64(len), true }
		if len < TRIM_MIN_LENGTH || !elems_open_front(vm, o, argc) {
			grow_dense(vm, o, len + n) or_return
			intrinsics.mem_copy(&o.bf[n], &o.bf[0], int(len) * size_of(Value))
			barrier_moved(vm, o)
		}
		copy_values(vm, o, o.bf, args, argc)
		return from_i64(len + n), true
	}
	if n > 0 {
		if len + n > MAX_SAFE_LENGTH { return throw_type(vm, "Array length exceeds the maximum safe integer") }
		move_range(vm, o, 0, n, len, true) or_return
		for i in 0 ..< argc { set_index(vm, from_cell(o), i64(i), args[i]) or_return }
	}
	set_length(vm, o, len + n) or_return
	return from_i64(len + n), true
}

array_slice :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o, len := this_array(vm, this) or_return
	start := relative_index(vm, arg(args, argc, 0), len, 0) or_return
	end := relative_index(vm, arg(args, argc, 1), len, len) or_return
	count := max(end - start, 0)
	a: ^Object
	fresh := o.kind == .Arguments || species_is_pristine(vm, o)
	if !fresh { a, fresh = species_create(vm, o, count) or_return }
	if fresh && (o.kind == .Array || o.kind == .Arguments) && is_dense(o) && prototypes_have_no_elements(vm, o) && end <= i64(elem_hdr(o).len) {
		return from_cell(new_array_copy(vm, o.bf[start:start + count]) or_return), true
	}
	if a == nil { a = array_with_length(vm, count) or_return }
	w: Hole_Walk
	for k := start; k < end; k += 1 {
		v := element_if_present(vm, o, k) or_return
		if v == EMPTY { k = skip_holes(vm, &w, o, k, end); continue }
		store_result(vm, a, fresh, k - start, v) or_return
	}
	if !fresh { set_length(vm, a, count) or_return }
	return from_cell(a), true
}

@(private="file")
splice_bounds :: proc "contextless" (vm: ^VM, args: [^]Value, argc: int, len: i64) -> (start, removed: i64, ok: bool) {
	start = relative_index(vm, arg(args, argc, 0), len, 0) or_return
	if argc == 0 { return start, 0, true }
	if argc == 1 { return start, len - start, true }
	f := to_integer(vm, args[1]) or_return
	return start, i64(min(max(f, 0), f64(len - start))), true
}

array_splice :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o, len := this_array(vm, this) or_return
	start, removed := splice_bounds(vm, args, argc, len) or_return
	inserted := i64(max(argc - 2, 0))
	items := args[2:]
	new_len := len + inserted - removed
	if new_len > MAX_SAFE_LENGTH { return throw_type(vm, "Array length exceeds the maximum safe integer") }
	a: ^Object
	fresh := species_is_pristine(vm, o)
	if !fresh { a, fresh = species_create(vm, o, removed) or_return }
	if fresh && is_growable_array(vm, o) && len == i64(elem_hdr(o).len) && new_len < MAX_EAGER_LENGTH && .Fixed_Length not_in obj_shape(vm, o).sflags {
		out := new_array_copy(vm, o.bf[start:start + removed]) or_return
		tail := int(len - start - removed)
		if inserted != removed { barrier_moved(vm, o) }
		if grown := int(inserted - removed); grown != 0 && int(start) + TRIM_MIN_LENGTH <= tail {
			opened := grown > 0 && elems_open_front(vm, o, grown)
			if opened { intrinsics.mem_copy(&o.bf[0], &o.bf[grown], int(start) * size_of(Value)) }
			if grown < 0 && elems_can_trim(vm, o) {
				intrinsics.mem_copy(&o.bf[-grown], &o.bf[0], int(start) * size_of(Value))
				opened = elems_trim_front(vm, o, -grown)
			}
			if opened {
				copy_values(vm, o, o.bf[start:], items, int(inserted))
				return from_cell(out), true
			}
		}
		if inserted > removed { grow_dense(vm, o, new_len) or_return }
		if inserted != removed && tail > 0 {
			intrinsics.mem_copy(&o.bf[start + inserted], &o.bf[start + removed], tail * size_of(Value))
			barrier_moved(vm, o)
		}
		if inserted < removed { set_length(vm, o, new_len) or_return }
		copy_values(vm, o, o.bf[start:], items, int(inserted))
		return from_cell(out), true
	}
	if a == nil { a = array_with_length(vm, removed) or_return }
	w: Hole_Walk
	for k := start; k < start + removed; k += 1 {
		v := element_if_present(vm, o, k) or_return
		if v == EMPTY { k = skip_holes(vm, &w, o, k, start + removed); continue }
		store_result(vm, a, fresh, k - start, v) or_return
	}
	if !fresh { set_length(vm, a, removed) or_return }
	if inserted < removed {
		move_range(vm, o, start + removed, start + inserted, len - removed - start, false) or_return
		tail: Hole_Walk
		for k := len - 1; k >= new_len; k -= 1 {
			element_delete(vm, o, k) or_return
			k = skip_holes_down(vm, &tail, o, k)
		}
	} else if inserted > removed {
		move_range(vm, o, start + removed, start + inserted, len - removed - start, true) or_return
	}
	for i in 0 ..< inserted { set_index(vm, from_cell(o), start + i, items[i]) or_return }
	set_length(vm, o, new_len) or_return
	return from_cell(a), true
}

@(private="file")
concat_spreadable :: proc "contextless" (vm: ^VM, v: Value) -> (yes: bool, ok: bool) {
	if !is_object(v) { return false, true }
	s := get_known(vm, v, vm.names.Symbol_isConcatSpreadable) or_return
	if s != UNDEFINED { return to_bool(s), true }
	return is_array(vm, v)
}

@(private="file")
dense_len :: #force_inline proc "contextless" (o: ^Object) -> int { return o.kind == .Array && is_dense(o) ? int(elem_hdr(o).len) : 0 }

array_concat :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := to_object(vm, this) or_return
	room := dense_len(o)
	for v in args[:argc] { room += is_object(v) ? dense_len(as_object(v)) : 1 }
	a, fresh := species_create(vm, o, 0, room) or_return
	n := i64(0)
	for i in -1 ..< argc {
		item := i < 0 ? from_cell(o) : args[i]
		spreadable := concat_spreadable(vm, item) or_return
		if !spreadable {
			if n >= MAX_SAFE_LENGTH { return throw_type(vm, "Array length exceeds the maximum safe integer") }
			append_result(vm, a, fresh && is_dense(a) && n == i64(elem_hdr(a).len), n, item) or_return
			n += 1
			continue
		}
		e := as_object(item)
		len := array_length(vm, e) or_return
		if n + len > MAX_SAFE_LENGTH { return throw_type(vm, "Array length exceeds the maximum safe integer") }
		if fresh && is_dense(a) && is_plain_array(vm, e) && n + len < MAX_EAGER_LENGTH {
			grow_dense(vm, a, n + len) or_return
			copy_values(vm, a, a.bf[n:], e.bf, int(len))
			n += len
			continue
		}
		w: Hole_Walk
		for k := i64(0); k < len; k += 1 {
			v := element_if_present(vm, e, k) or_return
			if v == EMPTY { k = skip_holes(vm, &w, e, k, len); continue }
			create_data(vm, a, index_key(vm, n + k), v) or_return
		}
		n += len
		if fresh { set_length(vm, a, n) or_return }
	}
	if !fresh || i64(elem_hdr(a).len) != n { set_length(vm, a, n) or_return }
	return from_cell(a), true
}

Join_Frame :: struct { object: ^Object, prev: ^Join_Frame }

join_enter :: proc "contextless" (vm: ^VM, frame: ^Join_Frame) -> bool {
	for f := vm.builtins.join_top; f != nil; f = f.prev { if f.object == frame.object { return false } }
	frame.prev = vm.builtins.join_top
	vm.builtins.join_top = frame
	return true
}

join_elements :: proc "contextless" (vm: ^VM, o: ^Object, len: i64, sep: ^String, locale: bool) -> (res: Value, ok: bool) {
	if sep.len > 0 && len - 1 > i64(vm.heap.str_max / int(sep.len)) { return throw_range(vm, "Invalid string length") }
	frame := Join_Frame{object = o}
	if !join_enter(vm, (^Join_Frame)(rawptr(&frame))) { return from_cell(empty_string(vm)), true }
	defer vm.builtins.join_top = frame.prev
	sb: Str_Builder
	sb_init(vm, &sb)
	w: Hole_Walk
	if !locale && len > 1 && o.kind == .Array && len == i64(elem_hdr(o).len) && !indexed_protos(vm) {
		blank := i64(0)
		if elems_blank(vm, o) { blank = len } else if is_dense(o) { for blank < len && o.bf[blank] == EMPTY { blank += 1 } }
		if blank == len {
			s := str_repeat(vm, sep, f64(len - 1)) or_return
			return from_cell(s), true
		}
	}
	comma := sep.len == 1 && str_is_latin1(sep)
	sep_unit := comma ? u8(str_at(vm, sep, 0)) : 0
	for i := i64(0); i < len && !sb.overflow; i += 1 {
		if i > 0 && sep.len > 0 { if comma { sb_byte(&sb, sep_unit) } else { sb_str(&sb, sep) } }
		v := element_get(vm, o, i) or_return
		if !locale && is_number(v) && sb_number(&sb, v) { continue }
		if is_string(v) { if !locale { sb_str(&sb, as_string(v)); continue } }
		if is_nullish(v) {
			if v == UNDEFINED && sep.len == 0 { i = skip_holes(vm, &w, o, i, len) }
			continue
		}
		if locale {
			fn := get_known(vm, v, vm.names.toLocaleString) or_return
			require_callable(vm, fn) or_return
			v = call(vm, fn, v) or_return
		}
		s := to_str(vm, v) or_return
		sb_str(&sb, s)
	}
	s := sb_finish(&sb) or_return
	return from_cell(s), true
}

array_join :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o, len := this_array(vm, this) or_return
	sep: ^String
	if v := arg(args, argc, 0); v == UNDEFINED { sep = str_char(vm, ',') } else { sep = to_str(vm, v) or_return }
	return join_elements(vm, o, len, sep, false)
}

array_to_string :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := to_object(vm, this) or_return
	fn := get_known(vm, from_cell(o), vm.names.join) or_return
	if !is_callable(fn) { return object_proto_to_string(vm, from_cell(o), nil, 0) }
	if is_native(fn, array_join) { return array_join(vm, from_cell(o), nil, 0) }
	return call(vm, fn, from_cell(o))
}

array_to_locale_string :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o, len := this_array(vm, this) or_return
	return join_elements(vm, o, len, str_char(vm, ','), true)
}

array_reverse :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o, len := this_array(vm, this) or_return
	if is_growable_array(vm, o) {
		elems_reverse(([^]u8)(o.bf), ([^]u8)(o.bf), 3, int(min(len, i64(elem_hdr(o).len))))
		barrier_moved(vm, o)
		return from_cell(o), true
	}
	if sparse_is_movable(vm, o) && len <= i64(max(u32)) {
		sparse_reverse(vm, o, len)
		return from_cell(o), true
	}
	low, high: Hole_Walk
	for lower := i64(0); lower < len / 2; lower += 1 {
		upper := len - 1 - lower
		a := element_if_present(vm, o, lower) or_return
		b := element_if_present(vm, o, upper) or_return
		if b != EMPTY {
			set_index(vm, from_cell(o), lower, b) or_return
			if a != EMPTY { set_index(vm, from_cell(o), upper, a) or_return } else { element_delete(vm, o, upper) or_return }
		} else if a != EMPTY {
			element_delete(vm, o, lower) or_return
			set_index(vm, from_cell(o), upper, a) or_return
		} else { lower = min(skip_holes(vm, &low, o, lower, len / 2), len - 1 - skip_holes_down(vm, &high, o, upper)) }
	}
	return from_cell(o), true
}

array_fill :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o, len := this_array(vm, this) or_return
	v := arg(args, argc, 0)
	start := relative_index(vm, arg(args, argc, 1), len, 0) or_return
	end := relative_index(vm, arg(args, argc, 2), len, len) or_return
	if elems_blank(vm, o) && start < end {
		whole := start == 0 && end == i64(elem_hdr(o).len) && .Is_Proto not_in o.flags && prototypes_have_no_elements(vm, o)
		elems_settle(vm, o, !whole)
	}
	if o.kind == .Array && elem_is_sparse(o) && start < end && end <= i64(elem_hdr(o).len) { elems_to_dense(vm, o, obj_sparse(o), int(end - start)) }
	if is_growable_array(vm, o) && end <= i64(elem_hdr(o).len) {
		if end > start { fill_values(o.bf[start:], int(end - start), v) }
		barrier(vm, o, v)
		return from_cell(o), true
	}
	for i := start; i < end; i += 1 { set_index(vm, from_cell(o), i, v) or_return }
	return from_cell(o), true
}

array_copy_within :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o, len := this_array(vm, this) or_return
	to := relative_index(vm, arg(args, argc, 0), len, 0) or_return
	from := relative_index(vm, arg(args, argc, 1), len, 0) or_return
	end := relative_index(vm, arg(args, argc, 2), len, len) or_return
	count := min(end - from, len - to)
	if count <= 0 { return from_cell(o), true }
	if is_growable_array(vm, o) && len == i64(elem_hdr(o).len) {
		intrinsics.mem_copy(&o.bf[to], &o.bf[from], int(count) * size_of(Value))
		barrier_moved(vm, o)
		return from_cell(o), true
	}
	move_range(vm, o, from, to, count, from < to && to < from + count) or_return
	return from_cell(o), true
}

@(private="file")
flatten_into :: proc "contextless" (vm: ^VM, out: ^Object, fresh: bool, src: ^Object, len: i64, start: i64, depth: f64, mapper: ^Callback) -> (end: i64, ok: bool) {
	at := start
	if native_stack_low(vm) {
		throw_stack_overflow(vm)
		return
	}
	if len > 8 && fresh && depth <= 0 && mapper == nil && src.kind == .Array && is_dense(src) && len == i64(elem_hdr(src).len) && has_no_holes(elements(src)) {
		array_extend(vm, out, elements(src)) or_return
		return start + len, true
	}
	w: Hole_Walk
	for i := i64(0); i < len; i += 1 {
		v := element_if_present(vm, src, i) or_return
		if v == EMPTY { i = skip_holes(vm, &w, src, i, len); continue }
		if mapper != nil { v = callback_element(vm, mapper, v, i, src) or_return }
		nested := false
		if depth > 0 { nested = is_array(vm, v) or_return }
		if nested {
			n := array_length(vm, as_object(v)) or_return
			at = flatten_into(vm, out, fresh, as_object(v), n, at, depth - 1, nil) or_return
		} else {
			if at >= MAX_SAFE_LENGTH { throw_type(vm, "Array length exceeds the maximum safe integer"); return }
			append_result(vm, out, fresh, at, v) or_return
			at += 1
		}
	}
	return at, true
}

array_flat :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o, len := this_array(vm, this) or_return
	depth := f64(1)
	if v := arg(args, argc, 0); v != UNDEFINED { depth = max(to_integer(vm, v) or_return, 0) }
	a, fresh := species_create(vm, o, 0, dense_len(o)) or_return
	flatten_into(vm, a, fresh, o, len, 0, depth, nil) or_return
	return from_cell(a), true
}

array_flat_map :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o, len := this_array(vm, this) or_return
	require_callable(vm, arg(args, argc, 0)) or_return
	a, fresh := species_create(vm, o, 0) or_return
	cb: Callback = ---
	callback_init(vm, &cb, args[0], arg(args, argc, 1), 3) or_return
	defer callback_end(vm, &cb)
	flatten_into(vm, a, fresh, o, len, 0, 1, &cb) or_return
	return from_cell(a), true
}

copy_target :: proc "contextless" (vm: ^VM, len: i64) -> (a: ^Object, ok: bool) {
	if len > MAX_COPY_LENGTH {
		throw_range(vm, "Invalid array length")
		return
	}
	return new_array(vm, 0, u32(min(len, MAX_EAGER_LENGTH))), true
}

fill_values :: proc "contextless" (to: [^]Value, n: int, v: Value) {
	LANES :: 8
	V :: #simd[LANES]u64
	i := 0
	for ; i + LANES <= n; i += LANES { intrinsics.unaligned_store((^V)(&to[i]), V(u64(v))) }
	for ; i < n; i += 1 { to[i] = v }
}

fill_holes :: proc "contextless" (vals: []Value) {
	LANES :: 8
	V :: #simd[LANES]u64
	i := 0
	for ; i + LANES <= len(vals); i += LANES {
		p := (^V)(&vals[i])
		x := intrinsics.unaligned_load(p)
		intrinsics.unaligned_store(p, x | intrinsics.simd_lanes_eq(x, V(u64(EMPTY))) & V(u64(UNDEFINED)))
	}
	for ; i < len(vals); i += 1 { if vals[i] == EMPTY { vals[i] = UNDEFINED } }
}

snapshot :: proc "contextless" (vm: ^VM, o: ^Object, len: i64) -> (a: ^Object, ok: bool) {
	elems_settle(vm, o)
	if is_plain_array(vm, o) && len == i64(elem_hdr(o).len) {
		a = new_array_copy(vm, elements(o)) or_return
		fill_holes(elements(a))
		return a, true
	}
	a = copy_target(vm, len) or_return
	for i := i64(0); i < len; i += 1 {
		v := element_get(vm, o, i) or_return
		array_append(vm, a, v) or_return
	}
	return a, true
}

array_to_reversed :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o, len := this_array(vm, this) or_return
	elems_settle(vm, o)
	if is_plain_array(vm, o) && len <= MAX_EAGER_LENGTH {
		a := new_array_dense(vm, int(len)) or_return
		elems_reverse(([^]u8)(a.bf), ([^]u8)(o.bf), 3, int(len))
		fill_holes(elements(a))
		barrier_cell(vm, a)
		return from_cell(a), true
	}
	a := copy_target(vm, len) or_return
	for i := i64(0); i < len; i += 1 {
		v := element_get(vm, o, len - 1 - i) or_return
		array_append(vm, a, v) or_return
	}
	return from_cell(a), true
}

array_to_spliced :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o, len := this_array(vm, this) or_return
	start, removed := splice_bounds(vm, args, argc, len) or_return
	inserted := i64(max(argc - 2, 0))
	new_len := len + inserted - removed
	if new_len > MAX_SAFE_LENGTH { return throw_type(vm, "Array length exceeds the maximum safe integer") }
	if is_plain_array(vm, o) && len == i64(elem_hdr(o).len) && new_len <= MAX_EAGER_LENGTH {
		a := new_array_dense(vm, int(new_len)) or_return
		intrinsics.mem_copy_non_overlapping(a.bf, o.bf, int(start) * size_of(Value))
		intrinsics.mem_copy_non_overlapping(a.bf[start:], args[2:], int(inserted) * size_of(Value))
		intrinsics.mem_copy_non_overlapping(a.bf[start + inserted:], o.bf[start + removed:], int(len - start - removed) * size_of(Value))
		fill_holes(elements(a))
		barrier_cell(vm, a)
		return from_cell(a), true
	}
	a := copy_target(vm, new_len) or_return
	for i := i64(0); i < start; i += 1 {
		v := element_get(vm, o, i) or_return
		array_append(vm, a, v) or_return
	}
	for i in 0 ..< inserted { array_append(vm, a, args[2 + i]) or_return }
	for i := start + removed; i < len; i += 1 {
		v := element_get(vm, o, i) or_return
		array_append(vm, a, v) or_return
	}
	return from_cell(a), true
}

array_with :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o, len := this_array(vm, this) or_return
	f := to_integer(vm, arg(args, argc, 0)) or_return
	if f < 0 { f += f64(len) }
	if f < 0 || f >= f64(len) { return throw_range(vm, "Invalid index : %s", arg(args, argc, 0)) }
	if len > i64(max(u32)) { return throw_range(vm, "Invalid array length") }
	elems_settle(vm, o)
	if is_plain_array(vm, o) && len == i64(elem_hdr(o).len) {
		a := snapshot(vm, o, len) or_return
		store_result(vm, a, true, i64(f), arg(args, argc, 1)) or_return
		return from_cell(a), true
	}
	a := copy_target(vm, len) or_return
	for i := i64(0); i < len; i += 1 {
		v := arg(args, argc, 1)
		if i != i64(f) { v = element_get(vm, o, i) or_return }
		array_append(vm, a, v) or_return
	}
	return from_cell(a), true
}

array_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	proto := proto_from_ctor(vm, this, .Array) or_return
	a: ^Object
	if argc == 1 {
		if is_number(args[0]) {
			f := as_num(args[0])
			if f < 0 || f > f64(max(u32)) || f != f64(u32(f)) { return throw_range(vm, "Invalid array length") }
			a = f > BLANK_MIN && f <= DENSE_MAX ? new_array_blank(vm, u32(f)) : array_with_length(vm, i64(f)) or_return
		} else {
			a = new_array_from(vm, args[:1])
		}
	} else {
		a = new_array_from(vm, args[:argc])
	}
	if proto != vm.protos[.Array] { set_prototype_of(vm, a, proto) or_return }
	return from_cell(a), true
}

array_call :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return array_construct(vm, UNDEFINED, args, argc) }

array_is_array :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	yes := is_array(vm, arg(args, argc, 0)) or_return
	return from_bool(yes), true
}

@(private="file")
construct_for :: proc "contextless" (vm: ^VM, c: Value, n: i64) -> (a: ^Object, fresh: bool, ok: bool) {
	if !is_constructor(c) || c == from_cell(vm.ctors[.Array]) {
		a = array_with_length(vm, max(n, 0)) or_return
		return a, true, true
	}
	r: Value
	if n < 0 { r = construct(vm, c, c) or_return } else { r = construct(vm, c, c, from_i64(n)) or_return }
	return as_object(r), false, true
}

array_of :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	a, fresh := construct_for(vm, this, i64(argc)) or_return
	for i in 0 ..< argc { store_result(vm, a, fresh, i64(i), args[i]) or_return }
	if !fresh { set_length(vm, a, i64(argc)) or_return }
	return from_cell(a), true
}

array_from :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	items, mapper := arg(args, argc, 0), arg(args, argc, 1)
	mapping := mapper != UNDEFINED
	if mapping { require_callable(vm, mapper) or_return }
	if !mapping && this == from_cell(vm.ctors[.Array]) && is_pristine_array(vm, items) {
		if o := as_object(items); is_dense(o) && !indexed_protos(vm) {
			a := new_array_copy(vm, elements(o)) or_return
			fill_holes(elements(a))
			return from_cell(a), true
		}
	}
	cb: Callback = ---
	if mapping { callback_init(vm, &cb, mapper, arg(args, argc, 2), 2) or_return }
	defer if mapping { callback_end(vm, &cb) }
	method := get_known(vm, items, vm.names.Symbol_iterator) or_return
	if !is_nullish(method) {
		require_callable(vm, method) or_return
		a, fresh := construct_for(vm, this, -1) or_return
		if fresh && !mapping && (append_directly(vm, a, items) or_return) { return from_cell(a), true }
		it := iter_open_with(vm, items, method) or_return
		if fresh && !mapping {
			iter_append(vm, a, &it) or_return
			return from_cell(a), true
		}
		for i := i64(0); ; i += 1 {
			v, done := iter_next(vm, &it) or_return
			if done {
				if !fresh { set_length(vm, a, i) or_return }
				return from_cell(a), true
			}
			stored := true
			if mapping { v, stored = callback_pair(vm, &cb, v, from_i64(i)) }
			if stored { stored = append_result(vm, a, fresh, i, v) }
			if !stored {
				iter_close(vm, &it, true)
				return EXC, false
			}
		}
	}
	src := to_object(vm, items) or_return
	len := array_length(vm, src) or_return
	a, fresh := construct_for(vm, this, len) or_return
	for i := i64(0); i < len; i += 1 {
		v := element_get(vm, src, i) or_return
		if mapping { v = callback_pair(vm, &cb, v, from_i64(i)) or_return }
		store_result(vm, a, fresh, i, v) or_return
	}
	if !fresh { set_length(vm, a, len) or_return }
	return from_cell(a), true
}

@(rodata)
ARRAY_METHODS := [?]Fn_Spec{
	{"at", 1, array_at},
	{"concat", 1, array_concat},
	{"copyWithin", 2, array_copy_within},
	{"fill", 1, array_fill},
	{"find", 1, array_find},
	{"findIndex", 1, array_find_index},
	{"findLast", 1, array_find_last},
	{"findLastIndex", 1, array_find_last_index},
	{"lastIndexOf", 1, array_last_index_of},
	{"pop", 0, array_pop},
	{"push", 1, array_push_method},
	{"reverse", 0, array_reverse},
	{"shift", 0, array_shift},
	{"unshift", 1, array_unshift},
	{"slice", 2, array_slice},
	{"sort", 1, array_sort},
	{"splice", 2, array_splice},
	{"includes", 1, array_includes},
	{"indexOf", 1, array_index_of},
	{"join", 1, array_join},
	{"keys", 0, array_keys},
	{"entries", 0, array_entries},
	{"forEach", 1, array_for_each},
	{"filter", 1, array_filter},
	{"flat", 0, array_flat},
	{"flatMap", 1, array_flat_map},
	{"map", 1, array_map},
	{"every", 1, array_every},
	{"some", 1, array_some},
	{"reduce", 1, array_reduce},
	{"reduceRight", 1, array_reduce_right},
	{"toReversed", 0, array_to_reversed},
	{"toSorted", 1, array_to_sorted},
	{"toSpliced", 2, array_to_spliced},
	{"with", 2, array_with},
	{"toLocaleString", 0, array_to_locale_string},
}

@(rodata)
ARRAY_UNSCOPABLES := [?]string{
	"at", "copyWithin", "entries", "fill", "find", "findIndex", "findLast", "findLastIndex", "flat", "flatMap",
	"includes", "keys", "toReversed", "toSorted", "toSpliced", "values",
}

@(private = "file")
build_array_ctor :: proc "contextless" (vm: ^VM, o: ^Object) {
	ctor_open(vm, o, 5)
	def_fn(vm, o, "from", 1, array_from)
	def_fn(vm, o, "fromAsync", 1, array_from_async)
	def_fn(vm, o, "isArray", 1, array_is_array)
	def_fn(vm, o, "of", 0, array_of)
	def_species(vm, o)
	vm.builtins.array_species_guard = slot_guard(vm, o, vm.names.Symbol_species)
}

@(private = "file")
build_unscopables :: proc "contextless" (vm: ^VM, o: ^Object) {
	build_open(vm, o, len(ARRAY_UNSCOPABLES))
	for name in ARRAY_UNSCOPABLES { put(vm, o, atom(vm, name), TRUE) }
}

build_array_proto :: proc "contextless" (vm: ^VM, o: ^Object) {
	proto_open(vm, o, len(ARRAY_METHODS) + 4)
	def_fns(vm, o, ARRAY_METHODS[:])
	vm.builtins.array_to_string = def_fn(vm, o, "toString", 0, array_to_string)
	values := def_fn(vm, o, "values", 0, array_values)
	vm.builtins.array_values = values
	put(vm, o, vm.names.Symbol_iterator, from_cell(values), ATTR_HIDDEN)
	put(vm, o, vm.names.Symbol_unscopables, from_cell(object_lazy(vm, nil, build_unscopables)), {.Configurable})
	vm.interp.iter.iter_fn = from_cell(values)
	vm.builtins.array_ctor_guard = slot_guard(vm, o, vm.names.constructor)
}

init_array :: proc(vm: ^VM) {
	ctor := ctor_global(vm, .Array, "Array", 1, array_call, array_construct, build_array_ctor)
	vm.builtins.array_ctor_guard.object = vm.protos[.Array]
	vm.builtins.array_species_guard.object = ctor
	vm.builtins.array_shape = new_array(vm, 0).shape
	vm.interp.iter.array_shape = vm.builtins.array_shape
}
