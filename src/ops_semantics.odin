package day

import "base:intrinsics"

@(private = "file")
fail :: #force_inline proc "contextless" (_: Value, _: bool) -> bool { return false }

@(private = "file")
word_offset :: #force_inline proc "contextless" (o: ^Object, slot: int) -> i32 {
	cap := int(o.aux)
	return i32(slot < cap ? 2 + slot : -2 - (slot - cap))
}

op_typeof :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	r[ins_a(i)] = from_cell(#force_inline type_of(vm, r[ins_b(i)]))
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc)
}

op_switch :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	v := r[ins_a(i)]
	table := (^Jump_Table)(uintptr(k[u64(i) >> 32]))
	x := i32(u32(v))
	if u64(v) < t {
		if u64(v) & t == 0 {
			if ins_x(i) == 0 || u64(v) & m != 0 || as_cell(v).kind != .String { return #must_tail next(i, pc, r, d, vm, k, t, m, acc) }
			if intrinsics.expect(str_flags(as_string(v)) & STR_HASHED == 0, false) { return #must_tail op_switch_hash(i, pc, r, d, vm, k, t, m, acc) }
			return #must_tail next(i, pc[table.off[as_string(v).shape & u32(table.n - 1)]:], r, d, vm, k, t, m, acc)
		}
		f := transmute(f64)(u64(v) + t)
		x = i32(f)
		if f64(x) != f { return #must_tail next(i, pc, r, d, vm, k, t, m, acc) }
	}
	at := u32(x) - u32(table.lo)
	if at >= u32(table.n) { return #must_tail next(i, pc, r, d, vm, k, t, m, acc) }
	return #must_tail next(i, pc[table.off[at]:], r, d, vm, k, t, m, acc)
}

@(private = "file")
op_switch_hash :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	sync(vm, pc, r)
	str_hash(vm, as_string(r[ins_a(i)]))
	return #must_tail op_switch(i, pc, r, d, vm, k, t, m, 0)
}

VERDICT_ENTRIES :: 512
Verdict_Entry :: struct { proto: u64, shape, epoch: u32 }

verdict_entry :: #force_inline proc "contextless" (vm: ^VM, shape: u32, proto: Value) -> ^Verdict_Entry {
	p := u32(u64(proto) >> 4)
	return &vm_region(vm).verdicts[(shape ~ p ~ p >> 9) & (VERDICT_ENTRIES - 1)]
}

op_instance_of :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	v, c := r[ins_b(i)], r[ins_c(i)]
	if u64(c) & m != 0 { return #must_tail op_instance_of_cold(i, pc, r, d, vm, k, t, m, acc) }
	ic, epoch := u64(pc[0]), vm.proto_epoch
	if intrinsics.expect(as_cell(c).shape != u32(ic) || u32(pc[1]) != epoch, false) { return #must_tail op_instance_of_site(i, pc, r, d, vm, k, t, m, acc) }
	if u64(v) & m != 0 || as_cell(v).kind < .Object {
		r[ins_a(i)] = FALSE
		return #must_tail next(i, pc[2:], r, d, vm, k, t, m, acc)
	}
	shape := as_cell(v).shape
	proto := at_offset(as_object(c), int(i64(ic) >> 32))^
	e := verdict_entry(vm, shape, proto)
	if intrinsics.expect(e.shape != shape || e.epoch != epoch || e.proto &~ 1 != u64(proto), false) { return #must_tail op_instance_of_walk(i, pc, r, d, vm, k, t, m, acc) }
	r[ins_a(i)] = Value(6 | e.proto & 1)
	return #must_tail next(i, pc[2:], r, d, vm, k, t, m, acc)
}

CONSTRUCTOR :: 8

@(private = "file")
op_instance_of_site :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	shape := as_cell(r[ins_c(i)]).shape
	e := verdict_entry(vm, shape, EMPTY)
	if e.shape != shape || e.epoch != vm.proto_epoch || e.proto & 15 != CONSTRUCTOR { return #must_tail op_instance_of_cold(i, pc, r, d, vm, k, t, m, acc) }
	pc[0] = Ins(u64(shape) | e.proto >> 32 << 32)
	pc[1] = Ins(e.epoch)
	return #must_tail op_instance_of(i, pc, r, d, vm, k, t, m, acc)
}

@(private = "file")
op_instance_of_walk :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	v := as_object(r[ins_b(i)])
	proto := at_offset(as_object(r[ins_c(i)]), int(i64(pc[0]) >> 32))^
	if !is_object(proto) || v.kind == .Proxy { return #must_tail op_instance_of_cold(i, pc, r, d, vm, k, t, m, acc) }
	found := false
	for o := obj_proto(vm, v); o != nil && !found; o = obj_proto(vm, o) {
		if o.kind == .Proxy { return #must_tail op_instance_of_cold(i, pc, r, d, vm, k, t, m, acc) }
		mark_proto_cached(vm, o)
		found = o == as_object(proto)
	}
	obj_shape(vm, v).sflags += {.Cached}
	cache_store(vm, verdict_entry(vm, v.shape, proto), Verdict_Entry{u64(proto) | u64(found), v.shape, cache_epoch(vm)})
	r[ins_a(i)] = from_bool(found)
	return #must_tail next(i, pc[2:], r, d, vm, k, t, m, acc)
}

@(private = "file")
op_instance_of_cold :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	sync(vm, pc, r)
	c := r[ins_c(i)]
	yes, ok := instance_of(vm, r[ins_b(i)], c)
	if !ok { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0) }
	r[ins_a(i)] = from_bool(yes)
	instance_of_learn(vm, c, pc)
	return #must_tail next(i, pc[2:], r, d, vm, k, t, m, 0)
}

@(private = "file")
instance_of_learn :: proc "contextless" (vm: ^VM, c: Value, pc: [^]Ins) {
	if !is_kind(c, .Function) && !is_kind(c, .Native_Function) { return }
	own := locate(vm, c, vm.names.prototype)
	if own.found != .Own { return }
	method := locate(vm, c, vm.names.Symbol_hasInstance)
	if method.found != .Proto || !is_kind(method.slot^, .Native_Function) { return }
	if (^Native_Function)(uintptr(method.slot^)).call != function_proto_has_instance { return }
	shape, offset := as_cell(c).shape, u64(u32(i32(own.offset))) << 32
	pc[0] = Ins(u64(shape) | offset)
	pc[1] = Ins(cache_epoch(vm))
	cache_store(vm, verdict_entry(vm, shape, EMPTY), Verdict_Entry{offset | CONSTRUCTOR, shape, cache_epoch(vm)})
}

in_op :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	o := r[ins_c(i)]
	if !is_object(o) { return fail(throw_type(vm, "Cannot use 'in' operator to search for '%s' in %s", is_string(r[ins_b(i)]) ? Msg_Arg(as_string(r[ins_b(i)])) : Msg_Arg(r[ins_b(i)]), o)) }
	key := to_key(vm, r[ins_b(i)]) or_return
	yes := has_prop(vm, as_object(o), key) or_return
	r[ins_a(i)] = from_bool(yes)
	return true
}

STRICT :: u8(1)

@(private = "file")
delete_from :: #force_inline proc "contextless" (vm: ^VM, o: ^Object, key: Key, strict: bool) -> (res: Value, ok: bool) {
	deleted := delete_prop(vm, o, key) or_return
	if !deleted && strict { return throw_type(vm, "Cannot delete property '%s' of %s", key, o) }
	return from_bool(deleted), true
}

del_prop :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	key := to_key(vm, k[ins_c(i)]) or_return
	o := to_object(vm, r[ins_b(i)]) or_return
	r[ins_a(i)] = delete_from(vm, o, key, ins_x(i) & STRICT != 0) or_return
	return true
}

del_elem :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	o := to_object(vm, r[ins_b(i)]) or_return
	key := to_key(vm, r[ins_c(i)]) or_return
	r[ins_a(i)] = delete_from(vm, o, key, ins_x(i) & STRICT != 0) or_return
	return true
}

del_global :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	key := to_key(vm, k[ins_bc(i)]) or_return
	if box, _ := global_lexical(vm, key); box != nil {
		r[ins_a(i)] = FALSE
		return true
	}
	r[ins_a(i)] = delete_from(vm, vm.global, key, false) or_return
	return true
}

@(private = "file")
super_base :: proc "contextless" (vm: ^VM, r: [^]Value) -> (base: ^Object, ok: bool) {
	home := frame_callee(r).home
	if home == nil {
		throw_syntax(vm, "'super' keyword unexpected here")
		return nil, false
	}
	return get_prototype_of(vm, home)
}

@(private = "file")
fixed_base :: #force_inline proc "contextless" (v: Value) -> ^Object { return is_object(v) ? as_object(v) : nil }

BAD_CODE :: "Invalid compiled code"

@(private = "file")
expect_object :: #force_no_inline proc "contextless" (vm: ^VM, v: Value, callable := false) -> (o: ^Object, ok: bool) {
	if callable ? is_kind(v, .Function) : is_object(v) { return as_object(v), true }
	throw_type(vm, BAD_CODE)
	return nil, false
}

SUPER_FIXED_BASE :: 2
SUPER_TAKE_BASE :: 4

get_super :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	fixed := ins_x(i) & SUPER_FIXED_BASE != 0
	base := fixed ? fixed_base(r[ins_b(i) + 1]) : super_base(vm, r) or_return
	if ins_x(i) & SUPER_TAKE_BASE != 0 {
		r[ins_a(i)] = Value(uintptr(base))
		return true
	}
	if base == nil { return fail(throw_type(vm, "Cannot read properties of null")) }
	key := to_key(vm, r[ins_b(i)]) or_return
	if fixed { r[ins_b(i)] = key_to_property_value(vm, key) }
	r[ins_a(i)] = get_from(vm, base, key, r[ins_c(i)]) or_return
	return true
}

set_super :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	base := ins_x(i) & SUPER_FIXED_BASE != 0 ? fixed_base(r[ins_a(i) + 1]) : super_base(vm, r) or_return
	if base == nil { return fail(throw_type(vm, "Cannot set properties of null")) }
	key := to_key(vm, r[ins_a(i)]) or_return
	done := set_on(vm, base, key, r[ins_b(i)], r[ins_c(i)]) or_return
	if !done && ins_x(i) & STRICT != 0 { return fail(throw_unwritable(vm, r[ins_c(i)], key)) }
	return true
}

def_elem :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	key := to_key(vm, r[ins_b(i)]) or_return
	return create_data(vm, expect_object(vm, r[ins_a(i)]) or_return, key, r[ins_c(i)])
}

Method_Kind :: enum u8 { Method, Getter, Setter, Field }

@(private = "file")
METHOD_PREFIX := [Method_Kind]string{ .Method = "", .Getter = "get", .Setter = "set", .Field = "" }

set_function_name :: proc "contextless" (vm: ^VM, f: ^Object, key: Key, kind: Method_Kind) {
	name := function_name_string(vm, key, METHOD_PREFIX[kind])
	if f.kind == .Function && .Exotic in f.flags {
		own := (^Function)(f).code.name
		if own != nil && (own == name || str_eq(vm, own, name)) { return }
	}
	fn_materialize(vm, f)
	put(vm, f, vm.names.name, from_cell(name), {.Configurable})
}

def_method :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	o := expect_object(vm, r[ins_a(i)]) or_return
	key := to_key(vm, r[ins_b(i)]) or_return
	v := r[ins_c(i)]
	f := (^Function)(expect_object(vm, v, true) or_return)
	kind := Method_Kind(ins_x(i) >> 1 & 3)
	f.home = o
	barrier(vm, f, from_cell(o))
	set_function_name(vm, f, key, kind)
	attrs: Prop_Attrs = {.Configurable}
	if ins_x(i) & 1 != 0 { attrs += {.Enumerable} }
	desc := Prop_Desc{mask = {.Enumerable, .Configurable}, attrs = attrs, value = EMPTY, get = EMPTY, set = EMPTY}
	switch kind {
	case .Method, .Field:
		desc.value = v
		desc.mask += {.Writable}
		desc.attrs += {.Writable}
	case .Getter: desc.get = v
	case .Setter: desc.set = v
	}
	_, ok = define_own(vm, o, key, desc, true)
	return
}

set_proto :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	p := r[ins_b(i)]
	if p != NULL && !is_object(p) { return true }
	_, ok = set_prototype_of(vm, expect_object(vm, r[ins_a(i)]) or_return, p == NULL ? nil : as_object(p))
	return
}

set_fn_name :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	key := to_key(vm, r[ins_b(i)]) or_return
	set_function_name(vm, expect_object(vm, r[ins_a(i)], true) or_return, key, Method_Kind(ins_x(i)))
	return true
}

set_home :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	f := (^Function)(expect_object(vm, r[ins_a(i)], true) or_return)
	f.home = expect_object(vm, r[ins_b(i)]) or_return
	barrier(vm, f, r[ins_b(i)])
	return true
}

copy_data_properties :: proc "contextless" (vm: ^VM, to: ^Object, source: Value, excluded: []Value) -> (ok: bool) {
	if is_nullish(source) { return true }
	from := to_object(vm, source) or_return
	keys := own_keys(vm, from, .All) or_return
	next_key: for i in 0 ..< int(elem_hdr(keys).len) {
		key := to_key(vm, keys.bf[i]) or_return
		for x in excluded {
			skip := to_key(vm, x) or_return
			if skip == key { continue next_key }
		}
		own := get_own(vm, from, key) or_return
		if !own.found || .Enumerable not_in own.attrs { continue }
		v := own.value
		if .Accessor in own.attrs || from.kind == .Proxy { v = get_from(vm, from, key, from_cell(from)) or_return }
		create_data(vm, to, key, v) or_return
	}
	return true
}

@(private = "file")
is_plain_source :: #force_inline proc "contextless" (v: Value) -> bool {
	return is_kind(v, .Object) && .Slow_Elements not_in as_cell(v).flags
}

@(private = "file")
clone_plain :: proc "contextless" (vm: ^VM, from: ^Object) -> ^Object {
	s := obj_shape(vm, from)
	if s.proto != vm.protos[.Object] || .Non_Extensible in from.flags || elem_hdr(from).len != 0 { return nil }
	if s.count > 0 {
		for e in table_entries(s.table)[:s.count] { if e.attrs != ATTR_DEFAULT || key_is_private(e.key) { return nil } }
	}
	layout := layout_for_copy(vm, from)
	if layout == nil { return nil }
	if bytes := int(s.slots) * size_of(Value); bytes >= HEAP_STEP && !heap_claim(vm, bytes) { return nil }
	o := object_copy_shell(vm, from, size_of(Object) + 8 * int(from.aux), nil)
	if layout != s { set_shape(vm, o, layout) }
	for j in 0 ..< int(from.aux) { obj_inline(o)[j] = obj_inline(from)[j] }
	barrier_cell(vm, o)
	return o
}

EXCLUDED_MAX :: 16

@(private = "file")
copy_plain :: proc "contextless" (vm: ^VM, to, from: ^Object, excluded: []Value, fresh := false) -> (handled: bool, ok: bool) {
	if len(excluded) > EXCLUDED_MAX { return false, true }
	skip: [EXCLUDED_MAX]Key
	for x, j in excluded { skip[j] = to_key(vm, x) or_return }
	object_ready(vm, from)
	s := obj_shape(vm, from)
	entries: []Prop_Entry
	if s.count > 0 { entries = table_entries(s.table)[:s.count] }
	for e in entries { if .Accessor in e.attrs && !key_is_private(e.key) { return false, true } }
	next_element: for j in 0 ..< elem_hdr(from).len {
		if from.bf[j] == EMPTY { continue }
		key := key_from_index(j)
		for x in skip[:len(excluded)] { if x == key { continue next_element } }
		create_data(vm, to, key, from.bf[j]) or_return
	}
	next_entry: for e in entries {
		if e.key == 0 || .Enumerable not_in e.attrs || key_is_private(e.key) { continue }
		for x in skip[:len(excluded)] { if x == e.key { continue next_entry } }
		v := slot_ptr(from, int(e.slot))^
		if fresh {
			slot_add(vm, to, e.key, v, ATTR_DEFAULT)
			continue
		}
		p, attrs, found := slot_find(vm, to, e.key)
		switch {
		case !found: slot_add(vm, to, e.key, v, ATTR_DEFAULT)
		case attrs == ATTR_DEFAULT:
			p^ = v
			barrier(vm, to, v)
		case: create_data(vm, to, e.key, v) or_return
		}
	}
	return true, true
}

copy_props :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	to := expect_object(vm, r[ins_a(i)]) or_return
	if is_plain_source(r[ins_b(i)]) {
		from := as_object(r[ins_b(i)])
		s := obj_shape(vm, to)
		if s.count == 0 && s.proto == vm.protos[.Object] && elem_hdr(to).len == 0 && .Slow_Elements not_in to.flags {
			if o := clone_plain(vm, from); o != nil {
				r[ins_a(i)] = from_cell(o)
				return true
			}
		}
		handled := copy_plain(vm, to, from, nil) or_return
		if handled { return true }
	}
	return copy_data_properties(vm, to, r[ins_b(i)], nil)
}

rest_props :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	if is_nullish(r[ins_b(i)]) { return fail(throw_type(vm, "Cannot destructure %s", r[ins_b(i)])) }
	o := new_object(vm, vm.protos[.Object])
	if is_plain_source(r[ins_b(i)]) {
		handled := copy_plain(vm, o, as_object(r[ins_b(i)]), r[ins_a(i) + 1:][:ins_c(i)], true) or_return
		if handled {
			r[ins_a(i)] = from_cell(o)
			return true
		}
	}
	copy_data_properties(vm, o, r[ins_b(i)], r[ins_a(i) + 1:][:ins_c(i)]) or_return
	r[ins_a(i)] = from_cell(o)
	return true
}

new_priv_name :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> bool {
	s := new_symbol(vm, k[ins_bc(i)])
	s.aux = PRIVATE_SYMBOL
	r[ins_a(i)] = from_cell(s)
	return true
}

@(private = "file")
private_key :: #force_no_inline proc "contextless" (vm: ^VM, v: Value) -> (key: Key, ok: bool) {
	if is_symbol(v) && as_cell(v).aux == PRIVATE_SYMBOL { return Key(v), true }
	throw_type(vm, BAD_CODE)
	return 0, false
}

@(private = "file")
private_locate :: proc "contextless" (vm: ^VM, o: ^Object, key: Key) -> (slot: ^Value, attrs: Prop_Attrs, offset: i32) {
	s, a, found := shape_find(vm, Shape_Id(o.shape), key)
	if !found { return nil, {}, 0 }
	return slot_ptr(o, s), a, word_offset(o, s)
}

@(private = "file")
private_key_name :: proc "contextless" (key: Key) -> Value { return (^Symbol)(uintptr(key)).desc }

@(private = "file")
private_missing :: #force_no_inline proc "contextless" (vm: ^VM, verb: string, key: Key, v: Value) -> bool {
	name := private_key_name(key)
	if is_string(name) && (as_string(name).len == 0 || str_at(vm, as_string(name), 0) != '#') { return fail(throw_type(vm, "Receiver must be an instance of the class that declares the private method")) }
	return fail(throw_type(vm, "Cannot %s private member %s: %s was not constructed by the declaring class", verb, is_string(name) ? as_string(name) : nil, v))
}

op_get_priv :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	v := r[ins_b(i)]
	ic := u64(pc[0])
	if u64(v) & m == 0 && v != EMPTY && u64(pc[1]) == u64(r[ins_c(i)]) && as_cell(v).shape == u32(ic) {
		at := i64(ic) >> 32
		r[ins_a(i)] = at >= 0 ? ([^]Value)(uintptr(v))[at] : as_object(v).bf[at]
		return #must_tail next(i, pc[2:], r, d, vm, k, t, m, acc)
	}
	return #must_tail op_get_priv_mega(i, pc, r, d, vm, k, t, m, acc)
}

get_priv :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	v := r[ins_b(i)]
	key := private_key(vm, r[ins_c(i)]) or_return
	if !is_object(v) { return private_missing(vm, "read", key, v) }
	o := as_object(v)
	slot, attrs, offset := private_locate(vm, o, key)
	if slot == nil { return private_missing(vm, "read", key, v) }
	if .Accessor in attrs {
		getter := (^Accessor)(uintptr(slot^)).get
		if !is_cell(getter) { return fail(throw_type(vm, "'%s' was defined without a getter", private_key_name(key))) }
		r[ins_a(i)] = call(vm, getter, v) or_return
		return true
	}
	private_learn(vm, vm.interp.gets, o, key, offset)
	r[ins_a(i)] = slot^
	return true
}

op_set_priv :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	v := r[ins_a(i)]
	ic := u64(pc[0])
	if u64(v) & m == 0 && v != EMPTY && u64(pc[1]) == u64(r[ins_b(i)]) && as_cell(v).shape == u32(ic) && as_cell(v).gc & GC_BLACK == 0 {
		at := i64(ic) >> 32
		p := at >= 0 ? &([^]Value)(uintptr(v))[at] : &as_object(v).bf[at]
		p^ = r[ins_c(i)]
		return #must_tail next(i, pc[2:], r, d, vm, k, t, m, acc)
	}
	return #must_tail op_set_priv_mega(i, pc, r, d, vm, k, t, m, acc)
}

set_priv :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	target := r[ins_a(i)]
	key := private_key(vm, r[ins_b(i)]) or_return
	v := r[ins_c(i)]
	if !is_object(target) { return private_missing(vm, "write", key, target) }
	o := as_object(target)
	slot, attrs, offset := private_locate(vm, o, key)
	if slot == nil { return private_missing(vm, "write", key, target) }
	if .Accessor in attrs {
		setter := (^Accessor)(uintptr(slot^)).set
		if !is_cell(setter) { return fail(throw_type(vm, "'%s' was defined without a setter", private_key_name(key))) }
		_, ok = call(vm, setter, target, v)
		return
	}
	if .Writable not_in attrs { return fail(throw_type(vm, "Private method '%s' is not writable", private_key_name(key))) }
	slot^ = v
	barrier(vm, o, v)
	private_learn(vm, vm.interp.sets, o, key, offset)
	return true
}

def_priv :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	o := expect_object(vm, r[ins_a(i)]) or_return
	key := private_key(vm, r[ins_b(i)]) or_return
	v := r[ins_c(i)]
	kind := Method_Kind(ins_x(i) >> 1 & 3)
	slot, attrs, _ := private_locate(vm, o, key)
	if slot != nil {
		if .Accessor in attrs && (kind == .Getter || kind == .Setter) {
			acc := (^Accessor)(uintptr(slot^))
			half := kind == .Getter ? &acc.get : &acc.set
			if !is_cell(half^) {
				half^ = v
				barrier(vm, acc, v)
				return true
			}
		}
		return fail(throw_type(vm, "Cannot initialize %s twice on the same object", private_key_name(key)))
	}
	switch kind {
	case .Field:
		old := o.shape
		private_add(vm, o, key, v, {.Writable})
		grown, at, needs_storage := shape_add(vm, Shape_Id(old), key, {.Writable})
		if grown != 0 && u32(grown) == o.shape && !needs_storage {
			mega_put_private(vm, vm.interp.sets, old, key, i64(u64(grown) << 32 | u64(u32(i32(slot_offset(o, at))))), PRIVATE_ADD_EPOCH)
		}
	case .Method: private_add(vm, o, key, v, {})
	case .Getter, .Setter:
		acc := new_accessor(vm, kind == .Getter ? v : EMPTY, kind == .Setter ? v : EMPTY)
		private_add(vm, o, key, from_cell(acc), {.Accessor})
	}
	return true
}

DEFINES_FIELD :: u8(Method_Kind.Field) << 1

@(private = "file")
private_learn :: proc "contextless" (vm: ^VM, table: [^]Mega_Entry, o: ^Object, key: Key, offset: i32) {
	pc := vm.pc
	if u64(pc[0]) == 0 || (u32(pc[0]) == o.shape && u64(pc[1]) != u64(key)) {
		pc[0] = Ins(u64(o.shape) | u64(u32(offset)) << 32)
		pc[1] = Ins(u64(key))
		return
	}
	mega_put_private(vm, table, o.shape, key, i64(offset) * 8, OWN_EPOCH)
}

@(private = "file")
private_entry :: #force_inline proc "contextless" (table: [^]Mega_Entry, v, name: Value, m: u64, epoch: u32) -> ^Mega_Entry {
	if u64(v) & m != 0 || v == EMPTY { return nil }
	tag := mega_tag(as_cell(v).shape, Key(u64(name)))
	e := mega_entry(table, tag)
	return e.tag == tag && e.epoch == epoch ? e : nil
}

@(private = "file")
op_get_priv_mega :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	v := r[ins_b(i)]
	e := private_entry(vm.interp.gets, v, r[ins_c(i)], m, OWN_EPOCH)
	if e == nil { return #must_tail op_get_priv_cold(i, pc, r, d, vm, k, t, m, acc) }
	r[ins_a(i)] = at_offset(as_object(v), int(e.where_))^
	return #must_tail next(i, pc[2:], r, d, vm, k, t, m, acc)
}

@(private = "file")
op_set_priv_mega :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	v := r[ins_a(i)]
	e := private_entry(vm.interp.sets, v, r[ins_b(i)], m, OWN_EPOCH)
	if e == nil || header(as_cell(v)) & HEADER_BLACK != 0 { return #must_tail op_set_priv_cold(i, pc, r, d, vm, k, t, m, acc) }
	at_offset(as_object(v), int(e.where_))^ = r[ins_c(i)]
	return #must_tail next(i, pc[2:], r, d, vm, k, t, m, acc)
}

op_def_priv :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	v := r[ins_a(i)]
	e := private_entry(vm.interp.sets, v, r[ins_b(i)], m, PRIVATE_ADD_EPOCH)
	if e == nil || ins_x(i) != DEFINES_FIELD || header(as_cell(v)) & HEADER_WATCHED != 0 { return #must_tail op_def_priv_cold(i, pc, r, d, vm, k, t, m, acc) }
	at_offset(as_object(v), int(i32(e.where_)))^ = r[ins_c(i)]
	as_cell(v).shape = u32(u64(e.where_) >> 32)
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc)
}

@(private = "file")
op_def_priv_cold :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	sync(vm, pc, r)
	if !def_priv(vm, i, r, k) { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0) }
	return #must_tail next(i, pc, r, d, vm, k, t, m, 0)
}

in_priv :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	o := r[ins_c(i)]
	key := private_key(vm, r[ins_b(i)]) or_return
	if !is_object(o) { return fail(throw_type(vm, "Cannot use 'in' operator to search for '%s' in %s", private_key_name(key), o)) }
	slot, _, _ := private_locate(vm, as_object(o), key)
	r[ins_a(i)] = from_bool(slot != nil)
	return true
}

closure_in_frame :: proc "contextless" (vm: ^VM, r: [^]Value, code: ^Code) -> ^Function {
	parent := frame_callee(r)
	f := new_closure(vm, code)
	up := fn_upvals(f)
	for u, j in code.upvals { up[j] = u.from_parent_reg ? r[u.index] : fn_upvals(parent)[u.index] }
	return f
}

new_class :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	out := r[ins_a(i):]
	heritage := r[ins_b(i)]
	proto_parent, ctor_parent := vm.protos[.Object], vm.protos[.Function]
	if heritage == NULL {
		proto_parent = nil
	} else if heritage != EMPTY {
		if !is_constructor(heritage) { return fail(throw_type(vm, "Class extends value %s is not a constructor or null", heritage)) }
		p := get(vm, heritage, vm.names.prototype) or_return
		if p != NULL && !is_object(p) { return fail(throw_type(vm, "Class extends value does not have valid prototype property %s", p)) }
		proto_parent = p == NULL ? nil : as_object(p)
		ctor_parent = as_object(heritage)
	}
	proto := new_object(vm, proto_parent)
	f := closure_in_frame(vm, r, frame_code(r).inner[ins_c(i)])
	f.home = proto
	if ctor_parent != vm.protos[.Function] { set_prototype_of(vm, f, ctor_parent) or_return }
	fn_materialize(vm, f)
	if ins_x(i) & 1 != 0 {
		key := to_key(vm, out[0]) or_return
		put(vm, f, vm.names.name, from_cell(function_name_string(vm, key, "")), {.Configurable})
	}
	put(vm, f, vm.names.prototype, from_cell(proto), {})
	put(vm, proto, vm.names.constructor, from_cell(f), ATTR_HIDDEN)
	out[0], out[1] = from_cell(f), from_cell(proto)
	return true
}

Args_Kind :: enum u8 { Unmapped, Mapped, Unmapped_Callee, Count, Keep, Pass }
ARGS_LENGTH, ARGS_CALLEE :: 0, 2

arguments_untouched :: #force_inline proc "contextless" (vm: ^VM, o: ^Object) -> bool {
	if o.kind != .Arguments { return false }
	for template in vm.interp.args { if template != nil && template.shape == o.shape { return true } }
	return false
}

@(private = "file")
args_template :: #force_no_inline proc "contextless" (vm: ^VM, thrower: bool) -> ^Object {
	object_ready(vm, vm.protos[.Array])
	object_ready(vm, vm.protos[.Function])
	o := new_object_kind(vm, .Arguments, size_of(Arguments), vm.protos[.Object])
	put(vm, o, vm.names.length, from_int(0), ATTR_HIDDEN)
	put(vm, o, vm.names.Symbol_iterator, from_cell(vm.builtins.array_values), ATTR_HIDDEN)
	if thrower {
		fn := from_cell(vm.builtins.throw_type_error)
		put(vm, o, vm.names.callee, from_cell(new_accessor(vm, fn, fn)), {.Accessor})
	} else {
		put(vm, o, vm.names.callee, UNDEFINED, ATTR_HIDDEN)
	}
	vm.interp.args[int(thrower)] = o
	return o
}

@(private = "file")
protect_arguments :: #force_inline proc "contextless" (vm: ^VM, r: [^]Value, n: int) {
	if uintptr(r[1 + n:]) > uintptr(vm.top) { vm.top = r[1 + n:] }
}

KEPT_ROOM :: 4

kept_arguments :: #force_inline proc "contextless" (code: ^Code, r: [^]Value, n: uintptr) -> [^]Value {
	return n > uintptr(code.nparams) + KEPT_ROOM ? ([^]Value)(uintptr(r) - (n + FRAME_SLOTS) * size_of(Value)) : r[1:]
}

op_create_args :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	kind := Args_Kind(ins_x(i))
	if kind == .Pass { return #must_tail op_pass_arguments(i, pc, r, d, vm, k, t, m, acc) }
	if kind != .Keep { return #must_tail op_create_args_slow(i, pc, r, d, vm, k, t, m, acc) }
	n := frame_argc(vm, r)
	vm.argc = n
	if intrinsics.expect(n > int(frame_code(r).nparams) + KEPT_ROOM, false) { return #must_tail op_keep_above(i, pc, r, d, vm, k, t, m, acc) }
	r[ins_a(i)] = from_int(i32(n))
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc)
}

@(private = "file")
op_keep_above :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	n := vm.argc
	code := frame_code(r)
	f := r[n + FRAME_SLOTS + 1:]
	if is_entry_frame(r) || is_iterate_frame(r) || uintptr(f[code.nregs:]) > uintptr(shared_load(&vm.stack_limit)) { return #must_tail op_create_args_slow(i, pc, r, d, vm, k, t, m, acc) }
	for j in -FRAME_SLOTS ..= int(code.nparams) { intrinsics.volatile_store(&f[j], r[j]) }
	f[ins_a(i)] = from_int(i32(n))
	return #must_tail next(i, pc, f, d, vm, k, t, m, acc)
}

op_create_args_slow :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	return #must_tail slow(create_args, 0)(i, pc, r, d, vm, k, t, m, acc)
}

@(private = "file")
pass_arguments :: proc "contextless" (vm: ^VM, i: Ins, r: [^]Value) -> bool {
	if kept := r[ins_b(i)]; is_int(kept) {
		n := int(as_int(kept))
		r[ins_b(i)] = from_cell(arguments_object(vm, Args_Kind(ins_c(i)), frame_callee(r), kept_arguments(frame_code(r), r, uintptr(n))[:n], 0))
	}
	r[ins_a(i)] = r[ins_b(i)]
	return true
}

@(private = "file")
arguments_object :: proc "contextless" (vm: ^VM, kind: Args_Kind, callee: ^Function, args: []Value, mapped: int) -> ^Arguments {
	template := vm.interp.args[int(kind == .Unmapped)]
	if template == nil { template = args_template(vm, kind == .Unmapped) }
	o := (^Arguments)(object_copy_shell(vm, template, size_of(Arguments) + mapped * size_of(^Box), args))
	o.n_mapped = mapped
	slot_ptr(o, ARGS_LENGTH)^ = from_int(i32(len(args)))
	if kind != .Unmapped { slot_ptr(o, ARGS_CALLEE)^ = from_cell(callee) }
	barrier_cell(vm, o)
	return o
}

apply_kept :: proc "contextless" (vm: ^VM, r, site: [^]Value) {
	n := vm.argc
	site[2] = from_cell(arguments_object(vm, .Unmapped, frame_callee(r), kept_arguments(frame_code(r), r, uintptr(n))[:n], 0))
}

create_args :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> bool {
	kind := Args_Kind(ins_x(i))
	if kind == .Pass { return pass_arguments(vm, i, r) }
	if kind == .Keep { kind = Args_Kind(ins_c(i)) }
	callee := frame_callee(r)
	n := frame_argc(vm, r)
	if kind == .Count {
		r[ins_a(i)] = from_int(i32(n))
		return true
	}
	protect_arguments(vm, r, n)
	params := int(callee.code.nparams)
	mapped := kind == .Mapped ? min(n, params) : 0
	o := arguments_object(vm, kind, callee, r[1:][:n], mapped)
	if kind == .Mapped {
		for j in 0 ..< params {
			box := (^Box)(alloc(vm, size_of(Box), .Box))
			box.value = r[1 + j]
			r[1 + j] = from_cell(box)
			if j < mapped {
				arguments_boxes(o)[j] = box
				barrier_cell(vm, o)
			}
		}
		if mapped > 0 { o.flags += {.Exotic, .Slow_Elements} }
	}
	barrier_cell(vm, o)
	r[ins_a(i)] = from_cell(o)
	return true
}

create_rest :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	from := int(ins_b(i))
	if ins_x(i) != 0 {
		args := expect_object(vm, r[ins_c(i)]) or_return
		n := int(elem_hdr(args).len)
		r[ins_a(i)] = from_cell(new_array_from(vm, args.bf[min(from, n):n]))
		return true
	}
	n := frame_argc(vm, r)
	protect_arguments(vm, r, n)
	r[ins_a(i)] = from_cell(new_array_from(vm, r[1:][min(from, n):n]))
	return true
}

template_build :: proc "contextless" (vm: ^VM, strings: []Value) -> (o: ^Object, ok: bool) {
	o = new_array(vm, 0)
	raw := new_array(vm, 0)
	for j := 0; j < len(strings); j += 2 {
		array_push(vm, o, strings[j])
		array_push(vm, raw, strings[j + 1])
	}
	set_integrity(vm, raw, true) or_return
	define_own(vm, o, vm.names.raw, {mask = ATTR_DEFAULT, value = from_cell(raw), get = EMPTY, set = EMPTY}, true) or_return
	set_integrity(vm, o, true) or_return
	return o, true
}

template_object_op :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	v := &k[ins_bc(i)]
	if as_cell(v^).kind == .Internal {
		site := (^Template_Site)(uintptr(v^))
		v^ = from_cell(template_build(vm, k[site.first:][:2 * site.n]) or_return)
		barrier(vm, frame_code(r), v^)
	}
	r[ins_a(i)] = v^
	return true
}

to_object_op :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	r[ins_a(i)] = from_cell(to_object(vm, r[ins_b(i)]) or_return)
	return true
}

jump_no_dyn :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (offset: int, ok: bool) {
	o := expect_object(vm, r[ins_a(i)]) or_return
	key := to_key(vm, k[ins_b(i)]) or_return
	found := has_prop(vm, o, key) or_return
	if found && ins_x(i) == 0 {
		blocked := get(vm, from_cell(o), vm.names.Symbol_unscopables) or_return
		if is_object(blocked) {
			b := get(vm, blocked, key) or_return
			found = !to_bool(b)
		}
	}
	return found ? 0 : ins_sc(i), true
}

get_dyn :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	o := expect_object(vm, r[ins_b(i)]) or_return
	key := to_key(vm, k[ins_c(i)]) or_return
	still := has_prop(vm, o, key) or_return
	if !still {
		if ins_x(i) & STRICT != 0 { return fail(throw_reference(vm, "%s is not defined", key)) }
		r[ins_a(i)] = UNDEFINED
		return true
	}
	r[ins_a(i)] = get(vm, from_cell(o), key) or_return
	return true
}

set_dyn :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	o := expect_object(vm, r[ins_a(i)]) or_return
	key := to_key(vm, k[ins_c(i)]) or_return
	strict := ins_x(i) & STRICT != 0
	still := has_prop(vm, o, key) or_return
	if !still && strict { return fail(throw_reference(vm, "%s is not defined", key)) }
	return set(vm, from_cell(o), key, r[ins_b(i)], strict)
}

throw_err :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> bool {
	message := as_string(k[ins_bc(i)])
	switch Error_Kind(ins_a(i)) {
	case .Type: throw_type(vm, "%s", message)
	case .Reference: throw_reference(vm, "%s", message)
	case .Syntax: throw_syntax(vm, "%s", message)
	case .Range: throw_range(vm, "%s", message)
	}
	return false
}

check_op :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> bool {
	v := r[ins_a(i)]
	switch Check_Kind(ins_x(i)) {
	case .Iter_Result: if !is_object(v) { return fail(throw_type(vm, "Iterator result %s is not an object", v)) }
	case .Coercible: if is_nullish(v) { return fail(throw_type(vm, "Cannot destructure %s as it is %s", v, v)) }
	case .Unbound_This: if v != EMPTY { return fail(throw_reference(vm, "Super constructor may only be called once")) }
	}
	return true
}

@(private = "file")
can_declare_function :: proc "contextless" (vm: ^VM, key: Key) -> (yes: bool, ok: bool) {
	own := get_own(vm, vm.global, key) or_return
	if !own.found { return is_extensible(vm, vm.global) }
	if .Configurable in own.attrs { return true, true }
	return .Accessor not_in own.attrs && own.attrs >= {.Writable, .Enumerable}, true
}

@(private = "file")
declare_global_var :: proc "contextless" (vm: ^VM, key: Key, deletable: bool) -> (ok: bool) {
	own := get_own(vm, vm.global, key) or_return
	if own.found { return true }
	attrs: Prop_Attrs = {.Writable, .Enumerable}
	if deletable { attrs += {.Configurable} }
	_, ok = define_own(vm, vm.global, key, {mask = ATTR_DEFAULT, attrs = attrs, value = UNDEFINED, get = EMPTY, set = EMPTY}, true)
	return
}

decl_globals :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	g := (^Global_Decls)(uintptr(k[ins_bc(i)]))
	is_declared :: proc "contextless" (vm: ^VM, key: Key) -> bool {
		box, _ := global_lexical(vm, key)
		return box != nil
	}
	for names in ([2][]Key{g.lets, g.consts}) {
		for key in names {
			own := get_own(vm, vm.global, key) or_return
			if is_declared(vm, key) || (own.found && .Configurable not_in own.attrs) {
				return fail(throw_syntax(vm, "Identifier '%s' has already been declared", key))
			}
		}
	}
	for names in ([2][]Key{g.vars, g.funcs}) {
		for key in names { if is_declared(vm, key) { return fail(throw_syntax(vm, "Identifier '%s' has already been declared", key)) } }
	}
	for key in g.funcs {
		yes := can_declare_function(vm, key) or_return
		if !yes { return fail(throw_type(vm, "Cannot declare global function '%s'", key)) }
	}
	extensible := is_extensible(vm, vm.global) or_return
	for key in g.vars {
		own := get_own(vm, vm.global, key) or_return
		if !own.found && !extensible { return fail(throw_type(vm, "Cannot declare global variable '%s'", key)) }
	}
	for key in g.annex_b {
		yes := can_declare_function(vm, key) or_return
		if yes && !is_declared(vm, key) { declare_global_var(vm, key, g.deletable) or_return }
	}
	for key in g.lets { global_lexical_declare(vm, key, true) }
	for key in g.consts { global_lexical_declare(vm, key, false) }
	for key in g.funcs {
		own := get_own(vm, vm.global, key) or_return
		d := Prop_Desc{value = UNDEFINED, get = EMPTY, set = EMPTY}
		if !own.found || .Configurable in own.attrs {
			d.mask = ATTR_DEFAULT
			d.attrs = {.Writable, .Enumerable}
			if g.deletable { d.attrs += {.Configurable} }
		}
		define_own(vm, vm.global, key, d, true) or_return
	}
	for key in g.vars { declare_global_var(vm, key, g.deletable) or_return }
	return true
}

@(private = "file")
op_get_priv_cold :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	sync(vm, pc, r)
	if !get_priv(vm, i, r, k) { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0) }
	return #must_tail next(i, pc[2:], r, d, vm, k, t, m, 0)
}

@(private = "file")
op_set_priv_cold :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	sync(vm, pc, r)
	if !set_priv(vm, i, r, k) { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0) }
	return #must_tail next(i, pc[2:], r, d, vm, k, t, m, 0)
}

register_semantic_ops :: proc(d: Dispatch) {
	d[Op.Typeof] = op_typeof
	d[Op.Switch] = op_switch
	d[Op.InstanceOf] = op_instance_of
	d[Op.In] = slow(in_op, 0)
	d[Op.DelProp] = slow(del_prop, 0)
	d[Op.DelElem] = slow(del_elem, 0)
	d[Op.DelGlobal] = slow(del_global, 0)
	d[Op.DeclGlobals] = slow(decl_globals, 0)
	d[Op.GetSuper] = slow(get_super, 0)
	d[Op.SetSuper] = slow(set_super, 0)
	d[Op.DefElem] = slow(def_elem, 0)
	d[Op.DefMethod] = slow(def_method, 0)
	d[Op.SetProto] = slow(set_proto, 0)
	d[Op.SetFnName] = slow(set_fn_name, 0)
	d[Op.SetHome] = slow(set_home, 0)
	d[Op.CopyProps] = slow(copy_props, 0)
	d[Op.RestProps] = slow(rest_props, 0)
	d[Op.NewPrivName] = slow(new_priv_name, 0)
	d[Op.GetPriv] = op_get_priv
	d[Op.SetPriv] = op_set_priv
	d[Op.DefPriv] = op_def_priv
	d[Op.InPriv] = slow(in_priv, 0)
	d[Op.NewClass] = slow(new_class, 0)
	d[Op.CreateArgs] = op_create_args
	d[Op.TemplateObj] = slow(template_object_op, 0)
	d[Op.CreateRest] = slow(create_rest, 0)
	d[Op.GetIter] = op_get_iter
	d[Op.IterNext] = op_iter_next
	d[Op.IterResult] = op_iter_result
	d[Op.LoopStep] = op_loop_step
	d[Op.IterClose] = op_iter_close
	d[Op.IterRest] = slow(iter_rest, 0)
	d[Op.JIterPristine] = op_jump_iter_pristine
	d[Op.ForInPrep] = slow(for_in_prep, 0)
	d[Op.ForInNext] = op_for_in_next
	d[Op.ArraySpread] = slow(array_spread, 0)
	d[Op.ThrowErr] = slow(throw_err, 0)
	d[Op.Check] = slow(check_op, 0)
	d[Op.ToObject] = slow(to_object_op, 0)
	d[Op.JNoDyn] = slow_jump(jump_no_dyn, 0)
	d[Op.GetDyn] = slow(get_dyn, 0)
	d[Op.SetDyn] = slow(set_dyn, 0)
}
