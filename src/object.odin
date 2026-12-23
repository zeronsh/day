package day

import "base:intrinsics"

@(rodata) EMPTY_BF: [2]Value
SPARSE_CAP :: u32(1) << 31
BLANK_MIN :: 512
DENSE_MAX :: 1 << 25
DENSE_FILL_MAX :: 1 << 27
ARRAY_BF_OFFSET :: 24
ARRAY_OWN_MAX :: 29
BOOT_SHARED_MAX :: 8

NAMED_SPECIAL :: bit_set[Kind; u64]{.Array, .Function, .Native_Function, .Bound_Function, .String_Object, .Typed_Array, .Proxy, .Global, .Module_Namespace}
INDEX_SPECIAL :: bit_set[Kind; u64]{.String_Object, .Typed_Array, .Proxy, .Arguments, .Module_Namespace}

Own_Prop :: struct { attrs: Prop_Attrs, value: Value, found: bool }
Prop_Desc :: struct { mask, attrs: Prop_Attrs, value, get, set: Value }
Keys_Filter :: enum u8 { Strings, Symbols, All }

empty_elements :: #force_inline proc "contextless" () -> [^]Value { return ([^]Value)(&EMPTY_BF[1]) }

slot_ptr :: #force_inline proc "contextless" (o: ^Object, slot: int) -> ^Value {
	cap := int(o.aux)
	return slot < cap ? &obj_inline(o)[slot] : ([^]Value)(uintptr(o.bf) - uintptr(16 + 8 * (slot - cap)))
}

mark_proto_cached :: proc "contextless" (vm: ^VM, o: ^Object) { o.flags += {.Proto_Cached} }
indexed_protos :: #force_inline proc "contextless" (vm: ^VM) -> bool { return vm.shapes.indexed_protos }

note_proto :: #force_inline proc "contextless" (vm: ^VM, p: ^Object) {
	if p == nil || .Is_Proto in p.flags { return }
	p.flags += {.Is_Proto}
	h := elem_hdr(p)^
	special := p.kind in INDEX_SPECIAL && (p.kind != .String_Object || as_string((^Wrapper)(p).value).len != 0)
	if special || h.len != 0 || h.cap & SPARSE_CAP != 0 || (p.kind == .Array && h.cap != 0) { vm.shapes.indexed_protos = true }
}

cache_epoch :: #force_inline proc "contextless" (vm: ^VM) -> u32 { return vm.proto_epoch < EPOCH_SPENT ? vm.proto_epoch : 0 }

object_changed :: #force_inline proc "contextless" (vm: ^VM, o: ^Object) {
	if .Proto_Cached in o.flags {
		vm.proto_epoch += u32(vm.proto_epoch < EPOCH_SPENT)
		o.flags -= {.Proto_Cached}
	}
}

obj_proto :: #force_inline proc "contextless" (vm: ^VM, o: ^Object) -> ^Object { return obj_shape(vm, o).proto }

new_object_shaped :: #force_inline proc "contextless" (vm: ^VM, s: ^Shape) -> ^Object {
	header := s.header
	o := (^Object)(alloc_uninit(vm, size_of(Object) + int(s.aux) * 8))
	cell_set_header(o, header)
	o.bf = empty_elements()
	return o
}

new_object :: proc "contextless" (vm: ^VM, proto: ^Object, inline_cap := 4) -> ^Object {
	s := vm.shapes.object
	if inline_cap != 4 || s == nil || s.proto != proto {
		s = shape_root(vm, proto, .Object, inline_cap_round(inline_cap))
		if inline_cap == 4 && proto != nil && proto == vm.protos[.Object] { vm.shapes.object = s }
	}
	return new_object_shaped(vm, s)
}

new_object_kind :: #force_inline proc "contextless" (vm: ^VM, kind: Kind, size: int, proto: ^Object) -> ^Object {
	header := shape_root(vm, proto, kind, 0).header
	o := (^Object)(alloc_uninit(vm, size))
	cell_set_header(o, header)
	o.bf = empty_elements()
	return o
}

new_array :: proc "contextless" (vm: ^VM, len: u32, cap: u32 = 0) -> ^Object {
	s := vm.shapes.array
	if s == nil || s.proto != vm.protos[.Array] {
		s = shape_root(vm, vm.protos[.Array], .Array, 0)
		if vm.protos[.Array] != nil { vm.shapes.array = s }
	}
	n := max(len, cap)
	if n > 0 && n <= ARRAY_OWN_MAX {
		n |= 1
		a := (^Object)(alloc_uninit(vm, ARRAY_BF_OFFSET + int(n) * 8))
		cell_set_header(a, s.header)
		a.bf = ([^]Value)(uintptr(a) + ARRAY_BF_OFFSET)
		elem_hdr(a)^ = {len, n}
		return a
	}
	a := (^Object)(alloc_uninit(vm, size_of(Object)))
	cell_set_header(a, s.header)
	a.bf = empty_elements()
	if n == 0 { return a }
	if n > DENSE_MAX || !elems_reserve(vm, a, int(n), true) {
		if len > 0 { array_set_length(vm, a, len) }
		return a
	}
	elem_hdr(a).len = len
	return a
}

new_array_from :: #force_inline proc "contextless" (vm: ^VM, vals: []Value) -> ^Object {
	a := new_array(vm, 0, u32(len(vals)))
	if intrinsics.expect(int(elem_hdr(a).cap) < len(vals), false) {
		heap_refuse(vm)
		return a
	}
	intrinsics.mem_copy_non_overlapping(a.bf, raw_data(vals), len(vals) * 8)
	if len(vals) > 0 { elem_hdr(a).len = u32(len(vals)) }
	barrier_cell(vm, a)
	return a
}

new_array_dense :: proc "contextless" (vm: ^VM, len: int) -> (a: ^Object, ok: bool) {
	a = new_array(vm, 0, u32(len))
	if int(elem_hdr(a).cap) < len { heap_refuse(vm) } else if len > 0 { elem_hdr(a).len = u32(len) }
	return a, heap_ok(vm)
}

new_array_copy :: proc "contextless" (vm: ^VM, vals: []Value) -> (a: ^Object, ok: bool) {
	a = new_array_from(vm, vals)
	if int(elem_hdr(a).len) == len(vals) { return a, true }
	throw_stack_overflow(vm)
	return nil, false
}

object_copy_shell :: proc "contextless" (vm: ^VM, from: ^Object, size: int, vals: []Value) -> ^Object {
	o := (^Object)(alloc(vm, size, from.kind))
	s := obj_shape(vm, from)
	cell_set_header(o, s.header)
	o.bf = empty_elements()
	ool := ool_cap_for(s, s.slots)
	if ool == 0 && len(vals) == 0 { return o }
	bf, cap := storage_alloc(vm, ool, len(vals))
	intrinsics.mem_copy_non_overlapping(&bf[-1 - ool], &from.bf[-1 - ool], ool * 8)
	intrinsics.mem_copy_non_overlapping(bf, raw_data(vals), len(vals) * 8)
	(^Elem_Hdr)(&bf[-1])^ = {u32(len(vals)), cap}
	o.bf = bf
	barrier_cell(vm, o)
	return o
}

array_push :: proc "contextless" (vm: ^VM, a: ^Object, v: Value) {
	h := elem_hdr(a)
	n := h.len
	if intrinsics.expect(i32(n) >= i32(h.cap) || a.gc & GC_BLACK != 0, false) {
		array_push_slow(vm, a, v)
		return
	}
	a.bf[n] = v
	h.len = n + 1
}

@(private = "file")
array_push_slow :: #force_no_inline proc "contextless" (vm: ^VM, a: ^Object, v: Value) {
	h := elem_hdr(a)
	n := h.len
	if i32(n) >= i32(h.cap) {
		if h.cap & SPARSE_CAP != 0 {
			elem_add(vm, a, n, v)
			return
		}
		if !elems_reserve(vm, a, int(n) + 1) {
			heap_refuse(vm)
			return
		}
		h = elem_hdr(a)
	}
	a.bf[n] = v
	h.len = n + 1
	barrier_at(vm, a, &a.bf[n], v)
}

array_push_all :: proc "contextless" (vm: ^VM, a: ^Object, vals: ..Value) -> bool {
	if !elems_reserve(vm, a, int(elem_hdr(a).len) + len(vals)) {
		heap_refuse(vm)
		return false
	}
	for v in vals { array_push(vm, a, v) }
	return true
}

array_keep :: proc "contextless" (vm: ^VM, a: ^Object, v: Value) {
	n := int(elem_hdr(a).len)
	if !elems_reserve(vm, a, n + 1) {
		heap_refuse(vm)
		storage_grow(vm, a, obj_ool_cap(vm, a), n + n >> 1)
	}
	array_push(vm, a, v)
}

array_append :: #force_inline proc "contextless" (vm: ^VM, a: ^Object, v: Value) -> bool {
	array_push(vm, a, v)
	return heap_ok(vm)
}

bf_is_own :: #force_inline proc "contextless" (o: ^Object) -> bool { return uintptr(o.bf) - uintptr(o) == ARRAY_BF_OFFSET && o.kind == .Array }

elems_trimmed :: #force_inline proc "contextless" (o: ^Object, s: ^Shape) -> int {
	if o.kind != .Array || s.slots != 0 || !is_int(o.bf[-2]) { return 0 }
	return int(as_int(o.bf[-2]))
}

elems_can_trim :: #force_inline proc "contextless" (vm: ^VM, o: ^Object) -> bool { return obj_shape(vm, o).slots == 0 && !bf_is_own(o) }

elems_trim_front :: #force_inline proc "contextless" (vm: ^VM, o: ^Object, n := 1) -> bool {
	if !elems_can_trim(vm, o) { return false }
	trimmed := elems_trimmed(o, obj_shape(vm, o))
	elems_set_front(o, trimmed, trimmed + n)
	elem_hdr(o).len -= u32(n)
	return true
}

@(private = "file")
elems_set_front :: #force_inline proc "contextless" (o: ^Object, from, to: int) {
	h := elem_hdr(o)^
	o.bf = ([^]Value)(uintptr(o.bf) + uintptr((to - from) * size_of(Value)))
	elem_hdr(o)^ = {h.len, u32(int(h.cap) + from - to)}
	if to > 0 { o.bf[-2] = from_int(i32(to)) }
}

elems_open_front :: proc "contextless" (vm: ^VM, o: ^Object, n: int) -> bool {
	s := obj_shape(vm, o)
	h := elem_hdr(o)^
	len := int(h.len)
	if s.slots != 0 || .Fixed_Length in s.sflags { return false }
	own := bf_is_own(o)
	front := own ? 0 : elems_trimmed(o, s)
	if front < n {
		spare := front + int(h.cap) - len - n
		if !own && spare >= len >> 3 && spare > 0 {
			to := n + spare >> 1
			intrinsics.mem_copy(&o.bf[to - front], &o.bf[0], len * size_of(Value))
			barrier_moved(vm, o)
			elems_set_front(o, front, to)
			front = to
		} else {
			front = n + len >> 2
			if !heap_admits(vm, (front + len) * size_of(Value)) { return false }
			bf, cap := storage_alloc(vm, 0, front + len)
			intrinsics.mem_copy_non_overlapping(&bf[front], o.bf, len * size_of(Value))
			(^Elem_Hdr)(&bf[-1])^ = {h.len, cap}
			o.bf = bf
			elems_set_front(o, 0, front)
			barrier_cell(vm, o)
		}
	}
	elems_set_front(o, front, front - n)
	elem_hdr(o).len = u32(len + n)
	return true
}

obj_ool_cap :: #force_inline proc "contextless" (vm: ^VM, o: ^Object) -> int {
	s := obj_shape(vm, o)
	return ool_cap_for(s, s.slots)
}

storage_alloc :: #force_inline proc "contextless" (vm: ^VM, ool, elems: int, zeroed := true) -> (bf: [^]Value, cap: u32) {
	size := alloc_usable(vm, 16 + 8 * ool + 8 * max(elems, 1))
	c := zeroed ? alloc(vm, size, .Aux) : alloc_data(vm, size, .Aux, false)
	return ([^]Value)(uintptr(c) + uintptr(16 + 8 * ool)), u32((size - 16 - 8 * ool) / 8)
}

LARGE_ELEMS :: 4096

storage_grow :: #force_no_inline proc "contextless" (vm: ^VM, o: ^Object, ool, elems: int) {
	old := elem_hdr(o)^
	if elems > LARGE_ELEMS && old.cap & SPARSE_CAP == 0 && old.cap > LARGE_ELEMS && ool == obj_ool_cap(vm, o) && elems_trimmed(o, obj_shape(vm, o)) == 0 {
		size := alloc_usable(vm, 16 + 8 * ool + 8 * elems)
		if large_extend(vm, (^Cell)(uintptr(o.bf) - uintptr(16 + 8 * ool)), size) {
			elem_hdr(o).cap = u32((size - 16 - 8 * ool) / 8)
			return
		}
	}
	bf, cap := storage_alloc(vm, ool, elems)
	old_ool := min(obj_ool_cap(vm, o), ool)
	if old_ool > 0 { intrinsics.mem_copy_non_overlapping(&bf[-1 - old_ool], &o.bf[-1 - old_ool], old_ool * 8) }
	if old.cap & SPARSE_CAP != 0 {
		bf[0] = o.bf[0]
		cap = SPARSE_CAP
	} else if old.len > 0 {
		intrinsics.mem_copy_non_overlapping(bf, o.bf, int(old.len) * 8)
	}
	(^Elem_Hdr)(&bf[-1])^ = {old.len, cap}
	o.bf = bf
	object_changed(vm, o)
	barrier_cell(vm, o)
}

elems_reserve :: #force_inline proc "contextless" (vm: ^VM, o: ^Object, need: int, exact := false) -> bool {
	h := elem_hdr(o)
	if need <= int(h.cap) { return true }
	if .Is_Proto in o.flags { vm.shapes.indexed_protos = true; object_changed(vm, o) }
	want := need
	if !exact {
		grown := int(h.len) + 1
		grown = grown <= 6 ? 6 : grown < 512 ? grown * 2 - 2 : grown + grown >> 1
		want = max(need, grown)
	}
	if want > LARGE_ELEMS && !heap_admits(vm, want * 8) {
		want = need + (exact ? 0 : need >> 3)
		if !heap_admits(vm, want * 8) { return false }
	}
	storage_grow(vm, o, obj_ool_cap(vm, o), want)
	return true
}

@(private = "file")
elems_clear :: #force_inline proc "contextless" (o: ^Object, from, to: u32) {
	if to > from { memory_clear(&o.bf[from], int(to - from) * 8) }
}

set_shape :: #force_inline proc "contextless" (vm: ^VM, o: ^Object, s: ^Shape) {
	object_changed(vm, o)
	o.shape = u32(shape_id(vm, s))
	o.aux = s.aux
	barrier_cell(vm, o)
}

@(private = "file")
slots_grow :: #force_no_inline proc "contextless" (vm: ^VM, o: ^Object, want: int) -> bool {
	h := elem_hdr(o)
	elems := h.cap & SPARSE_CAP != 0 ? 1 : int(h.cap)
	if bytes := (want + elems) * size_of(Value); bytes >= HEAP_STEP && !heap_claim(vm, bytes) { return false }
	storage_grow(vm, o, want, elems)
	return true
}

layout_for_copy :: proc "contextless" (vm: ^VM, from: ^Object) -> ^Shape {
	s := obj_shape(vm, from)
	if .Non_Extensible in from.flags || s.sflags & {.Sealed_Elements, .Frozen_Elements, .Fixed_Length} != {} { return nil }
	if .Dictionary not_in s.sflags { return s }
	return s.table != nil && s.table.shape == 0 && s.slots == s.count ? dictionary_with_room(vm, s, 0) : nil
}

slots_adopt :: proc "contextless" (vm: ^VM, to, from: ^Object, entries: []Prop_Entry) -> bool {
	s := obj_shape(vm, to)
	if s.count != 0 || s.slots != 0 || .Dictionary in s.sflags { return false }
	for e in entries { if e.attrs != ATTR_DEFAULT || key_is_symbol(e.key) || e.key == 0 { return false } }
	next := layout_for_copy(vm, from)
	if next == nil || next.proto != s.proto || from.aux != to.aux || next.for_kind != s.for_kind {
		if len(entries) > SHAPE_MAX_SHARED { return false }
		next = s
		for e in entries { next = shape_extend(vm, next, e.key, ATTR_DEFAULT) }
	}
	to.aux = s.aux
	want := ool_cap_for(next, next.slots)
	if want > 0 && !slots_grow(vm, to, want) { return false }
	for e, j in entries { slot_ptr(to, j)^ = slot_ptr(from, int(e.slot))^ }
	set_shape(vm, to, next)
	return true
}

slot_add :: proc "contextless" (vm: ^VM, o: ^Object, key: Key, v: Value, attrs: Prop_Attrs) {
	s := obj_shape(vm, o)
	next: ^Shape
	if .Dictionary not_in s.sflags {
		if !(vm.shapes.booting && s.count >= BOOT_SHARED_MAX) { next = shape_extend(vm, s, key, attrs) }
	} else if .Cached not_in s.sflags && s.table.n < s.table.cap && s.table.shape == 0 {
		slot := s.slots
		if want := ool_cap_for(s, slot + 1); want != ool_cap_for(s, slot) && !(o == vm.shapes.building && want <= vm.shapes.room) && !slots_grow(vm, o, want) { return }
		dictionary_add(vm, s, key, attrs)
		object_changed(vm, o)
		slot_ptr(o, int(slot))^ = v
		barrier_at(vm, o, slot_ptr(o, int(slot)), v)
		return
	}
	if next == nil {
		if s.table != nil && s.table.cap >= DICTIONARY_LARGE && !dictionary_admits(vm, s) { return }
		s = shape_to_dictionary(vm, s)
		set_shape(vm, o, s)
		if dead := dictionary_dead(s); dead > 16 && dead * 2 > s.slots { s = slots_compact(vm, o, s) }
		s = dictionary_reserve(vm, s)
		set_shape(vm, o, s)
	}
	slot := s.slots
	want := ool_cap_for(s, slot + 1)
	if want != ool_cap_for(s, slot) && !slots_grow(vm, o, want) { return }
	if next == nil { next = dictionary_add(vm, s, key, attrs) }
	set_shape(vm, o, next)
	slot_ptr(o, int(slot))^ = v
}

boot_reserve :: proc "contextless" (vm: ^VM, o: ^Object, n: int) {
	s := obj_shape(vm, o)
	need := s.count + u32(n)
	if !vm.shapes.booting || need <= BOOT_SHARED_MAX || s.table != nil && .Dictionary in s.sflags && s.table.cap >= need { return }
	set_shape(vm, o, dictionary_with_room(vm, s, u32(n)))
}

@(private = "file")
slots_compact :: proc "contextless" (vm: ^VM, o: ^Object, s: ^Shape) -> ^Shape {
	old := s.table
	live := new_array(vm, 0)
	storage_grow(vm, live, 0, int(s.slots - dictionary_dead(s)))
	for e in table_entries(old)[:s.count] { if e.key != 0 { array_push(vm, live, slot_ptr(o, int(e.slot))^) } }
	n := int(elem_hdr(live).len)
	hdr := elem_hdr(o)^
	want := ool_cap(n - int(o.aux))
	bf, cap := storage_alloc(vm, want, hdr.cap & SPARSE_CAP != 0 ? 1 : int(hdr.len))
	d := dictionary_compact(vm, s)
	if hdr.cap & SPARSE_CAP != 0 { cap = SPARSE_CAP; bf[0] = o.bf[0] } else { intrinsics.mem_copy_non_overlapping(bf, o.bf, int(hdr.len) * 8) }
	(^Elem_Hdr)(&bf[-1])^ = {hdr.len, cap}
	o.bf = bf
	set_shape(vm, o, d)
	for i in 0 ..< int(o.aux) { obj_inline(o)[i] = EMPTY }
	for i in 0 ..< n { slot_ptr(o, i)^ = live.bf[i] }
	return d
}

slot_find :: #force_inline proc "contextless" (vm: ^VM, o: ^Object, key: Key) -> (p: ^Value, attrs: Prop_Attrs, found: bool) {
	e := shape_lookup(vm, obj_shape(vm, o), key) or_return
	return slot_ptr(o, int(e.slot)), e.attrs, true
}

@(private = "file")
is_boxed :: #force_inline proc "contextless" (o: ^Object, attrs: Prop_Attrs) -> bool { return o.kind == .Global && .Accessor not_in attrs }
@(private = "file")
value_box :: #force_inline proc "contextless" (v: Value) -> ^Box { return (^Box)(uintptr(v)) }

box_store :: #force_inline proc "contextless" (vm: ^VM, b: ^Box, v: Value) {
	b.value = v
	barrier(vm, b, v)
}

global_box :: proc "contextless" (vm: ^VM, key: Key) -> (box: ^Box, writable: bool) {
	if key_is_index(key) { return }
	p, attrs, found := slot_find(vm, vm.global, key)
	if !found || .Accessor in attrs { return }
	b := value_box(p^)
	return b.value == EMPTY ? nil : b, .Writable in attrs
}

global_box_detach :: proc "contextless" (vm: ^VM, key: Key) {
	p, attrs, found := slot_find(vm, vm.global, key)
	if !found || .Accessor in attrs { return }
	old := value_box(p^)
	b := new_box(vm, old.value)
	old.value = EMPTY
	p^ = from_cell(b)
	barrier_cell(vm, vm.global)
}

new_accessor :: proc "contextless" (vm: ^VM, get, set: Value) -> ^Accessor {
	a := (^Accessor)(alloc(vm, size_of(Accessor), .Internal))
	a.get = get == EMPTY ? UNDEFINED : get
	a.set = set == EMPTY ? UNDEFINED : set
	return a
}
as_accessor :: #force_inline proc "contextless" (v: Value) -> ^Accessor { return (^Accessor)(uintptr(v)) }

@(private = "file")
materialize :: #force_inline proc "contextless" (vm: ^VM, o: ^Object) {
	object_ready(vm, o)
	if .Exotic in o.flags && o.kind >= .Function && o.kind <= .Bound_Function { fn_materialize(vm, o) }
}

@(private = "file")
elements_attrs :: #force_inline proc "contextless" (s: ^Shape) -> Prop_Attrs {
	if .Frozen_Elements in s.sflags { return {.Enumerable} }
	if .Sealed_Elements in s.sflags { return {.Enumerable, .Writable} }
	return ATTR_DEFAULT
}

elem_is_sparse :: #force_inline proc "contextless" (o: ^Object) -> bool { return elem_hdr(o).cap & SPARSE_CAP != 0 }
obj_sparse :: #force_inline proc "contextless" (o: ^Object) -> ^Sparse { return (^Sparse)(uintptr(o.bf[0])) }

elem_find :: #force_inline proc "contextless" (vm: ^VM, o: ^Object, i: u32) -> (p: ^Value, attrs: Prop_Attrs, found: bool) {
	h := elem_hdr(o)
	if h.cap & SPARSE_CAP != 0 {
		e := sparse_find(obj_sparse(o), i)
		if e == nil { return }
		return &e.value, e.attrs, true
	}
	if i >= h.len || o.bf[i] == EMPTY { return }
	return &o.bf[i], .Slow_Elements in o.flags ? elements_attrs(obj_shape(vm, o)) : ATTR_DEFAULT, true
}

@(private = "file")
arguments_box :: #force_inline proc "contextless" (o: ^Object, i: u32) -> ^^Box {
	if o.kind != .Arguments { return nil }
	a := (^Arguments)(o)
	if int(i) >= a.n_mapped || arguments_boxes(a)[i] == nil { return nil }
	return &arguments_boxes(a)[i]
}

@(private = "file")
elem_own :: #force_inline proc "contextless" (vm: ^VM, o: ^Object, i: u32) -> (r: Own_Prop) {
	p, attrs, found := elem_find(vm, o, i)
	if !found { return }
	if b := arguments_box(o, i); b != nil { return {attrs, b^.value, true} }
	return {attrs, p^, true}
}

@(private = "file")
elem_write :: #force_inline proc "contextless" (vm: ^VM, o: ^Object, i: u32, p: ^Value, v: Value) {
	p^ = v
	barrier_at(vm, o, p, v)
	if b := arguments_box(o, i); b != nil { box_store(vm, b^, v) }
}

@(private = "file")
elem_add :: proc "contextless" (vm: ^VM, o: ^Object, i: u32, v: Value, attrs := ATTR_DEFAULT) {
	if .Is_Proto in o.flags { vm.shapes.indexed_protos = true; object_changed(vm, o) }
	h := elem_hdr(o)
	if h.cap & SPARSE_CAP == 0 {
		fits := i < h.cap || int(i) <= int(h.len) + 16
		if !fits && int(i) <= (o.kind == .Array ? int(h.len) * 4 + 1024 : int(h.len) * 2 + 32) {
			fits = i < 2048 || int(i) <= elems_live(o) * 32
		}
		if fits && attrs == ATTR_DEFAULT {
			if i >= h.cap {
				if !elems_reserve(vm, o, int(i) + 1) {
					heap_refuse(vm)
					return
				}
				h = elem_hdr(o)
			}
			if i >= h.len {
				elems_clear(o, h.len, i)
				h.len = i + 1
			}
			o.bf[i] = v
			barrier_at(vm, o, &o.bf[i], v)
			return
		}
		if !elems_to_sparse(vm, o) { return }
		h = elem_hdr(o)
	}
	s := obj_sparse(o)
	if attrs == ATTR_DEFAULT && elems_settle(vm, o) {
		elem_add(vm, o, i, v)
		return
	}
	if s == vm.shapes.blank || (s.used + 1) * 4 > s.cap * 3 {
		if attrs == ATTR_DEFAULT && elems_to_dense(vm, o, s) {
			elem_add(vm, o, i, v)
			return
		}
		if !heap_claim(vm, sparse_bytes((s.n + 1) * 2)) { return }
		s = sparse_rehash(vm, s, (s.n + 1) * 2)
		h = elem_hdr(o)
		o.bf[0] = from_cell(s)
	}
	sparse_insert(s, i, v, attrs)
	barrier_cell(vm, o)
	if o.kind == .Array && i >= h.len { h.len = i + 1 }
}

@(private = "file")
elems_live :: proc "contextless" (o: ^Object) -> (live: int) {
	for v in o.bf[:elem_hdr(o).len] { live += v != EMPTY ? 1 : 0 }
	return
}

new_array_blank :: proc "contextless" (vm: ^VM, len: u32) -> ^Object {
	if vm.shapes.blank == nil { vm.shapes.blank = sparse_new(vm, 1) }
	a := new_array(vm, 0, 1)
	elem_hdr(a)^ = {len, SPARSE_CAP}
	a.bf[0] = from_cell(vm.shapes.blank)
	a.flags += {.Slow_Elements}
	return a
}

elems_blank :: #force_inline proc "contextless" (vm: ^VM, o: ^Object) -> bool { return elem_is_sparse(o) && obj_sparse(o) == vm.shapes.blank }

elems_settle :: #force_inline proc "contextless" (vm: ^VM, o: ^Object, zeroed := true) -> bool {
	return .Slow_Elements in o.flags && blank_to_dense(vm, o, zeroed)
}

@(private = "file")
blank_to_dense :: #force_no_inline proc "contextless" (vm: ^VM, o: ^Object, zeroed: bool) -> bool {
	n := elem_hdr(o).len
	return elems_blank(vm, o) && elems_to_dense(vm, o, vm.shapes.blank, n <= DENSE_MAX ? int(n) : 0, zeroed)
}

elems_to_sparse :: proc "contextless" (vm: ^VM, o: ^Object) -> bool {
	if elem_is_sparse(o) { return true }
	n := elem_hdr(o).len
	want := u32(elems_live(o) + 2) * 2
	if !heap_claim(vm, sparse_bytes(want)) { return false }
	s := sparse_new(vm, want)
	attrs := elements_attrs(obj_shape(vm, o))
	for i in 0 ..< n { if o.bf[i] != EMPTY { sparse_insert(s, i, o.bf[i], attrs) } }
	ool := obj_ool_cap(vm, o)
	bf, _ := storage_alloc(vm, ool, 1)
	if ool > 0 { intrinsics.mem_copy_non_overlapping(&bf[-1 - ool], &o.bf[-1 - ool], ool * 8) }
	(^Elem_Hdr)(&bf[-1])^ = {o.kind == .Array ? n : 0, SPARSE_CAP}
	bf[0] = from_cell(s)
	o.bf = bf
	o.flags += {.Slow_Elements}
	object_changed(vm, o)
	barrier_cell(vm, o)
	return true
}

elems_to_dense :: proc "contextless" (vm: ^VM, o: ^Object, s: ^Sparse, pending := 0, zeroed := true) -> bool {
	if (o.kind != .Array && o.kind != .Object) || .Non_Extensible in o.flags || .Fixed_Length in obj_shape(vm, o).sflags { return false }
	top, bottom := u32(0), max(u32)
	for e in sparse_entries(s)[:s.cap] {
		if e.state != .Live { continue }
		if e.attrs != ATTR_DEFAULT { return false }
		top, bottom = max(top, e.index + 1), min(bottom, e.index)
	}
	length := o.kind == .Array ? elem_hdr(o).len : top
	if int(length) > (int(s.n) + pending) * 4 + 64 {
		if length > DENSE_FILL_MAX || int(length) > int(s.n) * 64 || int(top - bottom) > int(s.n) * 2 { return false }
	}
	if !heap_admits(vm, int(length) * 8) { return false }
	ool := obj_ool_cap(vm, o)
	bf, cap := storage_alloc(vm, ool, int(length), zeroed)
	if ool > 0 { intrinsics.mem_copy_non_overlapping(&bf[-1 - ool], &o.bf[-1 - ool], ool * 8) }
	for e in sparse_entries(s)[:s.cap] { if e.state == .Live { bf[e.index] = e.value } }
	(^Elem_Hdr)(&bf[-1])^ = {length, cap}
	o.bf = bf
	o.flags -= {.Slow_Elements}
	object_changed(vm, o)
	barrier_cell(vm, o)
	return true
}

@(private = "file")
elem_remove :: proc "contextless" (o: ^Object, i: u32) {
	if b := arguments_box(o, i); b != nil { b^ = nil }
	if !elem_is_sparse(o) {
		o.bf[i] = EMPTY
		return
	}
	s := obj_sparse(o)
	e := sparse_find(s, i)
	e.state = .Dead
	e.value = EMPTY
	s.n -= 1
}

Sparse_State :: enum u8 { Empty, Live, Dead }
Sparse_Entry :: struct { index: u32, attrs: Prop_Attrs, state: Sparse_State, value: Value }
Sparse :: struct { using cell: Cell, n, used, cap: u32, _: [3]u32 }
#assert(size_of(Sparse) == 32)
sparse_entries :: #force_inline proc "contextless" (s: ^Sparse) -> [^]Sparse_Entry { return ([^]Sparse_Entry)(uintptr(s) + size_of(Sparse)) }

@(private = "file")
sparse_hash :: #force_inline proc "contextless" (i: u32) -> u32 { return u32(u64(i) * 0x9E37_79B9_7F4A_7C15 >> 32) }

@(private = "file")
sparse_cap :: #force_inline proc "contextless" (want: u32) -> u32 { return want <= 8 ? 8 : 1 << (32 - intrinsics.count_leading_zeros(want - 1)) }
sparse_bytes :: proc "contextless" (want: u32) -> int { return size_of(Sparse) + int(sparse_cap(want)) * size_of(Sparse_Entry) }

sparse_new :: proc "contextless" (vm: ^VM, want: u32) -> ^Sparse {
	cap := sparse_cap(want)
	s := (^Sparse)(alloc(vm, size_of(Sparse) + int(cap) * size_of(Sparse_Entry), .Sparse))
	s.cap = cap
	return s
}

sparse_find :: #force_inline proc "contextless" (s: ^Sparse, i: u32) -> ^Sparse_Entry {
	list := sparse_entries(s)
	for k := sparse_hash(i) & (s.cap - 1);; k = (k + 1) & (s.cap - 1) {
		e := &list[k]
		if e.state == .Empty { return nil }
		if e.index == i && e.state == .Live { return e }
	}
}

sparse_insert :: proc "contextless" (s: ^Sparse, i: u32, v: Value, attrs: Prop_Attrs) {
	list := sparse_entries(s)
	k := sparse_hash(i) & (s.cap - 1)
	for list[k].state != .Empty { k = (k + 1) & (s.cap - 1) }
	list[k] = {i, attrs, .Live, v}
	s.n += 1
	s.used += 1
}

@(private = "file")
sparse_rehash :: proc "contextless" (vm: ^VM, s: ^Sparse, want: u32) -> ^Sparse {
	r := sparse_new(vm, want)
	for e in sparse_entries(s)[:s.cap] { if e.state == .Live { sparse_insert(r, e.index, e.value, e.attrs) } }
	return r
}

sparse_trace :: proc "contextless" (h: ^Heap, o: ^Object, s: ^Sparse) {
	if int(s.cap) > MARK_LONG && h.verifying == nil {
		mark_long(h, o, &sparse_entries(s)[0].value)
		return
	}
	for e in sparse_entries(s)[:s.cap] { mark_value(h, e.value) }
}

@(private = "file")
sort_indices :: proc "contextless" (p: []u32) {
	sift :: proc "contextless" (p: []u32, root, end: int) {
		r := root
		for {
			c := r * 2 + 1
			if c >= end { return }
			if c + 1 < end && p[c + 1] > p[c] { c += 1 }
			if p[r] >= p[c] { return }
			p[r], p[c] = p[c], p[r]
			r = c
		}
	}
	n := len(p)
	for i := n / 2 - 1; i >= 0; i -= 1 { sift(p, i, n) }
	for i := n - 1; i > 0; i -= 1 {
		p[0], p[i] = p[i], p[0]
		sift(p, 0, i)
	}
}

sparse_sorted :: proc "contextless" (vm: ^VM, s: ^Sparse) -> []u32 {
	c := alloc(vm, size_of(Cell) + int(s.n) * 4, .Bytes)
	list := ([^]u32)(uintptr(c) + size_of(Cell))
	n := 0
	for e in sparse_entries(s)[:s.cap] {
		if e.state != .Live { continue }
		list[n] = e.index
		n += 1
	}
	sort_indices(list[:n])
	return list[:n]
}

obj_storage :: #force_inline proc "contextless" (vm: ^VM, o: ^Object) -> ^Cell {
	if bf_is_own(o) { return nil }
	s := obj_shape(vm, o)
	return (^Cell)(uintptr(o.bf) - uintptr(16 + 8 * (ool_cap_for(s, s.slots) + elems_trimmed(o, s))))
}

object_trace :: #force_inline proc "contextless" (vm: ^VM, o: ^Object) {
	h := &vm.heap
	if o.shape == 0 { return }
	s := obj_shape(vm, o)
	mark_cell(h, s)
	if o.bf == empty_elements() || o.bf == nil { return }
	if c := obj_storage(vm, o); c != nil { mark_only(h, c) }
	hdr := elem_hdr(o)
	if hdr.cap & SPARSE_CAP != 0 {
		mark_only(h, obj_sparse(o))
		sparse_trace(h, o, obj_sparse(o))
	} else if int(hdr.len) > MARK_LONG && h.verifying == nil {
		mark_long(h, o, o.bf)
	} else {
		mark_values(h, o.bf, int(hdr.len))
	}
	n := int(s.slots) - int(o.aux)
	if n > MARK_LONG && h.verifying == nil { mark_long(h, o, &o.bf[-1 - n]) } else { for j in 0 ..< n { mark_value(h, o.bf[-2 - j]) } }
}

array_set_length :: proc "contextless" (vm: ^VM, o: ^Object, n: u32) -> (done: bool) {
	h := elem_hdr(o)
	if n == h.len { return true }
	s := obj_shape(vm, o)
	if .Fixed_Length in s.sflags { return false }
	if h.cap & SPARSE_CAP != 0 {
		sp := obj_sparse(o)
		if n < h.len && sp.n > 0 {
			keys := sparse_sorted(vm, sp)
			for k := len(keys) - 1; k >= 0 && keys[k] >= n; k -= 1 {
				if .Configurable not_in sparse_find(sp, keys[k]).attrs {
					h.len = keys[k] + 1
					return false
				}
				elem_remove(o, keys[k])
			}
		}
		h.len = n
		return true
	}
	if n < h.len {
		if .Sealed_Elements in s.sflags {
			i := h.len
			for i > n && o.bf[i - 1] == EMPTY { i -= 1 }
			h.len = i
			return i == n
		}
		elems_clear(o, n, h.len)
		h.len = n
		return true
	}
	if n > h.cap {
		used, cap := h.len, h.cap
		if n > DENSE_MAX || !elems_reserve(vm, o, int(n), true) {
			if elems_to_sparse(vm, o) { elem_hdr(o).len = n }
			return true
		}
		elems_clear(o, used, min(cap, n))
		elem_hdr(o).len = n
		return true
	}
	elems_clear(o, h.len, n)
	h.len = n
	return true
}

@(private = "file")
canonical_numeric :: proc "contextless" (vm: ^VM, key: Key) -> (f: f64, yes: bool) {
	if key_is_index(key) { return f64(key_index(key)), true }
	if key_is_symbol(key) { return }
	s := (^String)(uintptr(key))
	if s.len == 0 { return }
	switch str_at(vm, s, 0) {
	case '-': if s.len == 2 && str_at(vm, s, 1) == '0' { return transmute(f64)(u64(1) << 63), true }
	case '0' ..= '9', 'I', 'N':
	case: return
	}
	f = str_to_num(vm, s)
	return f, str_eq(vm, num_to_str(vm, f), s)
}

@(private = "file")
typed_index :: proc "contextless" (t: ^Typed_Array, f: f64) -> (i: int, valid: bool) {
	if !(f >= 0 && f < 4294967296) || transmute(u64)f >> 63 != 0 { return -1, false }
	i = int(f)
	if f64(i) != f { return -1, false }
	return i, i < t.len
}

@(private = "file")
string_index :: #force_inline proc "contextless" (o: ^Object, key: Key) -> bool {
	return o.kind == .String_Object && key_is_index(key) && key_index(key) < as_string((^Wrapper)(o).value).len
}

get_own :: proc "contextless" (vm: ^VM, o: ^Object, key: Key) -> (r: Own_Prop, ok: bool) {
	if o.kind == .Proxy && !key_is_private(key) { return proxy_get_own(vm, (^Proxy)(o), key) }
	if o.kind == .Module_Namespace { return namespace_get_own(vm, o, key) }
	if o.kind == .Typed_Array {
		if f, yes := canonical_numeric(vm, key); yes {
			t := (^Typed_Array)(o)
			i, valid := typed_index(t, f)
			return typed_get_own(vm, t, valid ? i : -1), true
		}
	}
	if key_is_index(key) {
		if string_index(o, key) { return {{.Enumerable}, from_cell(str_char(vm, str_at(vm, as_string((^Wrapper)(o).value), int(key_index(key))))), true}, true }
		return elem_own(vm, o, key_index(key)), true
	}
	if key == vm.names.length {
		if o.kind == .Array { return {.Fixed_Length in obj_shape(vm, o).sflags ? {} : {.Writable}, from_i64(i64(elem_hdr(o).len)), true}, true }
		if o.kind == .String_Object { return {{}, from_int(i32(as_string((^Wrapper)(o).value).len)), true}, true }
	}
	if key == vm.names.length || key == vm.names.name || key == vm.names.prototype { materialize(vm, o) }
	p, attrs, found := slot_find(vm, o, key)
	if !found { return {}, true }
	v := p^
	if is_boxed(o, attrs) {
		v = value_box(v).value
		if v == EMPTY { return {}, true }
	}
	return {attrs, v, true}, true
}

@(private = "file")
read_own :: #force_inline proc "contextless" (vm: ^VM, attrs: Prop_Attrs, v: Value, receiver: Value) -> (Value, bool) {
	if .Accessor not_in attrs { return v, true }
	g := as_accessor(v).get
	if g == UNDEFINED { return UNDEFINED, true }
	return call(vm, g, receiver)
}

get_from :: proc "contextless" (vm: ^VM, start: ^Object, key: Key, receiver: Value) -> (res: Value, ok: bool) {
	if key_is_index(key) {
		for o := start; o != nil; o = obj_proto(vm, o) {
			if o.kind == .Proxy { return proxy_get(vm, (^Proxy)(o), key, receiver) }
			r := o.kind in INDEX_SPECIAL ? get_own(vm, o, key) or_return : elem_own(vm, o, key_index(key))
			if r.found { return read_own(vm, r.attrs, r.value, receiver) }
			if o.kind == .Typed_Array { return UNDEFINED, true }
		}
		return UNDEFINED, true
	}
	for o := start; o != nil; o = obj_proto(vm, o) {
		if o.kind in NAMED_SPECIAL && (o.kind != .Array || key == vm.names.length) {
			if o.kind == .Proxy { return proxy_get(vm, (^Proxy)(o), key, receiver) }
			r := get_own(vm, o, key) or_return
			if r.found { return read_own(vm, r.attrs, r.value, receiver) }
			if o.kind == .Typed_Array { if _, yes := canonical_numeric(vm, key); yes { return UNDEFINED, true } }
		} else if p, attrs, found := slot_find(vm, o, key); found {
			return read_own(vm, attrs, p^, receiver)
		}
	}
	return UNDEFINED, true
}

proto_of_primitive :: #force_inline proc "contextless" (vm: ^VM, v: Value) -> ^Object {
	if is_number(v) { return vm.protos[.Number] }
	if is_bool(v) { return vm.protos[.Boolean] }
	if is_cell(v) {
		#partial switch cell_kind(v) {
		case .String: return vm.protos[.String]
		case .Symbol: return vm.protos[.Symbol]
		case .BigInt: return vm.protos[.BigInt]
		}
	}
	return nil
}

get :: proc "contextless" (vm: ^VM, v: Value, key: Key) -> (Value, bool) {
	if is_object(v) { return get_from(vm, as_object(v), key, v) }
	if is_nullish(v) { return throw_type(vm, "Cannot read properties of %s (reading '%s')", v == NULL ? "null" : "undefined", key) }
	if is_string(v) {
		s := as_string(v)
		if key == vm.names.length { return from_int(i32(s.len)), true }
		if key_is_index(key) && key_index(key) < s.len { return from_cell(str_char(vm, str_at(vm, s, int(key_index(key))))), true }
	}
	return get_from(vm, proto_of_primitive(vm, v), key, v)
}

has_prop :: proc "contextless" (vm: ^VM, start: ^Object, key: Key) -> (has: bool, ok: bool) {
	for o := start; o != nil; o = obj_proto(vm, o) {
		#partial switch o.kind {
		case .Proxy: return proxy_has(vm, (^Proxy)(o), key)
		case .Typed_Array:
			if f, yes := canonical_numeric(vm, key); yes {
				_, valid := typed_index((^Typed_Array)(o), f)
				return valid, true
			}
		case .Module_Namespace: return namespace_has(vm, o, key), true
		}
		r := get_own(vm, o, key) or_return
		if r.found { return true, true }
	}
	return false, true
}

set :: proc "contextless" (vm: ^VM, target: Value, key: Key, v: Value, strict := true) -> bool {
	done, ok: bool
	if is_object(target) {
		done, ok = set_on(vm, as_object(target), key, v, target)
	} else {
		if is_nullish(target) {
			throw_type(vm, "Cannot set properties of %s (setting '%s')", target == NULL ? "null" : "undefined", key)
			return false
		}
		if is_string(target) && (key == vm.names.length || (key_is_index(key) && key_index(key) < as_string(target).len)) {
			ok = true
		} else {
			done, ok = set_on(vm, proto_of_primitive(vm, target), key, v, target)
		}
	}
	if !ok { return false }
	if !done && strict {
		throw_unwritable(vm, target, key)
		return false
	}
	return true
}

@(private = "file")
call_setter :: proc "contextless" (vm: ^VM, a: Value, receiver, v: Value) -> (done: bool, ok: bool) {
	s := as_accessor(a).set
	if s == UNDEFINED { return false, true }
	call(vm, s, receiver, v) or_return
	return true, true
}

@(private = "file")
slot_write :: #force_inline proc "contextless" (vm: ^VM, o: ^Object, p: ^Value, attrs: Prop_Attrs, v: Value) {
	if is_boxed(o, attrs) {
		box_store(vm, value_box(p^), v)
	} else {
		p^ = v
		barrier(vm, o, v)
	}
}

set_on :: proc "contextless" (vm: ^VM, start: ^Object, key: Key, v: Value, receiver: Value) -> (done: bool, ok: bool) {
	same := receiver == from_cell(start)
	for o := start; o != nil; o = obj_proto(vm, o) {
		own := same && o == start
		#partial switch o.kind {
		case .Proxy: return proxy_set(vm, (^Proxy)(o), key, v, receiver)
		case .Module_Namespace: return false, true
		case .Typed_Array:
			f, yes := canonical_numeric(vm, key)
			if !yes { break }
			t := (^Typed_Array)(o)
			i, _ := typed_index(t, f)
			finished: bool
			done, finished = typed_set_on(vm, t, i, v, receiver) or_return
			if finished { return done, true }
			return set_on_receiver(vm, key, v, receiver)
		case .Array:
			if key != vm.names.length { break }
			if .Fixed_Length in obj_shape(vm, o).sflags { return false, true }
			if own { return define_own(vm, o, key, {value = v}, false) }
			return set_on_receiver(vm, key, v, receiver)
		case .String_Object: if key == vm.names.length || string_index(o, key) { return false, true }
		case .Function, .Native_Function, .Bound_Function: materialize(vm, o)
		}
		if key_is_index(key) {
			p, attrs, found := elem_find(vm, o, key_index(key))
			if !found { continue }
			if .Accessor in attrs { return call_setter(vm, p^, receiver, v) }
			if .Writable not_in attrs { return false, true }
			if !own { return set_on_receiver(vm, key, v, receiver) }
			elem_write(vm, o, key_index(key), p, v)
			return true, true
		}
		p, attrs, found := slot_find(vm, o, key)
		if !found || (o.kind == .Global && .Accessor not_in attrs && value_box(p^).value == EMPTY) { continue }
		if .Accessor in attrs { return call_setter(vm, p^, receiver, v) }
		if .Writable not_in attrs { return false, true }
		if !own { return set_on_receiver(vm, key, v, receiver) }
		slot_write(vm, o, p, attrs, v)
		return true, true
	}
	if !same { return set_on_receiver(vm, key, v, receiver) }
	if .Non_Extensible in start.flags { return false, true }
	return own_add(vm, start, key, v, ATTR_DEFAULT), true
}

@(private = "file")
set_on_receiver :: proc "contextless" (vm: ^VM, key: Key, v: Value, receiver: Value) -> (done: bool, ok: bool) {
	if !is_object(receiver) { return false, true }
	o := as_object(receiver)
	r := get_own(vm, o, key) or_return
	if !r.found { return define_own(vm, o, key, {mask = ATTR_DEFAULT, attrs = ATTR_DEFAULT, value = v}, false) }
	if .Accessor in r.attrs || .Writable not_in r.attrs { return false, true }
	return define_own(vm, o, key, {value = v}, false)
}

@(private = "file")
own_add :: proc "contextless" (vm: ^VM, o: ^Object, key: Key, v: Value, attrs: Prop_Attrs) -> bool {
	if key_is_index(key) {
		i := key_index(key)
		if o.kind == .Array && i >= elem_hdr(o).len && .Fixed_Length in obj_shape(vm, o).sflags { return false }
		elem_add(vm, o, i, v, attrs)
		return true
	}
	x := v
	if is_boxed(o, attrs) {
		x = from_cell(new_box(vm, v))
		if _, _, stale := slot_find(vm, o, key); stale { set_shape(vm, o, dictionary_remove(vm, shape_to_dictionary(vm, obj_shape(vm, o)), key)) }
	}
	slot_add(vm, o, key, x, attrs)
	return true
}

@(private = "file")
define_finish :: proc "contextless" (vm: ^VM, key: Key, done, throw: bool) -> (bool, bool) {
	if done || !throw { return done, true }
	throw_type(vm, "Cannot redefine property: %s", key)
	return false, false
}

desc_compatible :: proc "contextless" (vm: ^VM, cur: Own_Prop, extensible: bool, d: Prop_Desc) -> bool {
	if !cur.found { return extensible }
	if .Configurable in cur.attrs { return true }
	if .Configurable in d.mask & d.attrs { return false }
	if .Enumerable in d.mask && (.Enumerable in d.attrs) != (.Enumerable in cur.attrs) { return false }
	if .Accessor in cur.attrs {
		if d.value != EMPTY || .Writable in d.mask { return false }
		a := as_accessor(cur.value)
		return (d.get == EMPTY || d.get == a.get) && (d.set == EMPTY || d.set == a.set)
	}
	if is_accessor_desc(d) { return false }
	if .Writable in cur.attrs { return true }
	if .Writable in d.mask & d.attrs { return false }
	return d.value == EMPTY || same_value(vm, d.value, cur.value)
}

define_own :: proc "contextless" (vm: ^VM, o: ^Object, key: Key, d: Prop_Desc, throw: bool) -> (done: bool, ok: bool) {
	accessor := is_accessor_desc(d)
	#partial switch o.kind {
	case .Proxy:
		if key_is_private(key) { break }
		done = proxy_define(vm, (^Proxy)(o), key, d) or_return
		return define_finish(vm, key, done, throw)
	case .Typed_Array:
		f, yes := canonical_numeric(vm, key)
		if !yes { break }
		t := (^Typed_Array)(o)
		i, valid := typed_index(t, f)
		done = typed_define_own(vm, t, valid ? i : -1, d) or_return
		return define_finish(vm, key, done, throw)
	case .Module_Namespace:
		done = namespace_define_own(vm, o, key, d) or_return
		return define_finish(vm, key, done, throw)
	case .Array: if key == vm.names.length { return define_length(vm, o, d, throw) }
	case .Function, .Native_Function, .Bound_Function: materialize(vm, o)
	}
	cur := get_own(vm, o, key) or_return
	if !desc_compatible(vm, cur, .Non_Extensible not_in o.flags, d) {
		if !cur.found && throw {
			throw_type(vm, "Cannot define property %s, object is not extensible", key)
			return false, false
		}
		return define_finish(vm, key, false, throw)
	}
	given := d.attrs & d.mask & ATTR_DEFAULT
	if !cur.found {
		v := d.value == EMPTY ? UNDEFINED : d.value
		if accessor {
			given = given - {.Writable} + {.Accessor}
			v = from_cell(new_accessor(vm, d.get, d.set))
		}
		return define_finish(vm, key, own_add(vm, o, key, v, given), throw)
	}
	attrs := cur.attrs - (d.mask & ATTR_DEFAULT) + given
	v := cur.value
	if accessor {
		g, s := d.get, d.set
		if .Accessor in cur.attrs {
			if g == EMPTY { g = as_accessor(cur.value).get }
			if s == EMPTY { s = as_accessor(cur.value).set }
		}
		v = from_cell(new_accessor(vm, g, s))
		attrs = attrs - {.Writable} + {.Accessor}
	} else {
		if .Accessor in cur.attrs && (d.value != EMPTY || .Writable in d.mask) {
			attrs = attrs - {.Accessor}
			v = UNDEFINED
		}
		if d.value != EMPTY { v = d.value }
	}
	if string_index(o, key) || (o.kind == .String_Object && key == vm.names.length) { return true, true }
	if key_is_index(key) { elem_redefine(vm, o, key_index(key), v, attrs, attrs != cur.attrs) } else { slot_redefine(vm, o, key, v, attrs) }
	return true, true
}

@(private = "file")
elem_redefine :: proc "contextless" (vm: ^VM, o: ^Object, i: u32, v: Value, attrs: Prop_Attrs, changed: bool) {
	p, _, _ := elem_find(vm, o, i)
	if changed {
		if !elems_to_sparse(vm, o) { return }
		e := sparse_find(obj_sparse(o), i)
		e.attrs = attrs
		p = &e.value
	}
	if .Accessor not_in attrs { elem_write(vm, o, i, p, v) } else { p^ = v }
	barrier_cell(vm, o)
	if b := arguments_box(o, i); b != nil && (.Accessor in attrs || .Writable not_in attrs) { b^ = nil }
}

@(private = "file")
slot_redefine :: proc "contextless" (vm: ^VM, o: ^Object, key: Key, v: Value, attrs: Prop_Attrs) {
	p, old, _ := slot_find(vm, o, key)
	if attrs == old {
		if .Accessor in attrs { object_changed(vm, o) }
		slot_write(vm, o, p, attrs, v)
		return
	}
	x := v
	if o.kind == .Global {
		if .Accessor not_in old { value_box(p^).value = EMPTY }
		if .Accessor not_in attrs { x = from_cell(new_box(vm, v)) }
	}
	set_shape(vm, o, shape_redefine(vm, obj_shape(vm, o), key, attrs))
	p^ = x
}

@(private = "file")
define_length :: proc "contextless" (vm: ^VM, o: ^Object, d: Prop_Desc, throw: bool) -> (done: bool, ok: bool) {
	key := vm.names.length
	n := elem_hdr(o).len
	if d.value != EMPTY {
		if is_int(d.value) && as_int(d.value) >= 0 {
			n = u32(as_int(d.value))
		} else {
			wrapped := f64(u32(to_int32(vm, d.value) or_return))
			if wrapped != (to_number(vm, d.value) or_return) {
				throw_range(vm, "Invalid array length")
				return false, false
			}
			n = u32(wrapped)
		}
	}
	if d.mask & d.attrs & {.Configurable, .Enumerable} != {} || is_accessor_desc(d) { return define_finish(vm, key, false, throw) }
	fixed := .Fixed_Length in obj_shape(vm, o).sflags
	if fixed && (.Writable in d.mask & d.attrs || n != elem_hdr(o).len) { return define_finish(vm, key, false, throw) }
	done = array_set_length(vm, o, n)
	if .Writable in d.mask && .Writable not_in d.attrs && !fixed {
		set_shape(vm, o, shape_mark_edge(vm, obj_shape(vm, o), KEY_FIX_LENGTH))
		o.flags += {.Slow_Elements}
	}
	return define_finish(vm, key, done, throw)
}

put :: proc "contextless" (vm: ^VM, o: ^Object, key: Key, v: Value, attrs := ATTR_DEFAULT) {
	materialize(vm, o)
	if key_is_index(key) {
		_, old, found := elem_find(vm, o, key_index(key))
		if found { elem_redefine(vm, o, key_index(key), v, attrs, attrs != old) } else { elem_add(vm, o, key_index(key), v, attrs) }
	} else if _, _, found := slot_find(vm, o, key); found {
		slot_redefine(vm, o, key, v, attrs)
	} else {
		own_add(vm, o, key, v, attrs)
	}
}

create_data :: proc "contextless" (vm: ^VM, o: ^Object, key: Key, v: Value) -> bool {
	heap_ok(vm) or_return
	if o.kind == .Array && key_is_index(key) && .Slow_Elements not_in o.flags {
		if i := key_index(key); i < elem_hdr(o).len {
			o.bf[i] = v
			barrier_at(vm, o, &o.bf[i], v)
		} else { elem_add(vm, o, i, v) }
		return true
	}
	if o.kind == .Object && !key_is_index(key) && .Non_Extensible not_in o.flags {
		p, attrs, found := slot_find(vm, o, key)
		if !found {
			slot_add(vm, o, key, v, ATTR_DEFAULT)
			return true
		}
		if attrs == ATTR_DEFAULT {
			p^ = v
			barrier_at(vm, o, p, v)
			return true
		}
	}
	_, ok := define_own(vm, o, key, {mask = ATTR_DEFAULT, attrs = ATTR_DEFAULT, value = v}, true)
	return ok
}

delete_prop :: proc "contextless" (vm: ^VM, o: ^Object, key: Key) -> (deleted: bool, ok: bool) {
	#partial switch o.kind {
	case .Proxy: return proxy_delete(vm, (^Proxy)(o), key)
	case .Module_Namespace: return !namespace_has(vm, o, key), true
	case .Typed_Array:
		if f, yes := canonical_numeric(vm, key); yes {
			_, valid := typed_index((^Typed_Array)(o), f)
			return !valid, true
		}
	case .Array: if key == vm.names.length { return false, true }
	case .String_Object: if key == vm.names.length || string_index(o, key) { return false, true }
	case .Function, .Native_Function, .Bound_Function: materialize(vm, o)
	}
	if key_is_index(key) {
		_, attrs, found := elem_find(vm, o, key_index(key))
		if !found { return true, true }
		if .Configurable not_in attrs { return false, true }
		elem_remove(o, key_index(key))
		return true, true
	}
	p, attrs, found := slot_find(vm, o, key)
	if !found { return true, true }
	if .Configurable not_in attrs { return false, true }
	if is_boxed(o, attrs) { value_box(p^).value = EMPTY }
	d := dictionary_remove(vm, shape_to_dictionary(vm, obj_shape(vm, o)), key)
	p^ = EMPTY
	set_shape(vm, o, d)
	return true, true
}

get_prototype_of :: proc "contextless" (vm: ^VM, o: ^Object) -> (^Object, bool) {
	if o.kind == .Proxy { return proxy_get_prototype_of(vm, (^Proxy)(o)) }
	return obj_proto(vm, o), true
}

set_proto_raw :: proc "contextless" (vm: ^VM, o: ^Object, p: ^Object) {
	object_ready(vm, o)
	set_shape(vm, o, shape_with_proto(vm, obj_shape(vm, o), p))
}

set_prototype_of :: proc "contextless" (vm: ^VM, o: ^Object, p: ^Object) -> (changed: bool, ok: bool) {
	if o.kind == .Proxy { return proxy_set_prototype_of(vm, (^Proxy)(o), p) }
	if obj_proto(vm, o) == p { return true, true }
	if .Non_Extensible in o.flags || o == vm.protos[.Object] || o.kind == .Module_Namespace { return false, true }
	for q := p; q != nil && q.kind != .Proxy; q = obj_proto(vm, q) { if q == o { return false, true } }
	set_proto_raw(vm, o, p)
	return true, true
}

is_extensible :: proc "contextless" (vm: ^VM, o: ^Object) -> (bool, bool) {
	if o.kind == .Proxy { return proxy_is_extensible(vm, (^Proxy)(o)) }
	return .Non_Extensible not_in o.flags, true
}

@(private = "file")
restrict :: proc "contextless" (vm: ^VM, o: ^Object, edge: Key) {
	materialize(vm, o)
	if edge == KEY_FREEZE && o.kind == .Arguments {
		a := (^Arguments)(o)
		for i in 0 ..< a.n_mapped {
			b := arguments_boxes(a)[i]
			if b == nil { continue }
			if p, _, found := elem_find(vm, o, u32(i)); found { p^ = b.value }
			arguments_boxes(a)[i] = nil
		}
	}
	if elem_is_sparse(o) && edge != KEY_PREVENT_EXTENSIONS {
		for &e in sparse_entries(obj_sparse(o))[:obj_sparse(o).cap] {
			e.attrs -= {.Configurable}
			if edge == KEY_FREEZE && .Accessor not_in e.attrs { e.attrs -= {.Writable} }
		}
	}
	set_shape(vm, o, shape_mark_edge(vm, obj_shape(vm, o), edge))
	o.flags += {.Non_Extensible, .Slow_Elements}
}

prevent_extensions :: proc "contextless" (vm: ^VM, o: ^Object) -> (done: bool, ok: bool) {
	if o.kind == .Proxy { return proxy_prevent_extensions(vm, (^Proxy)(o)) }
	if .Non_Extensible in o.flags { return true, true }
	if o.kind == .Typed_Array {
		t := (^Typed_Array)(o)
		if t.tracking || (t.buffer != nil && .Resizable in t.buffer.bflags && .Shared not_in t.buffer.bflags) { return false, true }
	}
	restrict(vm, o, KEY_PREVENT_EXTENSIONS)
	return true, true
}

integrity_known :: #force_inline proc "contextless" (vm: ^VM, o: ^Object, frozen: bool) -> bool {
	return (frozen ? Shape_Flag.Frozen_Elements : Shape_Flag.Sealed_Elements) in obj_shape(vm, o).sflags
}

set_integrity_ordinary :: proc "contextless" (vm: ^VM, o: ^Object, frozen: bool) -> (handled: bool) {
	if o.kind == .Proxy || o.kind == .Typed_Array || o.kind == .Module_Namespace || o.kind == .Global { return false }
	if !integrity_known(vm, o, frozen) { restrict(vm, o, frozen ? KEY_FREEZE : KEY_SEAL) }
	return true
}

own_keys :: proc "contextless" (vm: ^VM, o: ^Object, filter: Keys_Filter) -> (res: ^Object, ok: bool) {
	if o.kind == .Proxy { return proxy_own_keys(vm, (^Proxy)(o), filter) }
	if o.kind == .Module_Namespace { return namespace_own_keys(vm, o, filter), true }
	materialize(vm, o)
	out := new_array(vm, 0, filter == .Symbols || elem_is_sparse(o) ? 0 : obj_shape(vm, o).count + elem_hdr(o).len)
	if filter != .Symbols {
		n := o.kind == .String_Object ? int(as_string((^Wrapper)(o).value).len) : o.kind == .Typed_Array ? (^Typed_Array)(o).len : 0
		for i in 0 ..< n { array_append(vm, out, key_to_value(vm, key_from_i64(vm, i64(i)))) or_return }
		if elem_is_sparse(o) {
			for i in sparse_sorted(vm, obj_sparse(o)) { array_append(vm, out, key_to_value(vm, key_from_index(i))) or_return }
		} else {
			for i in 0 ..< elem_hdr(o).len { if o.bf[i] != EMPTY { array_append(vm, out, key_to_value(vm, key_from_index(i))) or_return } }
		}
		if o.kind == .Array || o.kind == .String_Object { array_append(vm, out, key_to_value(vm, vm.names.length)) or_return }
	}
	s := obj_shape(vm, o)
	if s.count == 0 { return out, true }
	entries := table_entries(s.table)[:s.count]
	symbols := false
	if to := filter != .Symbols && o.kind != .Global ? array_open(vm, out, len(entries)) : nil; to != nil {
		for e in entries {
			if e.key == 0 { continue }
			if key_is_symbol(e.key) { symbols = true; continue }
			to[0] = from_cell(rawptr(uintptr(e.key)))
			to = to[1:]
		}
		array_close_at(vm, out, to)
	} else do for e in entries {
		if e.key == 0 { continue }
		if key_is_symbol(e.key) { symbols = true; continue }
		if filter == .Symbols { continue }
		if o.kind == .Global && .Accessor not_in e.attrs && value_box(slot_ptr(o, int(e.slot))^).value == EMPTY { continue }
		array_append(vm, out, from_cell(rawptr(uintptr(e.key)))) or_return
	}
	if symbols && filter != .Strings {
		for e in entries { if e.key != 0 && key_is_symbol(e.key) && !key_is_private(e.key) { array_append(vm, out, from_cell(rawptr(uintptr(e.key)))) or_return } }
	}
	return out, true
}

key_from_i64 :: proc "contextless" (vm: ^VM, i: i64) -> Key {
	if i >= 0 && i < i64(NO_INDEX) { return key_from_index(u32(i)) }
	return key_from_str(vm, num_to_str(vm, f64(i)))
}

get_index :: #force_inline proc "contextless" (vm: ^VM, v: Value, i: i64) -> (Value, bool) {
	if is_object(v) {
		o := as_object(v)
		if .Slow_Elements not_in o.flags && u64(i) < u64(elem_hdr(o).len) {
			if x := o.bf[i]; x != EMPTY { return x, true }
		}
		if o.kind == .Array { return get_index_absent(vm, v, i) }
	}
	return get(vm, v, key_from_i64(vm, i))
}

get_index_absent :: #force_no_inline proc "contextless" (vm: ^VM, v: Value, i: i64) -> (Value, bool) {
	if !indexed_protos(vm) {
		o := as_object(v)
		elems_settle(vm, o)
		if .Slow_Elements not_in o.flags && u64(i) < u64(max(u32)) { return u64(i) < u64(elem_hdr(o).len) && o.bf[i] != EMPTY ? o.bf[i] : UNDEFINED, true }
	}
	return get(vm, v, key_from_i64(vm, i))
}

set_index :: proc "contextless" (vm: ^VM, v: Value, i: i64, x: Value) -> bool {
	if is_object(v) {
		o := as_object(v)
		if .Slow_Elements not_in o.flags && u64(i) < u64(elem_hdr(o).len) && (o.bf[i] != EMPTY || o.kind == .Array && o.flags & {.Non_Extensible, .Is_Proto} == {} && !indexed_protos(vm)) {
			o.bf[i] = x
			barrier(vm, o, x)
			return true
		}
	}
	heap_ok(vm) or_return
	return set(vm, v, key_from_i64(vm, i), x)
}

length_of :: proc "contextless" (vm: ^VM, o: ^Object) -> (n: i64, ok: bool) {
	if o.kind == .Array { return i64(elem_hdr(o).len), true }
	v := arguments_untouched(vm, o) ? slot_ptr(o, ARGS_LENGTH)^ : get_from(vm, o, vm.names.length, from_cell(o)) or_return
	return to_length(vm, v)
}

set_length :: proc "contextless" (vm: ^VM, o: ^Object, n: i64) -> bool {
	if o.kind == .Array && n >= 0 && n <= i64(max(u32)) && .Fixed_Length not_in obj_shape(vm, o).sflags && array_set_length(vm, o, u32(n)) { return true }
	return set(vm, from_cell(o), vm.names.length, from_i64(n))
}

private_add :: #force_inline proc "contextless" (vm: ^VM, o: ^Object, name: Key, v: Value, attrs: Prop_Attrs) {
	object_ready(vm, o)
	slot_add(vm, o, name, v, attrs)
}
