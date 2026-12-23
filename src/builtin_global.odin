package day

import "base:intrinsics"
import "core:simd"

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

@(private = "file") uri_encode :: proc "contextless" (vm: ^VM, value: Value, set: Ascii_Set, rows: simd.u8x16) -> (res: Value, ok: bool) {
	s := to_str(vm, value) or_return
	v := str_view(vm, s)
	first := set_run(set, v, 0)
	if first == v.len { return from_cell(s), true }
	if v.l1 != nil { return encode_latin1(vm, v, first, set, rows, true) }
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
	str_fits(vm, n) or_return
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

@(private = "file", rodata) COMPONENT_ROWS := simd.u8x16{0xa8, 0xfc, 0xf8, 0xf8, 0xf8, 0xf8, 0xf8, 0xfc, 0xfc, 0xfc, 0xf4, 0x50, 0x50, 0x54, 0xd4, 0x70}
@(private = "file", rodata) URI_ROWS := simd.u8x16{0xb8, 0xfc, 0xf8, 0xfc, 0xfc, 0xf8, 0xfc, 0xfc, 0xfc, 0xfc, 0xfc, 0x5c, 0x54, 0x5c, 0xd4, 0x7c}
@(private = "file", rodata) ESCAPE_ROWS := simd.u8x16{0xb8, 0xf8, 0xf8, 0xf8, 0xf8, 0xf8, 0xf8, 0xf8, 0xf8, 0xf8, 0xf4, 0x54, 0x50, 0x54, 0x54, 0x74}

@(private = "file") outside_mask :: #force_inline proc "contextless" (rows, x: simd.u8x16) -> u64 {
	COLUMN :: simd.u8x16{1, 2, 4, 8, 16, 32, 64, 128, 0, 0, 0, 0, 0, 0, 0, 0}
	row := simd.runtime_swizzle(rows, simd.bit_and(x, simd.u8x16(15)))
	column := simd.runtime_swizzle(COLUMN, simd.shr(x, simd.u8x16(4)))
	return mask_bits(transmute(simd.u8x16)simd.lanes_eq(simd.bit_and(row, column), simd.u8x16(0)))
}

@(private = "file") put_escape :: #force_inline proc "contextless" (p: [^]u8, c: u8) {
	store(p, u32('%') | u32(HEX_UPPER[c >> 4]) << 8 | u32(HEX_UPPER[c & 15]) << 16)
}

@(private = "file") encode_latin1 :: proc "contextless" (vm: ^VM, v: Str_View, first: int, set: Ascii_Set, rows: simd.u8x16, utf8: bool) -> (res: Value, ok: bool) {
	n, i := v.len, first
	wide := utf8 ? 5 : 2
	for ; i + 16 <= v.len; i += 16 {
		x := load(simd.u8x16, v.l1[i:])
		n += int(intrinsics.count_ones(outside_mask(rows, x))) >> 1
		if utf8 { n += int(intrinsics.count_ones(mask_bits(transmute(simd.u8x16)simd.lanes_ge(x, simd.u8x16(0x80))))) * 3 >> 2 }
	}
	for ; i < v.len; i += 1 { n += v.l1[i] >= 0x80 ? wide : in_set(set, v.l1[i]) ? 0 : 2 }
	str_fits(vm, n) or_return
	r, p := str_new_latin1(vm, n)
	copy_bytes(p, v.l1, first)
	k := first
	for i = first; i < v.len; i += 16 {
		m := max(u64)
		x: simd.u8x16 = ---
		if i + 32 <= v.len {
			x = load(simd.u8x16, v.l1[i:])
			m = outside_mask(rows, x)
		}
		if intrinsics.count_ones(m) > 24 {
			for c in v.l1[i:min(i + 16, v.len)] {
				if in_set(set, c) {
					p[k] = c
					k += 1
					continue
				}
				if utf8 && c >= 0x80 {
					put_escape(p[k:], 0xc0 | c >> 6)
					put_percent(p[k + 3:], 0x80 | c & 0x3f)
					k += 6
				} else {
					put_percent(p[k:], c)
					k += 3
				}
			}
			continue
		}
		store(p[k:], x)
		done := 0
		for ; m != 0; m &= m - 1 {
			at := int(intrinsics.count_trailing_zeros(m)) >> 2
			m &= ~(u64(7) << uint(at * 4))
			k += at - done
			c := v.l1[i + at]
			if utf8 && c >= 0x80 {
				put_escape(p[k:], 0xc0 | c >> 6)
				k += 3
				c = 0x80 | c & 0x3f
			}
			put_escape(p[k:], c)
			k += 3
			done = at + 1
			store(p[k:], load(simd.u8x16, v.l1[i + done:]))
		}
		k += 16 - done
	}
	return from_cell(r), true
}

@(private = "file") view_find_unit :: #force_inline proc "contextless" (v: Str_View, c: u8, from: int) -> int {
	at := v.l1 != nil ? unit_find(v.l1, v.len, c, from) : unit_find(v.u16s, v.len, u16(c), from)
	return at < 0 ? v.len : at
}

@(private = "file", rodata) HEX_DIGITS := [128]u8{0 ..= 47 = 255, 48 = 0, 49 = 1, 50 = 2, 51 = 3, 52 = 4, 53 = 5, 54 = 6, 55 = 7, 56 = 8, 57 = 9, 58 ..= 64 = 255, 65 = 10, 66 = 11, 67 = 12, 68 = 13, 69 = 14, 70 = 15, 71 ..= 96 = 255, 97 = 10, 98 = 11, 99 = 12, 100 = 13, 101 = 14, 102 = 15, 103 ..= 127 = 255}

@(private = "file") hex_pair :: #force_inline proc "contextless" (v: Str_View, at: int) -> (byte: u32, ok: bool) {
	if at + 2 > v.len { return }
	a, b := u32(view_at(v, at)), u32(view_at(v, at + 1))
	if a | b > 127 { return }
	high, low := HEX_DIGITS[a], HEX_DIGITS[b]
	return u32(high) << 4 | u32(low), high | low < 16
}

@(private = "file") decode :: proc "contextless" (vm: ^VM, value: Value, uri: bool, keep: Ascii_Set = {}) -> (res: Value, ok: bool) {
	s := to_str(vm, value) or_return
	v := str_view(vm, s)
	if view_find_unit(v, '%', 0) == v.len { return from_cell(s), true }
	sb: Str_Builder = ---
	sb_init(vm, &sb, v.len)
	wide := false
	for i := 0; i < v.len && !sb.overflow; {
		k := sb.len
		p, q := ([^]u8)(sb.data), ([^]u16)(sb.data)
		c := u32(view_at(v, i))
		size := 1
		if c != '%' {
			if v.l1 != nil && i + 16 <= v.len {
				x := load(simd.u8x16, v.l1[i:])
				m := mask_bits(transmute(simd.u8x16)simd.lanes_eq(x, simd.u8x16('%')))
				if wide { store(q[k:], (#simd[16]u16)(x)) } else { store(p[k:], x) }
				run := m == 0 ? 16 : int(intrinsics.count_trailing_zeros(m)) >> 2
				i, sb.len = i + run, k + run
				continue
			}
		} else if !uri {
			at := i + 1
			escaped := at < v.len && view_at(v, at) == 'u'
			unit, digits := hex_pair(v, escaped ? i + 2 : at)
			if escaped {
				low, rest := hex_pair(v, i + 4)
				unit, digits = unit << 8 | low, digits && rest
			}
			if digits { c, size = unit, escaped ? 6 : 3 }
		} else {
			digits: bool
			c, digits = hex_pair(v, i + 1)
			if !digits { return throw_uri(vm) }
			size = 3
			if c < 0x80 {
				if in_set(keep, c) { c, size = '%', 1 }
			} else {
				if c - 0xc2 > 0x32 { return throw_uri(vm) }
				more := c >= 0xf0 ? 3 : c >= 0xe0 ? 2 : 1
				c &= u32(0x3f) >> uint(more)
				for _ in 0 ..< more {
					b, ends := hex_pair(v, i + size + 1)
					if !ends || view_at(v, i + size) != '%' || b & 0xc0 != 0x80 { return throw_uri(vm) }
					c = c << 6 | b & 0x3f
					size += 3
				}
				if more > 1 && (c < (more == 2 ? 0x800 : 0x10000) || c > 0x10ffff || c & 0x1ff800 == 0xd800) { return throw_uri(vm) }
			}
		}
		if !wide && c > 0xff {
			if !sb_reserve(&sb, v.len - i, true) { break }
			wide, q = true, ([^]u16)(sb.data)
		}
		if !wide { p[k] = u8(c) } else if c <= 0xffff { q[k] = u16(c) } else {
			q[k], q[k + 1] = surrogates(rune(c))
			k += 1
		}
		i, sb.len = i + size, k + 1
	}
	r := sb_finish(&sb) or_return
	return from_cell(r), true
}

global_encode_uri :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return uri_encode(vm, arg(args, argc, 0), URI_SET, URI_ROWS) }
global_encode_uri_component :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return uri_encode(vm, arg(args, argc, 0), COMPONENT_SET, COMPONENT_ROWS) }
global_decode_uri :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return decode(vm, arg(args, argc, 0), true, RESERVED_SET) }
global_decode_uri_component :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return decode(vm, arg(args, argc, 0), true) }

global_escape :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	s := to_str(vm, arg(args, argc, 0)) or_return
	v := str_view(vm, s)
	first := set_run(ESCAPE_SET, v, 0)
	if first == v.len { return from_cell(s), true }
	if v.l1 != nil { return encode_latin1(vm, v, first, ESCAPE_SET, ESCAPE_ROWS, false) }
	n := first
	for i in first ..< v.len {
		c := view_at(v, i)
		n += in_set(ESCAPE_SET, c) ? 1 : c < 256 ? 3 : 6
	}
	str_fits(vm, n) or_return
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

global_unescape :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return decode(vm, arg(args, argc, 0), false) }

init_global :: proc(vm: ^VM) {
	def_fns(vm, vm.global, {
		{"encodeURI", 1, global_encode_uri}, {"encodeURIComponent", 1, global_encode_uri_component},
		{"decodeURI", 1, global_decode_uri}, {"decodeURIComponent", 1, global_decode_uri_component},
		{"escape", 1, global_escape}, {"unescape", 1, global_unescape},
	})
}
