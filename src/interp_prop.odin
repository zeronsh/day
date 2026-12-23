package day

import "base:intrinsics"

MEGA_BITS :: 10
MEGA_ENTRIES :: 1 << MEGA_BITS
OWN_EPOCH :: max(u32)
PRIVATE_ADD_EPOCH :: OWN_EPOCH - 1
EPOCH_SPENT :: PRIVATE_ADD_EPOCH - 1
EPOCH_RENEW :: 1 << 31
Mega_Entry :: struct { tag: u64, where_: i64, epoch, getter: u32 }

@(rodata) undefined_slot := UNDEFINED

Header :: distinct u64
header :: #force_inline proc "contextless" (c: rawptr) -> Header { return (^Header)(c)^ }
header_shape :: #force_inline proc "contextless" (h: Header) -> u32 { return u32(h) }
set_header_shape :: #force_inline proc "contextless" (c: ^Cell, h: Header, shape: u64) { (^Header)(c)^ = h &~ 0xffff_ffff | Header(shape) }
header_is :: #force_inline proc "contextless" (h: Header, kind: Kind) -> bool { return u32(h >> 32) & 0x3ff == u32(kind) }
HEADER_BLACK :: Header(GC_BLACK) << 48
HEADER_WATCHED :: Header(1) << (40 + uint(Flag.Proto_Cached)) | HEADER_BLACK
HEADER_SEALED :: Header(1) << (40 + uint(Flag.Non_Extensible)) | Header(1) << (40 + uint(Flag.Is_Proto))
#assert(uint(Flag.Slow_Elements) == 0 && uint(Flag.Class_Ctor) == 1 && uint(Flag.Proto_Cached) == 7)

slot_offset :: #force_inline proc "contextless" (o: ^Object, slot: int) -> int {
	cap := int(o.aux)
	return slot < cap ? 16 + 8 * slot : -(16 + 8 * (slot - cap))
}

at_offset :: #force_inline proc "contextless" (o: ^Object, offset: int) -> ^Value {
	if offset >= 0 { return (^Value)(uintptr(o) + uintptr(offset)) }
	return (^Value)(uintptr(o.bf) + uintptr(offset))
}

mega_tag :: #force_inline proc "contextless" (shape: u32, key: Key) -> u64 { return u64(shape) << 32 | u64(u32(u64(key) >> 4)) }
mega_index :: #force_inline proc "contextless" (tag: u64) -> uint { return uint(word_hash(tag) >> (32 - MEGA_BITS)) }
mega_entry :: #force_inline proc "contextless" (table: [^]Mega_Entry, tag: u64) -> ^Mega_Entry {
	return &table[mega_index(tag)]
}
mega_neighbor :: #force_inline proc "contextless" (table: [^]Mega_Entry, tag: u64) -> ^Mega_Entry {
	return &table[mega_index(tag) ~ 1]
}
mega_recall :: #force_inline proc "contextless" (table: [^]Mega_Entry, tag: u64) -> bool {
	from := mega_neighbor(table, tag)
	if from.tag != tag { return false }
	e := mega_entry(table, tag)
	from^, e^ = e^, from^
	return true
}

get_prop_inline :: proc "contextless" ($COPY: int) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
		v := r[at_b(i, pc)]
		when COPY == HELD {
			if intrinsics.expect(v != prev, false) { return #must_tail get_prop_inline(0)(i, pc, r, d, vm, k, t, m, acc, prev) }
			v = prev
		}
		if intrinsics.expect(u64(v) & m != 0, false) { return #must_tail op_get_prop_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
		ic := u64(pc[0])
		if intrinsics.expect(as_cell(v).shape != u32(ic), false) { return #must_tail op_get_prop_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
		w := (^Value)(uintptr(v) + uintptr(ic >> 32))^
		r[ins_a(i)] = w
		return #must_tail next(i, pc[2:], r, d, vm, k, t, m, acc, w)
	}
}

op_get_prop_ool :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	v := r[at_b(i, pc)]
	if intrinsics.expect(u64(v) & m != 0, false) { return #must_tail op_get_prop_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	ic := u64(pc[0])
	if intrinsics.expect(as_cell(v).shape != u32(ic), false) { return #must_tail op_get_prop_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	w := (^Value)(uintptr(as_object(v).bf) + uintptr(i64(ic) >> 32))^
	r[ins_a(i)] = w
	return #must_tail next(i, pc[2:], r, d, vm, k, t, m, acc, w)
}

op_get_prop_proto :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	v := r[at_b(i, pc)]
	if intrinsics.expect(u64(v) & m != 0, false) { return #must_tail op_get_prop_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	ic := u64(pc[0])
	if intrinsics.expect(as_cell(v).shape != u32(ic) || vm.proto_epoch != u32(ic >> 32), false) { return #must_tail op_get_prop_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	w := (^Value)(uintptr(pc[1]))^
	r[ins_a(i)] = w
	return #must_tail next(i, pc[2:], r, d, vm, k, t, m, acc, w)
}

op_get_prop_prim :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	v := r[at_b(i, pc)]
	ic := u64(pc[0])
	if intrinsics.expect(vm.proto_epoch != u32(ic >> 32), false) { return #must_tail op_get_prop_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	if u32(ic) == u32(Kind.Number) {
		if u64(v) & t == 0 { return #must_tail op_get_prop_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	} else {
		if u64(v) & m != 0 || u32(as_cell(v).kind) != u32(ic) { return #must_tail op_get_prop_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	}
	w := (^Value)(uintptr(pc[1]))^
	r[ins_a(i)] = w
	return #must_tail next(i, pc[2:], r, d, vm, k, t, m, acc, w)
}

op_get_prop_poly :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	v := r[at_b(i, pc)]
	if intrinsics.expect(u64(v) & m != 0, false) { return #must_tail op_get_prop_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	shape := as_cell(v).shape
	ic := u64(pc[0])
	if shape != u32(ic) {
		ic = u64(pc[1])
		if intrinsics.expect(shape != u32(ic), false) { return #must_tail op_get_prop_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	}
	w := at_offset(as_object(v), int(i64(ic) >> 32))^
	r[ins_a(i)] = w
	return #must_tail next(i, pc[2:], r, d, vm, k, t, m, acc, w)
}

mega_get :: #force_inline proc "contextless" (vm: ^VM, v: Value, key: Key, m: u64) -> ^Value {
	if intrinsics.expect(u64(v) & m != 0, false) { return nil }
	tag := mega_tag(as_cell(v).shape, key)
	e := mega_entry(vm.interp.gets, tag)
	if intrinsics.expect(e.tag != tag, false) { return nil }
	if e.epoch == OWN_EPOCH { return at_offset(as_object(v), int(e.where_)) }
	if intrinsics.expect(e.epoch != vm.proto_epoch, false) { return nil }
	return (^Value)(uintptr(e.where_))
}

receiver_id :: #force_inline proc "contextless" (v: Value) -> u32 {
	if is_number(v) { return u32(Kind.Number) }
	if is_cell(v) { return cell_kind(v) >= .Object ? as_cell(v).shape : u32(cell_kind(v)) }
	return is_bool(v) ? u32(Kind.Boolean) : 0
}

mega_find :: proc "contextless" (vm: ^VM, v: Value, key: Key) -> ^Value {
	tag := mega_tag(receiver_id(v), key)
	e := mega_entry(vm.interp.gets, tag)
	if e.tag != tag { e = mega_neighbor(vm.interp.gets, tag) }
	if e.tag != tag { return nil }
	if e.epoch == OWN_EPOCH { return at_offset(as_object(v), int(e.where_)) }
	return e.epoch == vm.proto_epoch ? (^Value)(uintptr(e.where_)) : nil
}

mega_store :: proc "contextless" (vm: ^VM, o: ^Object, key: Key, v: Value) -> bool {
	h := header(o)
	tag := mega_tag(header_shape(h), key)
	e := mega_entry(vm.interp.sets, tag)
	if e.tag != tag { e = mega_neighbor(vm.interp.sets, tag) }
	if e.tag != tag { return false }
	if e.epoch == OWN_EPOCH {
		at_offset(o, int(e.where_))^ = v
		barrier_at(vm, o, at_offset(o, int(e.where_)), v)
		return true
	}
	if e.epoch != vm.proto_epoch || h & HEADER_WATCHED != 0 { return false }
	at_offset(o, int(i32(e.where_)))^ = v
	set_header_shape(o, h, u64(e.where_) >> 32)
	return true
}

mega_getter :: #force_inline proc "contextless" (vm: ^VM, v: Value, e: ^Mega_Entry, r: [^]Value) -> ^Function {
	if e.epoch != 0 || e.getter != vm.proto_epoch { return nil }
	get := accessor_at(as_object(v), u64(e.where_)).get
	if !is_kind(get, .Function) || (^Function)(uintptr(get)).code.nparams != 0 || uintptr(r[frame_code(r).nregs:]) > uintptr(shared_load(&vm.stack_limit)) { return nil }
	return (^Function)(uintptr(get))
}

op_enter_getter :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	fn := (^Function)(uintptr(k))
	callee_k := fn.code.k
	f := resume_frame(r, i & 0xffff_0000, pc, from_cell(fn), callee_k)
	f[0] = r[ins_b(i)]
	vm.argc = 0
	return #must_tail next(i, fn.code.start, f, d, vm, callee_k, t, m, acc, prev)
}

op_get_prop_mega_miss :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	v, key := r[ins_b(i)], Key(k[ins_c(i)])
	id := receiver_id(v)
	tag := mega_tag(id, key)
	e := mega_entry(vm.interp.gets, tag)
	if e.tag == tag || mega_recall(vm.interp.gets, tag) {
		if e.epoch == OWN_EPOCH {
			r[ins_a(i)] = at_offset(as_object(v), int(e.where_))^
			return #must_tail next(i, pc[2:], r, d, vm, k, t, m, acc, prev)
		}
		if e.epoch == vm.proto_epoch {
			r[ins_a(i)] = (^Value)(uintptr(e.where_))^
			return #must_tail next(i, pc[2:], r, d, vm, k, t, m, acc, prev)
		}
		if fn := mega_getter(vm, v, e, r); fn != nil { return #must_tail op_enter_getter(i, pc[2:], r, d, vm, ([^]Value)(fn), t, m, acc, prev) }
	}
	if key == vm.names.length && u64(v) & m == 0 {
		kind := as_cell(v).kind
		if kind == .Array || kind == .String {
			n := kind == .Array ? elem_hdr(as_object(v)).len : as_string(v).len
			r[ins_a(i)] = i32(n) < 0 ? box_num(f64(n), t) : Value(t | u64(n))
			return #must_tail next(i, pc[2:], r, d, vm, k, t, m, acc, prev)
		}
	}
	return #must_tail op_get_prop_slow(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_get_prop_mega :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	p := mega_get(vm, r[at_b(i, pc)], Key(k[at_c(i, pc)]), m)
	if intrinsics.expect(p == nil, false) { return #must_tail op_get_prop_mega_miss(i, pc, r, d, vm, k, t, m, acc, prev) }
	r[ins_a(i)] = p^
	return #must_tail next(i, pc[2:], r, d, vm, k, t, m, acc, prev)
}

op_get_length :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	v := r[at_b(i, pc)]
	if intrinsics.expect(u64(v) & m != 0, false) { return #must_tail op_get_prop_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	kind := as_cell(v).kind
	n: u32
	if kind == .Array {
		n = elem_hdr(as_object(v)).len
	} else if kind == .String {
		n = as_string(v).len
	} else {
		return #must_tail op_get_prop_slow(i, pc, r, d, vm, k, t, m, acc, prev)
	}
	if intrinsics.expect(i32(n) < 0, false) {
		r[ins_a(i)] = box_num(f64(n), t)
	} else {
		r[ins_a(i)] = Value(t | u64(n))
	}
	return #must_tail next(i, pc[2:], r, d, vm, k, t, m, acc, prev)
}

op_get_prop_slow :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	sync(vm, pc, r)
	v, ok := get_and_cache(vm, i, pc, r[ins_b(i)], Key(k[ins_c(i)]))
	if !ok { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	r[ins_a(i)] = v
	return #must_tail next(i, pc[2:], r, d, vm, k, t, m, 0, EMPTY)
}

op_set_prop_inline :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	v := r[at_a(i, pc)]
	if intrinsics.expect(u64(v) & m != 0, false) { return #must_tail op_set_prop_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	h := header(as_cell(v))
	ic := u64(pc[0])
	if intrinsics.expect(header_shape(h) != u32(ic), false) { return #must_tail op_set_prop_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	(^Value)(uintptr(v) + uintptr(ic >> 32))^ = r[at_b(i, pc)]
	if intrinsics.expect(h & HEADER_BLACK != 0, false) { return #must_tail op_barrier(Ins(v), pc[2:], r, d, vm, k, t, m, acc, prev) }
	return #must_tail next(i, pc[2:], r, d, vm, k, t, m, acc, prev)
}

op_set_prop_ool :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	v := r[at_a(i, pc)]
	if intrinsics.expect(u64(v) & m != 0, false) { return #must_tail op_set_prop_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	h := header(as_cell(v))
	ic := u64(pc[0])
	if intrinsics.expect(header_shape(h) != u32(ic), false) { return #must_tail op_set_prop_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	(^Value)(uintptr(as_object(v).bf) + uintptr(i64(ic) >> 32))^ = r[at_b(i, pc)]
	if intrinsics.expect(h & HEADER_BLACK != 0, false) { return #must_tail op_barrier(Ins(v), pc[2:], r, d, vm, k, t, m, acc, prev) }
	return #must_tail next(i, pc[2:], r, d, vm, k, t, m, acc, prev)
}

op_set_prop_add :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	v := r[at_a(i, pc)]
	if intrinsics.expect(u64(v) & m != 0, false) { return #must_tail op_set_prop_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	h := header(as_cell(v))
	ic, ic2 := u64(pc[0]), u64(pc[1])
	if intrinsics.expect(header_shape(h) != u32(ic) || vm.proto_epoch != u32(ic2 >> 32) || h & HEADER_WATCHED != 0, false) { return #must_tail op_set_prop_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	at_offset(as_object(v), int(i32(u32(ic2))))^ = r[at_b(i, pc)]
	set_header_shape(as_cell(v), h, ic >> 32)
	return #must_tail next(i, pc[2:], r, d, vm, k, t, m, acc, prev)
}

op_set_prop_poly :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	v := r[at_a(i, pc)]
	if intrinsics.expect(u64(v) & m != 0, false) { return #must_tail op_set_prop_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	h := header(as_cell(v))
	tag := mega_tag(header_shape(h), Key(k[at_c(i, pc)]))
	e := mega_entry(vm.interp.sets, tag)
	if intrinsics.expect(e.tag != tag, false) { return #must_tail op_set_prop_poly_miss(i, pc, r, d, vm, k, t, m, acc, prev) }
	if e.epoch != OWN_EPOCH {
		if intrinsics.expect(e.epoch != vm.proto_epoch || h & HEADER_WATCHED != 0, false) { return #must_tail op_set_prop_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
		at_offset(as_object(v), int(i32(e.where_)))^ = r[at_b(i, pc)]
		set_header_shape(as_cell(v), h, u64(e.where_) >> 32)
		return #must_tail next(i, pc[2:], r, d, vm, k, t, m, acc, prev)
	}
	at_offset(as_object(v), int(e.where_))^ = r[at_b(i, pc)]
	if intrinsics.expect(h & HEADER_BLACK != 0, false) { return #must_tail op_barrier(Ins(v), pc[2:], r, d, vm, k, t, m, acc, prev) }
	return #must_tail next(i, pc[2:], r, d, vm, k, t, m, acc, prev)
}

op_set_prop_poly_miss :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	if mega_recall(vm.interp.sets, mega_tag(as_cell(r[ins_a(i)]).shape, Key(k[ins_c(i)]))) { return #must_tail op_set_prop_poly(i, pc, r, d, vm, k, t, m, acc, prev) }
	return #must_tail op_set_prop_slow(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_set_prop_slow :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	sync(vm, pc, r)
	if !set_and_cache(vm, i, pc, r[ins_a(i)], Key(k[ins_c(i)]), r[ins_b(i)]) { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	if heap_spent(vm) { return #must_tail op_heap_exhausted(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	return #must_tail next(i, pc[2:], r, d, vm, k, t, m, 0, EMPTY)
}

op_def_field :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	sync(vm, pc, r)
	pc[-1] |= SET_DEFINES
	if !set_and_cache(vm, pc[-1], pc, r[ins_a(i)], Key(k[ins_c(i)]), r[ins_b(i)]) { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	if heap_spent(vm) { return #must_tail op_heap_exhausted(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	return #must_tail next(i, pc[2:], r, d, vm, k, t, m, 0, EMPTY)
}

ELEM_KEEPS_KEY :: 4
ELEM_KEPT_KEY :: 2
SET_STRICT :: Ins(1) << 8
SET_DEFINES :: Ins(0x80) << 8

is_quick_array :: #force_inline proc "contextless" (o: ^Object) -> bool { return ([^]u32)(o)[1] & 0x3ff == u32(Kind.Array) }

get_elem :: proc "contextless" ($COPY: int) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
		v, x := r[at_b(i, pc)], r[at_c(i, pc)]
		if u64(v) & m != 0 { return #must_tail op_get_elem_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
		o := as_object(v)
		if !is_quick_array(o) { return #must_tail op_get_elem_other(i, pc, r, d, vm, k, t, m, acc, prev) }
		bf := o.bf
		n := u64(x) - t
		if n >= u64(([^]u32)(bf)[-2]) { return #must_tail op_get_elem_absent(i, pc, r, d, vm, k, t, m, acc, prev) }
		e := bf[n]
		if intrinsics.expect(e == EMPTY, false) { return #must_tail op_get_elem_absent(i, pc, r, d, vm, k, t, m, acc, prev) }
		r[ins_a(i)] = e
		return #must_tail next(i, pc, r, d, vm, k, t, m, acc, e)
	}
}

op_get_elem_i :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	v := r[at_b(i, pc)]
	if u64(v) & m != 0 { return #must_tail op_get_elem_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	o := as_object(v)
	if !is_quick_array(o) {
		if o.kind == .Typed_Array { return #must_tail op_get_elem_typed(i, pc, r, d, vm, k, t, m, acc, prev) }
		return #must_tail op_get_elem_slow(i, pc, r, d, vm, k, t, m, acc, prev)
	}
	bf := o.bf
	n := u32(at_c(i, pc))
	if n >= ([^]u32)(bf)[-2] { return #must_tail op_get_elem_absent(i, pc, r, d, vm, k, t, m, acc, prev) }
	e := bf[n]
	if intrinsics.expect(e == EMPTY, false) { return #must_tail op_get_elem_absent(i, pc, r, d, vm, k, t, m, acc, prev) }
	r[ins_a(i)] = e
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, e)
}

op_get_elem_absent :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	if ins_op(i) != .GetElemI && u64(r[ins_c(i)]) < t { return #must_tail op_get_elem_other(i, pc, r, d, vm, k, t, m, acc, prev) }
	n := ins_op(i) == .GetElemI ? i32(ins_c(i)) : i32(u32(r[ins_c(i)]))
	if n < 0 || indexed_protos(vm) { return #must_tail op_get_elem_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	r[ins_a(i)] = UNDEFINED
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_get_elem_other :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	v, x := r[at_b(i, pc)], r[at_c(i, pc)]
	o := as_object(v)
	if u64(x) >= t {
		n := int(u32(x))
		if o.kind == .Typed_Array { return #must_tail op_get_elem_typed(i, pc, r, d, vm, k, t, m, acc, prev) }
		if o.kind == .String {
			s := (^String)(o)
			f := str_flags(s)
			if n < int(s.len) {
				if f & STR_ROPE == 0 {
					unit := f & (STR_LATIN1 | STR_SLICE) == STR_LATIN1 ? u16(str_bytes(s)[n]) : str_at(vm, s, n)
					if unit < 256 {
						r[ins_a(i)] = from_cell(vm.atoms.chars[unit])
						return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
					}
				}
			} else if elem_hdr(vm.protos[.String])^ == {} { return #must_tail op_get_elem_absent(i, pc, r, d, vm, k, t, m, acc, prev) }
		} else if o.kind >= .Object && .Slow_Elements not_in o.flags {
			if u32(n) < elem_hdr(o).len {
				e := o.bf[n]
				if e != EMPTY {
					r[ins_a(i)] = e
					return #must_tail next(i, pc, r, d, vm, k, t, m, acc, e)
				}
			}
			if (o.kind == .Object || o.kind == .Arguments) && elem_hdr(o).cap & SPARSE_CAP == 0 { return #must_tail op_get_elem_absent(i, pc, r, d, vm, k, t, m, acc, prev) }
		}
		return #must_tail op_get_elem_slow(i, pc, r, d, vm, k, t, m, acc, prev)
	}
	if u64(x) & m == 0 && o.kind >= .Object {
		c := as_cell(x)
		if c.kind == .Symbol || (c.kind == .String && str_flags((^String)(c)) & STR_ATOM != 0) {
			p := mega_get(vm, v, Key(x), m)
			if p != nil {
				r[ins_a(i)] = p^
				return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
			}
			tag := mega_tag(o.shape, Key(x))
			e := mega_entry(vm.interp.gets, tag)
			if e.tag != tag {
				e = mega_neighbor(vm.interp.gets, tag)
				if e.tag == tag && e.epoch == OWN_EPOCH {
					r[ins_a(i)] = at_offset(o, int(e.where_))^
					return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
				}
			}
			if e.tag == tag { if fn := mega_getter(vm, v, e, r); fn != nil { return #must_tail op_enter_getter(i, pc, r, d, vm, ([^]Value)(fn), t, m, acc, prev) } }
		}
	}
	return #must_tail op_get_elem_slow(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_get_elem_slow :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	sync(vm, pc, r)
	x := ins_op(i) == .GetElemI ? from_int(i32(ins_c(i))) : r[ins_c(i)]
	if ins_x(i) & ELEM_KEEPS_KEY != 0 && is_object(x) && !is_nullish(r[ins_b(i)]) {
		key, converted := to_key(vm, x)
		if !converted { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
		x = key_to_property_value(vm, key)
		r[ins_a(i) + 1] = x
	}
	v, ok := get_elem_generic(vm, r[ins_b(i)], x)
	if !ok { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	r[ins_a(i)] = v
	return #must_tail next(i, pc, r, d, vm, k, t, m, 0, EMPTY)
}

set_elem :: proc "contextless" ($IMMEDIATE: bool) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
		v := r[at_a(i, pc)]
		if u64(v) & m != 0 { return #must_tail op_set_elem_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
		o := as_object(v)
		h := ([^]u32)(o)[1]
		when IMMEDIATE {
			n := u32(at_b(i, pc))
			if h & 0x3ff != u32(Kind.Array) {
				if o.kind == .Typed_Array { return #must_tail op_set_elem_typed(i, pc, r, d, vm, k, t, m, acc, prev) }
				return #must_tail op_set_elem_slow(i, pc, r, d, vm, k, t, m, acc, prev)
			}
		} else {
			x := r[at_b(i, pc)]
			n := u32(x)
			if h & 0x3ff != u32(Kind.Array) || u64(x) < t { return #must_tail op_set_elem_other(i, pc, r, d, vm, k, t, m, acc, prev) }
		}
		bf := o.bf
		if intrinsics.expect(n >= ([^]u32)(bf)[-2], false) { return #must_tail op_set_elem_append(i, pc, r, d, vm, k, t, m, acc, prev) }
		if intrinsics.expect(bf[n] == EMPTY, false) { return #must_tail op_set_elem_append(i, pc, r, d, vm, k, t, m, acc, prev) }
		bf[n] = r[at_c(i, pc)]
		if intrinsics.expect(h & (u32(GC_BLACK) << 16) != 0, false) { return #must_tail op_barrier_at(Ins(v), pc, r, d, vm, bf[n:], t, m, acc, prev) }
		return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
	}
}

op_set_elem_append :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	o := as_object(r[ins_a(i)])
	n := ins_op(i) == .SetElemI ? u32(ins_b(i)) : u32(r[ins_b(i)])
	h := elem_hdr(o)
	if n > h.len || n >= h.cap || o.flags & {.Non_Extensible, .Is_Proto} != {} || indexed_protos(vm) { return #must_tail op_set_elem_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	o.bf[n] = r[ins_c(i)]
	h.len = max(h.len, n + 1)
	if intrinsics.expect(o.gc & GC_BLACK != 0, false) { return #must_tail op_barrier_at(Ins(uintptr(o)), pc, r, d, vm, o.bf[n:], t, m, acc, prev) }
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_set_elem_other :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	o := as_object(r[ins_a(i)])
	x, v := r[at_b(i, pc)], r[at_c(i, pc)]
	if u64(x) >= t && o.kind == .Typed_Array {
		return #must_tail op_set_elem_typed(i, pc, r, d, vm, k, t, m, acc, prev)
	} else if u64(x) >= t && o.kind >= .Object && .Slow_Elements not_in o.flags {
		n := u32(x)
		if n < elem_hdr(o).len && o.bf[n] != EMPTY {
			o.bf[n] = v
			if intrinsics.expect(o.gc & GC_BLACK != 0, false) { return #must_tail op_barrier_at(Ins(uintptr(o)), pc, r, d, vm, o.bf[n:], t, m, acc, prev) }
			return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
		}
	} else if u64(x) & m == 0 && o.kind >= .Object {
		c := as_cell(x)
		if c.kind == .Symbol || (c.kind == .String && str_flags((^String)(c)) & STR_ATOM != 0) {
			if mega_store(vm, o, Key(x), v) { return #must_tail next(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
		}
	}
	return #must_tail op_set_elem_slow(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_set_elem_slow :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	sync(vm, pc, r)
	x := ins_op(i) == .SetElemI ? from_int(i32(ins_b(i))) : r[ins_b(i)]
	if ins_x(i) & ELEM_KEPT_KEY != 0 && is_object(x) { x = r[ins_c(i) + 1] }
	if !set_elem_generic(vm, r[ins_a(i)], x, r[ins_c(i)], ins_x(i) & 1 != 0) { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	if heap_spent(vm) { return #must_tail op_heap_exhausted(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	return #must_tail next(i, pc, r, d, vm, k, t, m, 0, EMPTY)
}

op_get_global :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	sync(vm, pc, r)
	v, ok := get_global(vm, i, pc, Key(k[u64(i) >> 32]))
	if !ok { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	r[ins_a(i)] = v
	return #must_tail next(i, pc[1:], r, d, vm, k, t, m, 0, EMPTY)
}

op_set_global :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	sync(vm, pc, r)
	if !set_global(vm, i, pc, Key(k[u64(i) >> 32]), r[ins_a(i)]) { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	return #must_tail next(i, pc[1:], r, d, vm, k, t, m, 0, EMPTY)
}
