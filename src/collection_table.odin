package day

import "base:intrinsics"

HASH_MULTIPLIER :: u64(0x9e37_79b9_7f4a_7c15)
HASH_TAG_SHIFT :: 12
TABLE_MIN_LOG2 :: 3
TABLE_MAX_LOG2 :: 28
TABLE_CLEAR_IN_PLACE :: 1024

Hash_Table :: struct {
	using cell: Cell,
	next:     ^Hash_Table,
	cap:      u32,
	used:     u32,
	first:    u32,
	cursors:  u16,
	cleared:  bool,
	content:  bool,
}
Map_Entry :: struct { key, value: Value }
Set_Entry :: struct { key: Value }

Collection :: struct {
	using obj: Object,
	table:   ^Hash_Table,
	entries: rawptr,
	size:    u32,
	shift:   u32,
}

@(private = "file") Empty_Table :: struct { using table: Hash_Table, slots: [2]u32 }
@(private = "file") EMPTY_TABLE: Empty_Table

Cursor :: struct { table: ^Hash_Table, index: int }

table_slots :: #force_inline proc "contextless" (t: ^Hash_Table) -> [^]u32 { return ([^]u32)(uintptr(t) + size_of(Hash_Table)) }
table_is_static :: #force_inline proc "contextless" (t: ^Hash_Table) -> bool { return t == &EMPTY_TABLE.table }

collection_reset :: #force_inline proc "contextless" (m: ^Collection) {
	m.table = &EMPTY_TABLE.table
	m.entries = nil
	m.size = 0
	m.shift = 63
}

collection_new :: proc "contextless" (vm: ^VM, kind: Kind, proto: ^Object) -> ^Collection {
	m := (^Collection)(new_object_kind(vm, kind, size_of(Collection), proto))
	collection_reset(m)
	return m
}

str_hash :: #force_inline proc "contextless" (vm: ^VM, s: ^String) -> u32 {
	if str_flags(s) & STR_HASHED != 0 { return s.shape }
	return str_hash_slow(vm, s)
}

str_is_short :: #force_inline proc "contextless" (s: ^String) -> bool {
	return str_flags(s) & (STR_LATIN1 | STR_ROPE | STR_SLICE) == STR_LATIN1 && s.len - 1 < 16
}

str_short_equal :: #force_inline proc "contextless" (v: Value, b: ^String) -> bool {
	if !is_cell(v) || cell_kind(v) != .String { return false }
	a := as_string(v)
	if a.shape != b.shape || a.len != b.len || !str_is_short(a) || !str_is_short(b) { return false }
	x, y := ([^]u64)(str_payload(a)), ([^]u64)(str_payload(b))
	low := x[0] ~ y[0]
	bits := -(u64(a.len) * 8) & 63
	if a.len <= 8 { return low << bits == 0 }
	return low | (x[1] ~ y[1]) << bits == 0
}

@(private = "file") str_hash_slow :: #force_no_inline proc "contextless" (vm: ^VM, s: ^String) -> u32 {
	v := str_view(vm, s)
	hash: u32
	if v.l1 != nil {
		hash = hash_bytes(v.l1, v.len)
	} else if units_are_latin1(v.u16s, v.len) {
		narrow := str_view(vm, str_from_utf16(vm, v.u16s[:v.len]))
		hash = hash_bytes(narrow.l1, narrow.len)
	} else {
		hash = hash_bytes(([^]u8)(v.u16s), v.len * 2)
	}
	s.shape = hash
	str_set_flags(s, str_flags(s) | STR_HASHED)
	return hash
}

when ODIN_ARCH == .arm64 && intrinsics.has_target_feature("crc") {
	@(private = "file", default_calling_convention = "none")
	foreign _ {
		@(link_name = "llvm.aarch64.crc32cx") crc32c :: proc(crc: u32, v: u64) -> u32 ---
	}
	identity_hash :: #force_inline proc "contextless" (key: Value) -> u64 { return u64(crc32c(0, u64(key))) * HASH_MULTIPLIER }
	word_hash :: #force_inline proc "contextless" (v: u64) -> u64 { return u64(crc32c(0, v)) }
} else when ODIN_ARCH == .amd64 && intrinsics.has_target_feature("sse4.2") {
	@(private = "file", default_calling_convention = "none")
	foreign _ {
		@(link_name = "llvm.x86.sse42.crc32.64.64") crc32c :: proc(crc: u64, v: u64) -> u64 ---
	}
	identity_hash :: #force_inline proc "contextless" (key: Value) -> u64 { return crc32c(0, u64(key)) * HASH_MULTIPLIER }
	word_hash :: #force_inline proc "contextless" (v: u64) -> u64 { return crc32c(0, v) }
} else {
	identity_hash :: #force_inline proc "contextless" (key: Value) -> u64 {
		h := (u64(key) ~ u64(key) >> 32) * HASH_MULTIPLIER
		return (h ~ h >> 29) * 0xd6e8_feb8_6659_fd93
	}
	word_hash :: #force_inline proc "contextless" (v: u64) -> u64 { return u64((u32(v) ~ u32(v >> 32)) * 0x9E37_79B1) }
}

@(private = "file") content_hash :: #force_inline proc "contextless" (vm: ^VM, key: Value) -> u64 {
	if cell_kind(key) == .String { return u64(str_hash(vm, as_string(key))) * HASH_MULTIPLIER }
	b := as_bigint(key)
	h := u64(b.aux)
	limbs := big_limbs(b)
	for i in 0 ..< int(b.n) {
		h = (h ~ limbs[i]) * HASH_MULTIPLIER
		h ~= h >> 32
	}
	return h * HASH_MULTIPLIER
}

is_content_key :: #force_inline proc "contextless" (v: Value) -> bool {
	if !is_cell(v) { return false }
	k := cell_kind(v)
	return k == .String || k == .BigInt
}

normalize_key :: #force_inline proc "contextless" (v: Value) -> Value {
	return is_double(v) ? from_f64(as_double(v) + 0.0) : v
}

@(private = "file") key_hash :: #force_inline proc "contextless" (vm: ^VM, key: Value) -> u64 {
	return is_content_key(key) ? content_hash(vm, key) : identity_hash(key)
}

find_identity :: #force_inline proc "contextless" (m: ^Collection, $E: typeid, key: Value) -> (e: ^E, slot: u64) {
	h := identity_hash(key)
	mask := max(u64) >> (m.shift & 63)
	tag := u32(h >> HASH_TAG_SHIFT) &~ u32(mask)
	slots := table_slots(m.table)
	entries := ([^]E)(m.entries)
	i := h >> (m.shift & 63)
	for {
		s := slots[i]
		x := u64(s ~ tag) - 1
		if x < mask {
			e = &entries[x]
			if intrinsics.expect(e.key == key, true) { return e, i }
		}
		if s == 0 { return nil, i }
		i = (i + 1) & mask
	}
}

find_content :: #force_no_inline proc "contextless" (vm: ^VM, m: ^Collection, $E: typeid, key: Value) -> (e: ^E, slot: u64) {
	h := content_hash(vm, key)
	mask := max(u64) >> (m.shift & 63)
	tag := u32(h >> HASH_TAG_SHIFT) &~ u32(mask)
	slots := table_slots(m.table)
	entries := ([^]E)(m.entries)
	i := h >> (m.shift & 63)
	for {
		s := slots[i]
		x := u64(s ~ tag) - 1
		if x < mask {
			e = &entries[x]
			if e.key == key || (is_cell(e.key) && content_equal(vm, e.key, key)) { return e, i }
		}
		if s == 0 { return nil, i }
		i = (i + 1) & mask
	}
}

@(private = "file") content_equal :: #force_inline proc "contextless" (vm: ^VM, a, b: Value) -> bool {
	k := cell_kind(b)
	if cell_kind(a) != k { return false }
	if k == .String { return str_short_equal(a, as_string(b)) || str_eq(vm, as_string(a), as_string(b)) }
	return big_cmp(as_bigint(a), as_bigint(b)) == 0
}

collection_find :: #force_inline proc "contextless" (vm: ^VM, m: ^Collection, $E: typeid, key: Value) -> (e: ^E, slot: u64) {
	if !is_int(key) && is_content_key(key) { return find_content(vm, m, E, key) }
	return find_identity(m, E, key)
}

@(private = "file") log2_for :: proc "contextless" (live: u32) -> u32 {
	log2 := u32(TABLE_MIN_LOG2)
	for u32(1) << (log2 - 1) < live + live >> 1 + 1 { log2 += 1 }
	return log2
}

@(private = "file") retire_table :: proc "contextless" (vm: ^VM, m: ^Collection, $E: typeid, next: ^Hash_Table) {
	t := m.table
	entries := ([^]E)(m.entries)
	for i in 0 ..< t.used {
		dead := entries[i].key == EMPTY
		entries[i] = {}
		if !dead { entries[i].key = NULL }
	}
	t.kind = .Retired_Table
	t.aux = size_of(E) / size_of(Value)
	t.next = next
	barrier(vm, t, from_cell(next))
}

retired_table_trace :: proc "contextless" (h: ^Heap, t: ^Hash_Table) {
	for n := t.next; n.kind == .Retired_Table && h.verifying == nil; n = t.next {
		from := ([^]Value)(&table_slots(t)[t.cap * 2])
		to := ([^]Value)(&table_slots(n)[n.cap * 2])
		width := int(t.aux)
		at := 0
		for i in 0 ..< int(t.used) {
			if from[i * width] == EMPTY { continue }
			if at >= int(n.used) || to[at * width] == EMPTY { from[i * width] = EMPTY }
			at += 1
		}
		t.next = n.next
	}
	mark_cell(h, t.next)
}

TABLE_PRESIZE_MAX :: 64

collection_presize :: proc "contextless" (vm: ^VM, m: ^Collection, $E: typeid, n: u32) {
	n := min(n, TABLE_PRESIZE_MAX)
	if n <= 1 << (TABLE_MIN_LOG2 - 1) { return }
	collection_rehash(vm, m, E, 33 - u32(intrinsics.count_leading_zeros(n - 1)))
}

collection_rehash :: #force_no_inline proc "contextless" (vm: ^VM, m: ^Collection, $E: typeid, log2: u32) -> bool {
	if log2 > TABLE_MAX_LOG2 { return false }
	cap := u32(1) << (log2 - 1)
	old := m.table
	t := old
	if old.cap != cap || old.cursors != 0 {
		size := size_of(Hash_Table) + int(cap) * (8 + size_of(E))
		if size > HEAP_STEP && !heap_claim(vm, size) { return false }
		t = (^Hash_Table)(alloc(vm, size_of(Hash_Table) + int(cap) * (8 + size_of(E)), .Bytes))
		old = m.table
		t.cap = cap
		t.content = old.content
	} else {
		intrinsics.mem_zero(table_slots(t), int(cap) * 8)
	}
	shift := 64 - log2
	mask := u64(cap) * 2 - 1
	slots := table_slots(t)
	src := ([^]E)(m.entries)
	dst := ([^]E)(&slots[cap * 2])
	n := u32(0)
	content := t.content
	for i in old.first ..< old.used {
		e := src[i]
		if e.key == EMPTY { continue }
		h := content ? key_hash(vm, e.key) : identity_hash(e.key)
		j := h >> (shift & 63)
		for slots[j] != 0 { j = (j + 1) & mask }
		dst[n] = e
		n += 1
		slots[j] = u32(h >> HASH_TAG_SHIFT) &~ u32(mask) | n
	}
	if t != old && old.cursors != 0 {
		t.cursors = old.cursors
		retire_table(vm, m, E, t)
	}
	t.used = n
	t.first = 0
	m.table = t
	m.entries = dst
	m.shift = shift
	barrier(vm, m, from_cell(t))
	return true
}

collection_insert :: #force_inline proc "contextless" (vm: ^VM, m: ^Collection, $E: typeid, e: E, slot: u64, $CONTENT: bool) -> bool {
	slot := slot
	t := m.table
	when CONTENT { h := content_hash(vm, e.key) } else { h := identity_hash(e.key) }
	if intrinsics.expect(t.used == t.cap, false) {
		if !collection_rehash(vm, m, E, log2_for(m.size)) { return collection_full(vm) }
		t = m.table
		mask := max(u64) >> (m.shift & 63)
		slot = h >> (m.shift & 63)
		for table_slots(t)[slot] != 0 { slot = (slot + 1) & mask }
	}
	n := t.used
	([^]E)(m.entries)[n] = e
	table_slots(t)[slot] = u32(h >> HASH_TAG_SHIFT) &~ u32(max(u64) >> (m.shift & 63)) | (n + 1)
	t.used = n + 1
	m.size += 1
	when CONTENT { t.content = true }
	barrier_at(vm, m, (^Value)(&([^]E)(m.entries)[n]), e.key)
	when E == Map_Entry { barrier_at(vm, m, (^Value)(&([^]E)(m.entries)[n]), e.value) }
	return true
}

@(private = "file") collection_full :: #force_no_inline proc "contextless" (vm: ^VM) -> bool {
	if vm.heap.refused { throw_stack_overflow(vm) } else { throw_range(vm, "Map maximum size exceeded") }
	return false
}

@(private = "file") put_slow :: #force_no_inline proc "contextless" (vm: ^VM, m: ^Collection, $E: typeid, x: E) -> bool {
	x := x
	x.key = normalize_key(x.key)
	if !is_content_key(x.key) { return put_plain(vm, m, E, x) }
	e, slot := find_content(vm, m, E, x.key)
	if e == nil { return collection_insert(vm, m, E, x, slot, true) }
	when E == Map_Entry {
		e.value = x.value
		barrier_at(vm, m, &e.key, x.value)
	}
	return true
}

@(private = "file") put_plain :: #force_inline proc "contextless" (vm: ^VM, m: ^Collection, $E: typeid, x: E) -> bool {
	e, slot := find_identity(m, E, x.key)
	if e == nil { return collection_insert(vm, m, E, x, slot, false) }
	when E == Map_Entry {
		e.value = x.value
		barrier_at(vm, m, &e.key, x.value)
	}
	return true
}

collection_put :: #force_inline proc "contextless" (vm: ^VM, m: ^Collection, $E: typeid, x: E) -> bool {
	if !is_plain_key(x.key) { return put_slow(vm, m, E, x) }
	return put_plain(vm, m, E, x)
}

is_plain_key :: #force_inline proc "contextless" (v: Value) -> bool {
	if is_int(v) { return true }
	if is_cell(v) {
		k := cell_kind(v)
		return k != .String && k != .BigInt
	}
	return !is_number(v)
}

@(private = "file") find_any :: #force_no_inline proc "contextless" (vm: ^VM, m: ^Collection, $E: typeid, key: Value) -> ^E {
	e, _ := collection_find(vm, m, E, normalize_key(key))
	return e
}

@(private = "file") map_lookup_slow :: #force_no_inline proc "contextless" (vm: ^VM, m: ^Collection, key: Value) -> Value {
	e := find_any(vm, m, Map_Entry, key)
	return e == nil ? UNDEFINED : e.value
}

@(private = "file") collection_has_slow :: #force_no_inline proc "contextless" (vm: ^VM, m: ^Collection, $E: typeid, key: Value) -> bool {
	return find_any(vm, m, E, key) != nil
}

map_lookup :: #force_inline proc "contextless" (vm: ^VM, m: ^Collection, key: Value) -> Value {
	if !is_plain_key(key) { return map_lookup_slow(vm, m, key) }
	e, _ := find_identity(m, Map_Entry, key)
	return e == nil ? UNDEFINED : e.value
}

collection_has :: #force_inline proc "contextless" (vm: ^VM, m: ^Collection, $E: typeid, key: Value) -> bool {
	if !is_plain_key(key) { return collection_has_slow(vm, m, E, key) }
	e, _ := find_identity(m, E, key)
	return e != nil
}

map_put :: #force_inline proc "contextless" (vm: ^VM, m: ^Collection, key, value: Value) -> bool { return collection_put(vm, m, Map_Entry, Map_Entry{key, value}) }
set_put :: #force_inline proc "contextless" (vm: ^VM, m: ^Collection, key: Value) -> bool { return collection_put(vm, m, Set_Entry, Set_Entry{key}) }

collection_remove :: proc "contextless" (vm: ^VM, m: ^Collection, $E: typeid, key: Value) -> bool {
	e, slot := collection_find(vm, m, E, normalize_key(key))
	if e == nil { return false }
	t := m.table
	collection_drop(m, t, e, slot)
	if m.size < t.cap >> 3 && t.cap > 16 { collection_rehash(vm, m, E, log2_for(m.size)) }
	return true
}

collection_drop :: #force_inline proc "contextless" (m: ^Collection, t: ^Hash_Table, e: ^$E, slot: u64) {
	entries := ([^]E)(m.entries)
	slots := table_slots(t)
	i := u32((uintptr(e) - uintptr(entries)) / size_of(E))
	e^ = {}
	m.size -= 1
	if i + 1 == t.used && t.cursors == 0 && slots[(slot + 1) & (max(u64) >> (m.shift & 63))] == 0 {
		slots[slot] = 0
		t.used = i
	} else if i == t.first {
		f := i + 1
		for f < t.used && entries[f].key == EMPTY { f += 1 }
		t.first = f
	}
}

collection_clear :: proc "contextless" (vm: ^VM, m: ^Collection) {
	t := m.table
	if t.used == 0 { return }
	if t.cursors == 0 && t.cap <= TABLE_CLEAR_IN_PLACE {
		intrinsics.mem_zero(table_slots(t), int(t.cap) * 8)
		t.used = 0
		t.first = 0
		t.content = false
		m.size = 0
		return
	}
	t.cleared = true
	collection_reset(m)
}

collection_clone :: proc "contextless" (vm: ^VM, m: ^Collection, $E: typeid, kind: Kind, proto: ^Object) -> (c: ^Collection, ok: bool) {
	c = collection_new(vm, kind, proto)
	return c, collection_copy(vm, c, m, E)
}

collection_copy :: proc "contextless" (vm: ^VM, c, m: ^Collection, $E: typeid) -> bool {
	if m.size == 0 { return true }
	old := m.table
	size := size_of(Hash_Table) + int(old.cap) * (8 + size_of(E))
	heap_require(vm, size) or_return
	t := (^Hash_Table)(alloc(vm, size, .Bytes))
	used := size_of(Hash_Table) + int(old.cap) * 8 + int(old.used) * size_of(E)
	intrinsics.mem_copy_non_overlapping(rawptr(uintptr(t) + size_of(Cell)), rawptr(uintptr(old) + size_of(Cell)), used - size_of(Cell))
	t.cursors = 0
	c.table = t
	c.entries = rawptr(uintptr(t) + (uintptr(m.entries) - uintptr(old)))
	c.size = m.size
	c.shift = m.shift
	barrier(vm, c, from_cell(t))
	return true
}

table_value :: #force_inline proc "contextless" (t: ^Hash_Table) -> Value { return table_is_static(t) ? UNDEFINED : from_cell(t) }
table_from_value :: #force_inline proc "contextless" (v: Value) -> ^Hash_Table { return v == UNDEFINED ? &EMPTY_TABLE.table : (^Hash_Table)(uintptr(v)) }

@(private = "file") table_attach :: #force_inline proc "contextless" (t: ^Hash_Table) {
	if !table_is_static(t) && t.cursors != max(u16) { t.cursors += 1 }
}
@(private = "file") table_detach :: #force_inline proc "contextless" (t: ^Hash_Table) {
	if !table_is_static(t) && t.cursors != max(u16) { t.cursors -= 1 }
}

cursor_open :: #force_inline proc "contextless" (m: ^Collection) -> Cursor {
	t := m.table
	table_attach(t)
	return {t, int(t.first)}
}

cursor_next :: #force_inline proc "contextless" (c: ^Cursor, m: ^Collection, $E: typeid) -> ^E {
	if intrinsics.expect(c.table != m.table, false) { cursor_sync(c, m, E) }
	entries := ([^]E)(m.entries)
	n := int(m.table.used)
	for i := c.index; i < n; i += 1 {
		if intrinsics.expect(entries[i].key != EMPTY, true) {
			c.index = i + 1
			return &entries[i]
		}
	}
	table_detach(m.table)
	return nil
}

cursor_close :: #force_inline proc "contextless" (c: ^Cursor, m: ^Collection, $E: typeid) {
	if c.table != m.table { cursor_sync(c, m, E) }
	table_detach(m.table)
}

@(private = "file") cursor_sync :: #force_no_inline proc "contextless" (c: ^Cursor, m: ^Collection, $E: typeid) {
	t, pos := c.table, c.index
	for t != m.table {
		if table_is_static(t) || t.cleared {
			table_attach(m.table)
			pos = int(m.table.first)
			break
		}
		entries := ([^]E)(&table_slots(t)[t.cap * 2])
		dead := 0
		for i in 0 ..< pos { if entries[i].key == EMPTY { dead += 1 } }
		pos -= dead
		t = t.next
	}
	c^ = {m.table, pos}
}

@(private = "file") collection_trace :: proc "contextless" (vm: ^VM, o: ^Object, weak: bool) {
	h := &vm.heap
	m := (^Collection)(o)
	t := m.table
	if t == nil || table_is_static(t) { return }
	mark_cell(h, t)
	if weak { return }
	if int(t.used) > MARK_LONG && h.verifying == nil {
		mark_long(h, o, m.entries)
		return
	}
	if o.kind == .Map || o.kind == .Weak_Map {
		entries := ([^]Map_Entry)(m.entries)
		for i in t.first ..< t.used {
			mark_value(h, entries[i].key)
			mark_value(h, entries[i].value)
		}
	} else {
		entries := ([^]Set_Entry)(m.entries)
		for i in t.first ..< t.used { mark_value(h, entries[i].key) }
	}
}

@(private = "file") Pending_Entry :: struct { key, value: ^Cell, next: u32 }
@(private = "file") Pending :: struct {
	entries: Vec(Pending_Entry),
	heads:   Vec(u32),
	log2:    u32,
}

@(private = "file") pending_link :: #force_inline proc "contextless" (p: ^Pending, i: u32) {
	head := &p.heads.p[identity_hash(from_cell(p.entries.p[i].key)) >> (64 - p.log2)]
	p.entries.p[i].next = head^
	head^ = i
}

@(private = "file") pending_rebuild :: proc "contextless" (p: ^Pending) -> bool {
	p.log2 = 10
	for 1 << p.log2 < p.entries.n { p.log2 += 1 }
	p.heads.n = 0
	for _ in 0 ..< 1 << p.log2 { vec_push(&p.heads, 0) or_return }
	for i in 1 ..< p.entries.n { if p.entries.p[i].key != nil { pending_link(p, u32(i)) } }
	return true
}

@(private = "file") ephemerons_mark :: proc "contextless" (vm: ^VM, m: ^Collection) {
	entries := ([^]Map_Entry)(m.entries)
	for i in m.table.first ..< m.table.used {
		e := entries[i]
		if is_cell(e.key) && is_cell(e.value) && !gc_is_marked(vm, as_cell(e.value)) && gc_is_marked(vm, as_cell(e.key)) { mark_value(&vm.heap, e.value) }
	}
}

@(private = "file") ephemerons_exhaust :: #force_no_inline proc "contextless" (vm: ^VM) {
	h := &vm.heap
	work, deadline := h.work, h.deadline
	h.work, h.deadline = max(int), 0
	defer h.work, h.deadline = work, deadline
	for {
		drain(vm)
		for i in 0 ..< h.weak.n { if o := h.weak.p[i]; o.kind == .Weak_Map { ephemerons_mark(vm, (^Collection)(o)) } }
		if h.mark_stack.n == 0 && !h.overflowed { return }
	}
}

ephemerons_converge :: proc "contextless" (vm: ^VM, $visit, $resume: proc "contextless" (vm: ^VM, c: ^Cell)) {
	h := &vm.heap
	p: Pending
	defer { vec_free(&p.entries); vec_free(&p.heads) }
	if !vec_push(&p.entries, Pending_Entry{}) || !pending_rebuild(&p) {
		ephemerons_exhaust(vm)
		return
	}
	seen := 0
	for {
		for ; seen < h.weak.n; seen += 1 {
			o := h.weak.p[seen]
			if o.kind != .Weak_Map { continue }
			m := (^Collection)(o)
			entries := ([^]Map_Entry)(m.entries)
			for i in m.table.first ..< m.table.used {
				e := entries[i]
				if !is_cell(e.key) || !is_cell(e.value) || gc_is_marked(vm, as_cell(e.value)) { continue }
				if gc_is_marked(vm, as_cell(e.key)) {
					mark_value(h, e.value)
					continue
				}
				ok := vec_push(&p.entries, Pending_Entry{as_cell(e.key), as_cell(e.value), 0})
				if ok { if p.entries.n > 1 << p.log2 { ok = pending_rebuild(&p) } else { pending_link(&p, u32(p.entries.n - 1)) } }
				if !ok {
					ephemerons_exhaust(vm)
					return
				}
			}
		}
		if h.overflowed {
			ephemerons_exhaust(vm)
			return
		}
		if h.mark_stack.n == 0 { break }
		for h.mark_stack.n > 0 {
			h.mark_stack.n -= 1
			c := h.mark_stack.p[h.mark_stack.n]
			if uintptr(c) & SCAN_OF != 0 {
				resume(vm, c)
				continue
			}
			for i := p.heads.p[identity_hash(from_cell(c)) >> (64 - p.log2)]; i != 0; i = p.entries.p[i].next {
				if e := p.entries.p[i]; e.key == c { mark_cell(h, e.value) }
			}
			visit(vm, c)
		}
	}
}

@(private = "file") weak_sweep :: proc "contextless" (vm: ^VM, m: ^Collection, $E: typeid) {
	t := m.table
	if table_is_static(t) { return }
	entries := ([^]E)(m.entries)
	for i in t.first ..< t.used {
		if is_cell(entries[i].key) && !gc_is_live(vm, as_cell(entries[i].key)) {
			entries[i] = {}
			m.size -= 1
		}
	}
	for t.first < t.used && entries[t.first].key == EMPTY { t.first += 1 }
	if m.size == 0 { collection_reset(m) }
}

collections_gc_init :: proc "contextless" (vm: ^VM) {
	gc_hooks(vm, .Map, {trace = collection_trace})
	gc_hooks(vm, .Set, {trace = collection_trace})
	gc_hooks(vm, .Weak_Map, {
		trace = collection_trace,
		sweep = proc "contextless" (vm: ^VM, o: ^Object) { weak_sweep(vm, (^Collection)(o), Map_Entry) },
	})
	gc_hooks(vm, .Weak_Set, {
		trace = collection_trace,
		sweep = proc "contextless" (vm: ^VM, o: ^Object) { weak_sweep(vm, (^Collection)(o), Set_Entry) },
	})
}
