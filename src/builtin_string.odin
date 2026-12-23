package day

import "core:simd"

this_string :: #force_inline proc "contextless" (vm: ^VM, this: Value) -> (ret: ^String, ok: bool) {
	if is_string(this) { return as_string(this), true }
	return this_string_slow(vm, this)
}

@(private = "file") this_string_slow :: #force_no_inline proc "contextless" (vm: ^VM, this: Value) -> (ret: ^String, ok: bool) {
	require_coercible(vm, this) or_return
	return to_str(vm, this)
}

@(private = "file") require_coercible :: proc "contextless" (vm: ^VM, this: Value) -> bool {
	if !is_nullish(this) { return true }
	throw_type(vm, "String method called on null or undefined")
	return false
}

@(private = "file") relative_index :: #force_inline proc "contextless" (vm: ^VM, v: Value, len, absent: int) -> (ret: int, ok: bool) {
	if is_undefined(v) { return absent, true }
	f := to_integer(vm, v) or_return
	return int(f < 0 ? max(f + f64(len), 0) : min(f, f64(len))), true
}

@(private = "file") clamped_index :: #force_inline proc "contextless" (vm: ^VM, v: Value, len, absent: int) -> (ret: int, ok: bool) {
	if is_undefined(v) { return absent, true }
	return int(clamp(to_integer(vm, v) or_return, 0, f64(len))), true
}

@(private = "file") string_value :: #force_inline proc "contextless" (s: ^String, ok: bool) -> (Value, bool) {
	return ok ? from_cell(s) : EXC, ok
}

symbol_descriptive_string :: proc "contextless" (vm: ^VM, s: ^Symbol) -> (ret: ^String, ok: bool) {
	sb: Str_Builder
	sb_init(vm, &sb)
	sb_ascii(&sb, "Symbol(")
	if is_string(s.desc) { sb_str(&sb, as_string(s.desc)) }
	sb_byte(&sb, ')')
	return sb_finish(&sb)
}

@(private = "file") string_call :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	if argc == 0 { return from_cell(str_empty(vm)), true }
	if is_symbol(args[0]) { return string_value(symbol_descriptive_string(vm, (^Symbol)(as_cell(args[0])))) }
	return string_value(to_str(vm, args[0]))
}

@(private = "file") string_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	s := argc == 0 ? str_empty(vm) : to_str(vm, args[0]) or_return
	proto := proto_from_ctor(vm, this, .String) or_return
	return from_cell(new_string_object(vm, s, proto)), true
}

@(private = "file") string_from_char_code :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	if argc == 1 { return from_cell(str_char(vm, u16(to_int32(vm, args[0]) or_return))), true }
	seen := u64(0)
	for v in args[:argc] { seen |= is_int(v) ? u64(u32(as_int(v))) : 1 << 32 }
	if argc > 0 && seen >> 32 == 0 {
		if u16(seen) < 256 {
			s, p := str_new_latin1(vm, argc)
			for i in 0 ..< argc { p[i] = u8(as_int(args[i])) }
			return from_cell(s), true
		}
		s, p := str_new_utf16(vm, argc)
		for i in 0 ..< argc { p[i] = u16(as_int(args[i])) }
		return from_cell(s), true
	}
	sb: Str_Builder
	sb_init(vm, &sb, argc)
	for i in 0 ..< argc { sb_unit(&sb, u16(to_int32(vm, args[i]) or_return)) }
	return string_value(sb_finish(&sb))
}

@(private = "file") string_from_code_point :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	sb: Str_Builder
	sb_init(vm, &sb, argc)
	for i in 0 ..< argc {
		f := to_number(vm, args[i]) or_return
		if !(f >= 0 && f <= 0x10ffff) || f64(i32(f)) != f { return throw_range(vm, "Invalid code point %s", args[i]) }
		if argc == 1 { return from_cell(str_code_point(vm, rune(i32(f)))), true }
		sb_rune(&sb, rune(i32(f)))
	}
	return string_value(sb_finish(&sb))
}

@(private = "file") string_raw :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	cooked := to_object(vm, arg(args, argc, 0)) or_return
	raw := to_object(vm, get(vm, from_cell(cooked), vm.names.raw) or_return) or_return
	n := length_of(vm, raw) or_return
	sb: Str_Builder
	sb_init(vm, &sb)
	for i in 0 ..< n {
		sb_str(&sb, to_str(vm, get_index(vm, from_cell(raw), i) or_return) or_return)
		if i + 1 < n && i + 1 < i64(argc) { sb_str(&sb, to_str(vm, args[i + 1]) or_return) }
		if sb.overflow { break }
	}
	return string_value(sb_finish(&sb))
}

@(private = "file") string_at :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	s := this_string(vm, this) or_return
	f := to_integer(vm, arg(args, argc, 0)) or_return
	if f < 0 { f += f64(s.len) }
	if f < 0 || f >= f64(s.len) { return UNDEFINED, true }
	return from_cell(str_char(vm, str_at(vm, s, int(f)))), true
}

@(private = "file") string_char_at :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	s := this_string(vm, this) or_return
	f := to_integer(vm, arg(args, argc, 0)) or_return
	if f < 0 || f >= f64(s.len) { return from_cell(str_empty(vm)), true }
	return from_cell(str_char(vm, str_at(vm, s, int(f)))), true
}

@(private = "file") string_char_code_at :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	s := this_string(vm, this) or_return
	f := to_integer(vm, arg(args, argc, 0)) or_return
	if f < 0 || f >= f64(s.len) { return box_double(F64_NAN), true }
	return from_int(i32(str_at(vm, s, int(f)))), true
}

@(private = "file") string_code_point_at :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	s := this_string(vm, this) or_return
	f := to_integer(vm, arg(args, argc, 0)) or_return
	if f < 0 || f >= f64(s.len) { return UNDEFINED, true }
	cp, _ := view_code_point(str_view(vm, s), int(f))
	return from_int(i32(cp)), true
}

@(private = "file") string_concat :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	s := this_string(vm, this) or_return
	if argc == 0 { return from_cell(s), true }
	tail := to_str(vm, args[0]) or_return
	for i in 1 ..< argc { tail = str_concat(vm, tail, to_str(vm, args[i]) or_return) or_return }
	return string_value(str_concat(vm, s, tail))
}

@(private = "file") search_operands :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (s, p: ^String, ok: bool) {
	s = this_string(vm, this) or_return
	v := arg(args, argc, 0)
	if is_regexp(vm, v) or_return {
		throw_type(vm, "First argument must not be a regular expression")
		return
	}
	p = to_str(vm, v) or_return
	return s, p, true
}

@(private = "file") string_starts_with :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	s, p := search_operands(vm, this, args, argc) or_return
	at := clamped_index(vm, arg(args, argc, 1), int(s.len), 0) or_return
	return from_bool(at + int(p.len) <= int(s.len) && view_equal_at(str_view(vm, s), str_view(vm, p), at)), true
}

@(private = "file") string_ends_with :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	s, p := search_operands(vm, this, args, argc) or_return
	at := (clamped_index(vm, arg(args, argc, 1), int(s.len), int(s.len)) or_return) - int(p.len)
	return from_bool(at >= 0 && view_equal_at(str_view(vm, s), str_view(vm, p), at)), true
}

@(private = "file") string_includes :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	s, p := search_operands(vm, this, args, argc) or_return
	at := clamped_index(vm, arg(args, argc, 1), int(s.len), 0) or_return
	return from_bool(view_index_of(str_view(vm, s), str_view(vm, p), at) >= 0), true
}

@(private = "file") string_index_of :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	s := this_string(vm, this) or_return
	p := to_str(vm, arg(args, argc, 0)) or_return
	at := clamped_index(vm, arg(args, argc, 1), int(s.len), 0) or_return
	return from_int(i32(view_index_of(str_view(vm, s), str_view(vm, p), at))), true
}

@(private = "file") string_last_index_of :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	s := this_string(vm, this) or_return
	p := to_str(vm, arg(args, argc, 0)) or_return
	f := to_number(vm, arg(args, argc, 1)) or_return
	at := f != f ? int(s.len) : int(clamp(f64_trunc(f), 0, f64(s.len)))
	return from_int(i32(view_last_index_of(str_view(vm, s), str_view(vm, p), at))), true
}

@(private = "file") first_surrogate_error :: proc "contextless" (v: Str_View) -> int {
	if v.l1 != nil { return -1 }
	for i := 0; i < v.len; {
		for i + 32 <= v.len && simd.reduce_max(simd.lanes_eq(simd.bit_and(load(simd.u16x32, v.u16s[i:]), simd.u16x32(0xf800)), simd.u16x32(0xd800))) == 0 { i += 32 }
		if i == v.len { break }
		c, n := view_code_point(v, i)
		if c & 0x1ff800 == 0xd800 { return i }
		i += n
	}
	return -1
}

@(private = "file") string_is_well_formed :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	s := this_string(vm, this) or_return
	return from_bool(first_surrogate_error(str_view(vm, s)) < 0), true
}

@(private = "file") string_to_well_formed :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	s := this_string(vm, this) or_return
	v := str_view(vm, s)
	at := first_surrogate_error(v)
	if at < 0 { return from_cell(s), true }
	str_fits(vm, v.len, true) or_return
	r, dst := str_new_utf16(vm, v.len)
	copy_bytes(dst, v.u16s, v.len * 2)
	for at >= 0 {
		dst[at] = 0xfffd
		next := first_surrogate_error(view_sub(v, at + 1, v.len))
		at = next < 0 ? -1 : at + 1 + next
	}
	return from_cell(r), true
}

@(private = "file") string_locale_compare :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	s := this_string(vm, this) or_return
	p := to_str(vm, arg(args, argc, 0)) or_return
	order := str_canonical_cmp(vm, s, p) or_return
	return from_int(order < 0 ? -1 : order > 0 ? 1 : 0), true
}

@(private = "file") string_normalize :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	s := this_string(vm, this) or_return
	form := Norm_Form.NFC
	if v := arg(args, argc, 0); !is_undefined(v) {
		name := to_str(vm, v) or_return
		switch {
		case str_eq_ascii(vm, name, "NFC"):
		case str_eq_ascii(vm, name, "NFD"): form = .NFD
		case str_eq_ascii(vm, name, "NFKC"): form = .NFKC
		case str_eq_ascii(vm, name, "NFKD"): form = .NFKD
		case: return throw_range(vm, "The normalization form should be one of NFC, NFD, NFKC, NFKD")
		}
	}
	return string_value(str_normalize(vm, s, form))
}

@(private = "file") fill_repeated :: proc "contextless" (dst: [^]$T, v: Str_View, n: int) {
	if n == 0 { return }
	first := min(v.len, n)
	if T == u8 && v.len == 1 {
		first = min(n, 256)
		i := 0
		for ; i + 16 <= first; i += 16 { store(dst[i:], (#simd[16]u8)(v.l1[0])) }
		for ; i < first; i += 1 { dst[i] = T(v.l1[0]) }
	} else if v.l1 != nil { copy_units(dst, v.l1, first) } else { copy_units(dst, v.u16s, first) }
	for done := first; done < n; {
		step := min(done, n - done)
		copy_bytes(dst[done:], dst, step * size_of(T))
		done += step
	}
}

str_repeat :: proc "contextless" (vm: ^VM, s: ^String, count: f64) -> (ret: ^String, ok: bool) {
	if s.len == 0 || count == 0 { return str_empty(vm), true }
	if count == 1 { return s, true }
	total := count * f64(s.len)
	if total > f64(vm.heap.str_max) { return str_too_long(vm) }
	v := str_view(vm, s)
	str_fits(vm, int(total), v.l1 == nil) or_return
	if v.l1 != nil {
		r, dst := str_new_latin1(vm, int(total))
		fill_repeated(dst, v, int(total))
		return r, true
	}
	r, dst := str_new_utf16(vm, int(total))
	fill_repeated(dst, v, int(total))
	return r, true
}

@(private = "file") string_repeat :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	s := this_string(vm, this) or_return
	n := to_integer(vm, arg(args, argc, 0)) or_return
	if n < 0 || n == F64_INF { return throw_range(vm, "Invalid count value") }
	return string_value(str_repeat(vm, s, n))
}

@(private = "file") string_pad :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int, $at_start: bool) -> (ret: Value, ok: bool) {
	s := this_string(vm, this) or_return
	target := to_length(vm, arg(args, argc, 0)) or_return
	if target <= i64(s.len) { return from_cell(s), true }
	filler := vm.atoms.chars[' ']
	if v := arg(args, argc, 1); !is_undefined(v) { filler = to_str(vm, v) or_return }
	if filler.len == 0 { return from_cell(s), true }
	if target > i64(vm.heap.str_max) { return string_value(str_too_long(vm)) }
	fill := int(target) - int(s.len)
	v, f := str_view(vm, s), str_view(vm, filler)
	str_fits(vm, int(target), v.l1 == nil || f.l1 == nil) or_return
	text_at := at_start ? fill : 0
	fill_at := at_start ? 0 : v.len
	if v.l1 != nil && f.l1 != nil {
		r, dst := str_new_latin1(vm, int(target))
		copy_bytes(dst[text_at:], v.l1, v.len)
		fill_repeated(dst[fill_at:], f, fill)
		return from_cell(r), true
	}
	r, dst := str_new_utf16(vm, int(target))
	if v.l1 != nil { widen(dst[text_at:], v.l1, v.len) } else { copy_bytes(dst[text_at:], v.u16s, v.len * 2) }
	fill_repeated(dst[fill_at:], f, fill)
	return from_cell(r), true
}

@(private = "file") string_pad_start :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return string_pad(vm, this, args, argc, true) }
@(private = "file") string_pad_end :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return string_pad(vm, this, args, argc, false) }

@(private = "file") string_slice :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	s := this_string(vm, this) or_return
	from := relative_index(vm, arg(args, argc, 0), int(s.len), 0) or_return
	to := relative_index(vm, arg(args, argc, 1), int(s.len), int(s.len)) or_return
	return from_cell(str_slice(vm, s, from, to)), true
}

@(private = "file") string_substring :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	s := this_string(vm, this) or_return
	from := clamped_index(vm, arg(args, argc, 0), int(s.len), 0) or_return
	to := clamped_index(vm, arg(args, argc, 1), int(s.len), int(s.len)) or_return
	return from_cell(str_slice(vm, s, min(from, to), max(from, to))), true
}

@(private = "file") string_substr :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	s := this_string(vm, this) or_return
	from := relative_index(vm, arg(args, argc, 0), int(s.len), 0) or_return
	n := clamped_index(vm, arg(args, argc, 1), int(s.len) - from, int(s.len) - from) or_return
	return from_cell(str_slice(vm, s, from, from + n)), true
}

@(private = "file") string_replace_with :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int, $all: bool) -> (ret: Value, ok: bool) {
	require_coercible(vm, this) or_return
	pattern, replacement := arg(args, argc, 0), arg(args, argc, 1)
	if is_object(pattern) {
		res, handled := string_regexp_delegate(vm, all ? .Replace_All : .Replace, this, pattern, replacement) or_return
		if handled { return res, true }
	}
	s := to_str(vm, this) or_return
	p := to_str(vm, pattern) or_return
	functional := is_callable(replacement)
	template: ^String
	if !functional { template = to_str(vm, replacement) or_return }
	v, needle := str_view(vm, s), str_view(vm, p)
	at := view_index_of(v, needle, 0)
	if at < 0 { return from_cell(s), true }
	tpl: Str_View
	plain := false
	if !functional {
		tpl = str_view(vm, template)
		plain = view_index_of(tpl, str_view(vm, vm.atoms.chars['$']), 0) < 0
	}
	sb: Str_Builder
	sb_init(vm, &sb, v.len + (functional ? 0 : max(0, tpl.len - needle.len)))
	done := 0
	for at >= 0 {
		sb_view(&sb, view_sub(v, done, at))
		if functional {
			r := call(vm, replacement, UNDEFINED, from_cell(p), from_int(i32(at)), from_cell(s)) or_return
			sb_str(&sb, to_str(vm, r) or_return)
		} else if plain {
			sb_view(&sb, tpl)
		} else {
			sb_substitution(&sb, tpl, v, at, at + needle.len)
		}
		done = at + needle.len
		if !all || sb.overflow { break }
		at = view_index_of(v, needle, at + max(needle.len, 1))
	}
	sb_view(&sb, view_sub(v, done, v.len))
	return string_value(sb_finish(&sb))
}

@(private = "file") string_replace :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return string_replace_with(vm, this, args, argc, false) }
@(private = "file") string_replace_all :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return string_replace_with(vm, this, args, argc, true) }

@(private = "file") string_split :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	require_coercible(vm, this) or_return
	separator, limit_value := arg(args, argc, 0), arg(args, argc, 1)
	if is_object(separator) {
		res, handled := string_regexp_delegate(vm, .Split, this, separator, limit_value) or_return
		if handled { return res, true }
	}
	s := to_str(vm, this) or_return
	limit := is_undefined(limit_value) ? max(u32) : to_uint32(vm, limit_value) or_return
	p := to_str(vm, separator) or_return
	if limit == 0 { return from_cell(new_array(vm, 0)), true }
	if is_undefined(separator) { return from_cell(new_array_from(vm, {from_cell(s)})), true }
	v, needle := str_view(vm, s), str_view(vm, p)
	if needle.len == 0 {
		n := min(u32(v.len), limit)
		a := new_array(vm, 0, n)
		if v.l1 != nil { return from_cell(a), array_extend_chars(vm, a, v.l1[:n]) }
		for i in 0 ..< int(n) { array_append(vm, a, from_cell(str_char(vm, view_at(v, i)))) or_return }
		return from_cell(a), true
	}
	a := new_array(vm, 0)
	done := 0
	for n := u32(0);; n += 1 {
		if n == limit { return from_cell(a), true }
		at := view_index_of(v, needle, done)
		if at < 0 { break }
		array_append(vm, a, from_cell(str_slice(vm, s, done, at))) or_return
		done = at + needle.len
	}
	array_append(vm, a, from_cell(str_slice(vm, s, done, v.len))) or_return
	return from_cell(a), true
}

@(private = "file") string_to_lower :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	return string_value(str_lower(vm, this_string(vm, this) or_return))
}

@(private = "file") string_to_upper :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	return string_value(str_upper(vm, this_string(vm, this) or_return))
}

@(private = "file") trimmed :: proc "contextless" (vm: ^VM, this: Value, front, back: bool) -> (ret: Value, ok: bool) {
	s := this_string(vm, this) or_return
	i, n := trim_bounds(str_view(vm, s), front, back)
	return from_cell(str_slice(vm, s, i, n)), true
}

@(private = "file") string_trim :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return trimmed(vm, this, true, true) }
@(private = "file") string_trim_start :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return trimmed(vm, this, true, false) }
@(private = "file") string_trim_end :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return trimmed(vm, this, false, true) }

@(private = "file") string_value_of :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	if is_string(this) { return this, true }
	if is_kind(this, .String_Object) { return (^Wrapper)(as_cell(this)).value, true }
	return throw_type(vm, "String.prototype.valueOf requires that 'this' be a String")
}

@(private = "file") Html :: struct { name, open, close: string }
@(private = "file") HTML := [?]Html{
	{"anchor", "<a name=\"", "</a>"}, {"big", "<big>", "</big>"}, {"blink", "<blink>", "</blink>"}, {"bold", "<b>", "</b>"},
	{"fixed", "<tt>", "</tt>"}, {"fontcolor", "<font color=\"", "</font>"}, {"fontsize", "<font size=\"", "</font>"},
	{"italics", "<i>", "</i>"}, {"link", "<a href=\"", "</a>"}, {"small", "<small>", "</small>"}, {"strike", "<strike>", "</strike>"},
	{"sub", "<sub>", "</sub>"}, {"sup", "<sup>", "</sup>"},
}

@(private = "file") html_has_value :: proc "contextless" (h: Html) -> bool { return h.open[len(h.open) - 1] == '"' }

@(private = "file") string_html :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	h := HTML[as_int((^Native_Function)(vm.callee).data[0])]
	s := this_string(vm, this) or_return
	sb: Str_Builder
	sb_init(vm, &sb, int(s.len) + 40)
	sb_ascii(&sb, h.open)
	if html_has_value(h) {
		v := str_view(vm, to_str(vm, arg(args, argc, 0)) or_return)
		for i in 0 ..< v.len {
			if c := view_at(v, i); c == '"' { sb_ascii(&sb, "&quot;") } else { sb_unit(&sb, c) }
		}
		sb_ascii(&sb, "\">")
	}
	sb_str(&sb, s)
	sb_ascii(&sb, h.close)
	return string_value(sb_finish(&sb))
}

string_iterator :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (ret: Value, ok: bool) {
	s := this_string(vm, this) or_return
	it := (^Builtin_Iterator)(new_object_kind(vm, .Iterator, size_of(Builtin_Iterator), vm.protos[.String_Iterator]))
	it.sub = .String
	it.a = from_cell(s)
	return from_cell(it), true
}

string_iterator_step :: proc "contextless" (vm: ^VM, it: ^Builtin_Iterator) -> (v: Value, done: bool, ok: bool) {
	if !is_string(it.a) { return UNDEFINED, true, true }
	s := as_string(it.a)
	i := int(it.index)
	if i >= int(s.len) {
		it.a = UNDEFINED
		return UNDEFINED, true, true
	}
	view := str_view(vm, s)
	cp, n := view_code_point(view, i)
	it.index += i64(n)
	return from_cell(str_code_point(vm, cp)), false, true
}

@(private = "file", rodata)
STRING_STATICS := [?]Fn_Spec{{"fromCharCode", 1, string_from_char_code}, {"fromCodePoint", 1, string_from_code_point}, {"raw", 1, string_raw}}

@(private = "file", rodata)
STRING_METHODS := [?]Fn_Spec{
	{"at", 1, string_at}, {"charAt", 1, string_char_at}, {"charCodeAt", 1, string_char_code_at}, {"codePointAt", 1, string_code_point_at},
	{"concat", 1, string_concat}, {"endsWith", 1, string_ends_with}, {"includes", 1, string_includes}, {"indexOf", 1, string_index_of},
	{"isWellFormed", 0, string_is_well_formed}, {"lastIndexOf", 1, string_last_index_of}, {"localeCompare", 1, string_locale_compare},
	{"match", 1, string_match}, {"matchAll", 1, string_match_all}, {"normalize", 0, string_normalize}, {"padEnd", 1, string_pad_end},
	{"padStart", 1, string_pad_start}, {"repeat", 1, string_repeat}, {"replace", 2, string_replace}, {"replaceAll", 2, string_replace_all},
	{"search", 1, string_search}, {"slice", 2, string_slice}, {"split", 2, string_split}, {"startsWith", 1, string_starts_with},
	{"substr", 2, string_substr}, {"substring", 2, string_substring}, {"toLocaleLowerCase", 0, string_to_lower},
	{"toLocaleUpperCase", 0, string_to_upper}, {"toLowerCase", 0, string_to_lower}, {"toString", 0, string_value_of},
	{"toUpperCase", 0, string_to_upper}, {"toWellFormed", 0, string_to_well_formed}, {"trim", 0, string_trim},
	{"valueOf", 0, string_value_of}, {"@@iterator", 0, string_iterator},
}

@(private = "file")
build_string_ctor :: proc "contextless" (vm: ^VM, o: ^Object) {
	ctor_open(vm, o, len(STRING_STATICS))
	def_fns(vm, o, STRING_STATICS[:])
}

@(private = "file")
build_string_proto :: proc "contextless" (vm: ^VM, o: ^Object) {
	proto_open(vm, o, len(STRING_METHODS) + 4 + len(HTML))
	def_fns(vm, o, STRING_METHODS[:])
	def_value(vm, o, "trimLeft", from_cell(def_fn(vm, o, "trimStart", 0, string_trim_start)))
	def_value(vm, o, "trimRight", from_cell(def_fn(vm, o, "trimEnd", 0, string_trim_end)))
	for h, i in HTML {
		def_fn(vm, o, h.name, html_has_value(h) ? 1 : 0, string_html).data[0] = from_int(i32(i))
	}
}

@(private = "file")
build_string_iterator :: proc "contextless" (vm: ^VM, o: ^Object) { iterator_open(vm, o, "String Iterator", {.String}, string_iterator_step) }

init_string :: proc(vm: ^VM) {
	wrapper_lazy(vm, .String, .String_Object, from_cell(str_empty(vm)), build_string_proto)
	vm.protos[.String].flags += {.Exotic, .Slow_Elements}
	ctor_global(vm, .String, "String", 1, string_call, string_construct, build_string_ctor)
	object_lazy(vm, vm.protos[.Iterator], build_string_iterator, .String_Iterator)
}
