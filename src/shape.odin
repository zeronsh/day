package day

import "base:intrinsics"

Shape_Flag :: enum u8 { Dictionary, Cached, Sealed_Elements, Frozen_Elements, Fixed_Length, Many_Children, Unbuilt }
INLINE_CAP_MAX :: 62
SHAPE_REDEFINE :: u8(0x80)
SHAPE_MAX_SHARED :: 128
SHAPE_LINEAR_MAX :: 8
SHAPE_CHILDREN_MIN :: 8

KEY_PREVENT_EXTENSIONS :: Key(1)
KEY_SEAL :: Key(2)
KEY_FREEZE :: Key(3)
KEY_FIX_LENGTH :: Key(4)

Shape :: struct {
	using cell: Cell,
	header:     u64,
	proto:      ^Object,
	table:      ^Prop_Table,
	child:      rawptr,
	key:        Key,
	count:      u32,
	slots:      u32,
	edge:       u8,
	sflags:     bit_set[Shape_Flag; u8],
	for_kind:   Kind,
	asked:      u8,
	parent:     Shape_Id,
}
#assert(size_of(Shape) == 64)

Prop_Entry :: struct { key: Key, slot: u32, attrs: Prop_Attrs }
#assert(size_of(Prop_Entry) == 16)

Prop_Table :: struct { using cell: Cell, n, cap: u32 }

Shape_Children :: struct { using cell: Cell, n, cap: u32 }

Shape_Root :: struct { proto: ^Object, shape: ^Shape }

Shape_State :: struct {
	roots:      []Shape_Root,
	n_roots:    int,
	object:     ^Shape,
	array:      ^Shape,
	native:     ^Shape,
	blank:      ^Sparse,
	booting:    bool,
	indexed_protos: bool,
	building:   ^Object,
	room:       int,
}

Builder :: #type proc "contextless" (vm: ^VM, o: ^Object)

shapes_init :: proc(vm: ^VM) {
	vm.shapes.roots = make([]Shape_Root, 256)
}

shape_id :: #force_inline proc "contextless" (vm: ^VM, s: ^Shape) -> Shape_Id { return Shape_Id((uintptr(s) - vm.heap.base) >> GRANULE_SHIFT) }
shape_ptr :: #force_inline proc "contextless" (vm: ^VM, id: Shape_Id) -> ^Shape { return (^Shape)(vm.heap.base + uintptr(id) << GRANULE_SHIFT) }
obj_shape :: #force_inline proc "contextless" (vm: ^VM, o: ^Object) -> ^Shape { return shape_ptr(vm, Shape_Id(o.shape)) }

table_entries :: #force_inline proc "contextless" (t: ^Prop_Table) -> [^]Prop_Entry { return ([^]Prop_Entry)(uintptr(t) + size_of(Prop_Table)) }
@(private = "file") table_index :: #force_inline proc "contextless" (t: ^Prop_Table) -> [^]u32 { return ([^]u32)(uintptr(t) + size_of(Prop_Table) + uintptr(t.cap) * size_of(Prop_Entry)) }
@(private = "file") key_hash :: #force_inline proc "contextless" (k: Key) -> u32 { return u32(u64(k) >> 4 * 0x9E37_79B9_7F4A_7C15 >> 32) }

table_find :: #force_inline proc "contextless" (t: ^Prop_Table, count: u32, key: Key) -> int {
	e := table_entries(t)
	if t.cap <= SHAPE_LINEAR_MAX {
		for i in 0 ..< int(count) { if e[i].key == key { return i } }
		return -1
	}
	index := table_index(t)
	mask := t.cap * 2 - 1
	for i := key_hash(key) & mask;; i = (i + 1) & mask {
		v := index[i]
		if v == 0 { return -1 }
		if e[v - 1].key == key { return v <= count ? int(v - 1) : -1 }
	}
}

@(private = "file")
table_new :: proc "contextless" (vm: ^VM, min_cap: u32) -> ^Prop_Table {
	cap := u32(4)
	for cap < min_cap { cap *= 2 }
	size := size_of(Prop_Table) + int(cap) * size_of(Prop_Entry)
	if cap > SHAPE_LINEAR_MAX { size += int(cap) * 8 }
	t := (^Prop_Table)(alloc(vm, size, .Prop_Table))
	t.cap = cap
	return t
}

@(private = "file")
table_push :: #force_inline proc "contextless" (vm: ^VM, t: ^Prop_Table, e: Prop_Entry) {
	table_entries(t)[t.n] = e
	t.n += 1
	barrier_at(vm, t, (^Value)(&table_entries(t)[t.n - 1]), Value(e.key))
	if t.cap > SHAPE_LINEAR_MAX {
		index := table_index(t)
		mask := t.cap * 2 - 1
		i := key_hash(e.key) & mask
		for index[i] != 0 { i = (i + 1) & mask }
		index[i] = t.n
	}
}

@(private = "file")
table_copy :: proc "contextless" (vm: ^VM, t: ^Prop_Table, count, min_cap: u32) -> ^Prop_Table {
	r := table_new(vm, min_cap)
	if t != nil && r.cap == t.cap && count == t.n && t.shape == 0 {
		if t.cap > SHAPE_LINEAR_MAX {
			intrinsics.mem_copy_non_overlapping(table_index(r), table_index(t), int(t.cap) * 8)
		}
		intrinsics.mem_copy_non_overlapping(table_entries(r), table_entries(t), int(count) * size_of(Prop_Entry))
		r.n = count
		barrier_cell(vm, r)
		return r
	}
	if t != nil { for e in table_entries(t)[:count] { if e.key != 0 { table_push(vm, r, e) } } }
	return r
}

shape_lookup :: #force_inline proc "contextless" (vm: ^VM, s: ^Shape, key: Key) -> (e: ^Prop_Entry, found: bool) {
	if s.count == 0 {
		if .Unbuilt not_in s.sflags { return }
		shape_build(vm, s)
	}
	i := table_find(s.table, s.count, key)
	if i < 0 { return }
	return &table_entries(s.table)[i], true
}

@(private = "file")
shape_new :: proc "contextless" (vm: ^VM, proto: ^Object, kind: Kind, inline_cap: u8, flags: bit_set[Flag; u8]) -> ^Shape {
	c, ok := run_alloc(vm, CLASS_SHAPE, size_of(Shape))
	if !ok { c = alloc_refill(vm, CLASS_SHAPE) }
	(^u64)(c)^ = u64(Kind.Shape) << 32
	s := (^Shape)(c)
	gc_tenure(vm, s)
	s.proto = proto
	s.for_kind = kind
	s.aux = inline_cap
	h := Cell{shape = u32(shape_id(vm, s)), kind = kind, flags = flags, aux = inline_cap}
	s.header = transmute(u64)h
	return s
}

object_unbuilt :: proc "contextless" (vm: ^VM, o: ^Object, proto: ^Object, build: Builder) {
	s := shape_new(vm, proto, o.kind, 0, {})
	note_proto(vm, proto)
	s.sflags = {.Dictionary, .Unbuilt}
	s.key = Key(uintptr(o))
	s.child = rawptr(build)
	cell_set_header(o, s.header)
	barrier_cell(vm, s)
}

shape_build :: #force_no_inline proc "contextless" (vm: ^VM, s: ^Shape) {
	st := &vm.shapes
	o := (^Object)(uintptr(s.key))
	build := Builder(s.child)
	was_cached, was_proto := s.sflags & {.Cached}, o.flags & {.Proto_Cached}
	booting, building, room := st.booting, st.building, st.room
	s.key, s.child = 0, nil
	s.sflags -= {.Cached, .Unbuilt}
	o.flags -= {.Proto_Cached}
	st.booting, st.building, st.room = true, o, 0
	vm.heap.disabled += 1
	build(vm, o)
	intrinsics_mark(vm, o)
	vm.heap.disabled -= 1
	when ODIN_DEBUG { assert_contextless(st.room == 0 || st.room == ool_cap_for(s, s.slots), "a builtin reserved the wrong number of properties") }
	st.booting, st.building, st.room = booting, building, room
	s.sflags += was_cached
	o.flags += was_proto
}

object_ready :: #force_inline proc "contextless" (vm: ^VM, o: ^Object) {
	if s := obj_shape(vm, o); .Unbuilt in s.sflags { shape_build(vm, s) }
}

build_open :: proc "contextless" (vm: ^VM, o: ^Object, n: int) {
	s := obj_shape(vm, o)
	s.table = table_new(vm, u32(n))
	barrier_cell(vm, s)
	vm.shapes.room = ool_cap(n)
	if h := elem_hdr(o); n > 0 { storage_grow(vm, o, vm.shapes.room, h.cap & SPARSE_CAP != 0 ? 1 : int(h.len)) }
}

@(private = "file")
root_hash :: #force_inline proc "contextless" (vm: ^VM, proto: ^Object, kind: Kind, cap: u8) -> u64 {
	at := (u64(uintptr(proto)) - u64(vm.heap.base)) >> 4
	return (at ~ u64(kind) << 32 ~ u64(cap) << 40) * 0x9E37_79B9_7F4A_7C15 >> 40
}

shape_root :: proc "contextless" (vm: ^VM, proto: ^Object, kind: Kind, inline_cap: u8) -> ^Shape {
	st := &vm.shapes
	mask := u64(len(st.roots) - 1)
	i := root_hash(vm, proto, kind, inline_cap) & mask
	for st.roots[i].shape != nil {
		s := st.roots[i].shape
		if s.proto == proto && s.for_kind == kind && s.asked == inline_cap { return s }
		i = (i + 1) & mask
	}
	s := shape_new(vm, proto, kind, inline_cap == INSTANCE_ROOT ? INSTANCE_CAP_MAX : inline_cap, {})
	s.asked = inline_cap
	note_proto(vm, proto)
	if (st.n_roots + 1) * 2 > len(st.roots) { roots_grow(vm) }
	root_insert(vm, s)
	return s
}

@(private = "file")
root_insert :: #force_inline proc "contextless" (vm: ^VM, s: ^Shape) {
	st := &vm.shapes
	mask := u64(len(st.roots) - 1)
	i := root_hash(vm, s.proto, s.for_kind, s.asked) & mask
	for st.roots[i].shape != nil { i = (i + 1) & mask }
	st.roots[i] = {s.proto, s}
	st.n_roots += 1
}

@(private = "file")
roots_grow :: #force_no_inline proc "contextless" (vm: ^VM) {
	st := &vm.shapes
	old := st.roots
	if roots, ok := try_make(vm, Shape_Root, len(old) * 2); ok {
		st.roots, st.n_roots = roots, 0
		for r in old { if r.shape != nil { root_insert(vm, r.shape) } }
		context = vm.ctx
		delete(old)
		return
	}
	if st.n_roots * 8 > len(old) * 7 { out_of_memory(vm) }
	memory_refuse(vm)
}

INSTANCE_ROOT :: 0xff
INSTANCE_CAP_MAX :: 14
INSTANCES_TALLIED :: 8

instance_root :: proc "contextless" (vm: ^VM, proto: ^Object, hint: int) -> (root: ^Shape, settled: bool) {
	s := shape_root(vm, proto, .Object, INSTANCE_ROOT)
	if s.edge == INSTANCES_TALLIED { return s, true }
	s.edge += 1
	if s.edge < INSTANCES_TALLIED { return s, false }
	shape_fit(vm, s, u8(min((max(shape_most(vm, s), hint, 2) + 1) &~ 1, INSTANCE_CAP_MAX)))
	return s, true
}

@(private = "file")
shape_most :: proc "contextless" (vm: ^VM, s: ^Shape) -> int {
	most := int(s.slots)
	for c in shape_children(vm, s) { if c != nil { most = max(most, shape_most(vm, c)) } }
	return most
}

@(private = "file")
shape_fit :: proc "contextless" (vm: ^VM, s: ^Shape, cap: u8) {
	for c in shape_children(vm, s) { if c != nil { shape_fit(vm, c, cap) } }
	h := transmute(Cell)s.header
	h.aux = cap
	s.header = transmute(u64)h
	s.aux = cap
}

@(private = "file")
shape_children :: proc "contextless" (vm: ^VM, s: ^Shape) -> []^Shape {
	if vm.heap.phase == .Purge { shape_sweep_children(vm, s) }
	if s.child == nil { return nil }
	if .Many_Children not_in s.sflags { return ([^]^Shape)(&s.child)[:1] }
	t := (^Shape_Children)(s.child)
	return children_list(t)[:t.cap]
}

roots_sweep :: proc "contextless" (vm: ^VM) {
	st := &vm.shapes
	n := len(st.roots)
	dead, first_empty := 0, -1
	for &r, i in st.roots {
		if r.shape != nil && !gc_is_marked(vm, r.shape) { r = {}; dead += 1 }
		if r.shape == nil && first_empty < 0 { first_empty = i }
	}
	if dead == 0 { return }
	st.n_roots = 0
	for k in 1 ..= n {
		r := &st.roots[(first_empty + k) & (n - 1)]
		s := r.shape
		if s == nil { continue }
		r^ = {}
		root_insert(vm, s)
	}
}

inline_cap_round :: #force_inline proc "contextless" (cap: int) -> u8 { return u8(min((cap + 1) &~ 1, INLINE_CAP_MAX)) }

shape_for :: proc "contextless" (vm: ^VM, proto: ^Object, inline_cap: int) -> Shape_Id {
	return shape_id(vm, shape_root(vm, proto, .Object, inline_cap_round(inline_cap)))
}
shape_proto :: proc "contextless" (vm: ^VM, id: Shape_Id) -> ^Object { return shape_ptr(vm, id).proto }
shape_is_live :: proc "contextless" (vm: ^VM, id: Shape_Id) -> bool { return gc_is_marked(vm, shape_ptr(vm, id)) }

shape_find :: #force_inline proc "contextless" (vm: ^VM, id: Shape_Id, key: Key) -> (slot: int, attrs: Prop_Attrs, found: bool) {
	s := shape_ptr(vm, id)
	s.sflags += {.Cached}
	e := shape_lookup(vm, s, key) or_return
	return int(e.slot), e.attrs, true
}

shape_add :: #force_inline proc "contextless" (vm: ^VM, id: Shape_Id, key: Key, attrs: Prop_Attrs) -> (next: Shape_Id, slot: int, needs_storage: bool) {
	s := shape_ptr(vm, id)
	if s.sflags & {.Dictionary, .Fixed_Length} != {} || .Non_Extensible in (transmute(Cell)s.header).flags { return }
	c := shape_extend(vm, s, key, attrs)
	if c == nil { return }
	return shape_id(vm, c), int(s.slots), ool_cap_for(s, s.slots) != ool_cap_for(c, c.slots)
}

ool_cap :: #force_inline proc "contextless" (n: int) -> int {
	if n <= 0 { return 0 }
	if n <= 5 { return 5 }
	return 1 << (64 - uint(intrinsics.count_leading_zeros(u64(n + 2)))) - 3
}
ool_cap_for :: #force_inline proc "contextless" (s: ^Shape, slots: u32) -> int { return ool_cap(int(slots) - int(s.aux)) }

@(private = "file") children_list :: #force_inline proc "contextless" (c: ^Shape_Children) -> [^]^Shape { return ([^]^Shape)(uintptr(c) + size_of(Shape_Children)) }
@(private = "file") edge_hash :: #force_inline proc "contextless" (key: Key, edge: u8) -> u32 { return key_hash(key) + u32(edge) }

@(private = "file")
shape_child :: #force_inline proc "contextless" (s: ^Shape, key: Key, edge: u8) -> ^Shape {
	if s.child == nil { return nil }
	if .Many_Children not_in s.sflags {
		c := (^Shape)(s.child)
		return c.key == key && c.edge == edge ? c : nil
	}
	t := (^Shape_Children)(s.child)
	list := children_list(t)
	mask := t.cap - 1
	for i := edge_hash(key, edge) & mask;; i = (i + 1) & mask {
		c := list[i]
		if c == nil { return nil }
		if c.key == key && c.edge == edge { return c }
	}
}

@(private = "file")
shape_next :: #force_inline proc "contextless" (vm: ^VM, s: ^Shape, key: Key, edge: u8) -> ^Shape {
	if vm.heap.phase == .Purge { shape_sweep_children(vm, s) }
	return shape_child(s, key, edge)
}

@(private = "file")
children_insert :: #force_inline proc "contextless" (t: ^Shape_Children, c: ^Shape) {
	list := children_list(t)
	mask := t.cap - 1
	i := edge_hash(c.key, c.edge) & mask
	for list[i] != nil { i = (i + 1) & mask }
	list[i] = c
	t.n += 1
}

@(private = "file")
children_new :: proc "contextless" (vm: ^VM, cap: u32) -> ^Shape_Children {
	t := (^Shape_Children)(alloc(vm, size_of(Shape_Children) + int(cap) * 8, .Bytes))
	t.cap = cap
	return t
}

@(private = "file")
shape_link :: proc "contextless" (vm: ^VM, s, c: ^Shape) {
	c.parent = shape_id(vm, s)
	barrier_cell(vm, c)
	if s.child == nil { s.child = c; return }
	t: ^Shape_Children
	if .Many_Children not_in s.sflags {
		t = children_new(vm, SHAPE_CHILDREN_MIN)
		if s.child != nil { children_insert(t, (^Shape)(s.child)) }
		s.sflags += {.Many_Children}
	} else {
		t = (^Shape_Children)(s.child)
		if (t.n + 1) * 2 > t.cap {
			bigger := children_new(vm, t.cap * 2)
			for i in 0 ..< int(t.cap) { if x := children_list(t)[i]; x != nil { children_insert(bigger, x) } }
			t = bigger
		}
	}
	s.child = t
	barrier_cell(vm, s)
	children_insert(t, c)
}

shape_extend :: proc "contextless" (vm: ^VM, s: ^Shape, key: Key, attrs: Prop_Attrs) -> ^Shape {
	edge := transmute(u8)attrs
	if c := shape_next(vm, s, key, edge); c != nil { return c }
	if s.count >= SHAPE_MAX_SHARED { return nil }
	table := s.table
	if table == nil || table.n != s.count || table.n == table.cap { table = table_copy(vm, table, s.count, s.count + 1) }
	c := shape_derive(vm, s, key, edge)
	table_push(vm, table, {key, s.slots, attrs})
	c.table = table
	c.count = s.count + 1
	c.slots = s.slots + 1
	shape_link(vm, s, c)
	return c
}

@(private = "file")
shape_derive :: #force_inline proc "contextless" (vm: ^VM, s: ^Shape, key: Key, edge: u8) -> ^Shape {
	c := shape_new(vm, s.proto, s.for_kind, s.aux, (transmute(Cell)s.header).flags)
	c.key = key
	c.edge = edge
	c.sflags = s.sflags & {.Dictionary, .Sealed_Elements, .Frozen_Elements, .Fixed_Length}
	c.table = s.table
	c.count = s.count
	c.slots = s.slots
	return c
}

@(private = "file")
shape_apply_edge :: proc "contextless" (s: ^Shape, key: Key) {
	switch key {
	case KEY_SEAL: s.sflags += {.Sealed_Elements}
	case KEY_FREEZE: s.sflags += {.Sealed_Elements, .Frozen_Elements, .Fixed_Length}
	case KEY_FIX_LENGTH: s.sflags += {.Fixed_Length}; return
	}
	h := transmute(Cell)s.header
	h.flags += {.Non_Extensible}
	s.header = transmute(u64)h
}

@(private = "file")
integrity_attrs :: #force_inline proc "contextless" (e: Prop_Entry, key: Key) -> Prop_Attrs {
	if key_is_private(e.key) || (key != KEY_SEAL && key != KEY_FREEZE) { return e.attrs }
	a := e.attrs - {.Configurable}
	if key == KEY_FREEZE && .Accessor not_in a { a -= {.Writable} }
	return a
}

shape_mark_edge :: proc "contextless" (vm: ^VM, s: ^Shape, key: Key) -> ^Shape {
	rewrite := (key == KEY_SEAL || key == KEY_FREEZE) && s.count > 0
	if .Dictionary in s.sflags {
		d := dictionary_touch(vm, s)
		shape_apply_edge(d, key)
		if rewrite { for &e in table_entries(d.table)[:d.count] { if e.key != 0 { e.attrs = integrity_attrs(e, key) } } }
		return d
	}
	if c := shape_next(vm, s, key, 0); c != nil { return c }
	table := s.table
	if rewrite {
		table = table_copy(vm, table, s.count, s.count)
		for &e in table_entries(table)[:s.count] { e.attrs = integrity_attrs(e, key) }
	}
	c := shape_derive(vm, s, key, 0)
	c.table = table
	shape_apply_edge(c, key)
	shape_link(vm, s, c)
	return c
}

shape_redefine :: proc "contextless" (vm: ^VM, s: ^Shape, key: Key, attrs: Prop_Attrs) -> ^Shape {
	if .Dictionary in s.sflags {
		d := dictionary_touch(vm, s)
		e, _ := shape_lookup(vm, d, key)
		e.attrs = attrs
		return d
	}
	edge := transmute(u8)attrs | SHAPE_REDEFINE
	if c := shape_next(vm, s, key, edge); c != nil { return c }
	table := table_copy(vm, s.table, s.count, s.count)
	table_entries(table)[table_find(table, s.count, key)].attrs = attrs
	c := shape_derive(vm, s, key, edge)
	c.table = table
	shape_link(vm, s, c)
	return c
}

shape_with_proto :: proc "contextless" (vm: ^VM, s: ^Shape, proto: ^Object) -> ^Shape {
	if .Dictionary in s.sflags {
		d := dictionary_touch(vm, s)
		d.proto = proto
		barrier_cell(vm, d)
		note_proto(vm, proto)
		return d
	}
	r := shape_root(vm, proto, s.for_kind, s.aux)
	for i in 0 ..< int(s.count) {
		e := table_entries(s.table)[i]
		r = shape_extend(vm, r, e.key, e.attrs)
	}
	if .Fixed_Length in s.sflags { r = shape_mark_edge(vm, r, KEY_FIX_LENGTH) }
	return r
}

shape_to_dictionary :: proc "contextless" (vm: ^VM, s: ^Shape) -> ^Shape {
	if .Dictionary in s.sflags { return s }
	table := table_copy(vm, s.table, s.count, s.count + 1)
	d := shape_derive(vm, s, 0, 0)
	d.sflags += {.Dictionary}
	d.table = table
	return d
}

dictionary_with_room :: proc "contextless" (vm: ^VM, s: ^Shape, room: u32) -> ^Shape {
	table := table_copy(vm, s.table, s.count, s.count + room)
	d := shape_derive(vm, s, 0, 0)
	d.sflags += {.Dictionary}
	d.table = table
	return d
}

dictionary_touch :: #force_inline proc "contextless" (vm: ^VM, s: ^Shape) -> ^Shape {
	if .Cached not_in s.sflags { return s }
	d := shape_derive(vm, s, 0, 0)
	s.table = nil
	s.count = 0
	return d
}

DICTIONARY_LARGE :: 1024
DICTIONARY_GROWTH :: 80

dictionary_admits :: proc "contextless" (vm: ^VM, s: ^Shape) -> bool {
	return s.table.n < s.table.cap && dictionary_dead(s) * 2 <= s.slots || heap_claim(vm, int(s.table.cap) * DICTIONARY_GROWTH)
}

dictionary_reserve :: proc "contextless" (vm: ^VM, s: ^Shape) -> ^Shape {
	d := dictionary_touch(vm, s)
	if d.table.n == d.table.cap {
		d.table = table_copy(vm, d.table, d.table.n, d.table.n - d.table.shape + 1)
		d.count = d.table.n
		barrier_cell(vm, d)
	}
	return d
}

dictionary_add :: proc "contextless" (vm: ^VM, d: ^Shape, key: Key, attrs: Prop_Attrs) -> ^Shape {
	table_push(vm, d.table, {key, d.slots, attrs})
	d.count = d.table.n
	d.slots += 1
	return d
}

dictionary_remove :: proc "contextless" (vm: ^VM, s: ^Shape, key: Key) -> ^Shape {
	d := dictionary_touch(vm, s)
	e, _ := shape_lookup(vm, d, key)
	e.key = 0
	e.attrs = {}
	d.table.shape += 1
	return d
}

dictionary_dead :: #force_inline proc "contextless" (s: ^Shape) -> u32 { return s.slots - (s.count - s.table.shape) }

dictionary_compact :: proc "contextless" (vm: ^VM, s: ^Shape) -> ^Shape {
	d := dictionary_touch(vm, s)
	d.table = table_copy(vm, d.table, d.count, d.count - d.table.shape + 1)
	d.count = d.table.n
	for &e, i in table_entries(d.table)[:d.count] { e.slot = u32(i) }
	d.slots = d.count
	barrier_cell(vm, d)
	return d
}

shape_trace :: proc "contextless" (vm: ^VM, s: ^Shape) {
	h := &vm.heap
	mark_cell(h, s.proto)
	mark_cell(h, s.table)
	if s.parent != 0 { mark_cell(h, shape_ptr(vm, s.parent)) }
	if s.key > KEY_FIX_LENGTH { mark_cell(h, rawptr(uintptr(s.key))) }
	if .Many_Children in s.sflags { mark_cell(h, s.child) }
}

table_trace :: proc "contextless" (h: ^Heap, t: ^Prop_Table) {
	if int(t.n) > MARK_LONG && h.verifying == nil {
		mark_long(h, t, table_entries(t))
		return
	}
	for e in table_entries(t)[:t.n] { if e.key != 0 { mark_cell(h, rawptr(uintptr(e.key))) } }
}

shapes_mark_roots :: proc "contextless" (vm: ^VM) {
	mark_cell(&vm.heap, vm.shapes.object)
	mark_cell(&vm.heap, vm.shapes.array)
	mark_cell(&vm.heap, vm.shapes.native)
	mark_cell(&vm.heap, vm.shapes.blank)
}

shapes_sweep :: proc "contextless" (vm: ^VM, from, to: int) {
	h := &vm.heap
	for b in from ..< to {
		if !shape_block(&h.blocks[b]) { continue }
		words := h.marks[b * BLOCK_MARK_WORDS:]
		for w in 0 ..< BLOCK_MARK_WORDS {
			for bits := words[w]; bits != 0; bits &= bits - 1 {
				g := uintptr(w << 6 + int(intrinsics.count_trailing_zeros(bits)))
				s := (^Shape)(h.base + uintptr(b) << BLOCK_SHIFT + g << GRANULE_SHIFT)
				if s.kind == .Shape { shape_sweep_children(vm, s) }
			}
		}
	}
}

@(private = "file")
shape_sweep_children :: proc "contextless" (vm: ^VM, s: ^Shape) {
	if s.child == nil || .Unbuilt in s.sflags { return }
	if .Many_Children not_in s.sflags {
		if !gc_is_live(vm, s.child) { s.child = nil }
		return
	}
	t := (^Shape_Children)(s.child)
	list := children_list(t)
	dead := 0
	first_empty := -1
	for i in 0 ..< int(t.cap) {
		if list[i] != nil && !gc_is_live(vm, list[i]) { list[i] = nil; dead += 1 }
		if list[i] == nil && first_empty < 0 { first_empty = i }
	}
	if dead == 0 { return }
	t.n = 0
	for k in 1 ..= int(t.cap) {
		i := (first_empty + k) & int(t.cap - 1)
		c := list[i]
		if c == nil { continue }
		list[i] = nil
		children_insert(t, c)
	}
}
