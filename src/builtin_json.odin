package day

import "base:intrinsics"
import "core:simd"

JSON_CHUNK_NODES :: 32
JSON_MAX_NODES :: 512
JSON_MAX_KIDS :: 16
JSON_MAX_ROOT_KIDS :: 64
JSON_MAX_LAYOUT :: 30
JSON_FLUSH :: 4096
JSON_TEXT_TRIES :: 8
JSON_FRAME :: 4

Json_Node :: struct {
	text, mask: [2]u64,
	key:        Key,
	shape:      rawptr,
	header:     u64,
	next:       ^Json_Node,
	hint:       ^Json_Node,
	child:      ^Json_Node,
	sibling:    ^Json_Node,
	parent:     ^Json_Node,
	len:        u32,
	depth:      u16,
	kids:       u8,
	exact:      bool,
	plain:      bool,
}

Json_Chunk :: struct {
	using cell: Cell,
	used:       int,
	prev:       ^Json_Chunk,
	_:          int,
	nodes:      [JSON_CHUNK_NODES]Json_Node,
}

Json_Cache :: struct {
	chunk: ^Json_Chunk,
	proto: ^Object,
	total: int,
	root:  Json_Node,
	top:   ^Json_Node,
	loose: ^Json_Node,
	linked: bool,
}

Json_Record :: struct { start, end, next, parent: u32 }

Json_Recorder :: struct {
	values:  ^Object,
	spans:   [^]Json_Record,
	n, cap:  int,
	current: u32,
}
JSON_NO_RECORD :: max(u32)
JSON_LOOSE :: max(u32)

Json_Error :: enum u8 { None, Token, End, Control, Escape, Depth }

Json_Parser :: struct {
	vm:    ^VM,
	cache: ^Json_Cache,
	rec:   ^Json_Recorder,
	err:   Json_Error,
	at:    int,
}

Json_Container :: enum u8 { Top, Array, Object }

json_cache_remember :: proc "contextless" (vm: ^VM) {
	c := &vm.builtins.json
	if !c.linked { return }
	c.linked = false
	for chunk := c.chunk; chunk != nil; chunk = chunk.prev { barrier_cell(vm, chunk) }
}

@(private = "file") json_cache_ready :: proc "contextless" (vm: ^VM) -> ^Json_Cache {
	c := &vm.builtins.json
	if c.proto != vm.protos[.Object] || c.total >= JSON_MAX_NODES {
		json_cache_remember(vm)
		c^ = {}
		c.proto = vm.protos[.Object]
	}
	return c
}

@(private = "file") json_node_new :: proc "contextless" (vm: ^VM, c: ^Json_Cache, parent: ^Json_Node, key: Key) -> ^Json_Node {
	s := (^String)(uintptr(key))
	if !str_is_latin1(s) || str_flags(s) & (STR_ROPE | STR_SLICE) != 0 { return nil }
	if parent.kids >= (parent == &c.root ? JSON_MAX_ROOT_KIDS : JSON_MAX_KIDS) || parent.depth >= JSON_MAX_LAYOUT || c.total >= JSON_MAX_NODES { return nil }
	for a := parent; a != &c.root; a = a.parent { if a.key == key { return nil } }
	if c.chunk == nil || c.chunk.used == JSON_CHUNK_NODES {
		chunk := (^Json_Chunk)(alloc(vm, size_of(Json_Chunk), .Internal))
		chunk.prev = c.chunk
		chunk.used = 0
		c.chunk = chunk
	}
	n := &c.chunk.nodes[c.chunk.used]
	c.chunk.used += 1
	c.total += 1
	n^ = {key = key, len = s.len, depth = parent.depth + 1, parent = parent, sibling = parent.child}
	bytes := str_bytes(s)
	n.plain = json_plain_end(bytes, 0, int(s.len)) >= int(s.len)
	n.exact = n.plain && s.len <= 14
	text := ([^]u8)(&n.text)
	mask := ([^]u8)(&n.mask)
	for i in 0 ..< min(int(s.len) + 2, 16) {
		text[i] = i < int(s.len) ? bytes[i] : i == int(s.len) ? '"' : ':'
		mask[i] = 0xff
	}
	parent.child = n
	c.linked = true
	parent.kids += 1
	return n
}

@(private = "file") json_node_matches :: #force_inline proc "contextless" (n: ^Json_Node, p: [^]$T, left: int) -> bool {
	when T == u8 {
		a := load_pair_past_end(p)
		if (a[0] ~ n.text[0]) & n.mask[0] | (a[1] ~ n.text[1]) & n.mask[1] != 0 { return false }
	} else {
		a := load_wide_past_end(p)
		t := (#simd[16]u16)(transmute(simd.u8x16)n.text)
		m := (#simd[16]u16)(transmute(simd.i8x16)n.mask)
		if simd.reduce_or(simd.bit_and(simd.bit_xor(a, t), m)) != 0 { return false }
	}
	return n.exact || json_node_matches_long(n, p, left)
}

@(private = "file") json_node_matches_long :: proc "contextless" (n: ^Json_Node, p: [^]$T, left: int) -> bool {
	k := int(n.len)
	return n.plain && k + 2 <= left && units_equal(str_bytes((^String)(uintptr(n.key))), p, k) && p[k] == '"' && p[k + 1] == ':'
}

@(private = "file") json_is_ws :: #force_inline proc "contextless" (c: $T) -> bool { return c == ' ' || c == '\n' || c == '\r' || c == '\t' }

@(private = "file") json_skip :: #force_inline proc "contextless" (p: [^]$T, from, n: int) -> int {
	i := from
	for i < n && json_is_ws(p[i]) {
		i += 1
		when T == u8 { SPACES :: u64(0x2020_2020_2020_2020) } else { SPACES :: u64(0x0020_0020_0020_0020) }
		for i < n {
			x := load_u64_past_end(p[i:]) ~ SPACES
			if x != 0 { i += int(intrinsics.count_trailing_zeros(x)) / (8 * size_of(T)); break }
			i += 8 / size_of(T)
		}
	}
	return min(i, n)
}

when ODIN_ARCH == .amd64 {
	JSON_LANE_BITS :: 1
	json_mask :: #force_inline proc "contextless" (m: simd.u8x16) -> u64 { return u64(transmute(u16)simd.extract_msbs(m)) }
} else {
	JSON_LANE_BITS :: 4
	json_mask :: #force_inline proc "contextless" (m: simd.u8x16) -> u64 { return mask_bits(m) }
}

@(private = "file") json_special :: #force_inline proc "contextless" (p: [^]$T) -> u64 {
	V :: #simd[16 / size_of(T)]T
	v := transmute(V)load_past_end(p)
	q := simd.lanes_eq(v, V('"'))
	b := simd.lanes_eq(v, V('\\'))
	c := simd.lanes_lt(v, V(0x20))
	return json_mask(transmute(simd.u8x16)simd.bit_or(simd.bit_or(q, b), c))
}

@(private = "file") json_plain_end :: #force_inline proc "contextless" (p: [^]$T, from, n: int) -> int {
	for i := from; i < n; i += 16 / size_of(T) {
		if m := json_special(p[i:]); m != 0 { return i + int(intrinsics.count_trailing_zeros(m)) / (JSON_LANE_BITS * size_of(T)) }
	}
	return n
}

@(private = "file") json_fail :: #force_no_inline proc "contextless" (ps: ^Json_Parser, err: Json_Error, at: int) -> (int, bool) {
	ps.err = err
	ps.at = at
	return at, false
}

@(private = "file") json_hex4 :: proc "contextless" (p: [^]$T) -> int {
	r := 0
	for k in 0 ..< 4 {
		d := unit_digit(u16(p[k]))
		if d > 15 { return -1 }
		r = r << 4 | d
	}
	return r
}

@(rodata, private = "file") JSON_UNESCAPES := "\x22\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x2f\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x5c\x00\x00\x00\x00\x00\x08\x00\x00\x00\x0c\x00\x00\x00\x00\x00\x00\x00\x0a\x00\x00\x00\x0d\x00\x09"

@(private = "file") json_escape_unit :: #force_inline proc "contextless" (c: u16) -> u16 {
	k := c - '"'
	return k < 83 ? u16(JSON_UNESCAPES[k]) : 0
}

@(private = "file") json_lanes_from :: #force_inline proc "contextless" ($T: typeid, k: int) -> u64 {
	return ~u64(0) << uint(k * JSON_LANE_BITS * size_of(T))
}

@(private = "file") json_unescape :: proc "contextless" (dst: [^]$D, p: [^]$T, from, units: int) {
	W :: 16 / size_of(T)
	V :: #simd[W]T
	i, k := from, 0
	window: for k + W <= units {
		v := intrinsics.unaligned_load((^V)(p[i:]))
		m := json_mask(transmute(simd.u8x16)simd.lanes_eq(v, V('\\')))
		when size_of(D) == size_of(T) { store(dst[k:], v) } else { store(dst[k:], (#simd[W]D)(v)) }
		at := i
		for m != 0 {
			run := i + int(intrinsics.count_trailing_zeros(m)) / (JSON_LANE_BITS * size_of(T))
			k += run - at
			if p[run + 1] == 'u' {
				dst[k] = D(json_hex4(p[run + 2:]))
				at = run + 6
			} else {
				dst[k] = D(json_escape_unit(u16(p[run + 1])))
				at = run + 2
			}
			k += 1
			if at >= i + W || k + W > units {
				i = at
				continue window
			}
			m &= json_lanes_from(T, at - i)
			v = intrinsics.unaligned_load((^V)(p[at:]))
			when size_of(D) == size_of(T) { store(dst[k:], v) } else { store(dst[k:], (#simd[W]D)(v)) }
		}
		k += i + W - at
		i += W
	}
	for ; k < units; k += 1 {
		c := p[i]
		if c != '\\' {
			dst[k] = D(c)
			i += 1
		} else if p[i + 1] == 'u' {
			dst[k] = D(json_hex4(p[i + 2:]))
			i += 6
		} else {
			dst[k] = D(json_escape_unit(u16(p[i + 1])))
			i += 2
		}
	}
}

@(private = "file") json_string_long :: #force_no_inline proc "contextless" (ps: ^Json_Parser, p: [^]$T, from, n: int) -> (s: ^String, next: int, ok: bool) {
	W :: 16 / size_of(T)
	i := from
	drop := 0
	wide := false
	scan: for {
		if i >= n { json_fail(ps, .End, n); return }
		base := i
		m := json_special(p[base:])
		i += W
		for m != 0 {
			at := base + int(intrinsics.count_trailing_zeros(m)) / (JSON_LANE_BITS * size_of(T))
			if at >= n { json_fail(ps, .End, n); return }
			c := p[at]
			if c == '"' {
				i = at
				break scan
			}
			if c != '\\' { json_fail(ps, .Control, at); return }
			if at + 1 >= n { json_fail(ps, .End, n); return }
			after := at + 2
			if p[at + 1] == 'u' {
				for k in 2 ..< 6 {
					if at + k >= n { json_fail(ps, .End, n); return }
					if unit_digit(u16(p[at + k])) > 15 { json_fail(ps, .Escape, at + k); return }
				}
				wide |= json_hex4(p[at + 2:]) > 0xff
				drop += 5
				after = at + 6
			} else {
				if json_escape_unit(u16(p[at + 1])) == 0 { json_fail(ps, .Escape, at + 1); return }
				drop += 1
			}
			if after >= base + W {
				i = after
				break
			}
			m &= json_lanes_from(T, after - base)
		}
	}
	vm := ps.vm
	next, ok = i + 1, true
	if drop == 0 {
		when T == u8 { s = str_from_latin1(vm, p[from:i]) } else { s = str_from_utf16(vm, p[from:i]) }
		return
	}
	units := i - from - drop
	when T == u16 { wide |= !units_are_latin1(p[from:], i - from) }
	if wide {
		dst: [^]u16
		s, dst = str_new_utf16(vm, units)
		json_unescape(dst, p, from, units)
		return
	}
	dst: [^]u8
	s, dst = str_new_latin1(vm, units)
	json_unescape(dst, p, from, units)
	if units == 1 { s = vm.atoms.chars[dst[0]] }
	return
}

@(private = "file") json_string :: #force_inline proc "contextless" (ps: ^Json_Parser, p: [^]$T, from, n: int) -> (s: ^String, next: int, ok: bool) {
	when T == u8 {
		if m := json_special(p[from:]); m != 0 {
			k := int(intrinsics.count_trailing_zeros(m)) / JSON_LANE_BITS
			end := from + k
			if end < n && p[end] == '"' {
				if k > 1 {
					dst: [^]u8
					s, dst = str_new_latin1(ps.vm, k)
					store(dst, load_past_end(p[from:]))
				} else { s = k == 0 ? str_empty(ps.vm) : ps.vm.atoms.chars[p[from]] }
				return s, end + 1, true
			}
		}
	}
	return json_string_long(ps, p, from, n)
}

@(private = "file") json_number_slow :: #force_no_inline proc "contextless" (ps: ^Json_Parser, p: [^]$T, from, end: int) -> Value {
	when T == u8 {
		f, _ := parse_f64(string(p[from:end]))
		return from_f64(f)
	} else {
		n := end - from
		small: [64]u8 = ---
		text := raw_data(&small)
		if n > len(small) {
			text = ([^]u8)(limb_scratch(n / 8 + 1))
			if text == nil {
				memory_refuse(ps.vm)
				return from_int(0)
			}
		}
		narrow(text, p[from:], n)
		f, _ := parse_f64(string(text[:n]))
		if n > len(small) { limb_release(([^]u64)(text)) }
		return from_f64(f)
	}
}

@(private = "file") json_digit :: #force_inline proc "contextless" (c: $T) -> u64 { return u64(c - '0') }

@(private = "file") json_number :: #force_inline proc "contextless" (ps: ^Json_Parser, p: [^]$T, from, n: int) -> (v: Value, next: int, ok: bool) {
	i := from
	neg := p[i] == '-'
	if neg { i += 1 }
	w := json_digit(unit_past_end(p, i))
	if i >= n || w > 9 { json_fail(ps, i >= n ? .End : .Token, i); return }
	first := i
	i += 1
	d := json_digit(unit_past_end(p, i))
	if w != 0 { for d <= 9 { w = w * 10 + d; i += 1; d = json_digit(unit_past_end(p, i)) } }
	digits := i - first
	c := unit_past_end(p, i)
	if intrinsics.expect(c != '.' && c | 0x20 != 'e' && digits <= 9 && i <= n && !(neg && w == 0), true) {
		return from_int(neg ? -i32(w) : i32(w)), i, true
	}
	return json_number_rest(ps, p, from, i, n, digits, w, neg)
}

@(private = "file") json_number_rest :: #force_no_inline proc "contextless" (ps: ^Json_Parser, p: [^]$T, from, at, n: int, digits: int, w: u64, neg: bool) -> (v: Value, next: int, ok: bool) {
	i, w, digits := at, w, digits
	if i > n {
		w = 0
		digits = 0
		for i = from + int(neg); i < n; i += 1 { w = w * 10 + json_digit(p[i]); digits += 1 }
	} else {
		q := 0
		if i < n && p[i] == '.' {
			i += 1
			start := i
			for i < n && json_digit(p[i]) <= 9 { w = w * 10 + json_digit(p[i]); i += 1 }
			if i == start { json_fail(ps, i >= n ? .End : .Token, i); return }
			q = start - i
			digits += i - start
		}
		if i < n && p[i] | 0x20 == 'e' {
			i += 1
			eneg := false
			if i < n && (p[i] == '-' || p[i] == '+') { eneg = p[i] == '-'; i += 1 }
			start := i
			e := 0
			for ; i < n && json_digit(p[i]) <= 9; i += 1 { if e < 100000000 { e = e * 10 + int(json_digit(p[i])) } }
			if i == start { json_fail(ps, i >= n ? .End : .Token, i); return }
			q += eneg ? -e : e
		}
		if q != 0 && digits <= 19 {
			f := decimal_to_f64(w, q)
			return from_f64(neg ? -f : f), i, true
		}
	}
	if digits > 18 { return json_number_slow(ps, p, from, i), i, true }
	if w == 0 && neg { return box_double(transmute(f64)u64(1 << 63)), i, true }
	return from_i64(neg ? -i64(w) : i64(w)), i, true
}

@(private = "file") json_word :: #force_inline proc "contextless" (p: [^]$T, i, n: int, $W: string) -> bool {
	if i + len(W) > n { return false }
	when T == u8 {
		return load(u32, p[i + len(W) - 4:]) == load(u32, raw_data(W)[len(W) - 4:])
	} else {
		return units_equal(raw_data(string(W)), p[i:], len(W))
	}
}

@(private = "file") json_materialize :: #force_inline proc "contextless" (vm: ^VM, vals: [^]Value, node: ^Json_Node, room: int) -> ^Object {
	o := new_object(vm, vm.protos[.Object], int(node.depth) + room)
	path: [JSON_MAX_LAYOUT + 1]^Json_Node = ---
	for n := node; n.depth > 0; n = n.parent { path[n.depth - 1] = n }
	for k in 0 ..< int(node.depth) { put(vm, o, path[k].key, vals[k]) }
	return o
}

@(private = "file") json_object_first :: #force_no_inline proc "contextless" (vm: ^VM, vals: [^]Value, node: ^Json_Node) -> ^Object {
	o := json_materialize(vm, vals, node, 0)
	if n := int(o.aux); n >= int(node.depth) && n - int(node.depth) < 2 && n & 1 == 0 && o.bf == &EMPTY_BF[1] {
		h := o.cell
		h.gc = 0
		node.header = transmute(u64)h
		vm.builtins.json.linked = true
		node.shape = rawptr(vm.heap.base + uintptr(o.shape) << 4)
	}
	return o
}

@(private = "file") json_object :: #force_inline proc "contextless" (vm: ^VM, vals: [^]Value, node: ^Json_Node) -> ^Object {
	h := node.header
	if intrinsics.expect(h == 0, false) { return json_object_first(vm, vals, node) }
	o := (^Object)(alloc(vm, size_of(Object) + int(h >> 56) * 8, .Object))
	cell_set_header(o, h)
	o.bf = &EMPTY_BF[1]
	n := int(h >> 56)
	vals[node.depth] = EMPTY
	slots := obj_inline(o)
	for k := 0; k < n; k += 2 { store(slots[k:], load(simd.u64x2, vals[k:])) }
	return o
}

@(private = "file") json_key :: #force_no_inline proc "contextless" (ps: ^Json_Parser, p: [^]$T, from, n: int, parent: ^Json_Node) -> (key: Key, node: ^Json_Node, next: int, ok: bool) {
	vm := ps.vm
	if from >= n { json_fail(ps, .End, n); return }
	if p[from] != '"' { json_fail(ps, .Token, from); return }
	start := from + 1
	if parent != nil {
		c := parent.child
		for tries := 0; c != nil && tries < JSON_TEXT_TRIES; tries += 1 {
			if json_node_matches(c, p[start:], n - start) { return c.key, c, start + int(c.len) + 2, true }
			c = c.sibling
		}
	}
	i := json_plain_end(p, start, n)
	if i < n && p[i] == '"' {
		when T == u8 { key = key_of_view(vm, {i - start, p[start:], nil}) } else { key = key_of_view(vm, {i - start, nil, p[start:]}) }
		if heap_spent(vm) { json_fail(ps, .Depth, i); return }
		i += 1
	} else {
		s: ^String
		s, i = json_string_long(ps, p, start, n) or_return
		key = key_from_str(vm, s)
	}
	i = json_skip(p, i, n)
	if i >= n { json_fail(ps, .End, n); return }
	if p[i] != ':' { json_fail(ps, .Token, i); return }
	next, ok = i + 1, true
	if parent == nil || key_is_index(key) { return }
	for c := parent.child; c != nil; c = c.sibling { if c.key == key { return key, c, next, true } }
	node = json_node_new(vm, ps.cache, parent, key)
	return
}

@(private = "file") json_record :: #force_no_inline proc "contextless" (ps: ^Json_Parser, v: Value, key: Key, start, end: int) -> u32 {
	r := ps.rec
	if r.n == r.cap && r.n > HEAP_STEP && !heap_claim(ps.vm, r.n * 2 * (size_of(Json_Record) + 24)) { return r.current }
	if r.n == r.cap {
		cap := max(64, r.cap * 2)
		spans := ([^]Json_Record)(limb_scratch(cap * 2))
		if spans == nil {
			memory_refuse(ps.vm)
			return r.current
		}
		if r.spans != nil {
			copy_bytes(spans, r.spans, r.n * size_of(Json_Record))
			limb_release(([^]u64)(r.spans))
		}
		r.spans, r.cap = spans, cap
	}
	id := u32(r.n)
	r.spans[id] = {u32(start), u32(end), id + 1, r.current}
	r.n += 1
	array_push_all(ps.vm, r.values, v, Value(key))
	return id
}

@(private = "file") json_record_close :: #force_no_inline proc "contextless" (ps: ^Json_Parser, v: Value, loose: bool) {
	r := ps.rec
	if ps.vm.heap.refused { return }
	s := &r.spans[r.current]
	r.values.bf[r.current * 2] = v
	barrier(ps.vm, r.values, v)
	s.next = u32(r.n)
	if loose { s.end = JSON_LOOSE }
	r.current = s.parent
}

@(private = "file") json_flush :: #force_no_inline proc "contextless" (vm: ^VM, obj: ^^Object, vals: []Value, spare: int) {
	if obj^ == nil { obj^ = new_array(vm, 0, u32(len(vals) + spare)) }
	a := obj^
	n := int(elem_hdr(a).len)
	if !elems_reserve(vm, a, n + len(vals)) {
		heap_refuse(vm)
		return
	}
	copy_bytes(a.bf[n:], raw_data(vals), len(vals) * size_of(Value))
	elem_hdr(a).len = u32(n + len(vals))
	barrier_cell(vm, a)
}

@(private = "file") json_array_limit :: #force_inline proc "contextless" (fp, hard: [^]Value) -> [^]Value {
	full := fp[JSON_FLUSH:]
	return uintptr(full) < uintptr(hard) ? full : hard
}

@(private = "file") json_deepen :: #force_no_inline proc "contextless" (vm: ^VM, sp: [^]Value) -> (hard: [^]Value, ok: bool) {
	if stack_low(vm, sp[1:]) { return nil, false }
	return shared_load(&vm.stack_limit), true
}

@(private = "file") json_run :: proc "contextless" (ps: ^Json_Parser, p: [^]$T, n: int) -> (result: Value, end: int, ok: bool) {
	vm := ps.vm
	cache := ps.cache
	hard := shared_load(&vm.stack_limit)
	fp := vm.top[JSON_FRAME:]
	sp := fp
	fits := true
	if uintptr(fp) >= uintptr(hard) { hard, fits = json_deepen(vm, fp) }
	if !fits { end, _ = json_fail(ps, .Depth, 0); return }
	limit := hard
	kind := Json_Container.Top
	node: ^Json_Node
	hint := &cache.top
	i := 0
	want_key := false

	value: for {
		c := unit_past_end(p, i)
		if c <= ' ' { i = json_skip(p, i, n); c = unit_past_end(p, i) }
		if i >= n { end, _ = json_fail(ps, .End, n); return }
		if want_key {
			key: Key
			if node != nil {
				guess := node == &cache.root ? hint^ : node.next
				if c == '"' && guess != nil && json_node_matches(guess, p[i + 1:], n - i - 1) {
					node = guess
					i += int(guess.len) + 3
				} else {
					vm.top = sp
					parent := node
					key, node, i = json_key(ps, p, i, n, parent) or_return
					if node == nil {
						o := json_materialize(vm, fp, parent, 4)
						fp[-1] = from_cell(o)
						fp[0] = Value(key)
						sp = fp[1:]
					} else { parent.next, cache.linked = node, true }
				}
				if node != nil && node.depth == 1 && hint^ != node { hint^, cache.linked = node, true }
			} else {
				vm.top = sp
				key, _, i = json_key(ps, p, i, n, nil) or_return
				fp[0] = Value(key)
				sp = fp[1:]
			}
			c = unit_past_end(p, i)
			if c <= ' ' { i = json_skip(p, i, n); c = unit_past_end(p, i) }
			if i >= n { end, _ = json_fail(ps, .End, n); return }
			want_key = false
		}

		v: Value
		start := i
		switch c {
		case '"':
			s: ^String
			vm.top = sp
			s, i = json_string(ps, p, i + 1, n) or_return
			v = from_cell(s)
		case '-', '0' ..= '9':
			v, i = json_number(ps, p, i, n) or_return
		case '{', '[':
			i += 1
			if unit_past_end(p, i) <= ' ' { i = json_skip(p, i, n) }
			if i >= n { end, _ = json_fail(ps, .End, n); return }
			if intrinsics.expect(ps.rec != nil, false) { ps.rec.current = json_record(ps, NULL, json_slot_key(kind, node, fp), start, 0) }
			vm.top = sp
			if heap_spent(vm) { end, _ = json_fail(ps, .Depth, i); return }
			if u8(p[i]) == u8(c) + 2 && p[i] < 0x80 {
				i += 1
				v = from_cell(c == '{' ? new_object(vm, vm.protos[.Object]) : new_array(vm, 0))
				if ps.rec != nil { json_record_close(ps, v, false) }
				break
			}
			if uintptr(sp) >= uintptr(hard) { hard, fits = json_deepen(vm, sp) }
			if !fits { end, _ = json_fail(ps, .Depth, i); return }
			sp[0] = Value(u64(uintptr(fp)) | u64(kind))
			sp[1] = Value(uintptr(hint))
			sp[2] = Value(uintptr(node))
			sp[3] = EMPTY
			sp = sp[JSON_FRAME:]
			if kind == .Object { hint = node != nil ? &node.hint : &cache.loose }
			fp = sp
			if c == '{' {
				kind = .Object
				node = &cache.root
				want_key = true
				limit = hard
			} else {
				kind = .Array
				limit = json_array_limit(fp, hard)
			}
			continue value
		case 't':
			if !json_word(p, i, n, "true") { end, _ = json_bad_word(ps, p, i, n, "true"); return }
			i += 4
			v = TRUE
		case 'f':
			if !json_word(p, i, n, "false") { end, _ = json_bad_word(ps, p, i, n, "false"); return }
			i += 5
			v = FALSE
		case 'n':
			if !json_word(p, i, n, "null") { end, _ = json_bad_word(ps, p, i, n, "null"); return }
			i += 4
			v = NULL
		case:
			end, _ = json_fail(ps, .Token, i)
			return
		}
		if intrinsics.expect(ps.rec != nil, false) && c != '{' && c != '[' {
			vm.top = sp
			sp[0] = v
			vm.top = sp[1:]
			json_record(ps, v, json_slot_key(kind, node, fp), start, i)
		}

		for {
			if kind == .Top {
				vm.top = fp[-JSON_FRAME:]
				return v, i, true
			}
			sp[0] = v
			sp = sp[1:]
			t := unit_past_end(p, i)
			if t <= ' ' { i = json_skip(p, i, n); t = unit_past_end(p, i) }
			if i >= n { end, _ = json_fail(ps, .End, n); return }
			i += 1
			if kind == .Array {
				if t == ',' {
					if intrinsics.expect(uintptr(sp) >= uintptr(limit), false) {
						vm.top = sp
						if uintptr(sp) - uintptr(fp) < JSON_FLUSH * size_of(Value) {
							hard, fits = json_deepen(vm, sp)
							if !fits { end, _ = json_fail(ps, .Depth, i); return }
							limit = json_array_limit(fp, hard)
							continue value
						}
						json_flush(vm, (^^Object)(&fp[-1]), fp[:JSON_FLUSH], JSON_FLUSH)
						sp = fp
						vm.top = sp
						if heap_spent(vm) { end, _ = json_fail(ps, .Depth, i); return }
					}
					continue value
				}
				if t != ']' { end, _ = json_fail(ps, .Token, i - 1); return }
				vm.top = sp
				count := int(uintptr(sp) - uintptr(fp)) / size_of(Value)
				if intrinsics.expect(fp[-1] == EMPTY, true) {
					v = from_cell(new_array_from(vm, fp[:count]))
				} else {
					json_flush(vm, (^^Object)(&fp[-1]), fp[:count], 0)
					v = fp[-1]
				}
			} else {
				if intrinsics.expect(node == nil, false) {
					put(vm, as_object(fp[-1]), Key(fp[0]), v)
					sp = fp[1:]
				}
				if t == ',' {
					want_key = true
					continue value
				}
				if t != '}' { end, _ = json_fail(ps, .Token, i - 1); return }
				vm.top = sp
				v = intrinsics.expect(node != nil, true) ? from_cell(json_object(vm, fp, node)) : fp[-1]
			}
			loose := kind == .Object && node == nil
			sp = fp[-JSON_FRAME:]
			node = (^Json_Node)(uintptr(sp[2]))
			hint = (^^Json_Node)(uintptr(sp[1]))
			link := u64(sp[0])
			kind = Json_Container(link & 7)
			fp = ([^]Value)(uintptr(link & ~u64(7)))
			limit = kind == .Array ? json_array_limit(fp, hard) : hard
			if intrinsics.expect(ps.rec != nil, false) {
				sp[0] = v
				vm.top = sp[1:]
				json_record_close(ps, v, loose)
			}
		}
	}
}

@(private = "file") json_slot_key :: proc "contextless" (kind: Json_Container, node: ^Json_Node, fp: [^]Value) -> Key {
	if kind != .Object { return Key(NULL) }
	return node != nil ? node.key : Key(fp[0])
}

@(private = "file") json_bad_word :: #force_no_inline proc "contextless" (ps: ^Json_Parser, p: [^]$T, at, n: int, word: string) -> (int, bool) {
	k := 0
	for k < len(word) && at + k < n && p[at + k] == T(word[k]) { k += 1 }
	return json_fail(ps, at + k >= n ? .End : .Token, at + k)
}

@(private = "file") json_text :: proc "contextless" (ps: ^Json_Parser, p: [^]$T, n: int) -> (v: Value, ok: bool) {
	i: int
	v, i = json_run(ps, p, n) or_return
	i = json_skip(p, i, n)
	if i != n { json_fail(ps, .Token, i); return }
	return v, true
}

@(private = "file") json_syntax_error :: proc "contextless" (vm: ^VM, ps: ^Json_Parser, v: Str_View) -> (Value, bool) {
	switch ps.err {
	case .None, .End:
	case .Token: return throw_syntax(vm, "Unexpected token '%s' in JSON at position %d", str_char(vm, view_at(v, ps.at)), ps.at)
	case .Control: return throw_syntax(vm, "Bad control character in string literal in JSON at position %d", ps.at)
	case .Escape: return throw_syntax(vm, "Bad escaped character in JSON at position %d", ps.at)
	case .Depth: return throw_stack_overflow(vm)
	}
	return throw_syntax(vm, "Unexpected end of JSON input")
}

@(private = "file") json_parse_view :: proc "contextless" (vm: ^VM, v: Str_View, rec: ^Json_Recorder) -> (Value, bool) {
	ps := Json_Parser{vm = vm, cache = json_cache_ready(vm), rec = rec}
	top := vm.top
	r: Value
	ok: bool
	if v.l1 != nil { r, ok = json_text(&ps, v.l1, v.len) } else { r, ok = json_text(&ps, v.u16s, v.len) }
	vm.top = top
	if !ok { return json_syntax_error(vm, &ps, v) }
	return r, true
}

json_parse_source :: proc "contextless" (vm: ^VM, text: ^String) -> (Value, bool) { return json_parse_view(vm, str_view(vm, text), nil) }

@(private = "file") json_internalize :: proc "contextless" (vm: ^VM, text: ^String, reviver: Value, rec: ^Json_Recorder, holder: ^Object, key: Key, record: u32) -> (res: Value, ok: bool) {
	if native_stack_low(vm) { return throw_stack_overflow(vm) }
	val := get(vm, from_cell(holder), key) or_return
	id := record
	if id != JSON_NO_RECORD && !same_value(vm, rec.values.bf[id * 2], val) { id = JSON_NO_RECORD }
	context_object := new_object(vm, vm.protos[.Object], 2)
	if is_object(val) {
		o := as_object(val)
		at, stop := u32(0), u32(0)
		if id != JSON_NO_RECORD { at, stop = id + 1, rec.spans[id].next }
		array := is_array(vm, val) or_return
		if array {
			n := length_of(vm, o) or_return
			for i in 0 ..< n {
				child := JSON_NO_RECORD
				if at < stop { child, at = at, rec.spans[at].next }
				json_internalize_member(vm, text, reviver, rec, o, index_key(vm, i), child) or_return
			}
		} else {
			keys := enumerable_own(vm, o, .Keys) or_return
			first := at
			index: ^Object
			for i in 0 ..< int(elem_hdr(keys).len) {
				k := key_from_str(vm, as_string(keys.bf[i]))
				child := JSON_NO_RECORD
				if first < stop {
					if index == nil && at < stop && Key(rec.values.bf[at * 2 + 1]) == k && rec.spans[id].end != JSON_LOOSE {
						child, at = at, rec.spans[at].next
					} else {
						if index == nil {
							index = new_object(vm, nil, 0)
							for c := first; c < stop; c = rec.spans[c].next { put(vm, index, Key(rec.values.bf[c * 2 + 1]), from_i64(i64(c))) }
						}
						p := get_own(vm, index, k) or_return
						if p.found { child = u32(as_num(p.value)) }
					}
				}
				json_internalize_member(vm, text, reviver, rec, o, k, child) or_return
			}
		}
	} else if id != JSON_NO_RECORD {
		s := rec.spans[id]
		put(vm, context_object, vm.names.source, from_cell(str_slice(vm, text, int(s.start), int(s.end))))
	}
	return call(vm, reviver, from_cell(holder), key_to_value(vm, key), val, from_cell(context_object))
}

@(private = "file") json_internalize_member :: proc "contextless" (vm: ^VM, text: ^String, reviver: Value, rec: ^Json_Recorder, o: ^Object, key: Key, record: u32) -> (ok: bool) {
	v := json_internalize(vm, text, reviver, rec, o, key, record) or_return
	if v == UNDEFINED {
		_ = delete_prop(vm, o, key) or_return
	} else {
		_ = define_own(vm, o, key, data_desc(v), false) or_return
	}
	return true
}

json_parse :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	text := to_str(vm, arg(args, argc, 0)) or_return
	reviver := arg(args, argc, 1)
	if !is_callable(reviver) { return json_parse_view(vm, str_view(vm, text), nil) }
	rec := Json_Recorder{values = new_array(vm, 0), current = JSON_NO_RECORD}
	defer if rec.spans != nil { limb_release(([^]u64)(rec.spans)) }
	v := json_parse_view(vm, str_view(vm, text), &rec) or_return
	heap_ok(vm) or_return
	root := new_object(vm, vm.protos[.Object], 1)
	put(vm, root, vm.names.empty, v)
	return json_internalize(vm, text, reviver, &rec, root, vm.names.empty, 0)
}

json_raw :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	s := to_str(vm, arg(args, argc, 0)) or_return
	v := str_view(vm, s)
	if v.len == 0 { return throw_syntax(vm, "Unexpected end of JSON input") }
	for at in ([2]int{0, v.len - 1}) {
		switch view_at(v, at) {
		case ' ', '\t', '\n', '\r', '{', '[': return throw_syntax(vm, "Invalid value for JSON.rawJSON")
		}
	}
	_ = json_parse_view(vm, v, nil) or_return
	o := new_object_kind(vm, .Raw_JSON, size_of(Wrapper), nil)
	(^Wrapper)(o).value = from_cell(s)
	put(vm, o, vm.names.rawJSON, from_cell(s))
	_ = prevent_extensions(vm, o) or_return
	_ = define_own(vm, o, vm.names.rawJSON, {mask = {.Writable, .Configurable}, value = EMPTY, get = EMPTY, set = EMPTY}, true) or_return
	return from_cell(o), true
}

json_is_raw :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return from_bool(is_kind(arg(args, argc, 0), .Raw_JSON)), true
}

@(private = "file")
build_json :: proc "contextless" (vm: ^VM, o: ^Object) {
	build_open(vm, o, 5)
	def_fns(vm, o, {{"parse", 2, json_parse}, {"stringify", 3, json_stringify}, {"rawJSON", 1, json_raw}, {"isRawJSON", 1, json_is_raw}})
	def_tag(vm, o, "JSON")
}

init_json :: proc(vm: ^VM) { global_lazy(vm, "JSON", build_json) }
