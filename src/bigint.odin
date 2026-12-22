package day

import "base:intrinsics"
import "core:simd"

BIG_MAX_BITS :: 1 << 30
BIG_MIN_LIMIT :: HEAP_LIMIT_MIN

Big_Op :: enum u8 { Add, Sub, Mul, Div, Mod, Exp, And, Or, Xor, Shl, Shr }

big_limbs :: #force_inline proc "contextless" (b: ^BigInt) -> [^]u64 { return ([^]u64)(uintptr(b) + size_of(BigInt)) }
big_is_neg :: #force_inline proc "contextless" (b: ^BigInt) -> bool { return b.aux != 0 }
as_bigint :: #force_inline proc "contextless" (v: Value) -> ^BigInt { return (^BigInt)(uintptr(v)) }

big_alloc :: #force_inline proc "contextless" (vm: ^VM, n: int, negative: bool) -> ^BigInt {
	b := (^BigInt)(alloc(vm, size_of(BigInt) + n * 8, .BigInt))
	b.n = u32(n)
	b.aux = u8(negative)
	return b
}

big_room :: #force_inline proc "contextless" (vm: ^VM, n: int) -> bool { return n * 8 <= HEAP_STEP || heap_claim(vm, n * 8) }

big_trim :: #force_inline proc "contextless" (b: ^BigInt) -> ^BigInt {
	b.n = u32(limbs_trim(big_limbs(b), int(b.n)))
	if b.n == 0 { b.aux = 0 }
	return b
}

big_small :: #force_inline proc "contextless" (vm: ^VM, limb: u64, negative: bool) -> ^BigInt {
	b := (^BigInt)(alloc(vm, size_of(BigInt) + 8, .BigInt))
	b.n = u32(limb != 0)
	b.aux = u8(negative && limb != 0)
	big_limbs(b)[0] = limb
	return b
}

big_wide :: #force_inline proc "contextless" (vm: ^VM, x: u128, negative: bool) -> ^BigInt {
	if x >> 64 == 0 { return big_small(vm, u64(x), negative) }
	b := big_alloc(vm, 2, negative)
	big_limbs(b)[0], big_limbs(b)[1] = u64(x), u64(x >> 64)
	return b
}

big_from_i64 :: proc "contextless" (vm: ^VM, i: i64) -> ^BigInt { return big_small(vm, i < 0 ? -u64(i) : u64(i), i < 0) }
big_from_u64 :: proc "contextless" (vm: ^VM, i: u64) -> ^BigInt { return big_small(vm, i, false) }

big_to_u64 :: proc "contextless" (a: ^BigInt) -> u64 {
	if a.n == 0 { return 0 }
	x := big_limbs(a)[0]
	return big_is_neg(a) ? -x : x
}

big_from_f64 :: proc "contextless" (vm: ^VM, f: f64) -> ^BigInt {
	m := abs(f)
	if m < 18446744073709551616.0 { return big_small(vm, u64(m), f < 0) }
	bits := transmute(u64)m
	shift := int(bits >> 52) - 1075
	mantissa := bits & (1 << 52 - 1) | 1 << 52
	limb, off := shift / 64, uint(shift % 64)
	b := big_alloc(vm, limb + 2, f < 0)
	r := big_limbs(b)
	limbs_zero(r, limb)
	r[limb] = mantissa << off
	r[limb + 1] = off == 0 ? 0 : mantissa >> (64 - off)
	return big_trim(b)
}

Big_Top :: struct { bits: int, high: u64, sticky: bool }

big_top :: proc "contextless" (a: ^BigInt) -> Big_Top {
	n, limbs := int(a.n), big_limbs(a)
	s := uint(intrinsics.count_leading_zeros(limbs[n - 1]))
	t := Big_Top{bits = n * 64 - int(s), high = limbs[n - 1] << s}
	if n > 1 {
		if s != 0 { t.high |= limbs[n - 2] >> (64 - s) }
		t.sticky = limbs[n - 2] << s != 0 || limbs_trim(limbs, n - 2) != 0
	}
	return t
}

big_to_f64 :: proc "contextless" (a: ^BigInt) -> f64 {
	if a.n == 0 { return 0 }
	sign := u64(a.aux) << 63
	t := big_top(a)
	if t.bits > 1024 { return transmute(f64)(sign | 0x7ff << 52) }
	mantissa := t.high >> 11
	rest := t.high & 0x7ff
	if rest > 0x400 || (rest == 0x400 && (t.sticky || mantissa & 1 == 1)) { mantissa += 1 }
	return transmute(f64)(sign | (u64(t.bits + 1021) << 52 + mantissa))
}

big_cmp_mag :: #force_inline proc "contextless" (a, b: ^BigInt) -> int {
	return limbs_cmp_sized(big_limbs(a), int(a.n), big_limbs(b), int(b.n))
}

big_cmp :: proc "contextless" (a, b: ^BigInt) -> int {
	if a.aux != b.aux { return a.aux != 0 ? -1 : 1 }
	order := big_cmp_mag(a, b)
	return a.aux != 0 ? -order : order
}

big_cmp_f64 :: proc "contextless" (a: ^BigInt, f: f64) -> (order: int, unordered: bool) {
	if f != f { return 0, true }
	if a.n == 0 { return f > 0 ? -1 : int(f < 0), false }
	side := big_is_neg(a) ? -1 : 1
	if f == 0 || (f < 0) != big_is_neg(a) { return side, false }
	m := abs(f)
	if m < 1 { return side, false }
	if m > max(f64) { return -side, false }
	bits := transmute(u64)m
	t := big_top(a)
	length := int(bits >> 52) - 1022
	if t.bits != length { return t.bits < length ? -side : side, false }
	high := bits << 11 | 1 << 63
	if t.high != high { return t.high < high ? -side : side, false }
	return t.sticky ? side : 0, false
}

big_neg :: proc "contextless" (vm: ^VM, a: ^BigInt) -> ^BigInt {
	if a.n == 0 { return a }
	b := big_alloc(vm, int(a.n), !big_is_neg(a))
	limbs_copy(big_limbs(b), big_limbs(a), int(a.n))
	return b
}

big_step :: proc "contextless" (vm: ^VM, a: ^BigInt, delta: int) -> ^BigInt {
	if a.n <= 1 { return big_add_small(vm, a, 1, delta < 0) }
	n := int(a.n)
	b := big_alloc(vm, n + 1, big_is_neg(a))
	r := big_limbs(b)
	if big_is_neg(a) == (delta < 0) {
		r[n] = limbs_add_1(r, big_limbs(a), n, 1)
	} else {
		limbs_sub_1(r, big_limbs(a), n, 1)
		r[n] = 0
	}
	return big_trim(b)
}

big_not :: proc "contextless" (vm: ^VM, a: ^BigInt) -> ^BigInt {
	r := big_step(vm, a, 1)
	if r.n != 0 { r.aux ~= 1 }
	return r
}

big_add_small :: #force_inline proc "contextless" (vm: ^VM, a: ^BigInt, y: u64, negative: bool) -> ^BigInt {
	x := a.n == 0 ? 0 : big_limbs(a)[0]
	if big_is_neg(a) == negative { return big_wide(vm, u128(x) + u128(y), negative) }
	return x >= y ? big_small(vm, x - y, !negative) : big_small(vm, y - x, negative)
}

big_add :: proc "contextless" (vm: ^VM, a, b: ^BigInt, flip: bool) -> ^BigInt {
	b_neg := big_is_neg(b) != flip
	if a.n <= 1 && b.n <= 1 { return big_add_small(vm, a, b.n == 0 ? 0 : big_limbs(b)[0], b_neg) }
	if big_is_neg(a) == b_neg {
		x, y := a, b
		if x.n < y.n { x, y = y, x }
		r := big_alloc(vm, int(x.n) + 1, b_neg)
		big_limbs(r)[x.n] = limbs_add(big_limbs(r), big_limbs(x), int(x.n), big_limbs(y), int(y.n))
		return big_trim(r)
	}
	x, y, negative := a, b, big_is_neg(a)
	if big_cmp_mag(a, b) < 0 { x, y, negative = b, a, b_neg }
	r := big_alloc(vm, int(x.n), negative)
	limbs_sub(big_limbs(r), big_limbs(x), int(x.n), big_limbs(y), int(y.n))
	return big_trim(r)
}

big_too_large :: proc "contextless" (vm: ^VM) -> (^BigInt, bool) {
	if vm.heap.refused { throw_stack_overflow(vm) } else { throw_range(vm, "Maximum BigInt size exceeded") }
	return nil, false
}

big_mul :: proc "contextless" (vm: ^VM, a, b: ^BigInt) -> (^BigInt, bool) {
	negative := a.aux != b.aux
	if a.n <= 1 && b.n <= 1 {
		if a.n == 0 || b.n == 0 { return big_small(vm, 0, false), true }
		return big_wide(vm, u128(big_limbs(a)[0]) * u128(big_limbs(b)[0]), negative), true
	}
	if a.n == 0 || b.n == 0 { return big_small(vm, 0, false), true }
	n := int(a.n) + int(b.n)
	if n > vm.heap.big_bits / 64 + 1 || n * 8 > HEAP_STEP && !heap_claim(vm, n * 24) { return big_too_large(vm) }
	r := big_alloc(vm, n, negative)
	limbs_mul(big_limbs(r), big_limbs(a), int(a.n), big_limbs(b), int(b.n))
	if min(a.n, b.n) >= KARATSUBA_LIMBS && !limbs_sound(vm) { return nil, false }
	return big_check(vm, big_trim(r))
}

big_check :: #force_inline proc "contextless" (vm: ^VM, r: ^BigInt) -> (^BigInt, bool) {
	if r.n >= BIG_MIN_LIMIT / 64 && limbs_bit_length(big_limbs(r), int(r.n)) > vm.heap.big_bits { return big_too_large(vm) }
	return r, true
}

big_div_mod :: proc "contextless" (vm: ^VM, a, b: ^BigInt, want_rem: bool) -> (^BigInt, bool) {
	if b.n == 0 {
		throw_range(vm, "Division by zero")
		return nil, false
	}
	negative := want_rem ? big_is_neg(a) : a.aux != b.aux
	if a.n <= 1 && b.n == 1 {
		x, y := a.n == 0 ? 0 : big_limbs(a)[0], big_limbs(b)[0]
		return big_small(vm, want_rem ? x % y : x / y, negative), true
	}
	if big_cmp_mag(a, b) < 0 { return want_rem ? a : big_small(vm, 0, false), true }
	na, nb := int(a.n), int(b.n)
	q, r: ^BigInt
	q = big_alloc(vm, na - nb + 1, negative)
	if want_rem { r = big_alloc(vm, nb, negative) }
	limbs_divrem(big_limbs(q), want_rem ? big_limbs(r) : nil, big_limbs(a), na, big_limbs(b), nb)
	if na >= KARATSUBA_LIMBS && !limbs_sound(vm) { return nil, false }
	return big_trim(want_rem ? r : q), true
}

big_exp :: proc "contextless" (vm: ^VM, a, e: ^BigInt) -> (result: ^BigInt, ok: bool) {
	if big_is_neg(e) {
		throw_range(vm, "Exponent must be non-negative")
		return nil, false
	}
	if e.n == 0 { return big_small(vm, 1, false), true }
	if a.n == 0 { return a, true }
	low := big_limbs(e)[0]
	negative := big_is_neg(a) && low & 1 == 1
	bits := limbs_bit_length(big_limbs(a), int(a.n))
	if bits == 1 { return big_small(vm, 1, negative), true }
	if e.n > 1 || low > u64(vm.heap.big_bits) { return big_too_large(vm) }
	if limbs_trim(big_limbs(a), int(a.n) - 1) == 0 && big_limbs(a)[a.n - 1] == 1 << uint((bits - 1) & 63) {
		r := big_shift_left(vm, big_small(vm, 1, false), (bits - 1) * int(low)) or_return
		r.aux = u8(negative)
		return r, true
	}
	if (bits - 1) * int(low) >= vm.heap.big_bits { return big_too_large(vm) }
	r := a
	for i := 62 - int(intrinsics.count_leading_zeros(low)); i >= 0; i -= 1 {
		r = big_mul(vm, r, r) or_return
		if low >> uint(i) & 1 == 1 { r = big_mul(vm, r, a) or_return }
	}
	return r, true
}

big_shift_left :: proc "contextless" (vm: ^VM, a: ^BigInt, count: int) -> (^BigInt, bool) {
	if a.n == 0 { return a, true }
	n, limb, off := int(a.n), count / 64, uint(count % 64)
	if limbs_bit_length(big_limbs(a), n) + count > vm.heap.big_bits || !big_room(vm, n + limb + 1) { return big_too_large(vm) }
	r := big_alloc(vm, n + limb + 1, big_is_neg(a))
	p := big_limbs(r)
	limbs_zero(p, limb)
	p[limb + n] = limbs_shl(p[limb:], big_limbs(a), n, off)
	return big_trim(r), true
}

big_shift_right :: proc "contextless" (vm: ^VM, a: ^BigInt, count: int) -> ^BigInt {
	n, limb, off := int(a.n), count / 64, uint(count % 64)
	negative := big_is_neg(a)
	if limb >= n { return big_small(vm, u64(negative), negative) }
	x := big_limbs(a)
	round := negative && (limbs_trim(x, limb) != 0 || x[limb] & (1 << off - 1) != 0)
	r := big_alloc(vm, n - limb + 1, negative)
	p := big_limbs(r)
	limbs_shr(p, x[limb:], n - limb, off)
	p[n - limb] = round ? limbs_add_1(p, p, n - limb, 1) : 0
	return big_trim(r)
}

big_shift :: proc "contextless" (vm: ^VM, a, b: ^BigInt, left: bool) -> (^BigInt, bool) {
	if a.n == 0 || b.n == 0 { return a, true }
	left := left != big_is_neg(b)
	huge := b.n > 1 || big_limbs(b)[0] > BIG_MAX_BITS
	if left {
		if huge { return big_too_large(vm) }
		return big_shift_left(vm, a, int(big_limbs(b)[0]))
	}
	return big_shift_right(vm, a, huge ? int(a.n) * 64 : int(big_limbs(b)[0])), true
}

bit_op :: #force_inline proc "contextless" (op: Big_Op, x, y: u64) -> u64 {
	#partial switch op {
	case .And: return x & y
	case .Or:  return x | y
	}
	return x ~ y
}

@(private = "file")
big_bitwise_positive :: proc "contextless" (vm: ^VM, op: Big_Op, a, b: ^BigInt) -> ^BigInt {
	V :: #simd[4]u64
	x, y := a, b
	if x.n < y.n { x, y = y, x }
	n, m := int(x.n), int(y.n)
	if m == 0 { return op == .And ? y : x }
	r := big_alloc(vm, op == .And ? m : n, false)
	p, u, v := big_limbs(r), big_limbs(x), big_limbs(y)
	i := 0
	for ; i + 4 <= m; i += 4 {
		s, t := load(V, u[i:]), load(V, v[i:])
		#partial switch op {
		case .And: store(p[i:], simd.bit_and(s, t))
		case .Or:  store(p[i:], simd.bit_or(s, t))
		case:      store(p[i:], simd.bit_xor(s, t))
		}
	}
	for ; i < m; i += 1 { p[i] = bit_op(op, u[i], v[i]) }
	if op != .And { limbs_copy(p[m:], u[m:], n - m) }
	return big_trim(r)
}

big_bitwise :: proc "contextless" (vm: ^VM, op: Big_Op, a, b: ^BigInt) -> ^BigInt {
	a_neg, b_neg := big_is_neg(a), big_is_neg(b)
	na, nb := int(a.n), int(b.n)
	x, y := big_limbs(a), big_limbs(b)
	negative := bit_op(op, u64(a_neg), u64(b_neg)) != 0
	if !a_neg && !b_neg { return big_bitwise_positive(vm, op, a, b) }
	n := max(na, nb)
	if op == .And && !(a_neg && b_neg) {
		if a_neg { n = nb } else if b_neg { n = na } else { n = min(na, nb) }
	}
	r := big_alloc(vm, n + 1, negative)
	p := big_limbs(r)
	x_flip, y_flip, r_flip := -u64(a_neg), -u64(b_neg), -u64(negative)
	x_carry, y_carry, r_carry := u64(a_neg), u64(b_neg), u64(negative)
	for i in 0 ..< n {
		u, v := (i < na ? x[i] : 0) ~ x_flip, (i < nb ? y[i] : 0) ~ y_flip
		u += x_carry
		v += y_carry
		x_carry &= u64(u == 0)
		y_carry &= u64(v == 0)
		w := (bit_op(op, u, v) ~ r_flip) + r_carry
		r_carry &= u64(w == 0)
		p[i] = w
	}
	p[n] = r_carry
	return big_trim(r)
}

big_binary :: proc "contextless" (vm: ^VM, op: Big_Op, a, b: ^BigInt) -> (^BigInt, bool) {
	if op != .Exp && !big_room(vm, int(a.n) + int(b.n)) { return big_too_large(vm) }
	switch op {
	case .Add: return big_check(vm, big_add(vm, a, b, false))
	case .Sub: return big_check(vm, big_add(vm, a, b, true))
	case .Mul: return big_mul(vm, a, b)
	case .Div: return big_div_mod(vm, a, b, false)
	case .Mod: return big_div_mod(vm, a, b, true)
	case .Exp: return big_exp(vm, a, b)
	case .And, .Or, .Xor: return big_bitwise(vm, op, a, b), true
	case .Shl: return big_shift(vm, a, b, true)
	case .Shr: return big_shift(vm, a, b, false)
	}
	return nil, false
}

big_wrap :: proc "contextless" (vm: ^VM, a: ^BigInt, bits: int, signed: bool) -> (^BigInt, bool) {
	if bits == 0 || a.n == 0 { return a.n == 0 ? a : big_small(vm, 0, false), true }
	if bits <= 64 {
		x := big_to_u64(a)
		if signed {
			i := i64(x << uint(64 - bits)) >> uint(64 - bits)
			return big_from_i64(vm, i), true
		}
		return big_small(vm, bits == 64 ? x : x & (1 << uint(bits) - 1), false), true
	}
	length := limbs_bit_length(big_limbs(a), int(a.n))
	if length < bits && (signed || !big_is_neg(a)) { return a, true }
	if bits > vm.heap.big_bits {
		if signed || !big_is_neg(a) { return a, true }
		return big_too_large(vm)
	}
	n := (bits + 63) / 64
	na := int(a.n)
	if !big_room(vm, n) { return big_too_large(vm) }
	r := big_alloc(vm, n, false)
	p, x := big_limbs(r), big_limbs(a)
	flip, carry := -u64(big_is_neg(a)), u64(big_is_neg(a))
	for i in 0 ..< n {
		p[i] = ((i < na ? x[i] : 0) ~ flip) + carry
		carry &= u64(p[i] == 0)
	}
	spare := uint(n * 64 - bits)
	mask := max(u64) >> spare
	p[n - 1] &= mask
	if signed && p[n - 1] >> (63 - spare) & 1 == 1 {
		carry = 1
		for i in 0 ..< n {
			p[i] = ~p[i] + carry
			carry &= u64(p[i] == 0)
		}
		p[n - 1] &= mask
		r.aux = 1
	}
	return big_trim(r), true
}

big_parse :: proc "contextless" (vm: ^VM, s: string, radix := 0) -> (^BigInt, bool) {
	s, radix, negative := s, radix, false
	if radix == 0 {
		radix = 10
		if len(s) > 2 && s[0] == '0' {
			switch s[1] {
			case 'x', 'X': radix = 16
			case 'o', 'O': radix = 8
			case 'b', 'B': radix = 2
			}
		}
		if radix != 10 { s = s[2:] }
	}
	if radix == 10 && len(s) > 1 && (s[0] == '-' || s[0] == '+') {
		negative = s[0] == '-'
		s = s[1:]
	}
	for len(s) > 0 && s[0] == '0' { s = s[1:] }
	for i in 0 ..< len(s) {
		if unit_digit(u16(s[i])) >= radix { return nil, false }
	}
	if len(s) <= 12 {
		x: u64
		for i in 0 ..< len(s) { x = x * u64(radix) + u64(unit_digit(u16(s[i]))) }
		return big_small(vm, x, negative), true
	}
	if len(s) > BIG_MAX_BITS { return nil, false }
	size := limbs_from_digits_size(len(s), radix)
	if !big_room(vm, size) { return big_too_large(vm) }
	b := big_alloc(vm, size, negative)
	b.n = u32(limbs_from_digits(s, radix, big_limbs(b)))
	return big_trim(b), limbs_sound(vm)
}

@(private = "file")
hex_text :: #force_inline proc "contextless" (x: u32) -> u64 {
	d := u64(x)
	d = (d | d << 16) & 0x0000_ffff_0000_ffff
	d = (d | d << 8) & 0x00ff_00ff_00ff_00ff
	d = (d | d << 4) & 0x0f0f_0f0f_0f0f_0f0f
	letters := (d + 0x0606_0606_0606_0606) >> 4 & 0x0101_0101_0101_0101
	return intrinsics.byte_swap(d + 0x3030_3030_3030_3030 + letters * ('a' - '0' - 10))
}

@(private = "file")
big_to_hex :: proc "contextless" (vm: ^VM, a: ^BigInt) -> ^String {
	x, n, sign := big_limbs(a), int(a.n), int(a.aux)
	at := (limbs_bit_length(x, n) + 3) / 4 + sign
	if at == 1 { return vm.atoms.chars[DIGITS[x[0]]] }
	s, out := str_new_latin1(vm, at)
	if sign != 0 { out[0] = '-' }
	for limb in x[:n - 1] {
		at -= 16
		store(out[at:], [2]u64{hex_text(u32(limb >> 32)), hex_text(u32(limb))})
	}
	for top := x[n - 1]; top != 0; top >>= 4 {
		at -= 1
		out[at] = DIGITS[top & 15]
	}
	return s
}

big_to_str :: proc "contextless" (vm: ^VM, a: ^BigInt, radix := 10) -> ^String {
	n, sign := int(a.n), int(a.aux)
	if radix == 16 && n > 0 { return big_to_hex(vm, a) }
	if n <= 1 {
		buf: [65]u8 = ---
		at := u64_digits(raw_data(buf[:]), len(buf), n == 0 ? 0 : big_limbs(a)[0], u64(radix))
		if n == 0 {
			at -= 1
			buf[at] = '0'
		}
		if sign != 0 {
			at -= 1
			buf[at] = '-'
		}
		return str_from_latin1(vm, buf[at:])
	}
	width := limbs_digits_bound(big_limbs(a), n, radix)
	text := ([^]u8)(limb_scratch_or_short(width / 8 + 1))
	defer limb_release(([^]u64)(text))
	if text != nil { limbs_to_digits(big_limbs(a), n, radix, text, width) }
	if limbs_short {
		limbs_short = false
		memory_refuse(vm)
		return str_empty(vm)
	}
	skip := 0
	for text[skip] == '0' { skip += 1 }
	s, out := str_new_latin1(vm, width - skip + sign)
	if sign != 0 { out[0] = '-' }
	intrinsics.mem_copy(out[sign:], text[skip:], width - skip)
	return s
}

big_to_text :: proc "contextless" (vm: ^VM, a: ^BigInt, radix := 10) -> (s: ^String, ok: bool) {
	if a.n > 64 { str_fits(vm, limbs_digits_bound(big_limbs(a), int(a.n), radix) + 1) or_return }
	s = big_to_str(vm, a, radix)
	if s.len != 0 { return s, true }
	throw_stack_overflow(vm)
	return nil, false
}

to_bigint :: proc "contextless" (vm: ^VM, v: Value) -> (result: ^BigInt, ok: bool) {
	if is_bigint(v) { return as_bigint(v), true }
	p := v
	if is_object(v) {
		p = to_primitive(vm, v, .Number) or_return
		if is_bigint(p) { return as_bigint(p), true }
	}
	if is_bool(p) { return big_small(vm, u64(p == TRUE), false), true }
	if is_string(p) {
		b, ok := str_to_big(vm, as_string(p))
		if !ok && vm.exception == EMPTY { throw_syntax(vm, "Cannot convert %s to a BigInt", p) }
		return b, ok
	}
	if is_symbol(p) { throw_type(vm, "Cannot convert a Symbol value to a BigInt") } else { throw_type(vm, "Cannot convert %s to a BigInt", p) }
	return nil, false
}
