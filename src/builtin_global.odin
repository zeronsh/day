package day

@(private = "file") Ascii_Set :: [2]u64

@(private = "file", rodata) COMPONENT_SET := Ascii_Set{0x03ff678200000000, 0x47fffffe87fffffe}
@(private = "file", rodata) URI_SET := Ascii_Set{0xafffffda00000000, 0x47fffffe87ffffff}
@(private = "file", rodata) RESERVED_SET := Ascii_Set{0xac00985800000000, 0x0000000000000001}
@(private = "file", rodata) ESCAPE_SET := Ascii_Set{0x03ffec0000000000, 0x07fffffe87ffffff}
@(private = "file", rodata) HEX_UPPER := "0123456789ABCDEF"

@(private = "file") in_set :: #force_inline proc "contextless" (s: Ascii_Set, c: $T) -> bool {
	return c < 0x80 && s[c >> 6] >> (u64(c) & 63) & 1 != 0
}

@(private = "file") set_run :: proc "contextless" (set: Ascii_Set, v: Str_View, from: int) -> int {
	i := from
	if v.l1 != nil { for i < v.len && in_set(set, v.l1[i]) { i += 1 } } else { for i < v.len && in_set(set, v.u16s[i]) { i += 1 } }
	return i
}

@(private = "file") throw_uri :: #force_no_inline proc "contextless" (vm: ^VM) -> (Value, bool) {
	return throw_value(vm, from_cell(new_error(vm, vm.protos[.URI_Error], from_cell(str_from_utf8(vm, "URI malformed")))))
}

@(private = "file") put_percent :: #force_inline proc "contextless" (p: [^]u8, b: u8) {
	p[0], p[1], p[2] = '%', HEX_UPPER[b >> 4], HEX_UPPER[b & 15]
}

@(private = "file") uri_encode :: proc "contextless" (vm: ^VM, value: Value, set: Ascii_Set) -> (res: Value, ok: bool) {
	s := to_str(vm, value) or_return
	v := str_view(vm, s)
	first := set_run(set, v, 0)
	if first == v.len { return from_cell(s), true }
	if v.l1 != nil { return uri_encode_latin1(vm, v, first, set) }
	n := first
	for i := first; i < v.len; {
		cp, units := view_code_point(v, i)
		i += units
		switch {
		case cp < 0x80: n += in_set(set, cp) ? 1 : 3
		case cp < 0x800: n += 6
		case cp >= 0xd800 && cp < 0xe000: return throw_uri(vm)
		case cp < 0x10000: n += 9
		case: n += 12
		}
	}
	if n > STR_MAX_LEN { return throw_range(vm, "Invalid string length") }
	r, p := str_new_latin1(vm, n)
	narrow(p, v.u16s, first)
	k := first
	for i := first; i < v.len; {
		cp, units := view_code_point(v, i)
		i += units
		if in_set(set, cp) {
			p[k] = u8(cp)
			k += 1
			continue
		}
		bytes: [4]u8 = ---
		for j in 0 ..< utf8_put(raw_data(&bytes), cp) {
			put_percent(p[k:], bytes[j])
			k += 3
		}
	}
	return from_cell(r), true
}

@(private = "file") uri_encode_latin1 :: proc "contextless" (vm: ^VM, v: Str_View, first: int, set: Ascii_Set) -> (res: Value, ok: bool) {
	n := v.len
	for c in v.l1[first:v.len] { n += c >= 0x80 ? 5 : in_set(set, c) ? 0 : 2 }
	if n > STR_MAX_LEN { return throw_range(vm, "Invalid string length") }
	r, p := str_new_latin1(vm, n)
	copy_bytes(p, v.l1, first)
	k := first
	for c in v.l1[first:v.len] {
		if c >= 0x80 {
			put_percent(p[k:], 0xc0 | c >> 6)
			put_percent(p[k + 3:], 0x80 | c & 0x3f)
			k += 6
		} else if k + 4 <= n {
			plain := in_set(set, c)
			escape := u32('%') | u32(HEX_UPPER[c >> 4]) << 8 | u32(HEX_UPPER[c & 15]) << 16
			store(p[k:], plain ? u32(c) : escape)
			k += plain ? 1 : 3
		} else if in_set(set, c) {
			p[k] = c
			k += 1
		} else {
			put_percent(p[k:], c)
			k += 3
		}
	}
	return from_cell(r), true
}

@(private = "file") view_find_unit :: #force_inline proc "contextless" (v: Str_View, c: u8, from: int) -> int {
	at := v.l1 != nil ? unit_find(v.l1, v.len, c, from) : unit_find(v.u16s, v.len, u16(c), from)
	return at < 0 ? v.len : at
}

@(private = "file") hex_at :: proc "contextless" (v: Str_View, at, digits: int) -> int {
	if at + digits > v.len { return -1 }
	r := 0
	for i in at ..< at + digits {
		d := unit_digit(view_at(v, i))
		if d > 15 { return -1 }
		r = r << 4 | d
	}
	return r
}

@(private = "file") uri_decode :: proc "contextless" (vm: ^VM, value: Value, keep: Ascii_Set) -> (res: Value, ok: bool) {
	s := to_str(vm, value) or_return
	v := str_view(vm, s)
	at := view_find_unit(v, '%', 0)
	if at == v.len { return from_cell(s), true }
	sb: Str_Builder = ---
	sb_init(vm, &sb, v.len)
	from := 0
	for at < v.len {
		sb_view(&sb, view_sub(v, from, at))
		start := at
		bytes: [4]u8 = ---
		need := 1
		for j := 0; j < need; j += 1 {
			if at >= v.len || view_at(v, at) != '%' { return throw_uri(vm) }
			b := hex_at(v, at + 1, 2)
			if b < 0 { return throw_uri(vm) }
			bytes[j] = u8(b)
			at += 3
			if j == 0 && b >= 0x80 { need = b >= 0xf0 ? 4 : b >= 0xe0 ? 3 : 2 }
		}
		if need == 1 {
			if in_set(keep, bytes[0]) { sb_view(&sb, view_sub(v, start, at)) } else { sb_byte(&sb, bytes[0]) }
		} else {
			cp, size := wtf8_decode(string(bytes[:need]), 0)
			if size != need || cp & 0x1ff800 == 0xd800 { return throw_uri(vm) }
			sb_rune(&sb, cp)
		}
		from = at
		if at < v.len && view_at(v, at) != '%' { at = view_find_unit(v, '%', at) }
	}
	sb_view(&sb, view_sub(v, from, v.len))
	r := sb_finish(&sb) or_return
	return from_cell(r), true
}

global_encode_uri :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return uri_encode(vm, arg(args, argc, 0), URI_SET) }
global_encode_uri_component :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return uri_encode(vm, arg(args, argc, 0), COMPONENT_SET) }
global_decode_uri :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return uri_decode(vm, arg(args, argc, 0), RESERVED_SET) }
global_decode_uri_component :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return uri_decode(vm, arg(args, argc, 0), {}) }

global_escape :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	s := to_str(vm, arg(args, argc, 0)) or_return
	v := str_view(vm, s)
	first := set_run(ESCAPE_SET, v, 0)
	if first == v.len { return from_cell(s), true }
	n := first
	for i in first ..< v.len {
		c := view_at(v, i)
		n += in_set(ESCAPE_SET, c) ? 1 : c < 256 ? 3 : 6
	}
	if n > STR_MAX_LEN { return throw_range(vm, "Invalid string length") }
	r, p := str_new_latin1(vm, n)
	k := 0
	for i in 0 ..< v.len {
		c := view_at(v, i)
		if in_set(ESCAPE_SET, c) {
			p[k] = u8(c)
			k += 1
		} else if c < 256 {
			put_percent(p[k:], u8(c))
			k += 3
		} else {
			put_percent(p[k + 1:], u8(c >> 8))
			p[k], p[k + 1] = '%', 'u'
			p[k + 4], p[k + 5] = HEX_UPPER[c >> 4 & 15], HEX_UPPER[c & 15]
			k += 6
		}
	}
	return from_cell(r), true
}

global_unescape :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	s := to_str(vm, arg(args, argc, 0)) or_return
	v := str_view(vm, s)
	at := view_find_unit(v, '%', 0)
	if at == v.len { return from_cell(s), true }
	sb: Str_Builder = ---
	sb_init(vm, &sb, v.len)
	from := 0
	for at < v.len {
		size := 3
		c := hex_at(v, at + 1, 2)
		if at + 1 < v.len && view_at(v, at + 1) == 'u' { c, size = hex_at(v, at + 2, 4), 6 }
		if c < 0 {
			at = view_find_unit(v, '%', at + 1)
			continue
		}
		sb_view(&sb, view_sub(v, from, at))
		sb_unit(&sb, u16(c))
		at += size
		from = at
		if at < v.len && view_at(v, at) != '%' { at = view_find_unit(v, '%', at) }
	}
	sb_view(&sb, view_sub(v, from, v.len))
	r := sb_finish(&sb) or_return
	return from_cell(r), true
}

init_global :: proc(vm: ^VM) {
	def_fns(vm, vm.global, {
		{"encodeURI", 1, global_encode_uri}, {"encodeURIComponent", 1, global_encode_uri_component},
		{"decodeURI", 1, global_decode_uri}, {"decodeURIComponent", 1, global_decode_uri_component},
		{"escape", 1, global_escape}, {"unescape", 1, global_unescape},
	})
}
