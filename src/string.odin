package day

import "base:intrinsics"
import "core:simd"

STR_MAX_LEN :: (1 << 29) - 24
STR_COPY_MAX :: 48
STR_SLICE_MIN :: 64
STR_BUFFER :: u8(1)

str_flags :: #force_inline proc "contextless" (s: ^String) -> u8 { return transmute(u8)s.flags }
str_set_flags :: #force_inline proc "contextless" (s: ^String, f: u8) { s.flags = transmute(bit_set[Flag; u8])f }
str_is_latin1 :: #force_inline proc "contextless" (s: ^String) -> bool { return str_flags(s) & STR_LATIN1 != 0 }
str_is_atom :: #force_inline proc "contextless" (s: ^String) -> bool { return str_flags(s) & STR_ATOM != 0 }
str_payload :: #force_inline proc "contextless" (s: ^String) -> rawptr { return rawptr(uintptr(s) + size_of(String)) }
str_bytes :: #force_inline proc "contextless" (s: ^String) -> [^]u8 { return ([^]u8)(str_payload(s)) }
str_units :: #force_inline proc "contextless" (s: ^String) -> [^]u16 { return ([^]u16)(str_payload(s)) }
str_rope :: #force_inline proc "contextless" (s: ^String) -> ^Str_Rope { return (^Str_Rope)(str_payload(s)) }
str_slice_of :: #force_inline proc "contextless" (s: ^String) -> ^Str_Slice { return (^Str_Slice)(str_payload(s)) }

Str_View :: struct { len: int, l1: [^]u8, u16s: [^]u16 }

view_at :: #force_inline proc "contextless" (v: Str_View, i: int) -> u16 { return v.l1 != nil ? u16(v.l1[i]) : v.u16s[i] }

view_code_point :: #force_inline proc "contextless" (v: Str_View, i: int) -> (cp: rune, units: int) {
	c := view_at(v, i)
	if c & 0xfc00 == 0xd800 && i + 1 < v.len {
		d := view_at(v, i + 1)
		if d & 0xfc00 == 0xdc00 { return (rune(c) - 0xd800) << 10 + (rune(d) - 0xdc00) + 0x10000, 2 }
	}
	return rune(c), 1
}

@(no_sanitize_address)
load_past_end :: #force_inline proc "contextless" (p: rawptr) -> simd.u8x16 { return intrinsics.unaligned_load((^simd.u8x16)(p)) }

@(no_sanitize_address)
load_pair_past_end :: #force_inline proc "contextless" (p: rawptr) -> [2]u64 { return intrinsics.unaligned_load((^[2]u64)(p)) }
@(no_sanitize_address)
load_wide_past_end :: #force_inline proc "contextless" (p: rawptr) -> simd.u16x16 { return intrinsics.unaligned_load((^simd.u16x16)(p)) }

@(no_sanitize_address)
load_u64_past_end :: #force_inline proc "contextless" (p: rawptr) -> u64 { return intrinsics.unaligned_load((^u64)(p)) }
@(no_sanitize_address)
latin1_past_end :: #force_inline proc "contextless" (p: [^]u8, i: int) -> u8 { return p[i] }
@(no_sanitize_address)
utf16_past_end :: #force_inline proc "contextless" (p: [^]u16, i: int) -> u16 { return p[i] }
unit_past_end :: proc{latin1_past_end, utf16_past_end}

load :: #force_inline proc "contextless" ($T: typeid, p: rawptr) -> T { return intrinsics.unaligned_load((^T)(p)) }
store :: #force_inline proc "contextless" (p: rawptr, v: $T) { intrinsics.unaligned_store((^T)(p), v) }

any_set :: #force_inline proc "contextless" (x: #simd[$N]$T) -> bool {
	when ODIN_ARCH == .amd64 { return simd.reduce_or(transmute(#simd[N * size_of(T) / 8]u64)x) != 0 } else { return simd.reduce_max(x) != 0 }
}

mask_bits :: #force_inline proc "contextless" (m: simd.u8x16) -> u64 {
	w := transmute(simd.u16x8)m
	return transmute(u64)(#simd[8]u8)(simd.shr(w, simd.u16x8(4)))
}

copy_bytes :: #force_inline proc "contextless" (dst, src: rawptr, n: int) {
	d, s := uintptr(dst), uintptr(src)
	switch {
	case n > 32:
		intrinsics.mem_copy_non_overlapping(dst, src, n)
	case n >= 16:
		a, b := load(simd.u8x16, rawptr(s)), load(simd.u8x16, rawptr(s + uintptr(n - 16)))
		store(rawptr(d), a)
		store(rawptr(d + uintptr(n - 16)), b)
	case n >= 8:
		a, b := load(u64, rawptr(s)), load(u64, rawptr(s + uintptr(n - 8)))
		store(rawptr(d), a)
		store(rawptr(d + uintptr(n - 8)), b)
	case n >= 4:
		a, b := load(u32, rawptr(s)), load(u32, rawptr(s + uintptr(n - 4)))
		store(rawptr(d), a)
		store(rawptr(d + uintptr(n - 4)), b)
	case n > 0:
		a, b, c := (^u8)(s)^, (^u8)(s + uintptr(n >> 1))^, (^u8)(s + uintptr(n - 1))^
		(^u8)(d)^ = a
		(^u8)(d + uintptr(n >> 1))^ = b
		(^u8)(d + uintptr(n - 1))^ = c
	}
}

widen :: proc "contextless" (dst: [^]u16, src: [^]u8, n: int) {
	i := 0
	for ; i + 16 <= n; i += 16 {
		store(dst[i:], (#simd[16]u16)(load(simd.u8x16, src[i:])))
	}
	for ; i < n; i += 1 { dst[i] = u16(src[i]) }
}

narrow :: proc "contextless" (dst: [^]u8, src: [^]u16, n: int) {
	i := 0
	for ; i + 16 <= n; i += 16 {
		store(dst[i:], (simd.u8x16)(load(#simd[16]u16, src[i:])))
	}
	for ; i < n; i += 1 { dst[i] = u8(src[i]) }
}

copy_units :: #force_inline proc "contextless" (dst: [^]$D, src: [^]$S, n: int) {
	when D == S {
		copy_bytes(dst, src, n * size_of(D))
	} else when size_of(D) > size_of(S) {
		widen(dst, src, n)
	} else {
		narrow(dst, src, n)
	}
}

units_are_latin1 :: proc "contextless" (p: [^]u16, n: int) -> bool {
	i := 0
	for ; i + 16 <= n; i += 16 {
		if any_set(simd.bit_and(simd.bit_or(load(simd.u16x8, p[i:]), load(simd.u16x8, p[i + 8:])), simd.u16x8(0xff00))) { return false }
	}
	acc: u16
	for ; i < n; i += 1 { acc |= p[i] }
	return acc <= 0xff
}

ascii_prefix :: proc "contextless" (p: [^]u8, n: int) -> int {
	i := 0
	for ; i + SCAN_BYTES <= n; i += SCAN_BYTES { if any_set(simd.bit_and(load(#simd[SCAN_BYTES]u8, p[i:]), 0x80)) { break } }
	for ; i + 16 <= n; i += 16 { if any_set(simd.bit_and(load(simd.u8x16, p[i:]), 0x80)) { break } }
	if n - i >= 4 && n - i < 16 {
		HIGH :: u64(0x8080_8080_8080_8080)
		rest := p[i:]
		m := n - i
		if m >= 8 { if (load(u64, rest) | load(u64, rest[m - 8:])) & HIGH == 0 { return n } } else if u64(load(u32, rest) | load(u32, rest[m - 4:])) & HIGH == 0 { return n }
	}
	for ; i < n; i += 1 { if p[i] >= 0x80 { return i } }
	return n
}

bytes_equal :: #force_inline proc "contextless" (a, b: rawptr, n: int) -> bool { return bytes_match(a, b, n, true) }

@(private = "file") bytes_match :: #force_inline proc "contextless" (a, b: rawptr, n: int, $CALLS: bool) -> bool {
	a, b := ([^]u8)(a), ([^]u8)(b)
	if n > 32 {
		when CALLS { return bytes_equal_long(a, b, n) } else { for i := 0; i + 32 < n; i += 16 { if any_set(simd.bit_xor(load(simd.u8x16, a[i:]), load(simd.u8x16, b[i:]))) { return false } } }
		return !any_set(simd.bit_or(simd.bit_xor(load(simd.u8x16, a[n - 32:]), load(simd.u8x16, b[n - 32:])), simd.bit_xor(load(simd.u8x16, a[n - 16:]), load(simd.u8x16, b[n - 16:]))))
	}
	if n >= 16 {
		x := simd.bit_xor(load(simd.u8x16, a), load(simd.u8x16, b))
		y := simd.bit_xor(load(simd.u8x16, a[n - 16:]), load(simd.u8x16, b[n - 16:]))
		return !any_set(simd.bit_or(x, y))
	}
	if n >= 8 { return (load(u64, a) ~ load(u64, b)) | (load(u64, a[n - 8:]) ~ load(u64, b[n - 8:])) == 0 }
	if n >= 4 { return (load(u32, a) ~ load(u32, b)) | (load(u32, a[n - 4:]) ~ load(u32, b[n - 4:])) == 0 }
	if n == 0 { return true }
	return (a[0] ~ b[0]) | (a[n >> 1] ~ b[n >> 1]) | (a[n - 1] ~ b[n - 1]) == 0
}

@(private = "file") bytes_differ_64 :: #force_inline proc "contextless" (a, b: [^]u8) -> bool {
	V :: #simd[32]u8
	return any_set(simd.bit_or(simd.bit_xor(load(V, a), load(V, b)), simd.bit_xor(load(V, a[32:]), load(V, b[32:]))))
}

@(private = "file") bytes_equal_long :: #force_no_inline proc "contextless" (a, b: [^]u8, n: int) -> bool {
	i := 0
	for ; i + 64 <= n; i += 64 { if bytes_differ_64(a[i:], b[i:]) { return false } }
	for ; i + 16 <= n; i += 16 {
		if any_set(simd.bit_xor(load(simd.u8x16, a[i:]), load(simd.u8x16, b[i:]))) { return false }
	}
	return !any_set(simd.bit_xor(load(simd.u8x16, a[n - 16:]), load(simd.u8x16, b[n - 16:])))
}

units_equal :: #force_inline proc "contextless" (a: [^]$A, b: [^]$B, n: int) -> bool { return units_match(a, b, n, true) }

@(private = "file") units_match :: #force_inline proc "contextless" (a: [^]$A, b: [^]$B, n: int, $CALLS: bool) -> bool {
	when A == B {
		return bytes_match(a, b, n * size_of(A), CALLS)
	} else {
		for i in 0 ..< n { if u16(a[i]) != u16(b[i]) { return false } }
		return true
	}
}

view_equal :: proc "contextless" (a, b: Str_View) -> bool {
	if a.len != b.len { return false }
	if a.l1 != nil { return b.l1 != nil ? bytes_equal(a.l1, b.l1, a.len) : units_equal(a.l1, b.u16s, a.len) }
	return b.l1 != nil ? units_equal(b.l1, a.u16s, a.len) : bytes_equal(a.u16s, b.u16s, a.len * 2)
}

view_equal_at :: #force_inline proc "contextless" (hay, needle: Str_View, at: int) -> bool {
	return view_equal(view_sub(hay, at, at + needle.len), needle)
}

view_sub :: #force_inline proc "contextless" (v: Str_View, start, end: int) -> Str_View {
	return v.l1 != nil ? Str_View{end - start, v.l1[start:], nil} : Str_View{end - start, nil, v.u16s[start:]}
}

@(private = "file") units_cmp :: proc "contextless" (a: [^]$A, b: [^]$B, n: int) -> int {
	i := 0
	when A == B {
		W :: 8 / size_of(A)
		for i + 8 * W <= n && !bytes_differ_64(([^]u8)(a[i:]), ([^]u8)(b[i:])) { i += 8 * W }
		for ; i + W <= n; i += W {
			x, y := load(u64, a[i:]), load(u64, b[i:])
			if x != y {
				shift := (intrinsics.count_trailing_zeros(x ~ y) / (8 * size_of(A))) * (8 * size_of(A))
				return int(A(x >> shift)) - int(A(y >> shift))
			}
		}
	}
	for ; i < n; i += 1 { if u16(a[i]) != u16(b[i]) { return int(a[i]) - int(b[i]) } }
	return 0
}

view_prefix :: proc "contextless" (a, b: Str_View) -> int {
	n, i := min(a.len, b.len), 0
	if a.l1 != nil && b.l1 != nil {
		for i + 64 <= n && !bytes_differ_64(a.l1[i:], b.l1[i:]) { i += 64 }
	} else if a.l1 == nil && b.l1 == nil {
		for i + 32 <= n && !bytes_differ_64(([^]u8)(a.u16s[i:]), ([^]u8)(b.u16s[i:])) { i += 32 }
	}
	for i < n && view_at(a, i) == view_at(b, i) { i += 1 }
	return i
}

view_cmp :: proc "contextless" (a, b: Str_View) -> int {
	n := min(a.len, b.len)
	c: int
	if a.l1 != nil {
		c = b.l1 != nil ? units_cmp(a.l1, b.l1, n) : units_cmp(a.l1, b.u16s, n)
	} else {
		c = b.l1 != nil ? units_cmp(a.u16s, b.l1, n) : units_cmp(a.u16s, b.u16s, n)
	}
	return c != 0 ? c : a.len - b.len
}

@(private = "file") Lanes :: 16

@(private = "file") match_mask :: #force_inline proc "contextless" (p: [^]$T, splat: #simd[Lanes / size_of(T)]T) -> simd.u8x16 {
	return transmute(simd.u8x16)simd.lanes_eq(load(#simd[Lanes / size_of(T)]T, p), splat)
}

SCAN_BYTES :: 64

scan_equal :: #force_inline proc "contextless" (p: [^]$T, c: T) -> #simd[SCAN_BYTES / size_of(T)]T {
	V :: #simd[SCAN_BYTES / size_of(T)]T
	return transmute(V)simd.lanes_eq(load(V, p), V(c))
}

unit_find :: proc "contextless" (h: [^]$H, n: int, c: H, from: int) -> int {
	W :: Lanes / size_of(H)
	V :: #simd[W]H
	i := from
	splat := V(c)
	S :: SCAN_BYTES / size_of(H)
	for ; i + 2 * S <= n; i += 2 * S { if simd.reduce_max(simd.bit_or(scan_equal(h[i:], c), scan_equal(h[i + S:], c))) != 0 { break } }
	for ; i + W <= n; i += W {
		if m := mask_bits(match_mask(h[i:], splat)); m != 0 { return i + int(intrinsics.count_trailing_zeros(m)) / (4 * size_of(H)) }
	}
	for ; i < n; i += 1 { if h[i] == c { return i } }
	return -1
}

@(private = "file") unit_find_last :: proc "contextless" (h: [^]$H, n: int, c: H) -> int {
	W :: Lanes / size_of(H)
	i := n
	splat := (#simd[W]H)(c)
	for ; i >= W; i -= W {
		if m := mask_bits(match_mask(h[i - W:], splat)); m != 0 { return i - 1 - int(intrinsics.count_leading_zeros(m)) / (4 * size_of(H)) }
	}
	for i > 0 {
		i -= 1
		if h[i] == c { return i }
	}
	return -1
}

@(private = "file") units_find :: proc "contextless" (h: [^]$H, hn: int, p: [^]$N, pn: int, from: int) -> int {
	W :: Lanes / size_of(H)
	V :: #simd[W]H
	S :: SCAN_BYTES / size_of(H)
	last := hn - pn
	if from > last { return -1 }
	a, z := H(p[0]), H(p[pn - 1])
	va, vz := V(a), V(z)
	i := from
	for ; i + pn - 1 + W <= hn; i += W {
		for i + pn - 1 + 2 * S <= hn {
			if simd.reduce_max(simd.bit_or(simd.bit_and(scan_equal(h[i:], a), scan_equal(h[i + pn - 1:], z)), simd.bit_and(scan_equal(h[i + S:], a), scan_equal(h[i + S + pn - 1:], z)))) != 0 { break }
			i += 2 * S
		}
		if i + pn - 1 + W > hn { break }
		m := mask_bits(simd.bit_and(match_mask(h[i:], va), match_mask(h[i + pn - 1:], vz)))
		for m != 0 {
			tz := int(intrinsics.count_trailing_zeros(m))
			at := i + tz / (4 * size_of(H))
			if units_match(h[at:], p, pn, false) { return at }
			m &= ~(u64(1 << (4 * size_of(H)) - 1) << uint(tz))
		}
	}
	for ; i <= last; i += 1 { if h[i] == a && units_match(h[i:], p, pn, false) { return i } }
	return -1
}

view_index_of :: proc "contextless" (h, p: Str_View, from: int) -> int {
	if p.len == 0 { return from <= h.len ? from : -1 }
	if from + p.len > h.len { return -1 }
	if p.len == 1 {
		c := view_at(p, 0)
		if h.l1 != nil { return c > 0xff ? -1 : unit_find(h.l1, h.len, u8(c), from) }
		return unit_find(h.u16s, h.len, c, from)
	}
	if h.l1 != nil {
		if p.l1 != nil { return units_find(h.l1, h.len, p.l1, p.len, from) }
		if !units_are_latin1(p.u16s, p.len) { return -1 }
		return units_find(h.l1, h.len, p.u16s, p.len, from)
	}
	return p.l1 != nil ? units_find(h.u16s, h.len, p.l1, p.len, from) : units_find(h.u16s, h.len, p.u16s, p.len, from)
}

view_last_index_of :: proc "contextless" (h, p: Str_View, from: int) -> int {
	i := min(from, h.len - p.len)
	if p.len == 0 { return i }
	c := view_at(p, 0)
	if h.l1 != nil && c > 0xff { return -1 }
	for i >= 0 {
		i = h.l1 != nil ? unit_find_last(h.l1, i + 1, u8(c)) : unit_find_last(h.u16s, i + 1, c)
		if i < 0 || view_equal_at(h, p, i) { return i }
		i -= 1
	}
	return -1
}

str_new_latin1 :: #force_inline proc "contextless" (vm: ^VM, n: int, filled := true) -> (^String, [^]u8) {
	s := (^String)(alloc_leaf(vm, size_of(String) + n, .String, filled))
	str_set_flags(s, STR_LATIN1)
	s.len = u32(n)
	s.idx = NO_INDEX
	return s, str_bytes(s)
}

STR_SHORT :: 16

@(private = "file", rodata)
SHORT_MASK := [32]u8{0 ..= 15 = 0xff}

str_short :: #force_inline proc "contextless" (vm: ^VM, p: rawptr, n: int) -> ^String {
	s, out := str_new_latin1(vm, STR_SHORT)
	s.len = u32(n)
	store(out, load_past_end(p) & load(simd.u8x16, &SHORT_MASK[STR_SHORT - n]))
	return s
}

str_new_utf16 :: #force_inline proc "contextless" (vm: ^VM, n: int, filled := true) -> (^String, [^]u16) {
	s := (^String)(alloc_leaf(vm, size_of(String) + n * 2, .String, filled))
	s.len = u32(n)
	s.idx = NO_INDEX
	return s, str_units(s)
}

str_empty :: #force_inline proc "contextless" (vm: ^VM) -> ^String { return (^String)(uintptr(vm.names.empty)) }

str_char :: #force_inline proc "contextless" (vm: ^VM, unit: u16) -> ^String {
	if unit < 256 { return vm.atoms.chars[unit] }
	return str_wide_char(vm, unit)
}

@(private = "file") str_wide_char :: #force_no_inline proc "contextless" (vm: ^VM, unit: u16) -> ^String {
	e := &vm.atoms.wide[unit & 127]
	if e^ != nil && str_units(e^)[0] == unit { return e^ }
	s, p := str_new_utf16(vm, 1)
	p[0] = unit
	e^ = s
	return s
}

surrogates :: #force_inline proc "contextless" (cp: rune) -> (lead, trail: u16) {
	return u16(0xd800 + (cp - 0x10000) >> 10), u16(0xdc00 + (cp - 0x10000) & 0x3ff)
}

str_code_point :: proc "contextless" (vm: ^VM, cp: rune) -> ^String {
	if cp < 0x10000 { return str_char(vm, u16(cp)) }
	s, p := str_new_utf16(vm, 2)
	p[0], p[1] = surrogates(cp)
	return s
}

str_from_latin1 :: proc "contextless" (vm: ^VM, s: []u8) -> ^String {
	if len(s) == 0 { return str_empty(vm) }
	if len(s) == 1 { return vm.atoms.chars[s[0]] }
	r, p := str_new_latin1(vm, len(s))
	copy_bytes(p, raw_data(s), len(s))
	return r
}

str_from_utf16 :: proc "contextless" (vm: ^VM, s: []u16) -> ^String {
	if len(s) == 0 { return str_empty(vm) }
	if units_are_latin1(raw_data(s), len(s)) {
		if len(s) == 1 { return vm.atoms.chars[s[0]] }
		r, p := str_new_latin1(vm, len(s))
		narrow(p, raw_data(s), len(s))
		return r
	}
	r, p := str_new_utf16(vm, len(s))
	copy_bytes(p, raw_data(s), len(s) * 2)
	return r
}

str_from_view :: #force_inline proc "contextless" (vm: ^VM, v: Str_View) -> ^String {
	return v.l1 != nil ? str_from_latin1(vm, v.l1[:v.len]) : str_from_utf16(vm, v.u16s[:v.len])
}

wtf8_decode :: proc "contextless" (s: string, i: int) -> (cp: rune, size: int) {
	cont :: #force_inline proc "contextless" (s: string, i: int) -> bool { return i < len(s) && s[i] & 0xc0 == 0x80 }
	b := s[i]
	switch {
	case b < 0x80:
		return rune(b), 1
	case b >= 0xc2 && b < 0xe0 && cont(s, i + 1):
		return rune(b & 0x1f) << 6 | rune(s[i + 1] & 0x3f), 2
	case b >= 0xe0 && b < 0xf0 && cont(s, i + 1) && cont(s, i + 2):
		cp = rune(b & 0x0f) << 12 | rune(s[i + 1] & 0x3f) << 6 | rune(s[i + 2] & 0x3f)
		if cp >= 0x800 { return cp, 3 }
	case b >= 0xf0 && b < 0xf5 && cont(s, i + 1) && cont(s, i + 2) && cont(s, i + 3):
		cp = rune(b & 0x07) << 18 | rune(s[i + 1] & 0x3f) << 12 | rune(s[i + 2] & 0x3f) << 6 | rune(s[i + 3] & 0x3f)
		if cp >= 0x10000 && cp <= 0x10ffff { return cp, 4 }
	}
	return 0xfffd, 1
}

str_from_utf8 :: proc "contextless" (vm: ^VM, s: string) -> ^String {
	ascii := ascii_prefix(raw_data(s), len(s))
	if ascii == len(s) { return str_from_latin1(vm, transmute([]u8)s) }
	units := ascii
	wide := false
	for i := ascii; i < len(s); {
		cp, n := wtf8_decode(s, i)
		i += n
		units += cp >= 0x10000 ? 2 : 1
		wide |= cp > 0xff
	}
	if !wide {
		if units == 1 { cp, _ := wtf8_decode(s, 0); return vm.atoms.chars[cp] }
		r, p := str_new_latin1(vm, units)
		utf8_fill(p, s, ascii)
		return r
	}
	r, p := str_new_utf16(vm, units)
	utf8_fill(p, s, ascii)
	return r
}

@(private = "file") utf8_fill :: proc "contextless" (p: [^]$T, s: string, ascii: int) {
	copy_units(p, raw_data(s), ascii)
	k := ascii
	for i := ascii; i < len(s); {
		cp, n := wtf8_decode(s, i)
		i += n
		when T == u16 {
			if cp >= 0x10000 {
				p[k], p[k + 1] = surrogates(cp)
				k += 2
				continue
			}
		}
		p[k] = T(cp)
		k += 1
	}
}

utf8_put :: #force_inline proc "contextless" (dst: [^]u8, cp: rune) -> int {
	switch {
	case cp < 0x80:
		dst[0] = u8(cp)
		return 1
	case cp < 0x800:
		dst[0], dst[1] = u8(0xc0 | cp >> 6), u8(0x80 | cp & 0x3f)
		return 2
	case cp < 0x10000:
		dst[0], dst[1], dst[2] = u8(0xe0 | cp >> 12), u8(0x80 | cp >> 6 & 0x3f), u8(0x80 | cp & 0x3f)
		return 3
	}
	dst[0], dst[1], dst[2], dst[3] = u8(0xf0 | cp >> 18), u8(0x80 | cp >> 12 & 0x3f), u8(0x80 | cp >> 6 & 0x3f), u8(0x80 | cp & 0x3f)
	return 4
}

view_utf8_len :: proc "contextless" (v: Str_View) -> int {
	n := 0
	if v.l1 != nil {
		i := ascii_prefix(v.l1, v.len)
		n = i
		for ; i < v.len; i += 1 { n += 1 + int(v.l1[i] >> 7) }
		return n
	}
	for i := 0; i < v.len; {
		cp, units := view_code_point(v, i)
		i += units
		n += cp < 0x80 ? 1 : cp < 0x800 ? 2 : cp < 0x10000 ? 3 : 4
	}
	return n
}

view_utf8_fill :: proc "contextless" (v: Str_View, dst: [^]u8) {
	k := 0
	if v.l1 != nil {
		for i := 0; i < v.len; i += 1 {
			run := ascii_prefix(v.l1[i:], v.len - i)
			copy_bytes(dst[k:], v.l1[i:], run)
			i, k = i + run, k + run
			if i < v.len { k += utf8_put(dst[k:], rune(v.l1[i])) }
		}
		return
	}
	for i := 0; i < v.len; {
		cp, units := view_code_point(v, i)
		i += units
		k += utf8_put(dst[k:], cp)
	}
}

str_to_utf8 :: proc(vm: ^VM, s: ^String, allocator := context.allocator) -> string {
	v := str_view(vm, s)
	out := make([]u8, view_utf8_len(v), allocator)
	view_utf8_fill(v, raw_data(out))
	return string(out)
}

str_view :: #force_inline proc "contextless" (vm: ^VM, s: ^String) -> Str_View {
	f := str_flags(s)
	if f & (STR_ROPE | STR_SLICE) == 0 {
		return f & STR_LATIN1 != 0 ? Str_View{int(s.len), str_bytes(s), nil} : Str_View{int(s.len), nil, str_units(s)}
	}
	return str_view_indirect(vm, s)
}

str_data_indirect :: #force_no_inline proc "contextless" (vm: ^VM, s: ^String) -> uintptr {
	if str_flags(s) & STR_ROPE != 0 { str_flatten(vm, s, int(s.len)) }
	slice := str_slice_of(s)
	return uintptr(str_payload(slice.parent)) + uintptr(slice.start) << (str_is_latin1(s) ? 0 : 1)
}

@(private = "file") str_view_indirect :: #force_no_inline proc "contextless" (vm: ^VM, s: ^String) -> Str_View {
	if str_flags(s) & STR_ROPE != 0 { str_flatten(vm, s, int(s.len)) }
	sl := str_slice_of(s)
	n := int(s.len)
	return str_is_latin1(s) ? Str_View{n, str_bytes(sl.parent)[sl.start:], nil} : Str_View{n, nil, str_units(sl.parent)[sl.start:]}
}

@(private = "file") str_buffer :: proc "contextless" (vm: ^VM, cap: int, latin1: bool) -> ^String {
	b: ^String
	if latin1 { b, _ = str_new_latin1(vm, cap, false) } else { b, _ = str_new_utf16(vm, cap, false) }
	b.aux = STR_BUFFER
	b.idx = u32(cap)
	return b
}

@(private = "file") str_flatten :: proc "contextless" (vm: ^VM, s: ^String, cap: int) {
	flat: ^String
	latin1 := str_is_latin1(s)
	if cap > int(s.len) {
		flat = str_buffer(vm, cap, latin1)
		flat.len = s.len
	} else if latin1 {
		flat, _ = str_new_latin1(vm, int(s.len))
	} else {
		flat, _ = str_new_utf16(vm, int(s.len))
	}
	if latin1 { rope_fill(str_bytes(flat), s) } else { rope_fill(str_units(flat), s) }
	str_slice_of(s)^ = {flat, 0}
	str_set_flags(s, str_flags(s) & ~STR_ROPE | STR_SLICE)
	barrier(vm, s, from_cell(flat))
}

@(private = "file") rope_fill :: proc "contextless" (dst: [^]$T, s: ^String) {
	dst, s := dst, s
	for str_flags(s) & STR_ROPE != 0 {
		r := str_rope(s)^
		if r.left.len > r.right.len {
			rope_fill(dst[r.left.len:], r.right)
			s = r.left
		} else {
			rope_fill(dst, r.left)
			dst = dst[r.left.len:]
			s = r.right
		}
	}
	leaf_copy(dst, s)
}

@(private = "file") leaf_copy :: #force_inline proc "contextless" (dst: [^]$T, s: ^String) {
	f := str_flags(s)
	p, start := str_payload(s), 0
	if f & STR_SLICE != 0 { p, start = str_payload(str_slice_of(s).parent), int(str_slice_of(s).start) }
	when T == u8 {
		copy_bytes(dst, ([^]u8)(p)[start:], int(s.len))
	} else {
		if f & STR_LATIN1 != 0 { widen(dst, ([^]u8)(p)[start:], int(s.len)) } else { copy_bytes(dst, ([^]u16)(p)[start:], int(s.len) * 2) }
	}
}

str_too_long :: #force_no_inline proc "contextless" (vm: ^VM) -> (^String, bool) {
	if vm.heap.refused { throw_stack_overflow(vm) } else { throw_range(vm, "Invalid string length") }
	return nil, false
}

str_fits :: proc "contextless" (vm: ^VM, n: int, wide := false) -> bool {
	if n <= vm.heap.str_max && (n < HEAP_STEP || heap_claim(vm, wide ? n * 2 : n)) { return true }
	str_too_long(vm)
	return false
}

str_concat :: proc "contextless" (vm: ^VM, a, b: ^String) -> (^String, bool) {
	n := int(a.len) + int(b.len)
	if a.len == 0 { return b, true }
	if b.len == 0 { return a, true }
	fa, fb := str_flags(a), str_flags(b)
	if n <= STR_COPY_MAX && (fa | fb) & STR_ROPE == 0 {
		if fa & fb & STR_LATIN1 != 0 && (fa | fb) & STR_SLICE == 0 && a.len <= 16 && b.len <= 16 {
			r := (^String)(alloc_leaf(vm, size_of(String) + n, .String))
			x, y := load(simd.u8x16, rawptr(uintptr(a) + uintptr(a.len))), load(simd.u8x16, rawptr(uintptr(b) + uintptr(b.len)))
			store(rawptr(uintptr(r) + uintptr(n)), y)
			store(rawptr(uintptr(r) + uintptr(a.len)), x)
			r^ = {kind = .String, flags = transmute(bit_set[Flag; u8])STR_LATIN1, len = u32(n), idx = NO_INDEX}
			return r, true
		}
		if fa & fb & STR_LATIN1 != 0 {
			r, p := str_new_latin1(vm, n)
			leaf_copy(p, a)
			leaf_copy(p[a.len:], b)
			return r, true
		}
		r, p := str_new_utf16(vm, n)
		leaf_copy(p, a)
		leaf_copy(p[a.len:], b)
		return r, true
	}
	return str_concat_large(vm, a, b, n)
}

str_concat_latin1 :: proc "contextless" (vm: ^VM, s: ^String, text: []u8, $after: bool) -> (^String, bool) {
	n := int(s.len) + len(text)
	f := str_flags(s)
	if n > STR_COPY_MAX || f & (STR_LATIN1 | STR_ROPE) != STR_LATIN1 {
		t := str_from_latin1(vm, text)
		when after { return str_concat(vm, s, t) } else { return str_concat(vm, t, s) }
	}
	r, p := str_new_latin1(vm, n)
	leaf_copy(p[after ? 0 : len(text):], s)
	copy_bytes(p[after ? int(s.len) : 0:], raw_data(text), len(text))
	return r, true
}

STR_JOIN_MAX :: 1024

str_concat_all :: proc "contextless" (vm: ^VM, parts: []Value, appends := false) -> (ret: ^String, ok: bool) {
	n, digits, differs := 0, 0, u8(0)
	for v in parts {
		if is_int(v) { digits += i32_len(as_int(v)); continue }
		s := as_string(v)
		n += int(s.len)
		differs |= str_flags(s) ~ STR_LATIN1
	}
	n += digits
	if len(parts) == 1 { return is_int(parts[0]) ? int_to_str(vm, as_int(parts[0])) : as_string(parts[0]), true }
	if differs & (STR_LATIN1 | STR_ROPE | STR_SLICE) == 0 && n >= 2 && n <= STR_JOIN_MAX && !appends {
		r := (^String)(alloc_leaf(vm, size_of(String) + n, .String))
		end := uintptr(r) + uintptr(n)
		#reverse for v in parts {
			if is_int(v) {
				end -= uintptr(i32_len(as_int(v)))
				i32_write(([^]u8)(end + size_of(String)), as_int(v))
				continue
			}
			s := as_string(v)
			if s.len <= 16 {
				store(rawptr(end), load(simd.u8x16, rawptr(uintptr(s) + uintptr(s.len))))
				end -= uintptr(s.len)
			} else {
				end -= uintptr(s.len)
				copy_bytes(rawptr(end + size_of(String)), str_bytes(s), int(s.len))
			}
		}
		r^ = {kind = .String, flags = transmute(bit_set[Flag; u8])STR_LATIN1, len = u32(n), idx = NO_INDEX}
		return r, true
	}
	if digits > 0 { for &v in parts { if is_int(v) { v = from_cell(int_to_str(vm, as_int(v))) } } }
	if n > STR_JOIN_MAX || n == 0 || appends {
		ret = str_empty(vm)
		for v in parts { ret = str_concat(vm, ret, as_string(v)) or_return }
		return ret, true
	}
	for v in parts { str_view(vm, as_string(v)) }
	if differs & STR_LATIN1 == 0 {
		r, p := str_new_latin1(vm, n)
		for v in parts {
			leaf_copy(p, as_string(v))
			p = p[as_string(v).len:]
		}
		return r, true
	}
	r, p := str_new_utf16(vm, n)
	for v in parts {
		leaf_copy(p, as_string(v))
		p = p[as_string(v).len:]
	}
	return r, true
}

@(private = "file") str_room :: #force_no_inline proc "contextless" (vm: ^VM, n: int, latin1: bool) -> int {
	width := latin1 ? 1 : 2
	cap := clamp(n * 2, 128, vm.heap.str_max)
	if cap * width < HEAP_STEP || heap_admits(vm, cap * width) { return cap }
	cap = min(n + n >> 4, vm.heap.str_max)
	return heap_claim(vm, cap * width) ? cap : 0
}

@(private = "file") str_concat_large :: #force_no_inline proc "contextless" (vm: ^VM, a, b: ^String, n: int) -> (^String, bool) {
	if n > vm.heap.str_max { return str_too_long(vm) }
	fa, fb := str_flags(a), str_flags(b)
	latin1 := fa & fb & STR_LATIN1
	if fb & STR_ROPE == 0 && b.len <= a.len >> 1 {
		if fa & STR_ROPE != 0 && str_rope(a).left.len >= str_rope(a).right.len {
			cap := str_room(vm, n, str_is_latin1(a))
			if cap == 0 { return str_too_long(vm) }
			str_flatten(vm, a, cap)
		}
		if str_flags(a) & STR_SLICE != 0 {
			sl := str_slice_of(a)^
			buf := sl.parent
			end := int(sl.start) + int(a.len)
			if buf.aux == STR_BUFFER && int(buf.len) == end && (latin1 != 0 || !str_is_latin1(buf)) {
				if end + int(b.len) > int(buf.idx) {
					cap := str_room(vm, n, latin1 != 0)
					if cap == 0 { return str_too_long(vm) }
					grown := str_buffer(vm, cap, latin1 != 0)
					if latin1 != 0 { leaf_copy(str_bytes(grown), a) } else { leaf_copy(str_units(grown), a) }
					buf, end = grown, int(a.len)
				}
				if str_is_latin1(buf) { leaf_copy(str_bytes(buf)[end:], b) } else { leaf_copy(str_units(buf)[end:], b) }
				buf.len = u32(end + int(b.len))
				r := (^String)(alloc(vm, size_of(String) + size_of(Str_Slice), .String))
				str_set_flags(r, STR_SLICE | (str_flags(buf) & STR_LATIN1))
				r.len = u32(n)
				r.idx = NO_INDEX
				str_slice_of(r)^ = {buf, u64(end + int(b.len) - n)}
				return r, true
			}
		}
	}
	if n > HEAP_STEP && !heap_pledge(vm, latin1 != 0 ? n : n * 2) { return str_too_long(vm) }
	r := (^String)(alloc(vm, size_of(String) + size_of(Str_Rope), .String))
	str_set_flags(r, STR_ROPE | latin1)
	r.len = u32(n)
	r.idx = NO_INDEX
	str_rope(r)^ = {a, b}
	return r, true
}

str_slice :: proc "contextless" (vm: ^VM, s: ^String, start, end: int) -> ^String {
	n := end - start
	if n <= 0 { return str_empty(vm) }
	if n == int(s.len) { return s }
	v := str_view(vm, s)
	if n == 1 { return str_char(vm, view_at(v, start)) }
	if n < STR_SLICE_MIN { return str_from_view(vm, view_sub(v, start, end)) }
	parent, base := s, u64(0)
	if str_flags(s) & STR_SLICE != 0 { parent, base = str_slice_of(s).parent, str_slice_of(s).start }
	r := (^String)(alloc(vm, size_of(String) + size_of(Str_Slice), .String))
	str_set_flags(r, STR_SLICE | (str_flags(s) & STR_LATIN1))
	r.len = u32(n)
	r.idx = NO_INDEX
	str_slice_of(r)^ = {parent, base + u64(start)}
	return r
}

str_at :: #force_inline proc "contextless" (vm: ^VM, s: ^String, i: int) -> u16 {
	f := str_flags(s)
	if f & (STR_ROPE | STR_SLICE | STR_LATIN1) == STR_LATIN1 { return u16(str_bytes(s)[i]) }
	if f & (STR_SLICE | STR_LATIN1) == STR_SLICE | STR_LATIN1 {
		sl := str_slice_of(s)
		return u16(str_bytes(sl.parent)[int(sl.start) + i])
	}
	return view_at(str_view(vm, s), i)
}

str_eq :: proc "contextless" (vm: ^VM, a, b: ^String) -> bool {
	if a == b { return true }
	if a.len != b.len { return false }
	f := str_flags(a) & str_flags(b)
	if f & STR_ATOM != 0 { return false }
	if f & STR_HASHED != 0 && a.shape != b.shape { return false }
	return view_equal(str_view(vm, a), str_view(vm, b))
}

str_cmp :: proc "contextless" (vm: ^VM, a, b: ^String) -> int {
	if a == b { return 0 }
	return view_cmp(str_view(vm, a), str_view(vm, b))
}

str_eq_ascii :: proc "contextless" (vm: ^VM, a: ^String, b: string) -> bool {
	return int(a.len) == len(b) && view_equal(str_view(vm, a), Str_View{len(b), raw_data(b), nil})
}

SB_INLINE :: 128

Str_Builder :: struct {
	vm:       ^VM,
	buf:      ^String,
	data:     rawptr,
	len, cap: int,
	wide:     bool,
	overflow: bool,
	small:    [SB_INLINE / 8]u64,
}

sb_init :: proc "contextless" (vm: ^VM, sb: ^Str_Builder, cap := 0) {
	sb.vm = vm
	sb.buf = nil
	sb.data = &sb.small
	sb.len, sb.cap = 0, SB_INLINE
	sb.wide, sb.overflow = false, false
	if cap > SB_INLINE { sb_grow(sb, cap, false) }
}

@(private = "file") sb_grow :: #force_no_inline proc "contextless" (sb: ^Str_Builder, need: int, wide: bool) {
	if sb.overflow { return }
	h := &sb.vm.heap
	width := wide ? 2 : 1
	cap := sb.wide == wide ? max(need, sb.cap * 2) : max(need, sb.cap)
	cap = min(cap, h.str_max)
	if need <= cap && cap > HEAP_STEP && !heap_admits(sb.vm, cap * width) {
		cap = min(need + need >> 2, h.str_max)
		if !heap_admits(sb.vm, cap * width) { heap_refuse(sb.vm) }
	}
	if need > cap || h.refused {
		sb.overflow = true
		sb.len, sb.cap = 0, 0
		return
	}
	s: ^String
	if wide {
		p: [^]u16
		s, p = str_new_utf16(sb.vm, cap, false)
		if sb.wide { copy_bytes(p, sb.data, sb.len * 2) } else { widen(p, ([^]u8)(sb.data), sb.len) }
		sb.data = p
	} else {
		p: [^]u8
		s, p = str_new_latin1(sb.vm, cap, false)
		copy_bytes(p, sb.data, sb.len)
		sb.data = p
	}
	sb.buf, sb.cap, sb.wide = s, cap, wide
}

sb_reserve :: #force_inline proc "contextless" (sb: ^Str_Builder, n: int, wide := false) -> bool {
	if sb.len + n > sb.cap || (wide && !sb.wide) {
		sb_grow(sb, sb.len + n, wide || sb.wide)
		return !sb.overflow
	}
	return true
}

sb_byte :: #force_inline proc "contextless" (sb: ^Str_Builder, c: u8) {
	if !sb_reserve(sb, 1) { return }
	if sb.wide { ([^]u16)(sb.data)[sb.len] = u16(c) } else { ([^]u8)(sb.data)[sb.len] = c }
	sb.len += 1
}

sb_unit :: proc "contextless" (sb: ^Str_Builder, u: u16) {
	if !sb_reserve(sb, 1, u > 0xff) { return }
	if sb.wide { ([^]u16)(sb.data)[sb.len] = u } else { ([^]u8)(sb.data)[sb.len] = u8(u) }
	sb.len += 1
}

sb_rune :: proc "contextless" (sb: ^Str_Builder, cp: rune) {
	if cp >= 0x10000 {
		lead, trail := surrogates(cp)
		sb_unit(sb, lead)
		sb_unit(sb, trail)
	} else { sb_unit(sb, u16(cp)) }
}

sb_view :: proc "contextless" (sb: ^Str_Builder, v: Str_View) {
	if v.len == 0 || !sb_reserve(sb, v.len, v.u16s != nil) { return }
	if !sb.wide {
		copy_bytes(([^]u8)(sb.data)[sb.len:], v.l1, v.len)
	} else {
		dst := ([^]u16)(sb.data)[sb.len:]
		if v.l1 != nil { widen(dst, v.l1, v.len) } else { copy_bytes(dst, v.u16s, v.len * 2) }
	}
	sb.len += v.len
}

sb_str :: #force_inline proc "contextless" (sb: ^Str_Builder, s: ^String) {
	n := int(s.len)
	if str_flags(s) & (STR_LATIN1 | STR_ROPE | STR_SLICE) == STR_LATIN1 && !sb.wide && n <= 16 && sb.len + 16 <= sb.cap {
		store(([^]u8)(sb.data)[sb.len:], load_past_end(str_bytes(s)))
		sb.len += n
		return
	}
	sb_view(sb, str_view(sb.vm, s))
}

sb_number :: proc "contextless" (sb: ^Str_Builder, v: Value) -> bool {
	if sb.wide || !(is_int(v) || as_double(v) - as_double(v) == 0) || !sb_reserve(sb, F64_CHARS) { return false }
	out := ([^]u8)(sb.data)[sb.len:]
	sb.len += is_int(v) ? i32_write(out, as_int(v)) : f64_write(out, as_double(v))
	return true
}
sb_ascii :: proc "contextless" (sb: ^Str_Builder, s: string) { sb_view(sb, {len(s), raw_data(s), nil}) }

sb_finish :: proc "contextless" (sb: ^Str_Builder) -> (^String, bool) {
	if sb.overflow { return str_too_long(sb.vm) }
	if sb.buf != nil && sb.cap - sb.len <= sb.cap >> 2 {
		sb.buf.len = u32(sb.len)
		return sb.buf, true
	}
	if sb.wide { return str_from_utf16(sb.vm, ([^]u16)(sb.data)[:sb.len]), true }
	return str_from_latin1(sb.vm, ([^]u8)(sb.data)[:sb.len]), true
}
