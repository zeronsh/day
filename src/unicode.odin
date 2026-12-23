package day

import "core:simd"

@(private = "file") run_lookup :: #force_inline proc "contextless" (runs: []Case_Run, c: u32) -> u32 {
	lo, hi := 0, len(runs)
	for lo < hi {
		mid := (lo + hi) / 2
		if runs[mid].start <= c { lo = mid + 1 } else { hi = mid }
	}
	for i := lo - 1; i >= max(0, lo - 4); i -= 1 {
		run := runs[i]
		off := c - run.start
		if off % u32(run.step) == 0 && off / u32(run.step) < u32(run.count) { return u32(i32(c) + run.delta) }
	}
	return c
}

rune_lower :: proc "contextless" (c: u32) -> u32 {
	if c < 128 { return c - 'A' < 26 ? c + 32 : c }
	return run_lookup(LOWER_RUNS[:], c)
}

rune_upper :: proc "contextless" (c: u32) -> (mapped: [3]u16, simple: u32) {
	if c < 128 { return {}, c - 'a' < 26 ? c - 32 : c }
	if c < 0x10000 {
		lo, hi := 0, len(UPPER_SPECIAL)
		for lo < hi {
			mid := (lo + hi) / 2
			if UPPER_SPECIAL[mid].from < u16(c) { lo = mid + 1 } else { hi = mid }
		}
		if lo < len(UPPER_SPECIAL) && UPPER_SPECIAL[lo].from == u16(c) { return UPPER_SPECIAL[lo].to, 0 }
		if u := run_lookup(UCD_UPPER_RUNS[:], c); u != c { return {}, u }
	}
	return {}, run_lookup(UPPER_EXTRA_RUNS[:], c)
}

@(private = "file") latin1_case_mask :: #force_inline proc "contextless" (v: #simd[$N]u8, $upper: bool) -> #simd[N]u8 {
	V :: #simd[N]u8
	when upper { D :: 0x20 } else { D :: 0 }
	A, B, X :: 'A' + D, 0xc0 + D, 0xd7 + D
	ascii := simd.lanes_lt(simd.sub(v, V(A)), V(26))
	high := simd.lanes_lt(simd.sub(v, V(B)), V(31))
	high = simd.bit_and(high, simd.lanes_ne(v, V(X)))
	return simd.bit_and(simd.bit_or(ascii, high), V(0x20))
}

@(private = "file") latin1_flips :: #force_inline proc "contextless" (c: u8, $upper: bool) -> bool {
	when upper { D :: 0x20 } else { D :: 0 }
	A, B, X :: 'A' + D, 0xc0 + D, 0xd7 + D
	return c - A < 26 || (c - B < 31 && c != X)
}

@(private = "file") latin1_case :: proc "contextless" (vm: ^VM, s: ^String, v: Str_View, $upper: bool) -> ^String {
	first := 0
	for ; first + 64 <= v.len; first += 64 { if any_set(latin1_case_mask(load(#simd[64]u8, v.l1[first:]), upper)) { break } }
	for ; first + 16 <= v.len; first += 16 {
		if simd.reduce_max(latin1_case_mask(load(simd.u8x16, v.l1[first:]), upper)) != 0 { break }
	}
	for first < v.len && !latin1_flips(v.l1[first], upper) { first += 1 }
	if first == v.len { return s }
	r, dst := str_new_latin1(vm, v.len)
	copy_bytes(dst, v.l1, first)
	i := first
	for ; i + 16 <= v.len; i += 16 {
		x := load(simd.u8x16, v.l1[i:])
		store(dst[i:], simd.bit_xor(x, latin1_case_mask(x, upper)))
	}
	for ; i < v.len; i += 1 { dst[i] = v.l1[i] ~ (latin1_flips(v.l1[i], upper) ? 0x20 : 0) }
	return r
}

@(private = "file") ascii_case_run :: proc "contextless" (sb: ^Str_Builder, v: Str_View, from: int, $upper: bool) -> int {
	i := from
	if v.l1 != nil { return i }
	for ; i + 16 <= v.len; i += 16 {
		x := load(simd.u16x16, v.u16s[i:])
		if simd.reduce_max(x) >= 0x80 || !sb_reserve(sb, 16, true) { break }
		A :: u16('a') when upper else u16('A')
		flips := simd.bit_and(simd.lanes_lt(simd.sub(x, simd.u16x16(A)), simd.u16x16(26)), simd.u16x16(0x20))
		store(([^]u16)(sb.data)[sb.len:], simd.bit_xor(x, flips))
		sb.len += 16
	}
	return i
}

@(private = "file") CASE_MEMO :: 64

@(private = "file") memo_run :: proc "contextless" (sb: ^Str_Builder, v: Str_View, from: int, memo: ^[CASE_MEMO][2]u16) -> (at: int, ok: bool) {
	at = from
	sb_reserve(sb, v.len - at, true) or_return
	out := ([^]u16)(sb.data)[sb.len - at:]
	for at < v.len {
		c := view_at(v, at)
		m := memo[c & (CASE_MEMO - 1)]
		if m[0] != c || m[1] == 0 { break }
		out[at] = m[1]
		at += 1
	}
	sb.len += at - from
	return at, true
}

str_lower :: proc "contextless" (vm: ^VM, s: ^String) -> (ret: ^String, ok: bool) {
	v := str_view(vm, s)
	if v.l1 != nil { return latin1_case(vm, s, v, false), true }
	sb: Str_Builder
	sb_init(vm, &sb, v.len)
	memo: [CASE_MEMO][2]u16
	for i := 0; i < v.len; {
		if v.u16s[i] < 0x80 {
			if at := ascii_case_run(&sb, v, i, false); at != i { i = at; continue }
		}
		c, n := view_code_point(v, i)
		m := &memo[c & (CASE_MEMO - 1)]
		if m[1] != 0 && rune(m[0]) == c {
			i = memo_run(&sb, v, i, &memo) or_break
			continue
		}
		switch c {
		case 0x130:
			sb_unit(&sb, 'i')
			sb_unit(&sb, 0x307)
		case 0x3a3: sb_unit(&sb, sigma_is_final(vm, v, i) or_return ? 0x3c2 : 0x3c3)
		case:
			lower := rune_lower(u32(c))
			if c < 0x10000 && lower < 0x10000 { m^ = {u16(c), u16(lower)} }
			sb_rune(&sb, rune(lower))
		}
		i += n
	}
	return sb_finish(&sb)
}

str_upper :: proc "contextless" (vm: ^VM, s: ^String) -> (ret: ^String, ok: bool) {
	v := str_view(vm, s)
	if v.l1 != nil && !latin1_upper_escapes(v) { return latin1_case(vm, s, v, true), true }
	sb: Str_Builder
	sb_init(vm, &sb, v.len)
	memo: [CASE_MEMO][2]u16
	for i := 0; i < v.len; {
		if v.l1 == nil && v.u16s[i] < 0x80 {
			if at := ascii_case_run(&sb, v, i, true); at != i { i = at; continue }
		}
		c, n := view_code_point(v, i)
		m := &memo[c & (CASE_MEMO - 1)]
		if m[1] != 0 && rune(m[0]) == c {
			i = memo_run(&sb, v, i, &memo) or_break
			continue
		}
		mapped, simple := rune_upper(u32(c))
		if simple != 0 || c == 0 {
			if c < 0x10000 && simple < 0x10000 { m^ = {u16(c), u16(simple)} }
			sb_rune(&sb, rune(simple))
		} else {
			for u in mapped { if u != 0 { sb_unit(&sb, u) } }
		}
		i += n
	}
	return sb_finish(&sb)
}

@(private = "file") latin1_upper_escapes :: proc "contextless" (v: Str_View) -> bool {
	found := simd.u8x16(0)
	i := 0
	for ; i + 16 <= v.len; i += 16 {
		x := load(simd.u8x16, v.l1[i:])
		found = simd.bit_or(found, simd.lanes_eq(x, simd.u8x16(0xdf)))
		found = simd.bit_or(found, simd.lanes_eq(x, simd.u8x16(0xb5)))
		found = simd.bit_or(found, simd.lanes_eq(x, simd.u8x16(0xff)))
	}
	if simd.reduce_max(found) != 0 { return true }
	for ; i < v.len; i += 1 { if c := v.l1[i]; c == 0xdf || c == 0xb5 || c == 0xff { return true } }
	return false
}

@(private = "file") sigma_is_final :: proc "contextless" (vm: ^VM, v: Str_View, at: int) -> (final, ok: bool) {
	context = vm.ctx
	arena := Arena{vm = vm}
	context.allocator = arena_allocator(&arena)
	defer arena_destroy(&arena)
	Sets :: struct { cased, ignorable: Re_Set }
	sets: Sets
	loaded := attempt(vm, proc(data: rawptr) {
		sets := (^Sets)(data)
		sets.cased, _ = re_binary_property("Cased")
		sets.ignorable, _ = re_binary_property("Case_Ignorable")
	}, &sets)
	if !loaded {
		arena_destroy(&arena)
		memory_throw(vm)
		return
	}
	cased, ignorable := sets.cased, sets.ignorable
	before := false
	for i := at - 1; i >= 0; i -= 1 {
		if i > 0 && view_at(v, i) & 0xfc00 == 0xdc00 && view_at(v, i - 1) & 0xfc00 == 0xd800 { i -= 1 }
		c, _ := view_code_point(v, i)
		if re_set_has(ignorable[:], u32(c)) { continue }
		before = re_set_has(cased[:], u32(c))
		break
	}
	if !before { return false, true }
	for i := at + 1; i < v.len; {
		c, n := view_code_point(v, i)
		i += n
		if re_set_has(ignorable[:], u32(c)) { continue }
		return !re_set_has(cased[:], u32(c)), true
	}
	return true, true
}

Norm_Form :: enum u8 { NFC, NFD, NFKC, NFKD }

Norm_Table :: struct {
	cps:     [NORM_ENTRIES]u32,
	starts:  [NORM_ENTRIES + 1]u16,
	compat:  [NORM_ENTRIES]bool,
	targets: [NORM_UNITS]u32,
	pairs:   [2048]u16,
	ccc:     [CCC_RUNS]struct { first, last: u32, class: u8 },
	page:    [NORM_PAGES + 1]struct { entry, run: u16 },
	inert:   [Norm_Form][INERT_END >> 6]u64,
}
@(private = "file") INERT_END :: 0x3400
@(private = "file") NORM_PAGES :: 0x30000 >> NORM_PAGE_SHIFT
@(private = "file") NORM_PAGE_SHIFT :: 7

@(private = "file") take_varint :: proc "contextless" (d: []u8, i: ^int) -> u32 {
	r := u32(0)
	for {
		b := d[i^]
		i^ += 1
		r = r << 7 | u32(b & 127)
		if b < 128 { return r }
	}
}

@(private = "file") pair_slot :: #force_inline proc "contextless" (a, b: u32) -> u32 { return (a * 0x9e3779b1 ~ b * 0x85ebca6b) >> 21 }

@(private = "file") norm_table :: proc "contextless" (vm: ^VM) -> (table: ^Norm_Table, ok: bool) {
	if vm.atoms.norm != nil { return vm.atoms.norm, true }
	t := (^Norm_Table)(raw_data(make_or_throw(vm, Norm_Table, 1) or_return))
	vm.atoms.norm = t
	cp, target, header := u32(0), u32(0), u8(0)
	n, units := 0, 0
	for i := 0; i < len(NORM_DATA); {
		delta := take_varint(NORM_DATA[:], &i)
		b := NORM_DATA[i]
		i += 1
		if delta == 0 {
			for _ in 0 ..= b {
				cp += 1
				target += 1
				t.cps[n], t.starts[n], t.compat[n] = cp, u16(units), header & 32 != 0
				t.targets[units] = target
				n += 1
				units += 1
			}
			continue
		}
		header = b
		cp += delta
		t.cps[n], t.starts[n], t.compat[n] = cp, u16(units), header & 32 != 0
		n += 1
		for _ in 0 ..< header & 31 {
			z := take_varint(NORM_DATA[:], &i)
			target += z & 1 != 0 ? ~(z >> 1) : z >> 1
			t.targets[units] = target
			units += 1
		}
		if header & 31 == 2 && header & 96 == 0 {
			slot := pair_slot(t.targets[units - 2], t.targets[units - 1])
			for t.pairs[slot] != 0 { slot = (slot + 1) & 2047 }
			t.pairs[slot] = u16(n)
		}
	}
	t.starts[n] = u16(units)
	at := u32(0)
	k := 0
	for i := 0; i < len(CCC_DATA); k += 1 {
		at += take_varint(CCC_DATA[:], &i)
		last := at + take_varint(CCC_DATA[:], &i)
		t.ccc[k] = {at, last, CCC_DATA[i]}
		i += 1
		at = last
	}
	entry, run := 0, 0
	for &page, i in t.page {
		first := u32(i) << NORM_PAGE_SHIFT
		for entry < len(t.cps) && t.cps[entry] < first { entry += 1 }
		for run < len(t.ccc) && t.ccc[run].last < first { run += 1 }
		page = {u16(entry), u16(run)}
	}
	for &set in t.inert { for &word in set { word = max(u64) } }
	for c, i in t.cps {
		at := t.starts[i]
		pair := t.starts[i + 1] - at == 2 && !t.compat[i]
		composed := pair && compose_pair(t, t.targets[at], t.targets[at + 1]) == c
		if composed { inert_clear(t, t.targets[at + 1], {.NFC, .NFKC}) }
		inert_clear(t, c, t.compat[i] ? {.NFKC, .NFKD} : composed ? {.NFD, .NFKC, .NFKD} : ~{})
	}
	for run in t.ccc { for c in run.first ..= run.last { inert_clear(t, c, ~{}) } }
	for c in u32(0x1161) ..= 0x11c2 { inert_clear(t, c, {.NFC, .NFKC}) }
	return t, true
}

@(private = "file") inert_clear :: proc "contextless" (t: ^Norm_Table, c: u32, forms: bit_set[Norm_Form]) {
	if c < INERT_END { for form in forms { t.inert[form][c >> 6] &~= 1 << (c & 63) } }
}

@(private = "file") is_inert :: #force_inline proc "contextless" (t: ^Norm_Table, form: Norm_Form, c: u16) -> bool {
	if c < INERT_END { return t.inert[form][c >> 6] >> (c & 63) & 1 != 0 }
	return c < 0xa000 || ((form == .NFC || form == .NFKC) && c - 0xac00 < 11172)
}

@(private = "file") canonical_start :: proc "contextless" (vm: ^VM, v: Str_View, i: int) -> (yes: bool, ok: bool) {
	if i >= v.len || view_at(v, i) < 0x300 { return true, true }
	t := norm_table(vm) or_return
	return is_inert(t, .NFC, view_at(v, i)), true
}

str_canonical_cmp :: proc "contextless" (vm: ^VM, a, b: ^String) -> (order: int, ok: bool) {
	x, y := str_view(vm, a), str_view(vm, b)
	if x.l1 != nil && y.l1 != nil { return view_cmp(x, y), true }
	i := view_prefix(x, y)
	if i == x.len && i == y.len { return 0, true }
	start: bool
	for ;; i -= 1 {
		start = canonical_start(vm, x, i) or_return
		if start { start = canonical_start(vm, y, i) or_return }
		if start || i == 0 { break }
	}
	if start && (i >= min(x.len, y.len) || view_at(x, i) != view_at(y, i)) {
		start = canonical_start(vm, x, i + 1) or_return
		if start { start = canonical_start(vm, y, i + 1) or_return }
		if start { return view_cmp(view_sub(x, i, x.len), view_sub(y, i, y.len)), true }
	}
	p := str_normalize(vm, str_slice(vm, a, i, x.len), .NFC) or_return
	q := str_normalize(vm, str_slice(vm, b, i, y.len), .NFC) or_return
	return str_cmp(vm, p, q), true
}

@(private = "file") combining_class :: proc "contextless" (t: ^Norm_Table, c: u32) -> u8 {
	page := c >> NORM_PAGE_SHIFT
	if c < 0x300 || page >= NORM_PAGES { return 0 }
	run := int(t.page[page].run)
	for run < len(t.ccc) && t.ccc[run].last < c { run += 1 }
	return run < len(t.ccc) && t.ccc[run].first <= c ? t.ccc[run].class : 0
}

@(private = "file") Norm_Char :: struct { cp: u32, class: u8 }
@(private = "file") NORM_EXPANSION :: 32

@(private = "file") decompose :: proc(t: ^Norm_Table, out: ^[dynamic]Norm_Char, c: u32, compat: bool) {
	if c - 0xac00 < 11172 {
		s := c - 0xac00
		append(out, Norm_Char{0x1100 + s / 588, 0}, Norm_Char{0x1161 + s % 588 / 28, 0})
		if s % 28 != 0 { append_one(out, Norm_Char{0x11a7 + s % 28, 0}) }
		return
	}
	if page := c >> NORM_PAGE_SHIFT; c >= 0xa0 && page < NORM_PAGES {
		lo, hi := int(t.page[page].entry), int(t.page[page + 1].entry)
		for lo < hi {
			mid := (lo + hi) / 2
			if t.cps[mid] < c { lo = mid + 1 } else { hi = mid }
		}
		if lo < int(t.page[page + 1].entry) && t.cps[lo] == c && (compat || !t.compat[lo]) {
			for i in t.starts[lo] ..< t.starts[lo + 1] { decompose(t, out, t.targets[i], compat) }
			return
		}
	}
	class := combining_class(t, c)
	append_one(out, Norm_Char{c, class})
	if class == 0 { return }
	i := len(out) - 1
	for ; i > 0 && out[i - 1].class > class; i -= 1 { out[i] = out[i - 1] }
	out[i] = {c, class}
}

@(private = "file") compose_pair :: proc "contextless" (t: ^Norm_Table, a, b: u32) -> u32 {
	if a - 0x1100 < 19 && b - 0x1161 < 21 { return 0xac00 + ((a - 0x1100) * 21 + b - 0x1161) * 28 }
	if a - 0xac00 < 11172 && (a - 0xac00) % 28 == 0 && b - 0x11a8 < 27 { return a + b - 0x11a7 }
	for slot := pair_slot(a, b); t.pairs[slot] != 0; slot = (slot + 1) & 2047 {
		entry := t.pairs[slot] - 1
		if at := t.starts[entry]; t.targets[at] == a && t.targets[at + 1] == b { return t.cps[entry] }
	}
	return 0
}

str_normalize :: proc "contextless" (vm: ^VM, s: ^String, form: Norm_Form) -> (ret: ^String, ok: bool) {
	v := str_view(vm, s)
	if v.l1 != nil {
		if form == .NFC || ascii_prefix(v.l1, v.len) == v.len { return s, true }
	} else if form == .NFC {
		all: u16
		for u in v.u16s[:min(v.len, 64)] { all = max(all, u) }
		if v.len > 64 && all < 0x300 { for u in v.u16s[64:v.len] { all = max(all, u) } }
		if all < 0x300 { return s, true }
	}
	t := norm_table(vm) or_return
	context = vm.ctx
	sb: Str_Builder
	sb_init(vm, &sb, v.len)
	chars: [dynamic]Norm_Char
	defer delete(chars)
	for i := 0; i < v.len; {
		plain := i
		if v.l1 != nil { plain += ascii_prefix(v.l1[i:], v.len - i) } else {
			for plain < v.len && is_inert(t, form, v.u16s[plain]) { plain += 1 }
			if plain - i == v.len { return s, true }
		}
		from := plain == v.len ? plain : max(i, plain - 1)
		sb_view(&sb, view_sub(v, i, from))
		i = from
		clear(&chars)
		for i < v.len && (i <= plain || !is_inert(t, form, view_at(v, i))) {
			c, n := view_code_point(v, i)
			if len(chars) + NORM_EXPANSION > cap(chars) {
				heap_require(vm, cap(chars) * 32) or_return
				if !try_reserve(vm, &chars, len(chars) + NORM_EXPANSION) {
					memory_throw(vm)
					return nil, false
				}
			}
			decompose(t, &chars, u32(c), form >= .NFKC)
			i += n
		}
		if form == .NFC || form == .NFKC { compose(t, &chars) }
		for c in chars { sb_rune(&sb, rune(c.cp)) }
	}
	return sb_finish(&sb)
}

@(private = "file") compose :: proc(t: ^Norm_Table, chars: ^[dynamic]Norm_Char) {
	starter, last, k := -1, -1, 0
	for c in chars {
		if starter >= 0 && last < int(c.class) {
			if joined := compose_pair(t, chars[starter].cp, c.cp); joined != 0 {
				chars[starter].cp = joined
				continue
			}
		}
		if c.class == 0 { starter, last = k, -1 } else { last = int(c.class) }
		chars[k] = c
		k += 1
	}
	resize(chars, k)
}
