package day

import "base:intrinsics"
import "base:runtime"
import "core:simd"

JSON_PLANS :: 64
JSON_MARGIN :: 64
JSON_KEEP_BYTES :: 256 << 10
JSON_MAX_PLAN :: 512
JSON_QUOTE_PART :: 4096

Json_Entry :: struct { at, len: u32, slot: int, key: Key }

Json_Plan :: struct {
	using cell:   Cell,
	pin:          rawptr,
	id:           u32,
	n:            i32,
	epoch:        u32,
	clean:        bool,
	keys:         ^Object,
	text:         [^]u8,
	entries:      [^]Json_Entry,
}

Json_Writer_Cache :: struct {
	plans: [JSON_PLANS]^Json_Plan,
	seen:  [JSON_PLANS]u32,
	array_epoch: u32,
	array_clean: bool,
	buf:   [^]u8,
	cap:   int,
}

Json_Level_Kind :: enum u8 { Dense, Planned, Listed_Object, Listed_Array }

Json_Level :: struct {
	object: ^Object,
	plan:   ^Json_Plan,
	keys:   ^Object,
	i, n:   i64,
	kind:   Json_Level_Kind,
}

Json_Writer :: struct {
	vm:       ^VM,
	cache:    ^Json_Writer_Cache,
	level:    ^Json_Level,
	floor:    ^Json_Level,
	buf:      [^]u8,
	n, cap:   int,
	wide:     bool,
	spaces:   bool,
	too_long: bool,
	depth:    int,
	gap:      Str_View,
	replacer: Value,
	list:     ^Object,
	deep:     [^]Json_Deep,
	deep_n:   int,
	deep_cap: int,
}

Json_Deep :: struct { object: ^Object, level: ^Json_Level }

@(private = "file") Json_Step :: enum u8 { Written, Entered, Skipped }

@(private = "file") json_scrap :: #force_no_inline proc "contextless" (w: ^Json_Writer) {
	memory_refuse(w.vm)
	runtime.heap_free(w.buf)
	w.buf, w.cap = raw_data(vm_region(w.vm).scrap[:]), SCRAP_BYTES / 2
	w.too_long = true
	w.gap.len, w.n = 0, 1
	if w.level != nil { w.level.n = 0 }
}

@(private = "file") json_scrapped :: #force_inline proc "contextless" (w: ^Json_Writer) -> bool { return w.buf == raw_data(vm_region(w.vm).scrap[:]) }

@(private = "file") json_grow :: #force_no_inline proc "contextless" (w: ^Json_Writer, extra: int) {
	if json_scrapped(w) {
		w.n = 1
		return
	}
	need := w.n + extra + JSON_MARGIN
	most := w.vm.heap.str_max + JSON_MARGIN * 2
	size := w.wide ? 2 : 1
	cap := max(need, min(w.cap * 2, most), 1024)
	if need > most || cap > JSON_KEEP_BYTES && !heap_claim(w.vm, cap * size) {
		w.too_long = true
		w.n = 1
		if w.level != nil { w.level.n = 0 }
		if extra + JSON_MARGIN < w.cap { return }
		cap = extra + JSON_MARGIN + 1
	}
	if cap <= w.cap { return }
	grown := ([^]u8)(runtime.heap_resize(w.buf, cap * size))
	if grown == nil {
		json_scrap(w)
		return
	}
	w.buf, w.cap = grown, cap
}

@(private = "file") json_widen :: #force_no_inline proc "contextless" (w: ^Json_Writer) {
	w.wide = true
	if json_scrapped(w) { return }
	p := ([^]u16)(runtime.heap_alloc(max(w.cap, 1) * 2, false))
	if p == nil {
		json_scrap(w)
		return
	}
	widen(p, w.buf, w.n)
	runtime.heap_free(w.buf)
	w.buf = ([^]u8)(p)
}

@(private = "file") json_reserve :: #force_inline proc "contextless" (w: ^Json_Writer, extra: int) {
	if w.n + extra + JSON_MARGIN > w.cap { json_grow(w, extra) }
}

@(private = "file") json_unit :: #force_inline proc "contextless" (w: ^Json_Writer, c: u8) {
	json_reserve(w, 1)
	if w.wide { ([^]u16)(w.buf)[w.n] = u16(c) } else { w.buf[w.n] = c }
	w.n += 1
}

@(private = "file") json_last :: #force_inline proc "contextless" (w: ^Json_Writer) -> u16 {
	return w.wide ? ([^]u16)(w.buf)[w.n - 1] : u16(w.buf[w.n - 1])
}

@(private = "file") json_view :: proc "contextless" (w: ^Json_Writer, v: Str_View) {
	if v.l1 == nil && !w.wide {
		if units_are_latin1(v.u16s, v.len) {
			json_reserve(w, v.len)
			if w.n + v.len > w.cap { return }
			narrow(w.buf[w.n:], v.u16s, v.len)
			w.n += v.len
			return
		}
		json_widen(w)
	}
	json_reserve(w, v.len)
	if w.n + v.len > w.cap { return }
	if w.wide {
		dst := ([^]u16)(w.buf)[w.n:]
		if v.l1 != nil { widen(dst, v.l1, v.len) } else { copy_bytes(dst, v.u16s, v.len * 2) }
	} else { copy_bytes(w.buf[w.n:], v.l1, v.len) }
	w.n += v.len
}

@(private = "file") json_ascii :: proc "contextless" (w: ^Json_Writer, s: string) { json_view(w, {len(s), raw_data(s), nil}) }

@(private = "file") json_all_spaces :: proc "contextless" (v: Str_View) -> bool {
	for i in 0 ..< v.len { if v.l1[i] != ' ' { return false } }
	return true
}

@(private = "file") json_indent :: #force_no_inline proc "contextless" (w: ^Json_Writer, out: [^]$T) -> int {
	V :: #simd[16 / size_of(T)]T
	out[0] = '\n'
	total := w.depth * w.gap.len
	dst := out[1:]
	if w.spaces {
		for i := 0; i < total; i += 16 / size_of(T) { store(dst[i:], V(' ')) }
	} else {
		for i in 0 ..< total { dst[i] = T(view_at(w.gap, i % w.gap.len)) }
	}
	return total + 1
}

@(private = "file") json_newline :: #force_inline proc "contextless" (w: ^Json_Writer) {
	json_reserve(w, w.depth * w.gap.len + 1)
	w.n += w.wide ? json_indent(w, ([^]u16)(w.buf)[w.n:]) : json_indent(w, w.buf[w.n:])
}

@(rodata, private = "file") JSON_SHORT_ESCAPES := "uuuuuuuubtnufruuuuuuuuuuuuuuuuuu\x00\x00\"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\\"

@(private = "file") json_escape :: #force_inline proc "contextless" (dst: [^]$D, c: u16) -> int {
	dst[0] = '\\'
	short := c <= '\\' ? JSON_SHORT_ESCAPES[c] : 'u'
	dst[1] = D(short)
	if short != 'u' { return 2 }
	dst[2], dst[3] = D(DIGITS[c >> 12]), D(DIGITS[c >> 8 & 15])
	dst[4], dst[5] = D(DIGITS[c >> 4 & 15]), D(DIGITS[c & 15])
	return 6
}

@(private = "file") json_escape_mask :: #force_inline proc "contextless" (p: [^]$S) -> (v: #simd[16 / size_of(S)]S, m: u64) {
	V :: #simd[16 / size_of(S)]S
	v = transmute(V)load_past_end(p)
	hit := simd.bit_or(simd.bit_or(simd.lanes_eq(v, V('"')), simd.lanes_eq(v, V('\\'))), simd.lanes_lt(v, V(0x20)))
	when S == u16 { hit = simd.bit_or(hit, simd.lanes_eq(simd.bit_and(v, V(0xf800)), V(0xd800))) }
	return v, json_mask(transmute(simd.u8x16)hit)
}

@(private = "file") json_escape_run :: #force_no_inline proc "contextless" (out: [^]$D, p: [^]$S, n: int) -> int {
	W :: 16 / size_of(S)
	i, k := 0, 0
	window: for i < n {
		v, m := json_escape_mask(p[i:])
		when size_of(D) == size_of(S) { store(out[k:], v) } else { store(out[k:], (#simd[W]D)(v)) }
		at := i
		for ; m != 0; m &= ~u64(0) << uint((at - i) * JSON_LANE_BITS * size_of(S)) {
			run := i + int(intrinsics.count_trailing_zeros(m)) / (JSON_LANE_BITS * size_of(S))
			if run >= n { return k + n - at }
			k += run - at
			at = run
			c := u16(p[at])
			at += 1
			paired := false
			when S == u16 { paired = c & 0xfc00 == 0xd800 && at < n && p[at] & 0xfc00 == 0xdc00 }
			if paired {
				out[k], out[k + 1] = D(c), D(p[at])
				k += 2
				at += 1
			} else { k += json_escape(out[k:], c) }
			if at >= i + W {
				i = at
				continue window
			}
			if at >= n { return k }
			v = transmute(#simd[W]S)load_past_end(p[at:])
			when size_of(D) == size_of(S) { store(out[k:], v) } else { store(out[k:], (#simd[W]D)(v)) }
		}
		if i + W >= n { return k + n - at }
		k += i + W - at
		i += W
	}
	return k
}

@(private = "file") json_quote_body :: proc "contextless" (w: ^Json_Writer, $D: typeid, p: [^]$S, n: int) {
	for i := 0; i < n; {
		part := min(n - i, JSON_QUOTE_PART)
		when S == u16 { if i + part < n && p[i + part - 1] & 0xfc00 == 0xd800 { part -= 1 } }
		json_reserve(w, part * 6)
		w.n += json_escape_run(([^]D)(w.buf)[w.n:], p[i:], part)
		i += part
	}
}

@(private = "file") json_quote :: proc "contextless" (w: ^Json_Writer, s: ^String) {
	v := str_view(w.vm, s)
	if v.l1 == nil && !w.wide {
		if units_are_latin1(v.u16s, v.len) {
			v = str_view(w.vm, str_from_view(w.vm, v))
		} else { json_widen(w) }
	}
	json_unit(w, '"')
	if v.l1 != nil {
		if w.wide { json_quote_body(w, u16, v.l1, v.len) } else { json_quote_body(w, u8, v.l1, v.len) }
	} else { json_quote_body(w, u16, v.u16s, v.len) }
	json_unit(w, '"')
}

@(private = "file") json_no_method :: proc "contextless" (vm: ^VM, o: ^Object) -> bool {
	for p := obj_proto(vm, o); p != nil; p = obj_proto(vm, p) {
		if p.kind == .Proxy || p.kind == .Module_Namespace { return false }
		if q, ok := get_own(vm, p, vm.names.toJSON); !ok || q.found { return false }
		mark_proto_cached(vm, p)
	}
	return true
}

@(private = "file") json_plan_clean :: #force_inline proc "contextless" (w: ^Json_Writer, plan: ^Json_Plan, o: ^Object) -> bool {
	if intrinsics.expect(plan.epoch != w.vm.proto_epoch, false) { json_plan_check(w.vm, plan, o) }
	return plan.clean
}

@(private = "file") json_plan_check :: #force_no_inline proc "contextless" (vm: ^VM, plan: ^Json_Plan, o: ^Object) {
	_, _, own := shape_find(vm, Shape_Id(o.shape), vm.names.toJSON)
	plan.clean = !own && json_no_method(vm, o)
	plan.epoch = cache_epoch(vm)
}

@(private = "file") json_array_clean :: #force_inline proc "contextless" (w: ^Json_Writer, o: ^Object) -> bool {
	if intrinsics.expect(o.shape != w.vm.builtins.array_shape, false) { return false }
	c := w.cache
	if intrinsics.expect(c.array_epoch != w.vm.proto_epoch || !c.array_clean, false) {
		c.array_clean = json_no_method(w.vm, o)
		c.array_epoch = cache_epoch(w.vm)
	}
	return c.array_clean
}

@(private = "file") json_listed :: #force_inline proc "contextless" (vm: ^VM, o: ^Object, key: Key, i: i64) -> (v: Value, ok: bool) {
	if s := obj_shape(vm, o); o.kind == .Object && .Exotic not_in o.flags && i < i64(s.count) {
		if e := table_entries(s.table)[i]; e.key == key && .Accessor not_in e.attrs { return slot_ptr(o, int(e.slot))^, true }
	}
	return get(vm, from_cell(o), key)
}

@(private = "file") json_bare :: #force_inline proc "contextless" (o: ^Object) -> bool {
	h := elem_hdr(o)
	return h.len | h.cap & SPARSE_CAP == 0
}

@(private = "file") json_plan_slot :: #force_inline proc "contextless" (id: u32) -> u32 { return id * 0x9E37_79B1 >> 26 }

@(private = "file") json_plan :: #force_inline proc "contextless" (w: ^Json_Writer, o: ^Object) -> ^Json_Plan {
	plan := w.cache.plans[json_plan_slot(o.shape)]
	if intrinsics.expect(plan != nil && plan.id == o.shape, true) { return plan }
	return json_plan_miss(w, o)
}

@(private = "file") json_plan_miss :: #force_no_inline proc "contextless" (w: ^Json_Writer, o: ^Object) -> ^Json_Plan {
	at := json_plan_slot(o.shape)
	if w.cache.seen[at] != o.shape {
		w.cache.seen[at] = o.shape
		return nil
	}
	vm := w.vm
	if !json_bare(o) || .Slow_Elements in o.flags || .Exotic in o.flags { return nil }
	keys, ok := own_keys(vm, o, .Strings)
	if !ok { return nil }
	total := int(elem_hdr(keys).len)
	bytes := 0
	for v in keys.bf[:total] { bytes += int(as_string(v).len) * 6 + 32 }
	if total > JSON_MAX_PLAN || bytes > 64 << 10 { return nil }
	size := size_of(Json_Plan) + total * size_of(Json_Entry)
	plan := (^Json_Plan)(alloc(vm, size + bytes, .Internal))
	plan.pin = rawptr(vm.heap.base + uintptr(o.shape) << 4)
	plan.keys = keys
	plan.entries = ([^]Json_Entry)(uintptr(plan) + size_of(Json_Plan))
	plan.text = ([^]u8)(uintptr(plan) + uintptr(size))
	plan.epoch = 0
	n, pos := 0, 0
	for v in keys.bf[:total] {
		s := as_string(v)
		key := key_from_str(vm, s)
		slot, attrs, found := shape_find(vm, Shape_Id(o.shape), key)
		if !found { return nil }
		if .Enumerable not_in attrs { continue }
		if .Accessor in attrs || !str_is_latin1(s) { return nil }
		start := pos
		out := plan.text[pos:]
		out[0], out[1] = ',', '"'
		k := 2
		view := str_view(vm, s)
		for i in 0 ..< view.len {
			c := view.l1[i]
			if c < 0x20 || c == '"' || c == '\\' { k += json_escape(out[k:], u16(c)) } else { out[k] = c; k += 1 }
		}
		out[k], out[k + 1] = '"', ':'
		k += 2
		pos = (pos + k + 15) &~ 15
		plan.entries[n] = {u32(start), u32(k), slot, key}
		keys.bf[n] = from_cell(s)
		n += 1
	}
	if n != total { elem_hdr(keys).len = u32(n) }
	plan.n = i32(n)
	plan.id = o.shape
	w.cache.plans[at] = plan
	return plan
}

JSON_SCANNED_LEVELS :: 64

@(private = "file") json_deep_slot :: #force_inline proc "contextless" (w: ^Json_Writer, o: ^Object) -> ^Json_Deep {
	i := int(u64(uintptr(o)) * 0x9e37_79b9_7f4a_7c15 >> 32) & (w.deep_cap - 1)
	for w.deep[i].object != nil && w.deep[i].object != o { i = (i + 1) & (w.deep_cap - 1) }
	return &w.deep[i]
}

@(private = "file") json_deep_enter :: #force_no_inline proc "contextless" (w: ^Json_Writer, o: ^Object, level: ^Json_Level) -> bool {
	if w.deep_n * 2 >= w.deep_cap {
		runtime.heap_free(w.deep)
		w.deep_n = w.depth - JSON_SCANNED_LEVELS
		w.deep_cap = max(256, w.deep_cap)
		for w.deep_cap < w.deep_n * 4 { w.deep_cap *= 2 }
		w.deep = ([^]Json_Deep)(runtime.heap_alloc(w.deep_cap * size_of(Json_Deep)))
		if w.deep == nil {
			w.deep_n, w.deep_cap = 0, 0
			json_scrap(w)
			return true
		}
		for &l in ([^]Json_Level)(w.floor)[JSON_SCANNED_LEVELS:w.depth] { json_deep_slot(w, l.object)^ = {l.object, &l} }
	}
	slot := json_deep_slot(w, o)
	if slot.object == nil { w.deep_n += 1 } else if uintptr(slot.level) < uintptr(level) && slot.level.object == o { return false }
	slot^ = {o, level}
	return true
}

@(private = "file") json_note :: #force_inline proc "contextless" (w: ^Json_Writer, level: ^Json_Level, o: ^Object) -> bool {
	from := level
	if intrinsics.expect(w.depth >= JSON_SCANNED_LEVELS, false) {
		if !json_deep_enter(w, o, level) { return false }
		from = &([^]Json_Level)(w.floor)[JSON_SCANNED_LEVELS]
	}
	for l := from; l != w.floor; {
		l = (^Json_Level)(uintptr(l) - size_of(Json_Level))
		if intrinsics.expect(l.object == o, false) { return false }
	}
	return true
}

@(private = "file") json_enter :: #force_no_inline proc "contextless" (w: ^Json_Writer, o: ^Object) -> bool {
	vm := w.vm
	level := w.level == nil ? w.floor : (^Json_Level)(uintptr(w.level) + size_of(Json_Level))
	if stack_low(vm, ([^]Value)(uintptr(level) + size_of(Json_Level) + size_of(Value))) {
		throw_stack_overflow(vm)
		return false
	}
	if !json_note(w, level, o) {
		throw_type(vm, "Converting circular structure to JSON")
		return false
	}
	level^ = {object = o}
	w.level = level
	vm.top = ([^]Value)(uintptr(level) + size_of(Json_Level))
	return true
}

@(private = "file") json_open_clean :: #force_inline proc "contextless" (w: ^Json_Writer, o: ^Object, plan: ^Json_Plan) -> (ok: bool) {
	parent := w.level
	level := (^Json_Level)(uintptr(parent) + size_of(Json_Level))
	n := i64(elem_hdr(o).len)
	if intrinsics.expect(uintptr(level) + size_of(Json_Level) >= uintptr(shared_load(&w.vm.stack_limit)) || w.list != nil || (plan != nil && !json_bare(o)), false) {
		return json_open(w, o, plan)
	}
	if intrinsics.expect(!json_note(w, level, o), false) { return json_open(w, o, plan) }
	level.object = o
	level.plan = plan
	level.i = 0
	if plan != nil {
		level.kind = .Planned
		level.keys = plan.keys
		level.n = i64(plan.n)
	} else {
		level.kind = .Dense
		level.keys = nil
		level.n = n
	}
	w.level = level
	w.vm.top = ([^]Value)(uintptr(level) + size_of(Json_Level))
	w.depth += 1
	json_reserve(w, 1)
	c := u8(plan != nil ? '{' : '[')
	if w.wide { ([^]u16)(w.buf)[w.n] = u16(c) } else { w.buf[w.n] = c }
	w.n += 1
	return true
}

@(private = "file") json_leave :: #force_inline proc "contextless" (w: ^Json_Writer) {
	w.vm.top = ([^]Value)(w.level)
	w.level = w.level == w.floor ? nil : (^Json_Level)(uintptr(w.level) - size_of(Json_Level))
	w.depth -= 1
}

@(private = "file") json_open :: #force_no_inline proc "contextless" (w: ^Json_Writer, o: ^Object, plan: ^Json_Plan) -> (ok: bool) {
	vm := w.vm
	json_enter(w, o) or_return
	l := w.level
	array := o.kind == .Array
	if o.kind == .Proxy { array = is_array(vm, from_cell(o)) or_return }
	switch {
	case array:
		if o.kind == .Array { elems_settle(w.vm, o) }
		dense := o.kind == .Array && .Slow_Elements not_in o.flags
		l.kind = dense && w.replacer == UNDEFINED ? .Dense : .Listed_Array
		l.n = dense ? i64(elem_hdr(o).len) : length_of(vm, o) or_return
		if l.n > i64(vm.heap.str_max / 2) { w.too_long, l.n = true, 0 }
	case w.list != nil:
		l.kind = .Listed_Object
		l.keys = w.list
		l.n = i64(elem_hdr(w.list).len)
	case plan != nil && w.replacer == UNDEFINED && json_bare(o):
		l.kind = .Planned
		l.plan = plan
		l.keys = plan.keys
		l.n = i64(plan.n)
	case:
		l.kind = .Listed_Object
		l.keys = enumerable_own(vm, o, .Keys) or_return
		l.n = i64(elem_hdr(l.keys).len)
	}
	w.depth += 1
	json_unit(w, array ? '[' : '{')
	return true
}

@(private = "file") json_prepare :: proc "contextless" (w: ^Json_Writer, holder: Value, key: Key, value: Value) -> (v: Value, ok: bool) {
	vm := w.vm
	v = value
	name := EMPTY
	if is_object(v) || is_bigint(v) {
		f := get(vm, v, vm.names.toJSON) or_return
		if is_callable(f) {
			name = key_to_value(vm, key)
			v = call(vm, f, v, name) or_return
		}
	}
	if w.replacer != UNDEFINED {
		if name == EMPTY { name = key_to_value(vm, key) }
		h := holder
		if h == EMPTY {
			o := new_object(vm, vm.protos[.Object], 1)
			put(vm, o, key, value)
			h = from_cell(o)
		}
		v = call(vm, w.replacer, h, name, v) or_return
	}
	if is_object(v) {
		#partial switch cell_kind(v) {
		case .Number: v = from_f64(to_number(vm, v) or_return)
		case .String_Object: v = from_cell(to_str(vm, v) or_return)
		case .Boolean, .BigInt_Object: v = (^Wrapper)(as_cell(v)).value
		}
	}
	return v, true
}

@(private = "file") json_member :: #force_no_inline proc "contextless" (w: ^Json_Writer, holder: Value, key: Key, value: Value, in_array, clean: bool) -> (step: Json_Step, ok: bool) {
	vm := w.vm
	v := value
	if !clean && (is_cell(v) && !is_string(v) || w.replacer != UNDEFINED) { v = json_prepare(w, holder, key, value) or_return }
	absent := v == UNDEFINED || is_symbol(v) || is_callable(v)
	if absent && !in_array { return .Skipped, true }
	if is_bigint(v) {
		throw_type(vm, "Do not know how to serialize a BigInt")
		return
	}
	if holder != EMPTY {
		if in_array ? w.level.i > 0 : json_last(w) != '{' { json_unit(w, ',') }
		if w.gap.len > 0 { json_newline(w) }
		if !in_array {
			json_quote(w, as_string(key_to_value(vm, key)))
			json_unit(w, ':')
			if w.gap.len > 0 { json_unit(w, ' ') }
		}
	}
	switch {
	case absent || v == NULL: json_ascii(w, "null")
	case v == TRUE: json_ascii(w, "true")
	case v == FALSE: json_ascii(w, "false")
	case is_number(v):
		if !w.wide {
			json_reserve(w, F64_CHARS)
			if w.n + F64_CHARS <= w.cap { w.n += json_number_text(w.buf[w.n:], v) }
			break
		}
		text: [F64_CHARS]u8 = ---
		json_view(w, {json_number_text(raw_data(&text), v), raw_data(&text), nil})
	case is_string(v): json_quote(w, as_string(v))
	case is_kind(v, .Raw_JSON): json_view(w, str_view(vm, as_string((^Wrapper)(as_cell(v)).value)))
	case:
		o := as_object(v)
		if w.level != nil { w.level.i += 1 }
		plan := o.kind == .Object ? json_plan(w, o) : nil
		json_open(w, o, plan) or_return
		return .Entered, true
	}
	return .Written, true
}

@(private = "file") json_number_text :: #force_inline proc "contextless" (p: [^]u8, v: Value) -> int {
	if is_int(v) { return i32_write(p, as_int(v)) }
	f := as_double(v)
	if f - f != 0 { store(p, load(u32, raw_data(string("null")))); return 4 }
	return f64_write(p, f)
}

@(private = "file") json_put_word :: #force_inline proc "contextless" (out: [^]$T, $W: string) -> int {
	when T == u8 {
		store(out, load(u64, raw_data(string(W + "    "))))
	} else {
		store(out, (#simd[8]u16)(load(#simd[8]u8, raw_data(string(W + "    ")))))
	}
	return len(W)
}

@(private = "file") json_scalar :: #force_inline proc "contextless" (w: ^Json_Writer, out: [^]$T, limit: uintptr, v: Value) -> (n: int, done: bool) {
	switch {
	case is_number(v):
		when T == u8 { return json_number_text(out, v), true } else {
			text: [F64_CHARS]u8 = ---
			k := json_number_text(raw_data(&text), v)
			store(out, (#simd[16]u16)(load(simd.u8x16, &text)))
			if k > 16 { store(out[16:], (#simd[16]u16)(load(simd.u8x16, &text[16]))) }
			return k, true
		}
	case !is_cell(v):
		if v == TRUE { return json_put_word(out, "true"), true }
		if v == FALSE { return json_put_word(out, "false"), true }
		return json_put_word(out, "null"), true
	case as_cell(v).kind == .String:
		s := as_string(v)
		f := str_flags(s)
		if f & (STR_LATIN1 | STR_ROPE | STR_SLICE) != STR_LATIN1 { return }
		k := int(s.len)
		if uintptr(out) + uintptr((k + 2) * size_of(T)) > limit { return }
		p := str_bytes(s)
		out[0] = '"'
		for i := 0; i < k; i += 16 {
			x, m := json_escape_mask(p[i:])
			when T == u8 { store(out[1 + i:], x) } else { store(out[1 + i:], (#simd[16]u16)(x)) }
			if m != 0 && i + int(intrinsics.count_trailing_zeros(m)) / JSON_LANE_BITS < k {
				if uintptr(out) + uintptr((k * 6 + 2) * size_of(T)) > limit { return }
				end := 1 + i + json_escape_run(out[1 + i:], p[i:], k - i)
				out[end] = '"'
				return end + 1, true
			}
		}
		out[k + 1] = '"'
		return k + 2, true
	}
	return
}

@(private = "file") json_loop :: proc "contextless" (w: ^Json_Writer, $T: typeid) -> (ok: bool) {
	vm := w.vm
	pretty := w.gap.len > 0
	next: for w.level != nil && w.wide == (T == u16) && !w.too_long {
		l := w.level
		o := l.object
		switch l.kind {
		case .Dense:
			for l.i < l.n {
				i := l.i
				v := EMPTY
				if i < i64(elem_hdr(o).len) && .Slow_Elements not_in o.flags { v = o.bf[i] }
				if intrinsics.expect(v == EMPTY, false) { v = get_index(vm, from_cell(o), i) or_return }
				json_reserve(w, pretty ? w.depth * w.gap.len : 0)
				out := ([^]T)(w.buf)[w.n:]
				head := int(i > 0)
				out[0] = ','
				if pretty { head += json_indent(w, out[head:]) }
				limit := uintptr(w.buf) + uintptr(w.cap - 32) * size_of(T)
				if n, done := json_scalar(w, out[head:], limit, v); done {
					w.n += n + head
					l.i = i + 1
					continue
				}
				clean := false
				if is_cell(v) && w.replacer == UNDEFINED {
					e := as_object(v)
					plan: ^Json_Plan
					if e.kind == .Object {
						plan = json_plan(w, e)
						clean = plan != nil && json_plan_clean(w, plan, e)
					} else if e.kind == .Array { clean = json_array_clean(w, e) }
					if clean {
						w.n += head
						l.i = i + 1
						json_open_clean(w, e, plan) or_return
						continue next
					}
				}
				step := json_member(w, from_cell(o), index_key(vm, i), v, true, clean) or_return
				if step == .Entered { continue next }
				l.i = i + 1
				if w.wide != (T == u16) { continue next }
			}
		case .Planned:
			plan := l.plan
			for l.i < l.n {
				if intrinsics.expect(o.shape != plan.id, false) {
					l.kind = .Listed_Object
					continue next
				}
				i := l.i
				e := &plan.entries[i]
				v := slot_ptr(o, e.slot)^
				if v == UNDEFINED { l.i = i + 1; continue }
				k := int(e.len)
				json_reserve(w, pretty ? k + w.depth * w.gap.len : k)
				clean := false
				first := int(json_last(w) == '{')
				base := ([^]T)(w.buf)[w.n:]
				head := 0
				if pretty {
					base[0] = ','
					head = 1 - first
					head += json_indent(w, base[head:])
					first = 1
				}
				text := plan.text[e.at:]
				for at := 0; at < k; at += 16 {
					x := load(simd.u8x16, text[at + first:])
					when T == u8 { store(base[head + at:], x) } else { store(base[head + at:], (#simd[16]u16)(x)) }
				}
				k += head - first
				if pretty { base[k] = ' '; k += 1 }
				limit := uintptr(w.buf) + uintptr(w.cap - 32) * size_of(T)
				if n, done := json_scalar(w, base[k:], limit, v); done {
					w.n += k + n
					l.i = i + 1
					continue
				}
				if is_cell(v) {
					c := as_object(v)
					child: ^Json_Plan
					if c.kind == .Object {
						child = json_plan(w, c)
						clean = child != nil && json_plan_clean(w, child, c)
					} else if c.kind == .Array { clean = json_array_clean(w, c) }
					if clean {
						w.n += k
						l.i = i + 1
						json_open_clean(w, c, child) or_return
						continue next
					}
				}
				step := json_member(w, from_cell(o), e.key, v, false, clean) or_return
				if step == .Entered { continue next }
				l.i = i + 1
				if w.wide != (T == u16) { continue next }
			}
		case .Listed_Object:
			for l.i < l.n {
				key := key_from_str(vm, as_string(l.keys.bf[l.i]))
				v := json_listed(vm, o, key, w.list == nil ? l.i : max(i64)) or_return
				step := json_member(w, from_cell(o), key, v, false, false) or_return
				if step == .Entered { continue next }
				l.i += 1
				if w.wide != (T == u16) { continue next }
			}
		case .Listed_Array:
			for l.i < l.n {
				key := index_key(vm, l.i)
				v := get(vm, from_cell(o), key) or_return
				step := json_member(w, from_cell(o), key, v, true, false) or_return
				if step == .Entered { continue next }
				l.i += 1
				if w.wide != (T == u16) { continue next }
			}
		}
		last, empty := T('}'), false
		#partial switch l.kind {
		case .Dense, .Listed_Array: last, empty = ']', l.n == 0
		case: empty = json_last(w) == '{'
		}
		json_leave(w)
		if pretty && !empty { json_newline(w) }
		json_reserve(w, 1)
		([^]T)(w.buf)[w.n] = last
		w.n += 1
		if w.too_long { break }
	}
	return true
}


@(private = "file") json_property_list :: proc "contextless" (vm: ^VM, replacer: ^Object) -> (list: ^Object, ok: bool) {
	n := length_of(vm, replacer) or_return
	list = new_array(vm, 0)
	seen := new_object(vm, nil, 0)
	w: Hole_Walk
	for i := i64(0); i < n; i += 1 {
		v := get_index(vm, from_cell(replacer), i) or_return
		if v == UNDEFINED { i = skip_holes(vm, &w, replacer, i, n); continue }
		if !is_string(v) && !is_number(v) && !is_kind(v, .Number) && !is_kind(v, .String_Object) { continue }
		s := to_str(vm, v) or_return
		key := key_from_str(vm, s)
		p := get_own(vm, seen, key) or_return
		if p.found { continue }
		put(vm, seen, key, TRUE)
		array_append(vm, list, from_cell(s)) or_return
	}
	return list, true
}

@(private = "file") json_gap :: proc "contextless" (vm: ^VM, space: Value) -> (gap: ^String, ok: bool) {
	v := space
	if is_kind(v, .Number) { v = from_f64(to_number(vm, v) or_return) } else if is_kind(v, .String_Object) { v = from_cell(to_str(vm, v) or_return) }
	if is_string(v) {
		s := as_string(v)
		return str_slice(vm, s, 0, min(int(s.len), 10)), true
	}
	n := 0
	if is_number(v) { n = int(clamp(to_integer(vm, v) or_return, 0, 10)) }
	spaces := string("          ")
	return str_from_latin1(vm, transmute([]u8)spaces[:n]), true
}

json_stringify :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	w: Json_Writer = ---
	w = {vm = vm, cache = &vm.builtins.json_writer, floor = (^Json_Level)(vm.top), replacer = UNDEFINED}
	replacer := arg(args, argc, 1)
	if is_callable(replacer) {
		w.replacer = replacer
	} else if is_object(replacer) {
		listed := is_array(vm, replacer) or_return
		if listed { w.list = json_property_list(vm, as_object(replacer)) or_return }
	}
	gap: ^String
	if argc > 2 && args[2] != UNDEFINED {
		gap = json_gap(vm, args[2]) or_return
		w.gap = str_view(vm, gap)
	}
	top := vm.top
	w.buf, w.cap = w.cache.buf, w.cache.cap
	w.cache.buf, w.cache.cap = nil, 0
	w.spaces = w.gap.l1 != nil && json_all_spaces(w.gap)
	if w.gap.u16s != nil { json_widen(&w) }
	res, ok = json_write_root(&w, arg(args, argc, 0))
	vm.top = top
	runtime.heap_free(w.deep)
	if json_scrapped(&w) { return }
	if w.wide || w.cap > JSON_KEEP_BYTES || w.cache.buf != nil {
		runtime.heap_free(w.buf)
	} else { w.cache.buf, w.cache.cap = w.buf, w.cap }
	return
}

@(private = "file") json_write_root :: proc "contextless" (w: ^Json_Writer, v: Value) -> (res: Value, ok: bool) {
	vm := w.vm
	step := json_member(w, EMPTY, vm.names.empty, v, false, false) or_return
	if step == .Skipped { return UNDEFINED, true }
	for w.level != nil && !w.too_long {
		if w.wide { json_loop(w, u16) or_return } else { json_loop(w, u8) or_return }
	}
	if w.too_long { _, _ = str_too_long(vm); return EXC, false }
	str_fits(vm, w.n, w.wide) or_return
	if w.wide { return from_cell(str_from_utf16(vm, ([^]u16)(w.buf)[:w.n])), true }
	return from_cell(str_from_latin1(vm, w.buf[:w.n])), true
}
