package day

import "base:intrinsics"

Typed_State :: struct {
	shapes:         [Elem_Type]u32,
	ctor_shapes:    [Elem_Type]u32,
	ctor_guards:    [Elem_Type]Slot_Guard,
	species_guard:  Slot_Guard,
	iterator_guard: Slot_Guard,
	values:         ^Object,
}

typed_throw_detached :: #force_no_inline proc "contextless" (vm: ^VM) -> bool {
	throw_type(vm, "Cannot perform the operation on a detached or out-of-bounds typed array")
	return false
}

typed_receiver :: #force_inline proc "contextless" (vm: ^VM, this: Value) -> (ta: ^Typed_Array, ok: bool) {
	if !is_kind(this, .Typed_Array) {
		throw_type(vm, "this is not a typed array")
		return nil, false
	}
	return (^Typed_Array)(as_cell(this)), true
}

typed_require_mutable :: proc "contextless" (vm: ^VM, ta: ^Typed_Array) -> bool {
	if !typed_is_immutable(ta) { return true }
	throw_type(vm, "Cannot modify a typed array backed by an immutable ArrayBuffer")
	return false
}

typed_in_bounds :: #force_inline proc "contextless" (vm: ^VM, ta: ^Typed_Array) -> bool {
	typed_sync(vm, ta)
	return !ta.out_of_bounds || typed_throw_detached(vm)
}

typed_validate :: #force_inline proc "contextless" (vm: ^VM, this: Value, write := false) -> (ta: ^Typed_Array, len: int, ok: bool) {
	ta = typed_receiver(vm, this) or_return
	if write { typed_require_mutable(vm, ta) or_return }
	typed_in_bounds(vm, ta) or_return
	return ta, ta.len, true
}

typed_element :: #force_inline proc "contextless" (vm: ^VM, ta: ^Typed_Array, i: int) -> Value {
	v := typed_array_get(vm, ta, i)
	return v == EMPTY ? UNDEFINED : v
}

typed_same_content :: proc "contextless" (vm: ^VM, a, b: Elem_Type) -> bool {
	if elem_is_big(a) == elem_is_big(b) { return true }
	throw_type(vm, "Cannot mix BigInt and other types, use explicit conversions")
	return false
}

typed_offset :: #force_inline proc "contextless" (vm: ^VM, v: Value, len, fallback: int) -> (i: int, ok: bool) {
	r := relative_index(vm, v, i64(len), i64(fallback)) or_return
	return int(r), true
}

typed_over_buffer :: proc "contextless" (vm: ^VM, elem: Elem_Type, b: ^Array_Buffer, offset: int, length: int, proto: ^Object = nil) -> (ta: ^Typed_Array, ok: bool) {
	buffer_sync(vm, b)
	shift := elem_shift[elem]
	if .Detached in b.bflags {
		throw_type(vm, "Cannot construct a typed array on a detached ArrayBuffer")
		return nil, false
	}
	if length < 0 && .Resizable in b.bflags {
		if offset > b.len {
			throw_range(vm, "Start offset %s is outside the bounds of the buffer", from_f64(f64(offset)))
			return nil, false
		}
		return typed_view(vm, elem, b, offset, 0, true, proto), true
	}
	n := length
	if length < 0 {
		if b.len & (1 << shift - 1) != 0 {
			throw_range(vm, "Byte length of %s should be a multiple of its element size", elem_names[elem])
			return nil, false
		}
		if offset > b.len {
			throw_range(vm, "Start offset %s is outside the bounds of the buffer", from_f64(f64(offset)))
			return nil, false
		}
		n = (b.len - offset) >> shift
	} else if n > MAX_BUFFER_BYTES || offset > MAX_BUFFER_BYTES || offset + n << shift > b.len {
		throw_range(vm, "Invalid typed array length: %s", from_f64(f64(n)))
		return nil, false
	}
	return typed_view(vm, elem, b, offset, n, false, proto), true
}

typed_store_values :: proc "contextless" (vm: ^VM, ta: ^Typed_Array, at: int, src: ^Object, skip: int) -> (ok: bool) {
	n := int(elem_hdr(src).len) - skip
	done := 0
	if at < ta.len && !typed_is_immutable(ta) {
		done = elems_from_values(ta.data[at << ta.shift:], ta.elem, src.bf[skip:], min(n, ta.len - at))
	}
	if done == n { return true }
	rest := new_array_copy(vm, src.bf[skip + done:skip + n]) or_return
	for v, i in elements(rest) { typed_array_set(vm, ta, at + done + i, v == EMPTY ? UNDEFINED : v) or_return }
	return true
}

typed_iterates_directly :: proc "contextless" (vm: ^VM, o: ^Object, method: Value) -> bool {
	object_ready(vm, vm.protos[.Array_Iterator])
	if !guard_holds(&vm.builtins.typed.iterator_guard) { return false }
	if o.kind == .Array { return method == from_cell(vm.builtins.array_values) && is_plain_array(vm, o) }
	return o.kind == .Typed_Array && method == from_cell(vm.builtins.typed.values) && !(^Typed_Array)(o).out_of_bounds
}

typed_collect :: proc "contextless" (vm: ^VM, source, method: Value) -> (list: ^Object, ok: bool) {
	list = new_array(vm, 0)
	it := iter_open_with(vm, source, method) or_return
	iter_append(vm, list, &it) or_return
	return list, true
}

typed_from_object :: proc "contextless" (vm: ^VM, elem: Elem_Type, o: ^Object, proto: ^Object) -> (ta: ^Typed_Array, ok: bool) {
	if o.kind == .Typed_Array {
		src := (^Typed_Array)(o)
		typed_in_bounds(vm, src) or_return
		typed_same_content(vm, elem, src.elem) or_return
		ta = typed_new(vm, elem, src.len, proto, false) or_return
		elems_copy(ta.data, elem, src.data, src.elem, src.len)
		return ta, true
	}
	method := get_method(vm, from_cell(o), vm.names.Symbol_iterator) or_return
	if method != UNDEFINED {
		list := o
		if !typed_iterates_directly(vm, o, method) { list = typed_collect(vm, from_cell(o), method) or_return }
		ta = typed_new(vm, elem, int(elem_hdr(list).len), proto, false) or_return
		typed_store_values(vm, ta, 0, list, 0) or_return
		return ta, true
	}
	n := length_of(vm, o) or_return
	ta = typed_new(vm, elem, int(n), proto) or_return
	for i in 0 ..< int(n) {
		v := get_index(vm, from_cell(o), i64(i)) or_return
		typed_array_set(vm, ta, i, v) or_return
	}
	return ta, true
}

typed_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	elem := Elem_Type(as_int((^Native_Function)(vm.callee).data[0]))
	first := arg(args, argc, 0)
	kind := elem_proto(elem)
	if !is_object(first) {
		n := to_index(vm, first) or_return
		proto := proto_from_ctor(vm, this, kind) or_return
		ta := typed_new(vm, elem, int(n), proto) or_return
		return from_cell(ta), true
	}
	proto := proto_from_ctor(vm, this, kind) or_return
	o := as_object(first)
	if o.kind != .Array_Buffer && o.kind != .Shared_Array_Buffer {
		ta := typed_from_object(vm, elem, o, proto) or_return
		return from_cell(ta), true
	}
	offset := to_index(vm, arg(args, argc, 1)) or_return
	if offset & (1 << elem_shift[elem] - 1) != 0 { return throw_range(vm, "Start offset of %s should be a multiple of its element size", elem_names[elem]) }
	length := i64(-1)
	if v := arg(args, argc, 2); v != UNDEFINED { length = to_index(vm, v) or_return }
	ta := typed_over_buffer(vm, elem, (^Array_Buffer)(o), int(offset), int(length), proto) or_return
	return from_cell(ta), true
}

typed_abstract :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return throw_type(vm, "Abstract class TypedArray not directly constructable")
}

typed_create :: proc "contextless" (vm: ^VM, ctor: Value, args: ..Value) -> (ta: ^Typed_Array, ok: bool) {
	v := construct(vm, ctor, ctor, ..args) or_return
	ta = typed_receiver(vm, v) or_return
	return ta, true
}

typed_standard :: proc "contextless" (vm: ^VM, ctor: Value) -> (elem: Elem_Type, standard: bool) {
	if !is_kind(ctor, .Native_Function) || (^Native_Function)(as_cell(ctor)).construct != typed_construct { return }
	elem = Elem_Type(as_int((^Native_Function)(as_cell(ctor)).data[0]))
	return elem, as_object(ctor) == vm.ctors[elem_proto(elem)]
}

typed_create_length :: proc "contextless" (vm: ^VM, ctor: Value, n: int) -> (ta: ^Typed_Array, ok: bool) {
	if elem, standard := typed_standard(vm, ctor); standard { return typed_new(vm, elem, n) }
	ta = typed_create(vm, ctor, from_i64(i64(n))) or_return
	typed_require_mutable(vm, ta) or_return
	typed_in_bounds(vm, ta) or_return
	if ta.len < n {
		throw_type(vm, "Constructor returned a too small typed array")
		return nil, false
	}
	return ta, true
}

typed_species :: proc "contextless" (vm: ^VM, ta: ^Typed_Array) -> (ctor: ^Object, ok: bool) {
	s := &vm.builtins.typed
	standard := vm.ctors[elem_proto(ta.elem)]
	if ta.shape == s.shapes[ta.elem] && standard.shape == s.ctor_shapes[ta.elem] && guard_holds(&s.ctor_guards[ta.elem]) && guard_holds(&s.species_guard) {
		return standard, true
	}
	return species_constructor(vm, ta, standard)
}

typed_species_length :: proc "contextless" (vm: ^VM, ta: ^Typed_Array, n: int) -> (out: ^Typed_Array, ok: bool) {
	ctor := typed_species(vm, ta) or_return
	out = typed_create_length(vm, from_cell(ctor), n) or_return
	typed_same_content(vm, ta.elem, out.elem) or_return
	return out, true
}

typed_from :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	if !is_constructor(this) { return throw_type(vm, "%s is not a constructor", this) }
	source, mapper := arg(args, argc, 0), arg(args, argc, 1)
	mapping := mapper != UNDEFINED
	if mapping { require_callable(vm, mapper) or_return }
	method := get_method(vm, source, vm.names.Symbol_iterator) or_return
	src: ^Object
	n: int
	listed := method != UNDEFINED
	if listed {
		if is_object(source) && !mapping && typed_iterates_directly(vm, as_object(source), method) {
			src = as_object(source)
			if src.kind != .Typed_Array {
				src = new_array_copy(vm, elements(src)) or_return
			} else if elem, standard := typed_standard(vm, this); standard {
				from := (^Typed_Array)(src)
				typed_sync(vm, from)
				ta := typed_new(vm, elem, from.len, nil, elem_is_big(from.elem) != elem_is_big(elem)) or_return
				if elem_is_big(from.elem) == elem_is_big(elem) {
					elems_copy(ta.data, ta.elem, from.data, from.elem, from.len)
					return from_cell(ta), true
				}
				for i in 0 ..< from.len { typed_array_set(vm, ta, i, typed_element(vm, from, i)) or_return }
				return from_cell(ta), true
			} else { src = typed_collect(vm, source, method) or_return }
		} else { src = typed_collect(vm, source, method) or_return }
		n = int(elem_hdr(src).len)
	} else {
		src = to_object(vm, source) or_return
		n = int(length_of(vm, src) or_return)
	}
	ta := typed_create_length(vm, this, n) or_return
	if listed && !mapping {
		typed_store_values(vm, ta, 0, src, 0) or_return
		return from_cell(ta), true
	}
	cb: Callback = ---
	if mapping { callback_init(vm, &cb, mapper, arg(args, argc, 2), 2) or_return }
	defer if mapping { callback_end(vm, &cb) }
	for i in 0 ..< n {
		v: Value
		if listed { v = src.bf[i] } else { v = get_index(vm, from_cell(src), i64(i)) or_return }
		if mapping { v = callback_pair(vm, &cb, v, from_i64(i64(i))) or_return }
		typed_array_set(vm, ta, i, v) or_return
	}
	return from_cell(ta), true
}

typed_of :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	if !is_constructor(this) { return throw_type(vm, "%s is not a constructor", this) }
	ta := typed_create_length(vm, this, argc) or_return
	for i in 0 ..< argc { typed_array_set(vm, ta, i, args[i]) or_return }
	return from_cell(ta), true
}

typed_get_buffer :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ta := typed_receiver(vm, this) or_return
	return from_cell(typed_buffer(vm, ta)), true
}

typed_get_byte_length :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ta := typed_receiver(vm, this) or_return
	typed_sync(vm, ta)
	return from_i64(i64(ta.len << ta.shift)), true
}

typed_get_byte_offset :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ta := typed_receiver(vm, this) or_return
	typed_sync(vm, ta)
	return from_i64(i64(ta.out_of_bounds ? 0 : ta.offset)), true
}

typed_get_length :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ta := typed_receiver(vm, this) or_return
	typed_sync(vm, ta)
	return from_i64(i64(ta.len)), true
}

typed_get_tag :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	if !is_kind(this, .Typed_Array) { return UNDEFINED, true }
	return from_cell((^Native_Function)(vm.ctors[elem_proto((^Typed_Array)(as_cell(this)).elem)]).name), true
}

typed_at :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ta, len := typed_validate(vm, this) or_return
	f := to_integer(vm, arg(args, argc, 0)) or_return
	if f < 0 { f += f64(len) }
	if f < 0 || f >= f64(len) { return UNDEFINED, true }
	return typed_element(vm, ta, int(f)), true
}

typed_with :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ta, len := typed_validate(vm, this) or_return
	f := to_integer(vm, arg(args, argc, 0)) or_return
	if f < 0 { f += f64(len) }
	raw := elem_convert(vm, ta.elem, arg(args, argc, 1)) or_return
	typed_sync(vm, ta)
	if f < 0 || f >= f64(ta.len) { return throw_range(vm, "Invalid typed array index") }
	out := typed_new(vm, ta.elem, len, nil, false) or_return
	n := min(len, ta.len)
	intrinsics.mem_copy_non_overlapping(out.data, ta.data, n << ta.shift)
	for i in n ..< len { typed_array_set(vm, out, i, UNDEFINED) or_return }
	if f < f64(len) { elem_store_raw(out.data[int(f) << out.shift:], out.elem, raw) }
	return from_cell(out), true
}

typed_fill :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ta, len := typed_validate(vm, this, true) or_return
	raw := elem_convert(vm, ta.elem, arg(args, argc, 0)) or_return
	start := typed_offset(vm, arg(args, argc, 1), len, 0) or_return
	end := typed_offset(vm, arg(args, argc, 2), len, len) or_return
	typed_in_bounds(vm, ta) or_return
	end = min(end, ta.len)
	if start < end { elems_fill(ta.data[start << ta.shift:], ta.shift, elem_raw_bits(ta.elem, raw), end - start) }
	return this, true
}

typed_copy_within :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ta, len := typed_validate(vm, this, true) or_return
	to := typed_offset(vm, arg(args, argc, 0), len, 0) or_return
	from := typed_offset(vm, arg(args, argc, 1), len, 0) or_return
	final := typed_offset(vm, arg(args, argc, 2), len, len) or_return
	n := min(final - from, len - to)
	if n <= 0 { return this, true }
	typed_in_bounds(vm, ta) or_return
	n = min(n, ta.len - from, ta.len - to)
	if n > 0 { intrinsics.mem_copy(ta.data[to << ta.shift:], ta.data[from << ta.shift:], n << ta.shift) }
	return this, true
}

typed_copy_overlapping :: proc "contextless" (vm: ^VM, dst: [^]u8, de: Elem_Type, src: [^]u8, se: Elem_Type, n: int) -> bool {
	d, s := uintptr(dst), uintptr(src)
	if elems_same_bits(de, se) || d >= s + uintptr(n << elem_shift[se]) || s >= d + uintptr(n << elem_shift[de]) {
		elems_copy(dst, de, src, se, n)
		return true
	}
	heap_require(vm, n << elem_shift[se]) or_return
	_, copy := bytes_new(vm, n << elem_shift[se], false)
	intrinsics.mem_copy_non_overlapping(copy, src, n << elem_shift[se])
	elems_copy(dst, de, copy, se, n)
	return true
}

typed_set :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ta := typed_receiver(vm, this) or_return
	typed_require_mutable(vm, ta) or_return
	source := arg(args, argc, 0)
	offset := to_integer(vm, arg(args, argc, 1)) or_return
	if offset < 0 { return throw_range(vm, "offset is out of bounds") }
	typed_in_bounds(vm, ta) or_return
	if is_kind(source, .Typed_Array) {
		src := (^Typed_Array)(as_cell(source))
		typed_in_bounds(vm, src) or_return
		typed_same_content(vm, ta.elem, src.elem) or_return
		if offset + f64(src.len) > f64(ta.len) { return throw_range(vm, "offset is out of bounds") }
		typed_copy_overlapping(vm, ta.data[int(offset) << ta.shift:], ta.elem, src.data, src.elem, src.len) or_return
		return UNDEFINED, true
	}
	len := ta.len
	src := to_object(vm, source) or_return
	n := array_length(vm, src) or_return
	if offset + f64(n) > f64(len) { return throw_range(vm, "offset is out of bounds") }
	at := int(offset)
	done := 0
	if src.kind == .Array && is_dense(src) && at < ta.len {
		done = elems_from_values(ta.data[at << ta.shift:], ta.elem, src.bf, min(int(n), ta.len - at))
	}
	for i in done ..< int(n) {
		v := element_get(vm, src, i64(i)) or_return
		typed_array_set(vm, ta, at + i, v) or_return
	}
	return UNDEFINED, true
}

typed_slice :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ta, len := typed_validate(vm, this) or_return
	start := typed_offset(vm, arg(args, argc, 0), len, 0) or_return
	end := typed_offset(vm, arg(args, argc, 1), len, len) or_return
	n := max(end - start, 0)
	ctor := typed_species(vm, ta) or_return
	if ctor == vm.ctors[elem_proto(ta.elem)] && !ta.out_of_bounds && end <= ta.len {
		out := typed_new(vm, ta.elem, n, nil, false) or_return
		intrinsics.mem_copy_non_overlapping(out.data, ta.data[start << ta.shift:], n << ta.shift)
		return from_cell(out), true
	}
	out := typed_create_length(vm, from_cell(ctor), n) or_return
	typed_same_content(vm, ta.elem, out.elem) or_return
	if n == 0 { return from_cell(out), true }
	typed_in_bounds(vm, ta) or_return
	n = max(min(end, ta.len) - start, 0)
	if n == 0 { return from_cell(out), true }
	if out.buffer == nil {
		elems_copy(out.data, out.elem, ta.data[start << ta.shift:], ta.elem, n)
		return from_cell(out), true
	}
	if out.elem != ta.elem {
		for i in 0 ..< n { typed_array_set(vm, out, i, typed_element(vm, ta, start + i)) or_return }
		return from_cell(out), true
	}
	dst, src := out.data, ta.data[start << ta.shift:]
	bytes := min(n, out.len) << ta.shift
	if uintptr(dst) > uintptr(src) && uintptr(dst) < uintptr(src) + uintptr(bytes) {
		for i in 0 ..< bytes { dst[i] = src[i] }
	} else { intrinsics.mem_copy(dst, src, bytes) }
	return from_cell(out), true
}

typed_subarray :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ta := typed_receiver(vm, this) or_return
	typed_sync(vm, ta)
	len := ta.len
	offset := ta.offset
	start := typed_offset(vm, arg(args, argc, 0), len, 0) or_return
	last := arg(args, argc, 1)
	n := -1
	if !ta.tracking || last != UNDEFINED {
		end := typed_offset(vm, last, len, len) or_return
		n = max(end - start, 0)
	}
	begin := offset + start << ta.shift
	b := typed_buffer(vm, ta)
	ctor := typed_species(vm, ta) or_return
	if ctor == vm.ctors[elem_proto(ta.elem)] {
		out := typed_over_buffer(vm, ta.elem, b, begin, n) or_return
		return from_cell(out), true
	}
	out: ^Typed_Array
	if n < 0 {
		out = typed_create(vm, from_cell(ctor), from_cell(b), from_i64(i64(begin))) or_return
	} else {
		out = typed_create(vm, from_cell(ctor), from_cell(b), from_i64(i64(begin)), from_i64(i64(n))) or_return
	}
	typed_in_bounds(vm, out) or_return
	typed_same_content(vm, ta.elem, out.elem) or_return
	return from_cell(out), true
}

typed_reverse :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ta, len := typed_validate(vm, this, true) or_return
	elems_reverse(ta.data, ta.data, ta.shift, len)
	return this, true
}

typed_to_reversed :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ta, len := typed_validate(vm, this) or_return
	out := typed_new(vm, ta.elem, len, nil, false) or_return
	elems_reverse(out.data, ta.data, ta.shift, len)
	return from_cell(out), true
}

@(private="file")
sort_into :: proc "contextless" (vm: ^VM, src, dst: ^Typed_Array, comparator: Value) -> (ok: bool) {
	len := src.len
	if comparator == UNDEFINED {
		heap_require(vm, len << src.shift) or_return
		if src != dst { intrinsics.mem_copy_non_overlapping(dst.data, src.data, len << src.shift) }
		context = vm.ctx
		elems_sort(vm, dst.data, dst.elem, len)
		return true
	}
	if len < 2 && src == dst { return true }
	heap_require(vm, len * 8) or_return
	buf := new_dense(vm, len) or_return
	if elem_is_big(src.elem) {
		for i in 0 ..< len {
			v := typed_element(vm, src, i)
			buf.bf[i] = v
			barrier(vm, buf, v)
		}
	} else { elems_to_values(vm, buf.bf, src.data, src.elem, len) }
	sort_values(vm, buf, comparator) or_return
	elems_from_values(dst.data, dst.elem, buf.bf, min(len, dst.len))
	return true
}

@(private="file")
require_comparator :: proc "contextless" (vm: ^VM, v: Value) -> bool {
	if v == UNDEFINED || is_callable(v) { return true }
	throw_type(vm, "The comparison function must be either a function or undefined")
	return false
}

typed_sort :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	comparator := arg(args, argc, 0)
	require_comparator(vm, comparator) or_return
	ta, _ := typed_validate(vm, this, true) or_return
	sort_into(vm, ta, ta, comparator) or_return
	return this, true
}

typed_to_sorted :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	comparator := arg(args, argc, 0)
	require_comparator(vm, comparator) or_return
	ta, len := typed_validate(vm, this) or_return
	out := typed_new(vm, ta.elem, len, nil, false) or_return
	sort_into(vm, ta, out, comparator) or_return
	return from_cell(out), true
}

typed_index_of :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ta, len := typed_validate(vm, this) or_return
	if len == 0 { return from_int(-1), true }
	start := typed_offset(vm, arg(args, argc, 1), len, 0) or_return
	n := min(len, ta.len)
	pat := find_pattern_for(ta.elem, arg(args, argc, 0))
	if !pat.possible || start >= n { return from_int(-1), true }
	i := elems_find(ta.data[start << ta.shift:], ta.shift, n - start, pat)
	return from_i64(i64(i < 0 ? -1 : start + i)), true
}

typed_last_index_of :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ta, len := typed_validate(vm, this) or_return
	if len == 0 { return from_int(-1), true }
	last := len - 1
	if argc > 1 {
		f := to_integer(vm, args[1]) or_return
		last = f < 0 ? int(max(f64(len) + f, -1)) : int(min(f, f64(len - 1)))
	}
	n := min(last + 1, ta.len)
	pat := find_pattern_for(ta.elem, arg(args, argc, 0))
	if !pat.possible || n <= 0 { return from_int(-1), true }
	return from_i64(i64(elems_find_last(ta.data, ta.shift, n, pat))), true
}

typed_includes :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ta, len := typed_validate(vm, this) or_return
	if len == 0 { return FALSE, true }
	needle := arg(args, argc, 0)
	start := typed_offset(vm, arg(args, argc, 1), len, 0) or_return
	n := min(len, ta.len)
	if needle == UNDEFINED { return from_bool(max(start, n) < len), true }
	if start >= n { return FALSE, true }
	pat := find_pattern_for(ta.elem, needle)
	src := ta.data[start << ta.shift:]
	if pat.nan { return from_bool(elems_have_nan(src, ta.elem, n - start)), true }
	return from_bool(pat.possible && elems_find(src, ta.shift, n - start, pat) >= 0), true
}

typed_join :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ta, len := typed_validate(vm, this) or_return
	sep: ^String
	if v := arg(args, argc, 0); v == UNDEFINED { sep = str_char(vm, ',') } else { sep = to_str(vm, v) or_return }
	sb: Str_Builder
	sb_init(vm, &sb, min(len * (elem_is_float(ta.elem) ? 8 : 2 + 2 << ta.shift), vm.heap.str_max / 4))
	view := str_view(vm, sep)
	for i in 0 ..< len {
		if i > 0 {
			if view.len == 1 && view.l1 != nil { sb_byte(&sb, view.l1[0]) } else { sb_view(&sb, view) }
		}
		v := typed_array_get(vm, ta, i)
		if v == EMPTY { continue }
		text: [40]u8 = ---
		p := raw_data(&text)
		if is_int(v) {
			sb_ascii(&sb, string(p[:i32_write(p, as_int(v))]))
		} else if is_number(v) {
			sb_ascii(&sb, string(p[:f64_write(p, as_double(v))]))
		} else { sb_str(&sb, big_to_str(vm, as_bigint(v))) }
	}
	s := sb_finish(&sb) or_return
	return from_cell(s), true
}

typed_to_locale_string :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ta, len := typed_validate(vm, this) or_return
	return join_elements(vm, ta, i64(len), str_char(vm, ','), true)
}

typed_for_each :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ta, len := typed_validate(vm, this) or_return
	require_callable(vm, arg(args, argc, 0)) or_return
	cb: Callback = ---
	callback_init(vm, &cb, args[0], arg(args, argc, 1), 3) or_return
	defer callback_end(vm, &cb)
	for i in 0 ..< len { callback_element(vm, &cb, typed_element(vm, ta, i), i64(i), ta) or_return }
	return UNDEFINED, true
}

typed_map :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ta, len := typed_validate(vm, this) or_return
	require_callable(vm, arg(args, argc, 0)) or_return
	cb: Callback = ---
	callback_init(vm, &cb, args[0], arg(args, argc, 1), 3) or_return
	defer callback_end(vm, &cb)
	out := typed_species_length(vm, ta, len) or_return
	for i in 0 ..< len {
		v := callback_element(vm, &cb, typed_element(vm, ta, i), i64(i), ta) or_return
		typed_array_set(vm, out, i, v) or_return
	}
	return from_cell(out), true
}

typed_filter :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ta, len := typed_validate(vm, this) or_return
	require_callable(vm, arg(args, argc, 0)) or_return
	cb: Callback = ---
	callback_init(vm, &cb, args[0], arg(args, argc, 1), 3) or_return
	defer callback_end(vm, &cb)
	kept := new_array(vm, 0)
	for i in 0 ..< len {
		v := typed_element(vm, ta, i)
		r := callback_element(vm, &cb, v, i64(i), ta) or_return
		if to_bool(r) { array_append(vm, kept, v) or_return }
	}
	out := typed_species_length(vm, ta, int(elem_hdr(kept).len)) or_return
	typed_store_values(vm, out, 0, kept, 0) or_return
	return from_cell(out), true
}

@(private="file")
search :: #force_no_inline proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int, backward, stop_on: bool) -> (index: int, v: Value, ok: bool) {
	ta, len := typed_validate(vm, this) or_return
	require_callable(vm, arg(args, argc, 0)) or_return
	cb: Callback = ---
	callback_init(vm, &cb, args[0], arg(args, argc, 1), 3) or_return
	defer callback_end(vm, &cb)
	for k in 0 ..< len {
		i := backward ? len - 1 - k : k
		v = typed_element(vm, ta, i)
		r := callback_element(vm, &cb, v, i64(i), ta) or_return
		if to_bool(r) == stop_on { return i, v, true }
	}
	return -1, UNDEFINED, true
}

typed_some :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	i, _ := search(vm, this, args, argc, false, true) or_return
	return from_bool(i >= 0), true
}
typed_every :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	i, _ := search(vm, this, args, argc, false, false) or_return
	return from_bool(i < 0), true
}
typed_find :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	_, v := search(vm, this, args, argc, false, true) or_return
	return v, true
}
typed_find_index :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	i, _ := search(vm, this, args, argc, false, true) or_return
	return from_i64(i64(i)), true
}
typed_find_last :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	_, v := search(vm, this, args, argc, true, true) or_return
	return v, true
}
typed_find_last_index :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	i, _ := search(vm, this, args, argc, true, true) or_return
	return from_i64(i64(i)), true
}

@(private="file")
reduce :: #force_no_inline proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int, backward: bool) -> (res: Value, ok: bool) {
	ta, len := typed_validate(vm, this) or_return
	require_callable(vm, arg(args, argc, 0)) or_return
	k := 0
	acc: Value
	if argc > 1 {
		acc = args[1]
	} else {
		if len == 0 { return throw_type(vm, "Reduce of empty array with no initial value") }
		acc = typed_element(vm, ta, backward ? len - 1 : 0)
		k = 1
	}
	cb: Callback = ---
	callback_init(vm, &cb, args[0], UNDEFINED, 4) or_return
	defer callback_end(vm, &cb)
	for ; k < len; k += 1 {
		i := backward ? len - 1 - k : k
		cb.frame[1], cb.frame[2], cb.frame[3], cb.frame[4] = acc, typed_element(vm, ta, i), from_i64(i64(i)), this
		acc = callback_run(vm, &cb) or_return
	}
	return acc, true
}

typed_reduce :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return reduce(vm, this, args, argc, false) }
typed_reduce_right :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return reduce(vm, this, args, argc, true) }

typed_keys :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	typed_validate(vm, this) or_return
	return array_keys(vm, this, args, argc)
}
typed_values :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	typed_validate(vm, this) or_return
	return array_values(vm, this, args, argc)
}
typed_entries :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	typed_validate(vm, this) or_return
	return array_entries(vm, this, args, argc)
}

@(rodata, private="file")
TYPED_METHODS := [?]Fn_Spec{
	{"at", 1, typed_at},
	{"copyWithin", 2, typed_copy_within},
	{"entries", 0, typed_entries},
	{"every", 1, typed_every},
	{"fill", 1, typed_fill},
	{"filter", 1, typed_filter},
	{"find", 1, typed_find},
	{"findIndex", 1, typed_find_index},
	{"findLast", 1, typed_find_last},
	{"findLastIndex", 1, typed_find_last_index},
	{"forEach", 1, typed_for_each},
	{"includes", 1, typed_includes},
	{"indexOf", 1, typed_index_of},
	{"join", 1, typed_join},
	{"keys", 0, typed_keys},
	{"lastIndexOf", 1, typed_last_index_of},
	{"map", 1, typed_map},
	{"reduce", 1, typed_reduce},
	{"reduceRight", 1, typed_reduce_right},
	{"reverse", 0, typed_reverse},
	{"set", 1, typed_set},
	{"slice", 2, typed_slice},
	{"some", 1, typed_some},
	{"sort", 1, typed_sort},
	{"subarray", 2, typed_subarray},
	{"toLocaleString", 0, typed_to_locale_string},
	{"toReversed", 0, typed_to_reversed},
	{"toSorted", 1, typed_to_sorted},
	{"with", 2, typed_with},
}

@(private="file")
build_typed_base :: proc "contextless" (vm: ^VM, o: ^Object) {
	ctor_open(vm, o, 3)
	def_fn(vm, o, "from", 1, typed_from)
	def_fn(vm, o, "of", 0, typed_of)
	def_species(vm, o)
	vm.builtins.typed.species_guard = slot_guard(vm, o, vm.names.Symbol_species)
}

@(private="file")
build_typed_proto :: proc "contextless" (vm: ^VM, o: ^Object) {
	proto_open(vm, o, 8 + len(TYPED_METHODS))
	def_getter(vm, o, "buffer", typed_get_buffer)
	def_getter(vm, o, "byteLength", typed_get_byte_length)
	def_getter(vm, o, "byteOffset", typed_get_byte_offset)
	def_getter(vm, o, "length", typed_get_length)
	def_getter(vm, o, "@@toStringTag", typed_get_tag)
	def_fns(vm, o, TYPED_METHODS[:])
	values := def_fn(vm, o, "values", 0, typed_values)
	vm.builtins.typed.values = values
	put(vm, o, vm.names.Symbol_iterator, from_cell(values), ATTR_HIDDEN)
	object_ready(vm, vm.protos[.Array])
	put(vm, o, vm.names.toString, from_cell(vm.builtins.array_to_string), ATTR_HIDDEN)
}

@(private="file")
elem_size_value :: proc "contextless" (elem: Elem_Type) -> Value { return from_int(1 << elem_shift[elem]) }

@(private="file")
build_elem_ctor :: proc "contextless" (vm: ^VM, o: ^Object) {
	elem := Elem_Type(as_int((^Native_Function)(o).data[0]))
	ctor_open(vm, o, elem == .Uint8 ? 3 : 1)
	def_value(vm, o, "BYTES_PER_ELEMENT", elem_size_value(elem), {})
	if elem == .Uint8 { uint8_encoding_statics(vm, o) }
	vm.builtins.typed.ctor_shapes[elem] = o.shape
}

@(private="file")
build_elem_proto :: proc "contextless" (vm: ^VM, o: ^Object) {
	s := &vm.builtins.typed
	for elem in Elem_Type {
		if vm.protos[elem_proto(elem)] != o { continue }
		proto_open(vm, o, elem == .Uint8 ? 5 : 1)
		def_value(vm, o, "BYTES_PER_ELEMENT", elem_size_value(elem), {})
		if elem == .Uint8 { uint8_encoding_methods(vm, o) }
		s.ctor_guards[elem] = slot_guard(vm, o, vm.names.constructor)
		s.shapes[elem] = u32(shape_id(vm, shape_root(vm, o, .Typed_Array, 0)))
	}
}

init_typed_array :: proc(vm: ^VM) {
	s := &vm.builtins.typed
	proto := object_lazy(vm, vm.protos[.Object], build_typed_proto, .Typed_Array)
	base := ctor_lazy(vm, .Typed_Array, "TypedArray", 0, typed_abstract, typed_abstract, build_typed_base)
	s.species_guard.object = base
	for elem in Elem_Type {
		s.ctor_guards[elem].object = object_lazy(vm, proto, build_elem_proto, elem_proto(elem))
		ctor_global(vm, elem_proto(elem), elem_names[elem], 3, nil, typed_construct, build_elem_ctor, base).data[0] = from_int(i32(elem))
	}
}
