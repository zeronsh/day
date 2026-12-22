package heap_stress

import "base:intrinsics"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import day "../../src"

when day.ASAN {
	@(export, link_name = "__asan_default_options")
	asan_default_options :: proc "c" () -> cstring { return "detect_stack_use_after_return=0:detect_leaks=0" }
}

SLOTS :: 48
NAMES :: 160
TEXTS :: 32

Model :: struct {
	array:  bool,
	frozen: bool,
	named:  map[int]int,
	elems:  map[u32]int,
	len:    u32,
}
Table_Model :: struct { entries: map[int]int, order: [dynamic]int }

State :: struct {
	vm:      ^day.VM,
	rng:     u64,
	seed:    u64,
	op:      int,
	next_id: int,
	last:    int,
	roots:   ^day.Object,
	objects: [SLOTS]Model,
	texts:   [TEXTS]string,
	table:   Table_Model,
	set:     Table_Model,
	weak:    map[int]int,
}

rnd :: proc(s: ^State, n: int) -> int {
	s.rng ~= s.rng << 13
	s.rng ~= s.rng >> 7
	s.rng ~= s.rng << 17
	return int(s.rng >> 11) % n
}

fail :: proc(s: ^State, what: string, args: ..any) -> ! {
	fmt.eprintf("FAIL seed %d op %d (kind %d): ", s.seed, s.op, s.last)
	fmt.eprintfln(what, ..args)
	os.exit(1)
}

must :: proc(s: ^State, v: day.Value, ok: bool, what: string) -> day.Value {
	if !ok { fail(s, "%s threw %s", what, day.inspect(s.vm, s.vm.exception)) }
	return v
}

text_value :: proc(s: ^State, text: string) -> day.Value { return day.from_cell(day.str_from_utf8(s.vm, text)) }

make_value :: proc(s: ^State, id: int) -> day.Value {
	vm := s.vm
	switch id % 6 {
	case 0: return day.from_int(i32(id))
	case 1: return day.box_double(f64(id) + 0.5)
	case 2: return text_value(s, fmt.tprintf("text%d", id))
	case 3:
		o := day.new_object(vm, vm.protos[.Object], id % 9)
		day.put(vm, o, day.atom(vm, "id"), text_value(s, fmt.tprintf("inner%d", id)))
		return day.from_cell(o)
	case 4:
		a := day.new_array(vm, 0)
		for i in 0 ..< id % 40 { day.array_push(vm, a, day.from_int(i32(i))) }
		day.array_push(vm, a, text_value(s, fmt.tprintf("last%d", id)))
		return day.from_cell(a)
	}
	left := day.str_from_utf8(vm, fmt.tprintf("a rope long enough to stay a rope %d ", id))
	right := day.str_from_utf8(vm, fmt.tprintf("with \u2603 right half %d", id))
	r, ok := day.str_concat(vm, left, right)
	return must(s, day.from_cell(r), ok, "concat")
}

check_text :: proc(s: ^State, v: day.Value, want: string) {
	if !day.is_string(v) { fail(s, "expected the string %q, got %x", want, u64(v)) }
	got := day.str_to_utf8(s.vm, day.as_string(v), context.temp_allocator)
	if got != want { fail(s, "expected %q, got %q", want, got) }
}

check_value :: proc(s: ^State, v: day.Value, id: int) {
	vm := s.vm
	switch id % 6 {
	case 0: if v != day.from_int(i32(id)) { fail(s, "int %d is %x", id, u64(v)) }
	case 1: if v != day.box_double(f64(id) + 0.5) { fail(s, "double %d is %x", id, u64(v)) }
	case 2: check_text(s, v, fmt.tprintf("text%d", id))
	case 3:
		if !day.is_object(v) { fail(s, "object %d is %x", id, u64(v)) }
		x, ok := day.get(vm, v, day.atom(vm, "id"))
		check_text(s, must(s, x, ok, "get id"), fmt.tprintf("inner%d", id))
	case 4:
		if !day.is_kind(v, .Array) { fail(s, "array %d is %x", id, u64(v)) }
		a := day.as_object(v)
		n := id % 40
		if int(day.elem_hdr(a).len) != n + 1 { fail(s, "array %d has length %d", id, day.elem_hdr(a).len) }
		for i in 0 ..< n { if a.bf[i] != day.from_int(i32(i)) { fail(s, "array %d element %d is %x", id, i, u64(a.bf[i])) } }
		check_text(s, a.bf[n], fmt.tprintf("last%d", id))
	case 5: check_text(s, v, fmt.tprintf("a rope long enough to stay a rope %d with \u2603 right half %d", id, id))
	}
}

name_key :: proc(s: ^State, n: int) -> day.Key { return day.atom(s.vm, fmt.tprintf("name%d", n)) }

root_slot :: proc(s: ^State, i: int, v: day.Value) {
	s.roots.bf[i] = v
	day.barrier(s.vm, s.roots, v)
}

object_at :: proc(s: ^State, i: int) -> ^day.Object { return day.as_object(s.roots.bf[i]) }

invoke :: proc(s: ^State, o: day.Value, name: string, args: ..day.Value) -> day.Value {
	f, ok := day.get(s.vm, o, day.atom(s.vm, name))
	must(s, f, ok, name)
	v: day.Value
	v, ok = day.call(s.vm, f, o, ..args)
	return must(s, v, ok, name)
}

fresh_id :: proc(s: ^State) -> int { s.next_id += 1; return s.next_id }

replace_object :: proc(s: ^State, i: int) {
	m := &s.objects[i]
	delete(m.named)
	delete(m.elems)
	m^ = {array = rnd(s, 2) == 0}
	vm := s.vm
	o: ^day.Object
	if m.array {
		n := rnd(s, 3) == 0 ? rnd(s, 60) : 0
		o = day.new_array(vm, 0, u32(n))
	} else { o = day.new_object(vm, rnd(s, 4) == 0 ? nil : vm.protos[.Object], rnd(s, 12)) }
	root_slot(s, i, day.from_cell(o))
}

check_object :: proc(s: ^State, i: int) {
	vm := s.vm
	m := &s.objects[i]
	o := object_at(s, i)
	for n, id in m.named {
		own, ok := day.get_own(vm, o, name_key(s, n))
		if !ok || !own.found { fail(s, "object %d lost name%d", i, n) }
		check_value(s, own.value, id)
	}
	for at, id in m.elems {
		own, ok := day.get_own(vm, o, day.key_from_index(at))
		if !ok || !own.found { fail(s, "object %d lost element %d", i, at) }
		check_value(s, own.value, id)
	}
	if m.array && day.elem_hdr(o).len != m.len { fail(s, "array %d has length %d, not %d", i, day.elem_hdr(o).len, m.len) }
	keys, ok := day.own_keys(vm, o, .Strings)
	if !ok { fail(s, "own_keys threw") }
	want := len(m.named) + len(m.elems) + (m.array ? 1 : 0)
	if int(day.elem_hdr(keys).len) != want { fail(s, "object %d has %d keys, not %d", i, day.elem_hdr(keys).len, want) }
}

store_element :: proc(s: ^State, i: int, at: u32) {
	m := &s.objects[i]
	id := fresh_id(s)
	v := make_value(s, id)
	if !day.set(s.vm, s.roots.bf[i], day.key_from_index(at), v, false) { fail(s, "set element threw") }
	if m.frozen { return }
	m.elems[at] = id
	if m.array { m.len = max(m.len, at + 1) }
}

shift_model :: proc(m: ^Model, by: int, from: u32 = 0) {
	moved: map[u32]int
	for at, id in m.elems {
		if at < from { moved[at] = id; continue }
		to := int(at) + by
		if to >= int(from) { moved[u32(to)] = id }
	}
	delete(m.elems)
	m.elems = moved
	m.len = u32(max(0, int(m.len) + by))
}

step_object :: proc(s: ^State) {
	vm := s.vm
	i := rnd(s, SLOTS)
	m := &s.objects[i]
	kind := rnd(s, 19)
	s.last = kind
	switch kind {
	case 17: day.shape_find(vm, day.Shape_Id(object_at(s, i).shape), name_key(s, rnd(s, NAMES)))
	case 18:
		for _ in 0 ..< rnd(s, 40) {
			if m.frozen { return }
			n, id := rnd(s, NAMES), fresh_id(s)
			if rnd(s, 2) == 0 { day.shape_find(vm, day.Shape_Id(object_at(s, i).shape), name_key(s, n)) }
			if n in m.named && rnd(s, 4) == 0 {
				if deleted, ok := day.delete_prop(vm, object_at(s, i), name_key(s, n)); !ok || !deleted { fail(s, "delete name%d", n) }
				delete_key(&m.named, n)
			} else {
				day.create_data(vm, object_at(s, i), name_key(s, n), make_value(s, id))
				m.named[n] = id
			}
		}
	case 0: replace_object(s, i)
	case 1, 2, 3:
		n := rnd(s, rnd(s, 3) == 0 ? NAMES : 12)
		id := fresh_id(s)
		if !day.set(vm, s.roots.bf[i], name_key(s, n), make_value(s, id), false) { fail(s, "set threw") }
		if !m.frozen { m.named[n] = id }
	case 4:
		n := rnd(s, NAMES)
		if len(m.named) > 0 { for k in m.named { n = k; break } }
		deleted, ok := day.delete_prop(vm, object_at(s, i), name_key(s, n))
		if !ok || (deleted == m.frozen && n in m.named) { fail(s, "delete name%d", n) }
		if !m.frozen { delete_key(&m.named, n) }
	case 5, 6: store_element(s, i, m.array ? m.len : u32(rnd(s, 40)))
	case 7: store_element(s, i, u32(rnd(s, 200)))
	case 8: store_element(s, i, u32(rnd(s, 1 << 20)))
	case 9:
		at := u32(rnd(s, int(m.len) + 40))
		for k in m.elems { at = k; break }
		_, ok := day.delete_prop(vm, object_at(s, i), day.key_from_index(at))
		if !ok { fail(s, "delete element threw") }
		if !m.frozen { delete_key(&m.elems, at) }
	case 10:
		if !m.array || m.frozen { return }
		n := u32(rnd(s, int(m.len) * 2 + 4))
		if !day.set_length(vm, object_at(s, i), i64(n)) { fail(s, "set_length threw") }
		dropped := make([dynamic]u32, context.temp_allocator)
		for at in m.elems { if at >= n { append(&dropped, at) } }
		for at in dropped { delete_key(&m.elems, at) }
		m.len = n
	case 11:
		if !m.array || m.frozen || m.len == 0 || m.len > 5000 { return }
		id, had := m.elems[0]
		v := invoke(s, s.roots.bf[i], "shift")
		if had { check_value(s, v, id) }
		delete_key(&m.elems, 0)
		shift_model(m, -1)
	case 12:
		if !m.array || m.frozen || m.len > 5000 { return }
		id := fresh_id(s)
		invoke(s, s.roots.bf[i], "unshift", make_value(s, id))
		shift_model(m, 1)
		m.elems[0] = id
	case 13:
		if m.frozen || rnd(s, 8) != 0 { return }
		must(s, 0, day.set_integrity_ordinary(vm, object_at(s, i), true), "freeze")
		m.frozen = true
	case 14:
		if m.frozen { return }
		p := day.new_object(vm, vm.protos[.Object], rnd(s, 5))
		if m.array { p = day.new_object(vm, vm.protos[.Array], 0) }
		if _, ok := day.set_prototype_of(vm, object_at(s, i), p); !ok { fail(s, "set_prototype_of threw") }
	case 15:
		if !m.array || m.frozen || m.len > 5000 { return }
		at := rnd(s, int(m.len) + 1)
		id := fresh_id(s)
		invoke(s, s.roots.bf[i], "splice", day.from_int(i32(at)), day.from_int(0), make_value(s, id))
		shift_model(m, 1, u32(at))
		m.elems[u32(at)] = id
	case 16:
		if !m.array || m.len > 5000 { return }
		copy := invoke(s, s.roots.bf[i], "slice")
		j := rnd(s, SLOTS)
		if j == i { return }
		to := &s.objects[j]
		delete(to.named)
		delete(to.elems)
		to^ = {array = true, len = m.len}
		for at, id in m.elems { to.elems[at] = id }
		root_slot(s, j, copy)
	}
}

TEXT_AT :: SLOTS
TABLE_AT :: SLOTS + TEXTS
SET_AT :: TABLE_AT + 1
WEAK_AT :: SET_AT + 1
KEYS_AT :: WEAK_AT + 1
WEAK_KEYS :: 64
ROOTS :: KEYS_AT + WEAK_KEYS

step_text :: proc(s: ^State) {
	vm := s.vm
	i, j, k := rnd(s, TEXTS), rnd(s, TEXTS), rnd(s, TEXTS)
	kind := rnd(s, 5)
	s.last = 100 + kind
	result: string
	v: day.Value
	switch kind {
	case 0:
		result = fmt.aprintf("fresh%d", fresh_id(s))
		v = text_value(s, result)
	case 1:
		if len(s.texts[j]) + len(s.texts[k]) > 6000 { return }
		c, ok := day.str_concat(vm, day.as_string(s.roots.bf[TEXT_AT + j]), day.as_string(s.roots.bf[TEXT_AT + k]))
		v = must(s, day.from_cell(c), ok, "concat")
		result = strings.concatenate({s.texts[j], s.texts[k]})
	case 2:
		n := len(s.texts[j])
		from := rnd(s, n + 1)
		to := from + rnd(s, n - from + 1)
		v = day.from_cell(day.str_slice(vm, day.as_string(s.roots.bf[TEXT_AT + j]), from, to))
		result = strings.clone(s.texts[j][from:to])
	case 3:
		key := day.key_from_str(vm, day.as_string(s.roots.bf[TEXT_AT + j]))
		v = day.key_to_value(vm, key)
		result = strings.clone(s.texts[j])
	case 4:
		if len(s.texts[j]) > 1000 { return }
		v = invoke(s, s.roots.bf[TEXT_AT + j], "toUpperCase")
		result = strings.to_upper(s.texts[j])
	}
	delete(s.texts[i])
	s.texts[i] = result
	root_slot(s, TEXT_AT + i, v)
}

table_key :: proc(s: ^State, n: int) -> day.Value {
	switch n % 3 {
	case 0: return day.from_int(i32(n))
	case 1: return text_value(s, fmt.tprintf("key %d", n))
	}
	return day.box_double(f64(n) + 0.25)
}

order_remove :: proc(m: ^Table_Model, n: int) {
	if at, found := slice.linear_search(m.order[:], n); found { ordered_remove(&m.order, at) }
}

step_table :: proc(s: ^State) {
	vm := s.vm
	kind := rnd(s, 8)
	s.last = 200 + kind
	n := rnd(s, 400)
	table, set := s.roots.bf[TABLE_AT], s.roots.bf[SET_AT]
	switch kind {
	case 0, 1, 2:
		id := fresh_id(s)
		key := table_key(s, n)
		invoke(s, table, "set", key, make_value(s, id))
		if n not_in s.table.entries { append(&s.table.order, n) }
		s.table.entries[n] = id
	case 3:
		had := invoke(s, table, "delete", table_key(s, n)) == day.TRUE
		if had != (n in s.table.entries) { fail(s, "map delete %d", n) }
		delete_key(&s.table.entries, n)
		order_remove(&s.table, n)
	case 4:
		v := invoke(s, table, "get", table_key(s, n))
		if id, found := s.table.entries[n]; found { check_value(s, v, id) } else if v != day.UNDEFINED { fail(s, "map has %d", n) }
	case 5:
		invoke(s, set, "add", table_key(s, n))
		if n not_in s.set.entries { append(&s.set.order, n) }
		s.set.entries[n] = 0
	case 6:
		invoke(s, set, "delete", table_key(s, n))
		delete_key(&s.set.entries, n)
		order_remove(&s.set, n)
	case 7:
		if rnd(s, 40) != 0 { return }
		invoke(s, table, "clear")
		clear(&s.table.entries)
		clear(&s.table.order)
	}
}

check_table :: proc(s: ^State) {
	it := invoke(s, s.roots.bf[TABLE_AT], "values")
	for n in s.table.order {
		r := invoke(s, it, "next")
		v, ok := day.get(s.vm, r, s.vm.names.value)
		check_value(s, must(s, v, ok, "value"), s.table.entries[n])
	}
	r := invoke(s, it, "next")
	if d, _ := day.get(s.vm, r, s.vm.names.done); d != day.TRUE { fail(s, "map has extra entries") }
	size, _ := day.get(s.vm, s.roots.bf[SET_AT], s.vm.names.size)
	if size != day.from_int(i32(len(s.set.order))) { fail(s, "set size") }
	for n in s.set.order { if invoke(s, s.roots.bf[SET_AT], "has", table_key(s, n)) != day.TRUE { fail(s, "set lost %d", n) } }
}

step_weak :: proc(s: ^State) {
	vm := s.vm
	i := rnd(s, WEAK_KEYS)
	s.last = 300
	if rnd(s, 2) == 0 || s.roots.bf[KEYS_AT + i] == day.UNDEFINED {
		root_slot(s, KEYS_AT + i, day.from_cell(day.new_object(vm, vm.protos[.Object], 1)))
		id := fresh_id(s)
		value := make_value(s, id)
		if rnd(s, 3) == 0 {
			chained := day.new_object(vm, vm.protos[.Object], 1)
			invoke(s, s.roots.bf[WEAK_AT], "set", day.from_cell(chained), value)
			hold := day.new_array(vm, 0)
			day.array_push(vm, hold, day.from_cell(chained))
			invoke(s, s.roots.bf[WEAK_AT], "set", s.roots.bf[KEYS_AT + i], day.from_cell(hold))
			s.weak[i] = -id
		} else {
			invoke(s, s.roots.bf[WEAK_AT], "set", s.roots.bf[KEYS_AT + i], value)
			s.weak[i] = id
		}
		return
	}
	v := invoke(s, s.roots.bf[WEAK_AT], "get", s.roots.bf[KEYS_AT + i])
	id := s.weak[i]
	if id < 0 {
		if !day.is_kind(v, .Array) { fail(s, "weak chain %d is %x", i, u64(v)) }
		v = invoke(s, s.roots.bf[WEAK_AT], "get", day.as_object(v).bf[0])
	}
	check_value(s, v, abs(id))
}

construct :: proc(s: ^State, p: day.Proto) -> day.Value {
	c := day.from_cell(s.vm.ctors[p])
	v, ok := day.construct(s.vm, c, c)
	return must(s, v, ok, "construct")
}

SPARSE_FROM :: 1 << 20
SPARSE_ENTRIES :: 100

@(private = "file")
sparse_fill :: #force_no_inline proc(s: ^State, i: int, from, to: u32) {
	for at in from ..< to { day.set(s.vm, s.roots.bf[i], day.key_from_index(SPARSE_FROM + at), day.from_int(i32(at)), false) }
}

@(private = "file")
sparse_text :: #force_no_inline proc(s: ^State, i: int) {
	text := make([]u8, 1 << 17, context.temp_allocator)
	slice.fill(text, 'x')
	day.set(s.vm, s.roots.bf[i], day.key_from_index(SPARSE_FROM), text_value(s, string(text)), false)
}

replaced_sparse :: proc(s: ^State) {
	root_slot(s, 0, day.from_cell(day.new_array(s.vm, 0)))
	sparse_fill(s, 0, 0, 3)
	table: ^day.Sparse
	intrinsics.volatile_store(&table, day.obj_sparse(object_at(s, 0)))
	day.gc_collect(s.vm, true)
	sparse_text(s, 0)
	sparse_fill(s, 0, 1, SPARSE_ENTRIES)
	sparse_fill(s, 0, 0, 1)
	if day.obj_sparse(object_at(s, 0)) == intrinsics.volatile_load(&table) { fail(s, "the sparse table was not replaced") }
	day.gc_collect(s.vm, false)
	day.gc_collect(s.vm, true)
	replace_object(s, 0)
}

run :: proc(seed: u64, ops: int) {
	s := new(State)
	s.vm = day.vm_create()
	s.seed = seed
	s.rng = seed * 0x9E37_79B9_7F4A_7C15 | 1
	s.roots = day.new_array(s.vm, ROOTS)
	for i in 0 ..< ROOTS { s.roots.bf[i] = day.UNDEFINED }
	day.array_push(s.vm, s.vm.builtins.host_roots, day.from_cell(s.roots))
	for i in 0 ..< SLOTS { replace_object(s, i) }
	for i in 0 ..< TEXTS {
		s.texts[i] = fmt.aprintf("start%d", i)
		root_slot(s, TEXT_AT + i, text_value(s, s.texts[i]))
	}
	root_slot(s, TABLE_AT, construct(s, .Map))
	root_slot(s, SET_AT, construct(s, .Set))
	root_slot(s, WEAK_AT, construct(s, .Weak_Map))
	replaced_sparse(s)
	for op in 1 ..= ops {
		s.op = op
		switch rnd(s, 8) {
		case 0 ..= 3: step_object(s)
		case 4, 5: step_text(s)
		case 6: step_table(s)
		case 7: step_weak(s)
		}
		if s.op % 16 == 0 { check_object(s, rnd(s, SLOTS)) }
		if s.op % 16 == 8 {
			i := rnd(s, TEXTS)
			check_text(s, s.roots.bf[TEXT_AT + i], s.texts[i])
		}
		if s.op % 1024 == 0 { check_table(s) }
		if rnd(s, 500) == 0 {
			day.gc_collect(s.vm, rnd(s, 3) == 0)
			day.heap_trim(s.vm)
		}
		free_all(context.temp_allocator)
	}
	for i in 0 ..< SLOTS { check_object(s, i) }
	for i in 0 ..< TEXTS { check_text(s, s.roots.bf[TEXT_AT + i], s.texts[i]) }
	check_table(s)
	fmt.printfln("seed %d: %d operations, %d minor and %d major collections", seed, ops, s.vm.heap.stats.minor, s.vm.heap.stats.major)
}

main :: proc() {
	seed, ops := 1, 20000
	if len(os.args) > 1 { seed, _ = strconv.parse_int(os.args[1]) }
	if len(os.args) > 2 { ops, _ = strconv.parse_int(os.args[2]) }
	run(u64(seed), ops)
}
