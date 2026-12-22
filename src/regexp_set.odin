package day

import "core:slice"
import "core:strings"

Re_Range :: struct { lo, hi: u32 }
Re_Set :: [dynamic]Re_Range

RE_MAX_CP :: u32(0x10ffff)

re_set_of :: proc(ranges: ..Re_Range) -> Re_Set {
	s := make(Re_Set, 0, len(ranges))
	append(&s, ..ranges)
	return s
}

re_set_add :: #force_inline proc(s: ^Re_Set, lo, hi: u32) { append_one(s, Re_Range{lo, hi}) }

@(private="file")
extend :: #force_inline proc(s: ^Re_Set, lo, hi: u32) {
	if len(s) > 0 && s[len(s) - 1].hi + 1 == lo { s[len(s) - 1].hi = hi } else { re_set_add(s, lo, hi) }
}

@(private="file")
merge_sort_ranges :: proc(s: []Re_Range) {
	from, to := s, make([]Re_Range, len(s))
	for {
		runs, i, out := 0, 0, 0
		for i < len(s) {
			a := i
			a_end := a + 1
			for a_end < len(s) && from[a_end - 1].lo <= from[a_end].lo { a_end += 1 }
			b, b_end := a_end, min(a_end + 1, len(s))
			for b_end < len(s) && from[b_end - 1].lo <= from[b_end].lo { b_end += 1 }
			i = b_end
			runs += 1
			for ; a < a_end || b < b_end; out += 1 {
				if b == b_end || (a < a_end && from[a].lo <= from[b].lo) {
					to[out] = from[a]
					a += 1
				} else {
					to[out] = from[b]
					b += 1
				}
			}
		}
		from, to = to, from
		if runs <= 1 { break }
	}
	if raw_data(from) != raw_data(s) { copy(s, from) }
}

re_set_normalize :: proc(s: ^Re_Set) {
	if len(s) < 2 { return }
	sorted := true
	for i in 1 ..< len(s) { if s[i].lo <= s[i - 1].hi + 1 { sorted = false; break } }
	if sorted { return }
	merge_sort_ranges(s[:])
	n := 0
	for r in s[1:] {
		if r.lo <= s[n].hi + 1 {
			s[n].hi = max(s[n].hi, r.hi)
		} else {
			n += 1
			s[n] = r
		}
	}
	resize(s, n + 1)
}

re_set_invert :: proc(s: Re_Set) -> Re_Set {
	out := make(Re_Set, 0, len(s) + 1)
	next := u32(0)
	for r in s {
		if r.lo > next { re_set_add(&out, next, r.lo - 1) }
		next = r.hi + 1
	}
	if next <= RE_MAX_CP { re_set_add(&out, next, RE_MAX_CP) }
	return out
}

re_set_intersect :: proc(a, b: []Re_Range) -> Re_Set {
	out := make(Re_Set)
	i, j := 0, 0
	for i < len(a) && j < len(b) {
		lo, hi := max(a[i].lo, b[j].lo), min(a[i].hi, b[j].hi)
		if lo <= hi { re_set_add(&out, lo, hi) }
		if a[i].hi < b[j].hi { i += 1 } else { j += 1 }
	}
	return out
}

re_set_subtract :: proc(a, b: Re_Set) -> Re_Set { return re_set_intersect(a[:], re_set_invert(b)[:]) }

re_set_has :: proc "contextless" (s: []Re_Range, c: u32) -> bool {
	lo, hi := 0, len(s)
	for lo < hi {
		mid := (lo + hi) / 2
		if c > s[mid].hi { lo = mid + 1 } else if c < s[mid].lo { hi = mid } else { return true }
	}
	return false
}

re_set_single :: proc(s: []Re_Range) -> (c: u32, ok: bool) {
	if len(s) == 1 && s[0].lo == s[0].hi { return s[0].lo, true }
	return 0, false
}

@(private="file")
map_runs :: proc(out: ^Re_Set, s: []Re_Range, runs: []Case_Run, reverse: bool) {
	for run in runs {
		base, delta := i64(run.start), i64(run.delta)
		if reverse { base += delta; delta = -delta }
		step := i64(run.step)
		last := base + i64(run.count - 1) * step
		lo, hi := 0, len(s)
		for lo < hi {
			mid := (lo + hi) / 2
			if i64(s[mid].hi) < base { lo = mid + 1 } else { hi = mid }
		}
		for r in s[lo:] {
			if i64(r.lo) > last { break }
			from := (max(i64(r.lo), base) - base + step - 1) / step
			to := (min(i64(r.hi), last) - base) / step
			if from > to { continue }
			if step == 1 {
				re_set_add(out, u32(base + from + delta), u32(base + to + delta))
			} else {
				for k in from ..= to {
					c := u32(base + k * step + delta)
					re_set_add(out, c, c)
				}
			}
		}
	}
}

re_case_runs :: proc "contextless" (unicode: bool) -> []Case_Run { return unicode ? UCD_FOLD_RUNS[:] : UCD_UPPER_RUNS[:] }

re_set_close_case :: proc(s: ^Re_Set, unicode: bool) {
	if len(s) == 0 || (len(s) == 1 && s[0].lo == 0 && s[0].hi == RE_MAX_CP) { return }
	if s[len(s) - 1].hi < 128 {
		n := len(s)
		for i in 0 ..< n {
			r := s[i]
			lo, hi := max(r.lo, 'A'), min(r.hi, 'Z')
			if lo <= hi { re_set_add(s, lo + 32, hi + 32) }
			lo, hi = max(r.lo, 'a'), min(r.hi, 'z')
			if lo <= hi { re_set_add(s, lo - 32, hi - 32) }
		}
		re_set_normalize(s)
		if unicode {
			has_k, has_s := re_set_has(s[:], 'k'), re_set_has(s[:], 's')
			if has_s { re_set_add(s, 0x17f, 0x17f) }
			if has_k { re_set_add(s, 0x212a, 0x212a) }
		}
		return
	}
	runs := re_case_runs(unicode)
	n := len(s)
	images := make(Re_Set)
	map_runs(&images, s[:n], runs, false)
	append(s, ..images[:])
	re_set_normalize(s)
	clear(&images)
	map_runs(&images, s[:], runs, true)
	append(s, ..images[:])
	re_set_normalize(s)
}

@(private="file")
folding_sources :: proc() -> Re_Set {
	out := make(Re_Set, 0, 1600)
	for run in UCD_FOLD_RUNS {
		if run.step == 1 { re_set_add(&out, run.start, run.start + u32(run.count) - 1); continue }
		for k in 0 ..< u32(run.count) { re_set_add(&out, run.start + k * u32(run.step), run.start + k * u32(run.step)) }
	}
	re_set_normalize(&out)
	return out
}

re_set_fold :: proc(s: Re_Set) -> Re_Set {
	if len(s) == 0 { return s }
	images := make(Re_Set)
	map_runs(&images, s[:], UCD_FOLD_RUNS[:], false)
	if len(images) == 0 { return s }
	out := re_set_subtract(s, folding_sources())
	append(&out, ..images[:])
	re_set_normalize(&out)
	return out
}

re_set_invert_folded :: proc(s: Re_Set) -> Re_Set { return re_set_subtract(re_set_invert(s), folding_sources()) }

re_canonicalize :: proc "contextless" (c: u32, unicode: bool) -> u32 {
	if c < 128 {
		if unicode { return c - 'A' < 26 ? c + 32 : c }
		return c - 'a' < 26 ? c - 32 : c
	}
	runs := re_case_runs(unicode)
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

@(private="file")
read_varint :: #force_inline proc "contextless" (data: []u8, i: ^int) -> u32 {
	n := u32(0)
	for {
		b := data[i^]
		i^ += 1
		n = n << 7 | u32(b & 127)
		if b < 128 { return n }
	}
}

re_decode_ranges :: proc(out: ^Re_Set, data: []u8) {
	pos, i := u32(0), 0
	for i < len(data) {
		lo := pos + read_varint(data, &i)
		hi := lo + read_varint(data, &i)
		re_set_add(out, lo, hi)
		pos = hi + 1
	}
}

@(private="file")
find_name :: proc "contextless" (table, name: string) -> int {
	if len(name) == 0 { return -1 }
	index, start := 0, 0
	for i in 0 ..< len(table) {
		switch table[i] {
		case ',', ';':
			if table[start:i] == name { return index }
			start = i + 1
			if table[i] == ';' { index += 1 }
		}
	}
	return -1
}

@(private="file")
CATEGORY_UPPER_LOWER :: 30

@(private="file")
category_index :: proc "contextless" (name: string) -> u32 {
	mask := UCD_CATEGORY_MASKS[find_name(UCD_CATEGORY_NAMES, name)]
	i := u32(0)
	for mask >> i & 1 == 0 { i += 1 }
	return i
}

@(private="file")
category_set :: proc(mask: u32) -> Re_Set {
	upper, lower := category_index("Lu"), category_index("Ll")
	out := make(Re_Set)
	pos, i := u32(0), 0
	for i < len(UCD_CATEGORY_RUNS) {
		b := UCD_CATEGORY_RUNS[i]
		i += 1
		n := u32(b & 7) + 1
		if n == 8 { n += read_varint(UCD_CATEGORY_RUNS[:], &i) }
		kind := u32(b >> 3)
		if kind < CATEGORY_UPPER_LOWER {
			if mask >> kind & 1 != 0 { extend(&out, pos, pos + n - 1) }
		} else {
			first, second := upper, lower
			if kind != CATEGORY_UPPER_LOWER { first, second = lower, upper }
			has_first, has_second := mask >> first & 1 != 0, mask >> second & 1 != 0
			if has_first && has_second {
				extend(&out, pos, pos + n - 1)
			} else if has_first || has_second {
				for k := has_first ? u32(0) : 1; k < n; k += 2 { extend(&out, pos + k, pos + k) }
			}
		}
		pos += n
	}
	return out
}

@(private="file")
script_set :: proc(script: int, extensions: bool) -> Re_Set {
	out := make(Re_Set)
	pos, i := u32(0), 0
	for i < len(UCD_SCRIPT_RUNS) {
		n := read_varint(UCD_SCRIPT_RUNS[:], &i)
		if int(UCD_SCRIPT_RUNS[i]) == script { extend(&out, pos, pos + n - 1) }
		i += 1
		pos += n
	}
	if !extensions { return out }
	included, listed := make(Re_Set), make(Re_Set)
	pos, i = 0, 0
	data := UCD_SCRIPT_EXTENSION_RUNS[:]
	for i < len(data) {
		lo := pos + read_varint(data, &i)
		hi := lo + read_varint(data, &i)
		n := int(data[i])
		i += 1
		re_set_add(&listed, lo, hi)
		for s in data[i:i + n] { if int(s) == script { re_set_add(&included, lo, hi) } }
		i += n
		pos = hi + 1
	}
	re_set_normalize(&listed)
	out = re_set_subtract(out, listed)
	append(&out, ..included[:])
	re_set_normalize(&out)
	return out
}

re_binary_property :: proc(name: string) -> (Re_Set, bool) {
	switch name {
	case "Any": return re_set_of({0, RE_MAX_CP}), true
	case "ASCII": return re_set_of({0, 127}), true
	case "Assigned": return re_set_invert(category_set(1 << category_index("Cn"))), true
	}
	index := find_name(UCD_BINARY_NAMES, name)
	if index < 0 { return nil, false }
	out := make(Re_Set)
	re_decode_ranges(&out, UCD_BINARY_RANGES[UCD_BINARY_OFFSETS[index]:UCD_BINARY_OFFSETS[index + 1]])
	return out, true
}

re_property :: proc(name, value: string, has_value: bool) -> (Re_Set, bool) {
	if !has_value {
		if index := find_name(UCD_CATEGORY_NAMES, name); index >= 0 { return category_set(UCD_CATEGORY_MASKS[index]), true }
		return re_binary_property(name)
	}
	switch name {
	case "General_Category", "gc":
		if index := find_name(UCD_CATEGORY_NAMES, value); index >= 0 { return category_set(UCD_CATEGORY_MASKS[index]), true }
	case "Script", "sc", "Script_Extensions", "scx":
		if index := find_name(UCD_SCRIPT_NAMES, value); index >= 0 {
			return script_set(index, name == "Script_Extensions" || name == "scx"), true
		}
	}
	return nil, false
}

RE_TONE_FIRST :: u32(0x1f3fb)

@(private="file")
add_sequence :: proc(out: ^[dynamic][]u32, cps: ..u32) { append_one(out, slice.clone(cps)) }

re_string_property :: proc(name: string, singles: ^Re_Set, out: ^[dynamic][]u32) -> bool {
	switch name {
	case "Basic_Emoji":
		re_decode_ranges(singles, UCD_EMOJI_SINGLE[:])
		bases := make(Re_Set)
		re_decode_ranges(&bases, UCD_EMOJI_WITH_VS[:])
		for r in bases { for c in r.lo ..= r.hi { add_sequence(out, c, 0xfe0f) } }
	case "Emoji_Keycap_Sequence":
		for c in "#*0123456789" { add_sequence(out, u32(c), 0xfe0f, 0x20e3) }
	case "RGI_Emoji_Modifier_Sequence":
		bases, _ := re_binary_property("Emoji_Modifier_Base")
		for r in bases {
			for c in r.lo ..= r.hi {
				if slice.contains(UCD_EMOJI_BASES_WITHOUT_RGI[:], c) { continue }
				for t in u32(0) ..< 5 { add_sequence(out, c, RE_TONE_FIRST + t) }
			}
		}
	case "RGI_Emoji_Flag_Sequence":
		for i := 0; i < len(UCD_EMOJI_FLAGS); i += 2 {
			add_sequence(out, 0x1f1e6 + u32(UCD_EMOJI_FLAGS[i]), 0x1f1e6 + u32(UCD_EMOJI_FLAGS[i + 1]))
		}
	case "RGI_Emoji_Tag_Sequence":
		rest := string(UCD_EMOJI_TAGS)
		for tag in strings.split_iterator(&rest, ";") {
			if tag == "" { continue }
			seq := make([dynamic]u32)
			append_one(&seq, 0x1f3f4)
			for c in tag { append_one(&seq, 0xe0000 + u32(c)) }
			append_one(&seq, 0xe007f)
			append_one(out, seq[:])
		}
	case "RGI_Emoji_ZWJ_Sequence":
		start := 0
		for b, i in UCD_EMOJI_ZWJ {
			if b != 255 { continue }
			template := UCD_EMOJI_ZWJ[start:i]
			start = i + 1
			tones := 0
			for t in template { if t == 0 { tones += 1 } }
			combinations := 1
			for _ in 0 ..< tones { combinations *= 5 }
			for n in 0 ..< combinations {
				seq := make([]u32, len(template))
				choice := n
				for t, k in template {
					if t == 0 {
						seq[k] = RE_TONE_FIRST + u32(choice % 5)
						choice /= 5
					} else {
						seq[k] = UCD_EMOJI_ZWJ_ALPHABET[t - 1]
					}
				}
				append_one(out, seq)
			}
		}
	case "RGI_Emoji":
		for part in ([]string{"Basic_Emoji", "Emoji_Keycap_Sequence", "RGI_Emoji_Modifier_Sequence", "RGI_Emoji_Flag_Sequence", "RGI_Emoji_Tag_Sequence", "RGI_Emoji_ZWJ_Sequence"}) {
			re_string_property(part, singles, out)
		}
	case:
		return false
	}
	return true
}
