package day

import "base:intrinsics"
import "core:simd"

@(private="file") Bytes16 :: simd.u8x16
@(private="file") Words4 :: simd.u32x4

Last_Chunk :: enum u8 { Loose, Strict, Stop_Before_Partial }

@(private="file")
pick :: #force_inline proc "contextless" (mask, a, b: Bytes16) -> Bytes16 { return simd.bit_or(simd.bit_and(mask, a), simd.bit_and_not(b, mask)) }

@(private="file")
encode_vector :: #force_inline proc "contextless" (src: Bytes16, url: bool) -> Bytes16 {
	zero := Bytes16(0)
	w := transmute(Words4)simd.shuffle(src, zero, 2, 1, 0, 16, 5, 4, 3, 16, 8, 7, 6, 16, 11, 10, 9, 16)
	m := Words4(63)
	a := simd.bit_and(simd.shr(w, Words4(18)), m)
	b := simd.shl(simd.bit_and(simd.shr(w, Words4(12)), m), Words4(8))
	c := simd.shl(simd.bit_and(simd.shr(w, Words4(6)), m), Words4(16))
	d := simd.shl(simd.bit_and(w, m), Words4(24))
	x := transmute(Bytes16)simd.bit_or(simd.bit_or(a, b), simd.bit_or(c, d))
	shift := pick(simd.lanes_lt(x, Bytes16(26)), Bytes16(65), Bytes16(71))
	shift = pick(simd.lanes_ge(x, Bytes16(52)), Bytes16(252), shift)
	shift = pick(simd.lanes_eq(x, Bytes16(62)), Bytes16(url ? 239 : 237), shift)
	shift = pick(simd.lanes_eq(x, Bytes16(63)), Bytes16(url ? 32 : 240), shift)
	return simd.add(x, shift)
}

@(private="file")
encode_char :: #force_inline proc "contextless" (x: u32, url: bool) -> u8 {
	v := u8(x & 63)
	switch {
	case v < 26: return v + 'A'
	case v < 52: return v - 26 + 'a'
	case v < 62: return v - 52 + '0'
	case v == 62: return url ? '-' : '+'
	}
	return url ? '_' : '/'
}

base64_encode :: proc "contextless" (dst: [^]u8, src: []u8, url, pad: bool) -> int {
	n := len(src)
	i, o := 0, 0
	for ; i + 16 <= n; i, o = i + 12, o + 16 { store(dst[o:], encode_vector(load(Bytes16, &src[i]), url)) }
	for ; i + 3 <= n; i, o = i + 3, o + 4 {
		w := u32(src[i]) << 16 | u32(src[i + 1]) << 8 | u32(src[i + 2])
		dst[o] = encode_char(w >> 18, url)
		dst[o + 1] = encode_char(w >> 12, url)
		dst[o + 2] = encode_char(w >> 6, url)
		dst[o + 3] = encode_char(w, url)
	}
	left := n - i
	if left == 0 { return o }
	w := u32(src[i]) << 16 | (left == 2 ? u32(src[i + 1]) << 8 : 0)
	dst[o] = encode_char(w >> 18, url)
	dst[o + 1] = encode_char(w >> 12, url)
	o += 2
	if left == 2 { dst[o] = encode_char(w >> 6, url); o += 1 }
	if pad { for _ in left ..< 3 { dst[o] = '='; o += 1 } }
	return o
}

base64_length :: proc "contextless" (n: int, pad: bool) -> int { return pad ? (n + 2) / 3 * 4 : (n * 4 + 2) / 3 }

@(private="file")
decode_vector :: #force_inline proc "contextless" (c: Bytes16, url: bool) -> (out: Bytes16, valid: bool) {
	upper := simd.lanes_lt(simd.sub(c, Bytes16('A')), Bytes16(26))
	lower := simd.lanes_lt(simd.sub(c, Bytes16('a')), Bytes16(26))
	digit := simd.lanes_lt(simd.sub(c, Bytes16('0')), Bytes16(10))
	plus := simd.lanes_eq(c, Bytes16(url ? '-' : '+'))
	slash := simd.lanes_eq(c, Bytes16(url ? '_' : '/'))
	all := transmute(simd.u64x2)simd.bit_or(simd.bit_or(simd.bit_or(upper, lower), digit), simd.bit_or(plus, slash))
	if simd.extract(all, 0) & simd.extract(all, 1) != ~u64(0) { return }
	x := simd.bit_and(upper, simd.sub(c, Bytes16('A')))
	x = simd.bit_or(x, simd.bit_and(lower, simd.sub(c, Bytes16(71))))
	x = simd.bit_or(x, simd.bit_and(digit, simd.add(c, Bytes16(4))))
	x = simd.bit_or(x, simd.bit_and(plus, Bytes16(62)))
	x = simd.bit_or(x, simd.bit_and(slash, Bytes16(63)))
	w := transmute(Words4)x
	m := Words4(63)
	r := simd.bit_or(simd.shl(simd.bit_and(w, m), Words4(18)), simd.shl(simd.bit_and(simd.shr(w, Words4(8)), m), Words4(12)))
	r = simd.bit_or(r, simd.bit_or(simd.shl(simd.bit_and(simd.shr(w, Words4(16)), m), Words4(6)), simd.shr(w, Words4(24))))
	b := transmute(Bytes16)r
	return simd.shuffle(b, b, 2, 1, 0, 6, 5, 4, 10, 9, 8, 14, 13, 12, 3, 7, 11, 15), true
}

@(private="file")
is_ascii_space :: #force_inline proc "contextless" (c: u8) -> bool { return c == ' ' || (c >= 9 && c <= 13 && c != 11) }

@(private="file")
decode_char :: #force_inline proc "contextless" (c: u8, url: bool) -> (x: u32, valid: bool) {
	switch c {
	case 'A' ..= 'Z': return u32(c - 'A'), true
	case 'a' ..= 'z': return u32(c - 'a') + 26, true
	case '0' ..= '9': return u32(c - '0') + 52, true
	case '+': return 62, !url
	case '-': return 62, url
	case '/': return 63, !url
	case '_': return 63, url
	}
	return 0, false
}

base64_decode :: proc "contextless" (s: []u8, dst: []u8, limit: int, url: bool, last: Last_Chunk) -> (read, written: int, valid: bool) {
	n := len(s)
	i, o := 0, 0
	chunk := u32(0)
	have := 0
	if limit == 0 { return 0, 0, true }
	space :: #force_inline proc "contextless" (s: []u8, at: int) -> int {
		i := at
		for i < len(s) && is_ascii_space(s[i]) { i += 1 }
		return i
	}
	for {
		if have == 0 {
			for i + 16 <= n && o + 12 <= min(len(dst), limit) {
				v, good := decode_vector(load(Bytes16, &s[i]), url)
				if !good { break }
				intrinsics.unaligned_store((^u64)(&dst[o]), simd.extract(transmute(#simd[2]u64)v, 0))
				intrinsics.unaligned_store((^u32)(&dst[o + 8]), simd.extract(transmute(Words4)v, 2))
				i, o = i + 16, o + 12
				read = i
				if o == limit { return read, o, true }
			}
		}
		i = space(s, i)
		if i == n {
			if have == 0 { return n, o, true }
			if last == .Stop_Before_Partial { return read, o, true }
			if last == .Strict || have == 1 { return read, o, false }
			break
		}
		c := s[i]
		i += 1
		if c == '=' {
			if have < 2 { return read, o, false }
			i = space(s, i)
			if have == 2 {
				if i == n { return read, o, last == .Stop_Before_Partial }
				if s[i] == '=' { i = space(s, i + 1) }
			}
			if i < n { return read, o, false }
			if last == .Strict && chunk & (have == 2 ? 15 : 3) != 0 { return read, o, false }
			break
		}
		x, good := decode_char(c, url)
		if !good { return read, o, false }
		left := limit - o
		if (left == 1 && have == 2) || (left == 2 && have == 3) { return read, o, true }
		chunk = chunk << 6 | x
		have += 1
		if have == 4 {
			dst[o], dst[o + 1], dst[o + 2] = u8(chunk >> 16), u8(chunk >> 8), u8(chunk)
			o += 3
			chunk, have = 0, 0
			read = i
			if o == limit { return read, o, true }
		}
	}
	if have == 2 {
		dst[o] = u8(chunk >> 4)
		return n, o + 1, true
	}
	dst[o], dst[o + 1] = u8(chunk >> 10), u8(chunk >> 2)
	return n, o + 2, true
}

hex_encode :: proc "contextless" (dst: [^]u8, src: []u8) {
	i := 0
	for ; i + 16 <= len(src); i += 16 {
		v := load(Bytes16, &src[i])
		hi, lo := simd.shr(v, Bytes16(4)), simd.bit_and(v, Bytes16(15))
		hi = simd.add(simd.add(hi, Bytes16('0')), simd.bit_and(simd.lanes_gt(hi, Bytes16(9)), Bytes16(39)))
		lo = simd.add(simd.add(lo, Bytes16('0')), simd.bit_and(simd.lanes_gt(lo, Bytes16(9)), Bytes16(39)))
		store(dst[2 * i:], simd.shuffle(hi, lo, 0, 16, 1, 17, 2, 18, 3, 19, 4, 20, 5, 21, 6, 22, 7, 23))
		store(dst[2 * i + 16:], simd.shuffle(hi, lo, 8, 24, 9, 25, 10, 26, 11, 27, 12, 28, 13, 29, 14, 30, 15, 31))
	}
	digit :: #force_inline proc "contextless" (x: u8) -> u8 { return x < 10 ? x + '0' : x + 87 }
	for ; i < len(src); i += 1 { dst[2 * i], dst[2 * i + 1] = digit(src[i] >> 4), digit(src[i] & 15) }
}

hex_decode :: proc "contextless" (s: []u8, dst: []u8) -> (written: int, valid: bool) {
	n := min(len(s) / 2, len(dst))
	i := 0
	for ; i + 16 <= n; i += 16 {
		a, b := load(Bytes16, &s[2 * i]), load(Bytes16, &s[2 * i + 16])
		hi := simd.shuffle(a, b, 0, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30)
		lo := simd.shuffle(a, b, 1, 3, 5, 7, 9, 11, 13, 15, 17, 19, 21, 23, 25, 27, 29, 31)
		value :: #force_inline proc "contextless" (c: Bytes16) -> (x, good: Bytes16) {
			d := simd.sub(c, Bytes16('0'))
			l := simd.sub(simd.bit_or(c, Bytes16(32)), Bytes16('a'))
			digit, letter := simd.lanes_lt(d, Bytes16(10)), simd.lanes_lt(l, Bytes16(6))
			return simd.bit_or(simd.bit_and(digit, d), simd.bit_and(letter, simd.add(l, Bytes16(10)))), simd.bit_or(digit, letter)
		}
		x, xg := value(hi)
		y, yg := value(lo)
		good := transmute(simd.u64x2)simd.bit_and(xg, yg)
		if simd.extract(good, 0) & simd.extract(good, 1) != ~u64(0) { break }
		store(&dst[i], simd.bit_or(simd.shl(x, Bytes16(4)), y))
	}
	for ; i < n; i += 1 {
		x, y := unit_digit(u16(s[2 * i])), unit_digit(u16(s[2 * i + 1]))
		if uint(x) > 15 || uint(y) > 15 { return i, false }
		dst[i] = u8(x << 4 | y)
	}
	return n, true
}

@(private="file")
uint8_receiver :: proc "contextless" (vm: ^VM, this: Value) -> (ta: ^Typed_Array, ok: bool) {
	if !is_kind(this, .Typed_Array) || (^Typed_Array)(as_cell(this)).elem != .Uint8 {
		throw_type(vm, "this is not a Uint8Array")
		return nil, false
	}
	return (^Typed_Array)(as_cell(this)), true
}

@(private="file")
options_object :: proc "contextless" (vm: ^VM, v: Value) -> (ok: bool) {
	if v == UNDEFINED || is_object(v) { return true }
	throw_type(vm, "options must be an object")
	return false
}

@(private="file")
option_choice :: proc "contextless" (vm: ^VM, options: Value, name: string, choices: []string) -> (index: int, ok: bool) {
	if options == UNDEFINED { return 0, true }
	v := get(vm, options, atom(vm, name)) or_return
	if v == UNDEFINED { return 0, true }
	if is_string(v) { for c, i in choices { if str_eq_ascii(vm, as_string(v), c) { return i, true } } }
	throw_type(vm, "Invalid value for option %s", name)
	return
}

@(private="file") ALPHABETS := [?]string{"base64", "base64url"}
@(private="file") LAST_CHUNKS := [?]string{"loose", "strict", "stop-before-partial"}

@(private="file")
string_argument :: proc "contextless" (vm: ^VM, v: Value) -> (s: ^String, ok: bool) {
	if is_string(v) { return as_string(v), true }
	throw_type(vm, "first argument must be a string")
	return
}

ascii_view :: proc "contextless" (vm: ^VM, s: ^String) -> []u8 {
	view := str_view(vm, s)
	if view.l1 != nil { return view.l1[:view.len] }
	_, p := str_new_latin1(vm, view.len)
	for i in 0 ..< view.len { p[i] = view.u16s[i] < 128 ? u8(view.u16s[i]) : 0 }
	return p[:view.len]
}

@(private="file")
read_written :: proc "contextless" (vm: ^VM, read, written: int) -> Value {
	o := new_object(vm, vm.protos[.Object], 2)
	put(vm, o, atom(vm, "read"), from_i64(i64(read)))
	put(vm, o, atom(vm, "written"), from_i64(i64(written)))
	return from_cell(o)
}

@(private="file")
decode_options :: proc "contextless" (vm: ^VM, options: Value) -> (url: bool, last: Last_Chunk, ok: bool) {
	options_object(vm, options) or_return
	a := option_choice(vm, options, "alphabet", ALPHABETS[:]) or_return
	l := option_choice(vm, options, "lastChunkHandling", LAST_CHUNKS[:]) or_return
	return a == 1, Last_Chunk(l), true
}

@(private="file")
shrink :: proc "contextless" (ta: ^Typed_Array, n: int) { ta.len, ta.fixed_len = n, n }

uint8_from_base64 :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	str := string_argument(vm, arg(args, argc, 0)) or_return
	url, last := decode_options(vm, arg(args, argc, 1)) or_return
	s := ascii_view(vm, str)
	ta := typed_new(vm, .Uint8, len(s) / 4 * 3 + 3, nil, false) or_return
	_, written, valid := base64_decode(s, ta.data[:ta.len], max(int), url, last)
	if !valid { return throw_syntax(vm, "Invalid base64 string") }
	shrink(ta, written)
	return from_cell(ta), true
}

uint8_set_from_base64 :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ta := uint8_receiver(vm, this) or_return
	typed_require_mutable(vm, ta) or_return
	str := string_argument(vm, arg(args, argc, 0)) or_return
	url, last := decode_options(vm, arg(args, argc, 1)) or_return
	typed_in_bounds(vm, ta) or_return
	read, written, valid := base64_decode(ascii_view(vm, str), ta.data[:ta.len], ta.len, url, last)
	if !valid { return throw_syntax(vm, "Invalid base64 string") }
	return read_written(vm, read, written), true
}

uint8_from_hex :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	str := string_argument(vm, arg(args, argc, 0)) or_return
	s := ascii_view(vm, str)
	if len(s) & 1 != 0 { return throw_syntax(vm, "Hex string must have an even length") }
	ta := typed_new(vm, .Uint8, len(s) / 2, nil, false) or_return
	if _, valid := hex_decode(s, ta.data[:ta.len]); !valid { return throw_syntax(vm, "Invalid hex string") }
	return from_cell(ta), true
}

uint8_set_from_hex :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ta := uint8_receiver(vm, this) or_return
	typed_require_mutable(vm, ta) or_return
	str := string_argument(vm, arg(args, argc, 0)) or_return
	typed_in_bounds(vm, ta) or_return
	s := ascii_view(vm, str)
	if len(s) & 1 != 0 { return throw_syntax(vm, "Hex string must have an even length") }
	written, valid := hex_decode(s, ta.data[:ta.len])
	if !valid { return throw_syntax(vm, "Invalid hex string") }
	return read_written(vm, written * 2, written), true
}

uint8_to_base64 :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ta := uint8_receiver(vm, this) or_return
	options := arg(args, argc, 0)
	options_object(vm, options) or_return
	alphabet := option_choice(vm, options, "alphabet", ALPHABETS[:]) or_return
	pad := true
	if options != UNDEFINED {
		v := get(vm, options, atom(vm, "omitPadding")) or_return
		pad = !to_bool(v)
	}
	typed_in_bounds(vm, ta) or_return
	n := base64_length(ta.len, pad)
	if n == 0 { return from_cell(empty_string(vm)), true }
	str_fits(vm, n) or_return
	s, dst := str_new_latin1(vm, n)
	base64_encode(dst, ta.data[:ta.len], alphabet == 1, pad)
	return from_cell(s), true
}

uint8_to_hex :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	ta := uint8_receiver(vm, this) or_return
	typed_in_bounds(vm, ta) or_return
	if ta.len == 0 { return from_cell(empty_string(vm)), true }
	str_fits(vm, ta.len * 2) or_return
	s, dst := str_new_latin1(vm, ta.len * 2)
	hex_encode(dst, ta.data[:ta.len])
	return from_cell(s), true
}

uint8_encoding_statics :: proc "contextless" (vm: ^VM, o: ^Object) {
	def_fn(vm, o, "fromBase64", 1, uint8_from_base64)
	def_fn(vm, o, "fromHex", 1, uint8_from_hex)
}

uint8_encoding_methods :: proc "contextless" (vm: ^VM, o: ^Object) {
	def_fn(vm, o, "toBase64", 0, uint8_to_base64)
	def_fn(vm, o, "setFromBase64", 1, uint8_set_from_base64)
	def_fn(vm, o, "toHex", 0, uint8_to_hex)
	def_fn(vm, o, "setFromHex", 1, uint8_set_from_hex)
}
