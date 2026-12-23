package day

import "base:intrinsics"

Weak_Ref :: struct { using obj: Object, target: Value, kept: u32 }

Final_Cell :: struct { target, held, token: Value, next, prev, ready: u32 }
Final_Table :: struct { using cell: Cell, cap: u32, used: u32 }
Finalization_Registry :: struct {
	using obj: Object,
	callback:  Value,
	table:     ^Final_Table,
	tokens:    ^Collection,
	free:      u32,
	ready:     u32,
	scheduled: bool,
}

@(private="file") Set_Record :: struct { obj, has, keys: Value, size: f64, fast: ^Collection }

@(private="file")
receiver_error :: #force_no_inline proc "contextless" (vm: ^VM, this: Value) -> (Value, bool) {
	return throw_type(vm, "Method %s called on incompatible receiver %s", (^Native_Function)(vm.callee).name, this)
}

@(private="file")
as_collection :: #force_inline proc "contextless" (v: Value) -> ^Collection { return (^Collection)(uintptr(v)) }

map_proto_get :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	if !is_kind(this, .Map) { return receiver_error(vm, this) }
	m := as_collection(this)
	return map_lookup(vm, m, arg(args, argc, 0)), true
}

map_proto_has :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	if !is_kind(this, .Map) { return receiver_error(vm, this) }
	m := as_collection(this)
	return from_bool(collection_has(vm, m, Map_Entry, arg(args, argc, 0))), true
}

map_proto_set :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	if !is_kind(this, .Map) { return receiver_error(vm, this) }
	m := as_collection(this)
	return this, map_put(vm, m, arg(args, argc, 0), arg(args, argc, 1))
}

map_proto_delete :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	if !is_kind(this, .Map) { return receiver_error(vm, this) }
	m := as_collection(this)
	return from_bool(collection_remove(vm, m, Map_Entry, arg(args, argc, 0))), true
}

set_proto_has :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	if !is_kind(this, .Set) { return receiver_error(vm, this) }
	m := as_collection(this)
	return from_bool(collection_has(vm, m, Set_Entry, arg(args, argc, 0))), true
}

set_proto_add :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	if !is_kind(this, .Set) { return receiver_error(vm, this) }
	m := as_collection(this)
	return this, set_put(vm, m, arg(args, argc, 0))
}

set_proto_delete :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	if !is_kind(this, .Set) { return receiver_error(vm, this) }
	m := as_collection(this)
	return from_bool(collection_remove(vm, m, Set_Entry, arg(args, argc, 0))), true
}

@(private="file")
clear_method :: proc "contextless" ($K: Kind) -> Native_Fn {
	return proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
		if !is_kind(this, K) { return receiver_error(vm, this) }
		m := as_collection(this)
		collection_clear(vm, m)
		return UNDEFINED, true
	}
}

@(private="file")
size_getter :: proc "contextless" ($K: Kind) -> Native_Fn {
	return proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
		if !is_kind(this, K) { return receiver_error(vm, this) }
		m := as_collection(this)
		return from_int(i32(m.size)), true
	}
}

for_each_method :: proc "contextless" ($K: Kind, $E: typeid) -> Native_Fn {
	return proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
		if !is_kind(this, K) { return receiver_error(vm, this) }
		m := as_collection(this)
		require_callable(vm, arg(args, argc, 0)) or_return
		cb: Callback = ---
		callback_init(vm, &cb, args[0], arg(args, argc, 1), 3) or_return
		defer callback_end(vm, &cb)
		c := cursor_open(m)
		for {
			e := cursor_next(&c, m, E)
			if e == nil { return UNDEFINED, true }
			when E == Map_Entry { cb.frame[1] = e.value } else { cb.frame[1] = e.key }
			cb.frame[2], cb.frame[3] = e.key, this
			if _, called := callback_run(vm, &cb); !called {
				cursor_close(&c, m, E)
				return EXC, false
			}
		}
	}
}

@(private="file")
iterator_method :: proc "contextless" ($K: Kind, $P: Proto, $S: Iterator_Kind) -> Native_Fn {
	return proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
		if !is_kind(this, K) { return receiver_error(vm, this) }
		m := as_collection(this)
		it := new_builtin_iterator(vm, P, S, this)
		c := cursor_open(m)
		it.b = table_value(c.table)
		it.index = i64(c.index)
		return from_cell(it), true
	}
}

@(private="file")
iterator_advance :: #force_inline proc "contextless" (vm: ^VM, it: ^Builtin_Iterator, $E: typeid) -> ^E {
	if it.a == UNDEFINED { return nil }
	m := (^Collection)(as_object(it.a))
	c := Cursor{table_from_value(it.b), int(it.index)}
	e := cursor_next(&c, m, E)
	if e == nil {
		it.a, it.b = UNDEFINED, UNDEFINED
		return nil
	}
	it.index = i64(c.index)
	if t := table_value(c.table); t != it.b {
		it.b = t
		barrier(vm, it, t)
	}
	return e
}

pair :: #force_inline proc "contextless" (vm: ^VM, a, b: Value) -> Value {
	values := [2]Value{a, b}
	array := new_array_from(vm, values[:])
	vm.interp.array_header = vm.shapes.array.header
	return from_cell(array)
}

map_iterator_step :: proc "contextless" (vm: ^VM, it: ^Builtin_Iterator) -> (v: Value, done: bool, ok: bool) {
	e := iterator_advance(vm, it, Map_Entry)
	if e == nil { return UNDEFINED, true, true }
	#partial switch it.sub {
	case .Map_Keys:   v = e.key
	case .Map_Values: v = e.value
	case:             v = pair(vm, e.key, e.value)
	}
	return v, false, true
}

set_iterator_step :: proc "contextless" (vm: ^VM, it: ^Builtin_Iterator) -> (v: Value, done: bool, ok: bool) {
	e := iterator_advance(vm, it, Set_Entry)
	if e == nil { return UNDEFINED, true, true }
	return it.sub == .Set_Values ? e.key : pair(vm, e.key, e.key), false, true
}

map_proto_get_or_insert :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	if !is_kind(this, .Map) { return receiver_error(vm, this) }
	m := as_collection(this)
	key, value := normalize_key(arg(args, argc, 0)), arg(args, argc, 1)
	if e, _ := collection_find(vm, m, Map_Entry, key); e != nil { return e.value, true }
	return value, map_put(vm, m, key, value)
}

map_proto_get_or_insert_computed :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	if !is_kind(this, .Map) { return receiver_error(vm, this) }
	m := as_collection(this)
	key, fn := normalize_key(arg(args, argc, 0)), arg(args, argc, 1)
	require_callable(vm, fn) or_return
	if e, _ := collection_find(vm, m, Map_Entry, key); e != nil { return e.value, true }
	value := call(vm, fn, UNDEFINED, key) or_return
	return value, map_put(vm, m, key, value)
}

map_group_by :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	items, fn := arg(args, argc, 0), arg(args, argc, 1)
	if is_nullish(items) { return throw_type(vm, "%s is not iterable", items) }
	require_callable(vm, fn) or_return
	m := collection_new(vm, .Map, vm.protos[.Map])
	it := iter_open(vm, items) or_return
	for i := i64(0); ; i += 1 {
		v, done := iter_next(vm, &it) or_return
		if done { return from_cell(m), true }
		key, called := call(vm, fn, UNDEFINED, v, from_i64(i))
		if !called {
			iter_close(vm, &it, true)
			return EXC, false
		}
		key = normalize_key(key)
		if e, _ := collection_find(vm, m, Map_Entry, key); e != nil {
			array_append(vm, as_object(e.value), v) or_return
		} else {
			first := [1]Value{v}
			map_put(vm, m, key, from_cell(new_array_from(vm, first[:]))) or_return
		}
	}
}

can_be_held_weakly :: #force_inline proc "contextless" (v: Value) -> bool {
	return is_object(v) || (is_symbol(v) && !symbol_is_registered(v))
}

is_native :: #force_inline proc "contextless" (v: Value, fn: Native_Fn) -> bool {
	return is_kind(v, .Native_Function) && (^Native_Function)(as_object(v)).call == fn
}

@(private="file")
entry_parts :: #force_inline proc "contextless" (vm: ^VM, item: Value) -> (k, v: Value, ok: bool) {
	if !is_object(item) { throw_type(vm, "Iterator value %s is not an entry object", item); return }
	o := as_object(item)
	if o.kind == .Array && is_dense(o) && elem_hdr(o).len >= 2 && o.bf[0] != EMPTY && o.bf[1] != EMPTY { return o.bf[0], o.bf[1], true }
	k = get_index(vm, item, 0) or_return
	v = get_index(vm, item, 1) or_return
	return k, v, true
}

@(private="file")
add_item :: proc "contextless" (vm: ^VM, m: ^Collection, adder, item: Value, fast: bool, $K: Kind) -> bool {
	when K == .Map || K == .Weak_Map {
		k, v := entry_parts(vm, item) or_return
		when K == .Weak_Map { usable := can_be_held_weakly(k) } else { usable := true }
		if fast && usable { return map_put(vm, m, k, v) && heap_ok(vm) }
		call(vm, adder, from_cell(m), k, v) or_return
	} else {
		when K == .Weak_Set { usable := can_be_held_weakly(item) } else { usable := true }
		if fast && usable { return set_put(vm, m, item) && heap_ok(vm) }
		call(vm, adder, from_cell(m), item) or_return
	}
	return true
}

@(private="file")
adopt_entries :: proc "contextless" (vm: ^VM, m: ^Collection, it: ^Iter, $E: typeid, $S: Iterator_Kind) -> (adopted, ok: bool) {
	if !is_collection_iterator(vm, it.iter, it.next) { return false, true }
	source := (^Builtin_Iterator)(as_object(it.iter))
	if source.sub != S || source.a == UNDEFINED { return false, true }
	from := (^Collection)(as_object(source.a))
	c := Cursor{table_from_value(source.b), int(source.index)}
	if c.table != from.table || c.index != int(from.table.first) { return false, true }
	collection_copy(vm, m, from, E) or_return
	cursor_close(&c, from, E)
	source.a = UNDEFINED
	return true, true
}

@(private="file")
constructor :: proc "contextless" ($K: Kind, $P: Proto, $ADDER: Native_Fn) -> Native_Fn {
	return proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
		IS_MAP :: K == .Map || K == .Weak_Map
		proto := proto_from_ctor(vm, this, P) or_return
		iterable := arg(args, argc, 0)
		m := collection_new(vm, K, proto)
		if is_nullish(iterable) { return from_cell(m), true }
		adder := get_known(vm, from_cell(m), IS_MAP ? vm.names.set : vm.names.add) or_return
		require_callable(vm, adder) or_return
		fast := is_native(adder, ADDER)
		when K == .Map || K == .Set {
			if fast && is_kind(iterable, K) {
				if _, known := known_source(vm, iterable); known {
					collection_copy(vm, m, as_collection(iterable), Map_Entry when K == .Map else Set_Entry) or_return
					return from_cell(m), true
				}
			}
		}
		it := iter_open(vm, iterable) or_return
		when K == .Map { if fast && (adopt_entries(vm, m, &it, Map_Entry, .Map_Entries) or_return) { return from_cell(m), true } }
		when K == .Set { if fast && (adopt_entries(vm, m, &it, Set_Entry, .Set_Values) or_return) { return from_cell(m), true } }
		when K == .Map || K == .Set {
			if fast && it.next == EMPTY { collection_presize(vm, m, Map_Entry when K == .Map else Set_Entry, elem_hdr(as_object(it.iter)).len) }
		}
		for {
			item, done := iter_next(vm, &it) or_return
			if done { return from_cell(m), true }
			if !add_item(vm, m, adder, item, fast, K) {
				iter_close(vm, &it, true)
				return EXC, false
			}
		}
	}
}

@(private="file")
set_record :: proc "contextless" (vm: ^VM, v: Value) -> (r: Set_Record, ok: bool) {
	if !is_object(v) { throw_type(vm, "%s is not an object", v); return }
	r.obj = v
	if set_is_pristine(vm, as_object(v)) {
		r.fast = as_collection(v)
		r.size = f64(r.fast.size)
		return r, true
	}
	raw := get(vm, v, vm.names.size) or_return
	size := to_number(vm, raw) or_return
	if size != size { throw_type(vm, "The 'size' property must be a number"); return }
	r.size = to_integer(vm, from_f64(size)) or_return
	if r.size < 0 { throw_range(vm, "The 'size' property must not be negative"); return }
	r.has = get(vm, v, vm.names.has) or_return
	require_callable(vm, r.has) or_return
	r.keys = get(vm, v, vm.names.keys) or_return
	require_callable(vm, r.keys) or_return
	return r, true
}

@(private="file")
set_is_pristine :: proc "contextless" (vm: ^VM, o: ^Object) -> bool {
	g := &vm.builtins.sets
	if o.kind != .Set || o.shape != g.shape || g.epoch != vm.proto_epoch {
		if o.kind != .Set || obj_proto(vm, o) != vm.protos[.Set] || obj_shape(vm, o).count != 0 { return false }
		proto, iterator := vm.protos[.Set], vm.protos[.Set_Iterator]
		for name, i in ([4]Key{vm.names.has, vm.names.keys, vm.names.size, vm.names.next}) {
			slot, attrs, found := slot_find(vm, i == 3 ? iterator : proto, name)
			if !found || (.Accessor in attrs) != (i == 2) { return false }
			g.slots[i] = slot
		}
		for p := iterator; p != nil; p = obj_proto(vm, p) {
			if p.kind == .Proxy { return false }
			if _, _, closes := slot_find(vm, p, vm.names.return_); closes { return false }
			mark_proto_cached(vm, p)
		}
		mark_proto_cached(vm, proto)
		g.shape, g.epoch = o.shape, cache_epoch(vm)
	}
	return is_native(g.slots[0]^, set_proto_has) && g.slots[1]^ == vm.builtins.set_values && is_native((^Accessor)(uintptr(g.slots[2]^)).get, size_getter(.Set)) && g.slots[3]^ == vm.builtins.iter_methods[.Set_Values].next
}

Set_Guard :: struct { shape, epoch: u32, slots: [4]^Value }

@(private="file") Set_Keys :: struct { set: ^Collection, cursor: Cursor, it: Iter_Record }

@(private="file")
keys_next :: #force_inline proc "contextless" (vm: ^VM, k: ^Set_Keys) -> (v: Value, done: bool, ok: bool) {
	if k.set == nil { return iter_step(vm, k.it.iter, k.it.next) }
	e := cursor_next(&k.cursor, k.set, Set_Entry)
	return e == nil ? UNDEFINED : e.key, e == nil, true
}

@(private="file")
keys_close :: proc "contextless" (vm: ^VM, k: ^Set_Keys) -> bool {
	if k.set == nil { return iterator_close(vm, k.it.iter) }
	cursor_close(&k.cursor, k.set, Set_Entry)
	return true
}

@(private="file")
record_has :: #force_inline proc "contextless" (vm: ^VM, r: ^Set_Record, v: Value) -> (has: bool, ok: bool) {
	if r.fast != nil { return collection_has(vm, r.fast, Set_Entry, v), true }
	x := call(vm, r.has, r.obj, v) or_return
	return to_bool(x), true
}

@(private="file")
record_keys :: proc "contextless" (vm: ^VM, r: ^Set_Record) -> (k: Set_Keys, ok: bool) {
	if r.fast != nil { return {set = r.fast, cursor = cursor_open(r.fast)}, true }
	k.it.iter = call(vm, r.keys, r.obj) or_return
	if !is_object(k.it.iter) { throw_type(vm, "%s is not an object", k.it.iter); return }
	k.it.next = get(vm, k.it.iter, vm.names.next) or_return
	return k, true
}

@(private="file")
set_operands :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (s: ^Collection, r: Set_Record, ok: bool) {
	if !is_kind(this, .Set) { receiver_error(vm, this); return }
	s = as_collection(this)
	r = set_record(vm, arg(args, argc, 0)) or_return
	return s, r, true
}

set_proto_union :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	s, r := set_operands(vm, this, args, argc) or_return
	it := record_keys(vm, &r) or_return
	out := collection_clone(vm, s, Set_Entry, .Set, vm.protos[.Set]) or_return
	for {
		v, done := keys_next(vm, &it) or_return
		if done { return from_cell(out), true }
		set_put(vm, out, v) or_return
	}
}

set_proto_intersection :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	s, r := set_operands(vm, this, args, argc) or_return
	if f64(s.size) <= r.size {
		out := collection_new(vm, .Set, vm.protos[.Set])
		c := cursor_open(s)
		for {
			e := cursor_next(&c, s, Set_Entry)
			if e == nil { return from_cell(out), true }
			v := e.key
			has := record_has(vm, &r, v) or_return
			if has { set_put(vm, out, v) or_return }
		}
	}
	it := record_keys(vm, &r) or_return
	out := collection_new(vm, .Set, vm.protos[.Set])
	for {
		v, done := keys_next(vm, &it) or_return
		if done { return from_cell(out), true }
		if collection_has(vm, s, Set_Entry, v) { set_put(vm, out, v) or_return }
	}
}

set_proto_difference :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	s, r := set_operands(vm, this, args, argc) or_return
	if f64(s.size) <= r.size {
		out := collection_clone(vm, s, Set_Entry, .Set, vm.protos[.Set]) or_return
		c := cursor_open(out)
		for {
			e := cursor_next(&c, out, Set_Entry)
			if e == nil { return from_cell(out), true }
			v := e.key
			has := record_has(vm, &r, v) or_return
			if has { collection_remove(vm, out, Set_Entry, v) }
		}
	}
	it := record_keys(vm, &r) or_return
	out := collection_clone(vm, s, Set_Entry, .Set, vm.protos[.Set]) or_return
	for {
		v, done := keys_next(vm, &it) or_return
		if done { return from_cell(out), true }
		collection_remove(vm, out, Set_Entry, v)
	}
}

set_proto_symmetric_difference :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	s, r := set_operands(vm, this, args, argc) or_return
	it := record_keys(vm, &r) or_return
	out := collection_clone(vm, s, Set_Entry, .Set, vm.protos[.Set]) or_return
	for {
		v, done := keys_next(vm, &it) or_return
		if done { return from_cell(out), true }
		if collection_has(vm, s, Set_Entry, v) {
			collection_remove(vm, out, Set_Entry, v)
		} else {
			set_put(vm, out, v) or_return
		}
	}
}

set_proto_is_subset_of :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	s, r := set_operands(vm, this, args, argc) or_return
	if f64(s.size) > r.size { return FALSE, true }
	c := cursor_open(s)
	for {
		e := cursor_next(&c, s, Set_Entry)
		if e == nil { return TRUE, true }
		has := record_has(vm, &r, e.key) or_return
		if !has {
			cursor_close(&c, s, Set_Entry)
			return FALSE, true
		}
	}
}

set_proto_is_superset_of :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	s, r := set_operands(vm, this, args, argc) or_return
	if f64(s.size) < r.size { return FALSE, true }
	it := record_keys(vm, &r) or_return
	for {
		v, done := keys_next(vm, &it) or_return
		if done { return TRUE, true }
		if !collection_has(vm, s, Set_Entry, v) { return FALSE, keys_close(vm, &it) }
	}
}

set_proto_is_disjoint_from :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	s, r := set_operands(vm, this, args, argc) or_return
	if f64(s.size) <= r.size {
		c := cursor_open(s)
		for {
			e := cursor_next(&c, s, Set_Entry)
			if e == nil { return TRUE, true }
			has := record_has(vm, &r, e.key) or_return
			if has {
				cursor_close(&c, s, Set_Entry)
				return FALSE, true
			}
		}
	}
	it := record_keys(vm, &r) or_return
	for {
		v, done := keys_next(vm, &it) or_return
		if done { return TRUE, true }
		if collection_has(vm, s, Set_Entry, v) { return FALSE, keys_close(vm, &it) }
	}
}

@(private="file")
weak_find :: #force_inline proc "contextless" (m: ^Collection, $E: typeid, key: Value) -> ^E {
	if !is_cell(key) || cell_kind(key) == .String || cell_kind(key) == .BigInt { return nil }
	e, _ := find_identity(m, E, key)
	return e
}

@(private="file")
invalid_weak_key :: #force_no_inline proc "contextless" (vm: ^VM, key: Value) -> (Value, bool) {
	return throw_type(vm, "%s cannot be held weakly", key)
}

weak_map_get :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	if !is_kind(this, .Weak_Map) { return receiver_error(vm, this) }
	m := as_collection(this)
	e := weak_find(m, Map_Entry, arg(args, argc, 0))
	return e == nil ? UNDEFINED : e.value, true
}

weak_map_set :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	if !is_kind(this, .Weak_Map) { return receiver_error(vm, this) }
	m := as_collection(this)
	key := arg(args, argc, 0)
	if !can_be_held_weakly(key) { return invalid_weak_key(vm, key) }
	return this, map_put(vm, m, key, arg(args, argc, 1))
}

weak_set_add :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	if !is_kind(this, .Weak_Set) { return receiver_error(vm, this) }
	m := as_collection(this)
	key := arg(args, argc, 0)
	if !can_be_held_weakly(key) { return invalid_weak_key(vm, key) }
	return this, set_put(vm, m, key)
}

@(private="file")
weak_has :: proc "contextless" ($K: Kind, $E: typeid) -> Native_Fn {
	return proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
		if !is_kind(this, K) { return receiver_error(vm, this) }
		m := as_collection(this)
		return from_bool(weak_find(m, E, arg(args, argc, 0)) != nil), true
	}
}

@(private="file")
weak_delete :: proc "contextless" ($K: Kind, $E: typeid) -> Native_Fn {
	return proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
		if !is_kind(this, K) { return receiver_error(vm, this) }
		m := as_collection(this)
		return from_bool(collection_remove(vm, m, E, arg(args, argc, 0))), true
	}
}

weak_map_get_or_insert :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	if !is_kind(this, .Weak_Map) { return receiver_error(vm, this) }
	m := as_collection(this)
	key, value := arg(args, argc, 0), arg(args, argc, 1)
	if !can_be_held_weakly(key) { return invalid_weak_key(vm, key) }
	if e := weak_find(m, Map_Entry, key); e != nil { return e.value, true }
	return value, map_put(vm, m, key, value)
}

weak_map_get_or_insert_computed :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	if !is_kind(this, .Weak_Map) { return receiver_error(vm, this) }
	m := as_collection(this)
	key, fn := arg(args, argc, 0), arg(args, argc, 1)
	if !can_be_held_weakly(key) { return invalid_weak_key(vm, key) }
	require_callable(vm, fn) or_return
	if e := weak_find(m, Map_Entry, key); e != nil { return e.value, true }
	value := call(vm, fn, UNDEFINED, key) or_return
	return value, map_put(vm, m, key, value)
}

@(private="file")
weak_ref_keep :: proc "contextless" (vm: ^VM, r: ^Weak_Ref) {
	r.kept = vm.heap.kept_epoch + 1
	gc_keep_alive(vm, as_cell(r.target))
}

weak_ref_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	target := arg(args, argc, 0)
	if !can_be_held_weakly(target) { return invalid_weak_key(vm, target) }
	proto := proto_from_ctor(vm, this, .Weak_Ref) or_return
	r := (^Weak_Ref)(new_object_kind(vm, .Weak_Ref, size_of(Weak_Ref), proto))
	r.target = target
	weak_ref_keep(vm, r)
	return from_cell(r), true
}

weak_ref_deref :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	if !is_kind(this, .Weak_Ref) { return receiver_error(vm, this) }
	r := (^Weak_Ref)(as_object(this))
	if is_cell(r.target) && gc_is_dead(vm, as_cell(r.target)) { r.target = UNDEFINED }
	if r.target != UNDEFINED && r.kept != vm.heap.kept_epoch + 1 { weak_ref_keep(vm, r) }
	return r.target, true
}

@(private="file")
final_cells :: #force_inline proc "contextless" (t: ^Final_Table) -> [^]Final_Cell { return ([^]Final_Cell)(uintptr(t) + size_of(Final_Table)) }

@(private="file")
this_registry :: proc "contextless" (vm: ^VM, this: Value) -> (r: ^Finalization_Registry, ok: bool) {
	if !is_kind(this, .Finalization_Registry) { receiver_error(vm, this); return }
	return (^Finalization_Registry)(as_object(this)), true
}

finalization_registry_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	fn := arg(args, argc, 0)
	require_callable(vm, fn) or_return
	proto := proto_from_ctor(vm, this, .Finalization_Registry) or_return
	r := (^Finalization_Registry)(new_object_kind(vm, .Finalization_Registry, size_of(Finalization_Registry), proto))
	r.callback = fn
	return from_cell(r), true
}

@(private="file")
final_reserve :: proc "contextless" (vm: ^VM, r: ^Finalization_Registry) -> u32 {
	if r.free != 0 {
		i := r.free
		r.free = final_cells(r.table)[i].next
		return i
	}
	if r.table == nil || r.table.used == r.table.cap {
		cap := r.table == nil ? u32(4) : r.table.cap * 2
		t := (^Final_Table)(alloc(vm, size_of(Final_Table) + int(cap) * size_of(Final_Cell), .Bytes))
		t.cap = cap
		t.used = 1
		if old := r.table; old != nil {
			t.used = old.used
			intrinsics.mem_copy_non_overlapping(final_cells(t), final_cells(old), int(old.used) * size_of(Final_Cell))
		}
		r.table = t
		barrier(vm, r, from_cell(t))
		if r.free != 0 { return final_reserve(vm, r) }
	}
	i := r.table.used
	r.table.used += 1
	return i
}

finalization_registry_register :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	r := this_registry(vm, this) or_return
	target, held, token := arg(args, argc, 0), arg(args, argc, 1), arg(args, argc, 2)
	if !can_be_held_weakly(target) { return invalid_weak_key(vm, target) }
	if same_value(vm, target, held) { return throw_type(vm, "The held value must not be the target") }
	if !can_be_held_weakly(token) {
		if token != UNDEFINED { return invalid_weak_key(vm, token) }
		token = EMPTY
	}
	if token != EMPTY && r.tokens == nil {
		r.tokens = collection_new(vm, .Weak_Map, nil)
		barrier(vm, r, from_cell(r.tokens))
	}
	if r.free == 0 && r.table != nil && r.table.used == r.table.cap {
		heap_require(vm, int(r.table.cap) * 2 * size_of(Final_Cell)) or_return
	}
	i := final_reserve(vm, r)
	head := u32(0)
	if token != EMPTY {
		if v := map_lookup(vm, r.tokens, token); v != UNDEFINED { head = u32(as_int(v)) }
		map_put(vm, r.tokens, token, from_int(i32(i))) or_return
	}
	cells := final_cells(r.table)
	cells[i] = {target = target, held = held, token = token, next = head}
	if head != 0 { cells[head].prev = i }
	barrier(vm, r, target)
	barrier(vm, r, held)
	barrier(vm, r, token)
	return UNDEFINED, true
}

@(private="file")
final_free :: proc "contextless" (r: ^Finalization_Registry, i: u32) {
	cells := final_cells(r.table)
	cells[i] = {next = r.free}
	r.free = i
}

finalization_registry_unregister :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	r := this_registry(vm, this) or_return
	token := arg(args, argc, 0)
	if !can_be_held_weakly(token) { return invalid_weak_key(vm, token) }
	if r.tokens == nil { return FALSE, true }
	v := map_lookup(vm, r.tokens, token)
	if v == UNDEFINED { return FALSE, true }
	collection_remove(vm, r.tokens, Map_Entry, token)
	cells := final_cells(r.table)
	for i := u32(as_int(v)); i != 0; {
		next := cells[i].next
		if cells[i].target == EMPTY {
			cells[i].token = EMPTY
			cells[i].held = EMPTY
			cells[i].next, cells[i].prev = 0, 0
		} else {
			final_free(r, i)
		}
		i = next
	}
	return TRUE, true
}

@(private="file")
final_unlink :: proc "contextless" (vm: ^VM, r: ^Finalization_Registry, i: u32) {
	cells := final_cells(r.table)
	c := cells[i]
	if c.next != 0 { cells[c.next].prev = c.prev }
	if c.prev != 0 {
		cells[c.prev].next = c.next
	} else if c.token != EMPTY {
		e, _ := find_identity(r.tokens, Map_Entry, c.token)
		if e != nil {
			if c.next != 0 { e.value = from_int(i32(c.next)) } else { collection_remove(vm, r.tokens, Map_Entry, c.token) }
		}
	}
}

@(private="file")
finalization_job :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	r := (^Finalization_Registry)(as_object(args[0]))
	r.scheduled = false
	for r.ready != 0 {
		i := r.ready
		c := final_cells(r.table)[i]
		r.ready = c.ready
		final_unlink(vm, r, i)
		final_free(r, i)
		if c.held == EMPTY { continue }
		if _, called := call(vm, r.callback, UNDEFINED, c.held); !called {
			if r.ready != 0 && !r.scheduled {
				r.scheduled = true
				enqueue_job(vm, finalization_job, from_cell(r))
			}
			return EXC, false
		}
	}
	return UNDEFINED, true
}

@(private="file")
weak_ref_trace :: proc "contextless" (vm: ^VM, o: ^Object, weak: bool) {
	if !weak || vm.heap.kept_lost { mark_value(&vm.heap, (^Weak_Ref)(o).target) }
}

@(private="file")
weak_ref_sweep :: proc "contextless" (vm: ^VM, o: ^Object) {
	r := (^Weak_Ref)(o)
	if is_cell(r.target) && !gc_is_live(vm, as_cell(r.target)) { r.target = UNDEFINED }
}

@(private="file")
registry_trace :: proc "contextless" (vm: ^VM, o: ^Object, weak: bool) {
	h := &vm.heap
	r := (^Finalization_Registry)(o)
	mark_value(h, r.callback)
	mark_cell(h, r.tokens)
	if r.table == nil { return }
	mark_cell(h, r.table)
	cells := final_cells(r.table)
	for i in 1 ..< r.table.used {
		mark_value(h, cells[i].held)
		if !weak {
			mark_value(h, cells[i].target)
			mark_value(h, cells[i].token)
		}
	}
}

@(private="file")
registry_sweep :: proc "contextless" (vm: ^VM, o: ^Object) {
	r := (^Finalization_Registry)(o)
	if r.table == nil { return }
	cells := final_cells(r.table)
	for i in 1 ..< r.table.used {
		c := &cells[i]
		if is_cell(c.token) && !gc_is_live(vm, as_cell(c.token)) { c.token = EMPTY }
		if is_cell(c.target) && !gc_is_live(vm, as_cell(c.target)) {
			c.target = EMPTY
			c.ready = r.ready
			r.ready = i
		}
	}
	if r.ready != 0 && !r.scheduled { r.scheduled = gc_after(vm, finalization_job, r) }
}

@(private="file")
define :: proc "contextless" (vm: ^VM, p: Proto, name: string, length: int, construct_fn: Native_Fn, build_proto: Builder, build: Builder = build_ctor) {
	object_lazy(vm, vm.protos[.Object], build_proto, p)
	ctor_global(vm, p, name, length, nil, construct_fn, build)
}

@(private = "file")
methods_open :: proc "contextless" (vm: ^VM, o: ^Object, specs: []Fn_Spec, more := 0) {
	p := proto_open(vm, o, len(specs) + 1 + more)
	def_fns(vm, o, specs)
	put(vm, o, vm.names.Symbol_toStringTag, from_cell((^Native_Function)(vm.ctors[p]).name), {.Configurable})
}

@(private = "file", rodata)
REGISTRY_METHODS := [?]Fn_Spec{
	{"register", 2, finalization_registry_register},
	{"unregister", 1, finalization_registry_unregister},
}

@(private = "file")
build_map_ctor :: proc "contextless" (vm: ^VM, o: ^Object) {
	ctor_open(vm, o, 2)
	def_species(vm, o)
	def_fn(vm, o, "groupBy", 2, map_group_by)
}

@(private = "file")
build_map_proto :: proc "contextless" (vm: ^VM, o: ^Object) {
	methods := [?]Fn_Spec{
		{"get", 1, map_proto_get},
		{"set", 2, map_proto_set},
		{"has", 1, map_proto_has},
		{"delete", 1, map_proto_delete},
		{"clear", 0, clear_method(.Map)},
		{"forEach", 1, for_each_method(.Map, Map_Entry)},
		{"keys", 0, iterator_method(.Map, .Map_Iterator, .Map_Keys)},
		{"values", 0, iterator_method(.Map, .Map_Iterator, .Map_Values)},
		{"getOrInsert", 2, map_proto_get_or_insert},
		{"getOrInsertComputed", 2, map_proto_get_or_insert_computed},
	}
	methods_open(vm, o, methods[:], 3)
	entries := def_fn(vm, o, "entries", 0, iterator_method(.Map, .Map_Iterator, .Map_Entries))
	put(vm, o, vm.names.Symbol_iterator, from_cell(entries), ATTR_HIDDEN)
	vm.builtins.map_entries = from_cell(entries)
	def_getter(vm, o, "size", size_getter(.Map))
}

@(private = "file")
build_map_iterator :: proc "contextless" (vm: ^VM, o: ^Object) { iterator_open(vm, o, "Map Iterator", {.Map_Keys, .Map_Values, .Map_Entries}, map_iterator_step) }

@(private = "file")
build_set_ctor :: proc "contextless" (vm: ^VM, o: ^Object) {
	ctor_open(vm, o, 1)
	def_species(vm, o)
}

@(private = "file")
build_set_proto :: proc "contextless" (vm: ^VM, o: ^Object) {
	methods := [?]Fn_Spec{
		{"has", 1, set_proto_has},
		{"add", 1, set_proto_add},
		{"delete", 1, set_proto_delete},
		{"clear", 0, clear_method(.Set)},
		{"forEach", 1, for_each_method(.Set, Set_Entry)},
		{"entries", 0, iterator_method(.Set, .Set_Iterator, .Set_Entries)},
		{"union", 1, set_proto_union},
		{"intersection", 1, set_proto_intersection},
		{"difference", 1, set_proto_difference},
		{"symmetricDifference", 1, set_proto_symmetric_difference},
		{"isSubsetOf", 1, set_proto_is_subset_of},
		{"isSupersetOf", 1, set_proto_is_superset_of},
		{"isDisjointFrom", 1, set_proto_is_disjoint_from},
	}
	methods_open(vm, o, methods[:], 4)
	values := from_cell(def_fn(vm, o, "values", 0, iterator_method(.Set, .Set_Iterator, .Set_Values)))
	put(vm, o, vm.names.keys, values, ATTR_HIDDEN)
	put(vm, o, vm.names.Symbol_iterator, values, ATTR_HIDDEN)
	vm.builtins.set_values = values
	def_getter(vm, o, "size", size_getter(.Set))
}

@(private = "file")
build_set_iterator :: proc "contextless" (vm: ^VM, o: ^Object) { iterator_open(vm, o, "Set Iterator", {.Set_Values, .Set_Entries}, set_iterator_step) }

@(private = "file")
build_weak_map_proto :: proc "contextless" (vm: ^VM, o: ^Object) {
	methods := [?]Fn_Spec{
		{"delete", 1, weak_delete(.Weak_Map, Map_Entry)},
		{"get", 1, weak_map_get},
		{"set", 2, weak_map_set},
		{"has", 1, weak_has(.Weak_Map, Map_Entry)},
		{"getOrInsert", 2, weak_map_get_or_insert},
		{"getOrInsertComputed", 2, weak_map_get_or_insert_computed},
	}
	methods_open(vm, o, methods[:])
}
@(private = "file")
build_weak_set_proto :: proc "contextless" (vm: ^VM, o: ^Object) {
	methods := [?]Fn_Spec{
		{"delete", 1, weak_delete(.Weak_Set, Set_Entry)},
		{"has", 1, weak_has(.Weak_Set, Set_Entry)},
		{"add", 1, weak_set_add},
	}
	methods_open(vm, o, methods[:])
}
@(private = "file")
build_weak_ref_proto :: proc "contextless" (vm: ^VM, o: ^Object) { methods_open(vm, o, {{"deref", 0, weak_ref_deref}}) }
@(private = "file")
build_registry_proto :: proc "contextless" (vm: ^VM, o: ^Object) { methods_open(vm, o, REGISTRY_METHODS[:]) }

init_collections :: proc(vm: ^VM) {
	collections_gc_init(vm)
	gc_hooks(vm, .Weak_Ref, {trace = weak_ref_trace, sweep = weak_ref_sweep})
	gc_hooks(vm, .Finalization_Registry, {trace = registry_trace, sweep = registry_sweep})
	define(vm, .Map, "Map", 0, constructor(.Map, .Map, map_proto_set), build_map_proto, build_map_ctor)
	define(vm, .Set, "Set", 0, constructor(.Set, .Set, set_proto_add), build_set_proto, build_set_ctor)
	object_lazy(vm, vm.protos[.Iterator], build_map_iterator, .Map_Iterator)
	object_lazy(vm, vm.protos[.Iterator], build_set_iterator, .Set_Iterator)
	define(vm, .Weak_Map, "WeakMap", 0, constructor(.Weak_Map, .Weak_Map, weak_map_set), build_weak_map_proto)
	define(vm, .Weak_Set, "WeakSet", 0, constructor(.Weak_Set, .Weak_Set, weak_set_add), build_weak_set_proto)
	define(vm, .Weak_Ref, "WeakRef", 1, weak_ref_construct, build_weak_ref_proto)
	define(vm, .Finalization_Registry, "FinalizationRegistry", 1, finalization_registry_construct, build_registry_proto)
}
