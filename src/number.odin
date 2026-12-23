package day

import "base:intrinsics"
import "core:simd"

F64_NAN :: f64(0h7ff8_0000_0000_0000)
F64_INF :: f64(0h7ff0_0000_0000_0000)

@(rodata, private = "file") PAIRS := "00010203040506070809101112131415161718192021222324252627282930313233343536373839404142434445464748495051525354555657585960616263646566676869707172737475767778798081828384858687888990919293949596979899"
@(rodata, private = "file") POW10_U64 := [20]u64{
	1, 10, 100, 1000, 10000, 100000, 1000000, 10000000, 100000000, 1000000000, 10000000000, 100000000000, 1000000000000,
	10000000000000, 100000000000000, 1000000000000000, 10000000000000000, 100000000000000000, 1000000000000000000, 10000000000000000000,
}
@(rodata, private = "file") POW10_F64 := [23]f64{
	1e0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18, 1e19, 1e20, 1e21, 1e22,
}

@(private = "file") put_pair :: #force_inline proc "contextless" (p: [^]u8, v: u32) {
	store(p, load(u16, raw_data(PAIRS)[v * 2:]))
}

decimal_len :: #force_inline proc "contextless" (v: u64) -> int {
	t := (64 - int(intrinsics.count_leading_zeros(v | 1))) * 1233 >> 12
	return t + 1 - int(v < POW10_U64[t] && t > 0)
}

put_digits :: #force_inline proc "contextless" (p: [^]u8, v: u64, n: int) {
	v, i := v, n
	for v >= 100000000 {
		q := v / 100000000
		r := u32(v - q * 100000000)
		v = q
		hi, lo := r / 10000, r % 10000
		i -= 8
		put_pair(p[i:], hi / 100)
		put_pair(p[i + 2:], hi % 100)
		put_pair(p[i + 4:], lo / 100)
		put_pair(p[i + 6:], lo % 100)
	}
	w := u32(v)
	for w >= 100 {
		q := w / 100
		i -= 2
		put_pair(p[i:], w - q * 100)
		w = q
	}
	if w >= 10 { put_pair(p[i - 2:], w) } else if i > 0 { p[i - 1] = '0' + u8(w) }
}

u64_write :: #force_inline proc "contextless" (p: [^]u8, v: u64) -> int {
	n := decimal_len(v)
	put_digits(p, v, n)
	return n
}

i32_len :: #force_inline proc "contextless" (i: i32) -> int {
	return decimal_len(u64(abs(i64(i)))) + int(i < 0)
}

i32_write :: #force_inline proc "contextless" (p: [^]u8, i: i32) -> int {
	if i >= 0 { return u64_write(p, u64(i)) }
	p[0] = '-'
	return 1 + u64_write(p[1:], u64(-i64(i)))
}

shortest_decimal :: proc "contextless" (f: f64) -> (digits: u64, exp10: int) {
	b := transmute(u64)f
	frac := b & (1 << 52 - 1)
	be := int(b >> 52 & 0x7ff)
	c, q := frac, -1074
	if be != 0 {
		c, q = frac | 1 << 52, be - 1075
		if q <= 0 && q > -53 {
			if c & (1 << uint(-q) - 1) == 0 { return c >> uint(-q), 0 }
			low := intrinsics.count_trailing_zeros(c)
			places := -q - int(low)
			if places < 16 {
				exact := u128(c >> low) * u128(POW10_U64[places] >> uint(places))
				if exact < 1e15 { return u64(exact), -places }
			}
		}
	}
	odd := c & 1
	closer := u64(frac == 0 && be > 1)
	k := (q * 1262611 - (closer != 0 ? 524031 : 0)) >> 22
	h := uint(q + (-k * 1741647) >> 19 + 1)
	g := POW10[-k - POW10_MIN]
	if -k < 0 || -k > 55 {
		g[1] += 1
		if g[1] == 0 { g[0] += 1 }
	}
	round_to_odd :: #force_inline proc "contextless" (g: [2]u64, cp: u64) -> u64 {
		x := u128(g[1]) * u128(cp)
		y := u128(g[0]) * u128(cp) + (x >> 64)
		return u64(y >> 64) | u64(u64(y) > 1)
	}
	lower := round_to_odd(g, (4 * c - 2 + closer) << h) + odd
	vb := round_to_odd(g, (4 * c) << h)
	upper := round_to_odd(g, (4 * c + 2) << h) - odd
	s := vb / 4
	if s >= 10 {
		sp := s / 10
		up, wp := lower <= 40 * sp, 40 * sp + 40 <= upper
		if up != wp { return sp + u64(wp), k + 1 }
	}
	u, w := lower <= 4 * s, 4 * s + 4 <= upper
	if u != w { return s + u64(w), k }
	mid := 4 * s + 2
	return s + u64(vb > mid || (vb == mid && s & 1 != 0)), k
}

F64_CHARS :: 40

f64_write :: proc "contextless" (out: [^]u8, f: f64) -> int {
	word :: #force_inline proc "contextless" (p: [^]u8, s: string) -> int { copy_bytes(p, raw_data(s), len(s)); return len(s) }
	if f == 0 { out[0] = '0'; return 1 }
	if f != f { return word(out, "NaN") }
	p := out
	if f < 0 { p[0] = '-'; p = p[1:] }
	sign := int(f < 0)
	if abs(f) == F64_INF { return sign + word(p, "Infinity") }
	d, e := shortest_decimal(abs(f))
	if e < 0 {
		for {
			q := d / 10
			if q * 10 != d { break }
			d = q
			e += 1
		}
	}
	n := decimal_len(d)
	point := n + e
	switch {
	case e >= 0 && point <= 21:
		put_digits(p, d, n)
		for i in n ..< point { p[i] = '0' }
		return sign + point
	case point > 0 && point <= 21:
		unit := POW10_U64[-e]
		whole := d / unit
		store(p[point + 1:], simd.u8x16('0'))
		put_digits(p, whole, point)
		put_digits(p[point + 1:], d - whole * unit, -e)
		p[point] = '.'
		return sign + n + 1
	case point > -6 && point <= 0:
		store(p, load(u64, raw_data(string("0.000000"))))
		put_digits(p[2 - point:], d, n)
		return sign + 2 - point + n
	}
	for d % 10 == 0 { d /= 10; n -= 1 }
	put_digits(p[1:], d, n)
	p[0] = p[1]
	i := 1
	if n > 1 { p[1] = '.'; i = n + 1 }
	x := point - 1
	p[i] = 'e'
	p[i + 1] = x < 0 ? '-' : '+'
	return sign + i + 2 + u64_write(p[i + 2:], u64(abs(x)))
}

int_to_str :: proc "contextless" (vm: ^VM, i: i32) -> ^String {
	if u32(i) < 256 {
		if s := vm.atoms.small[i]; s != nil { return s }
	}
	s, dst := str_new_latin1(vm, i32_len(i))
	i32_write(dst, i)
	if i >= 0 { s.idx = u32(i) }
	if u32(i) < 256 { vm.atoms.small[i] = s }
	return s
}

num_to_str :: proc "contextless" (vm: ^VM, f: f64, radix := 10) -> ^String {
	i := fast_f64_to_i32(f)
	if f64(i) == f && (radix == 10 || (i >= 0 && int(i) < radix)) {
		if radix == 10 { return int_to_str(vm, i) }
		return str_char(vm, u16(DIGITS[i]))
	}
	if radix != 10 { return num_to_radix(vm, f, radix) }
	key := transmute(u64)f
	e := &vm.atoms.numbers[(key ~ key >> 32 ~ key >> 48) & 255]
	if e.bits == key && e.str != nil { return e.str }
	buf: [F64_CHARS]u8 = ---
	n := f64_write(raw_data(&buf), f)
	s := str_from_latin1(vm, buf[:n])
	if f > 0 && f < f64(NO_INDEX) && f64(u32(f)) == f { s.idx = u32(f) }
	vm.atoms.numbers[(key ~ key >> 32 ~ key >> 48) & 255] = {key, s}
	return s
}

@(rodata) DIGITS := "0123456789abcdefghijklmnopqrstuvwxyz"

@(private = "file") num_to_radix :: proc "contextless" (vm: ^VM, f: f64, radix: int) -> ^String {
	if f != f || abs(f) == F64_INF || f == 0 { return num_to_str(vm, f) }
	v := abs(f)
	r := f64(radix)
	whole := f64_floor(v)
	if whole == v && v < f64(1 << 53) {
		x, step := u64(v), u64(radix)
		n := 1
		for limit := step; x >= limit; limit *= step { n += 1 }
		n += int(f < 0)
		s, p := str_new_latin1(vm, n)
		if f < 0 { p[0] = '-' }
		if radix & (radix - 1) == 0 {
			shift := uint(intrinsics.count_trailing_zeros(step))
			for x != 0 {
				n -= 1
				p[n] = DIGITS[x & (step - 1)]
				x >>= shift
			}
			return s
		}
		for x != 0 {
			q := x / step
			n -= 1
			p[n] = DIGITS[x - q * step]
			x = q
		}
		return s
	}
	buf: [2200]u8 = ---
	POINT :: 1100
	frac := v - whole
	delta := max(0.5 * (transmute(f64)(transmute(u64)v + 1) - v), transmute(f64)u64(1))
	end := POINT
	if radix == 2 && frac >= f64(1.0 / 2048) {
		buf[end] = '.'
		end += 1
		for bits := u64(frac * (1 << 64)); bits != 0; bits <<= 1 {
			buf[end] = u8(bits >> 63)
			end += 1
		}
	} else if frac >= delta {
		buf[end] = '.'
		end += 1
		for {
			frac *= r
			delta *= r
			d := int(frac)
			buf[end] = u8(d)
			end += 1
			frac -= f64(d)
			if frac + delta > 1 && (frac > 0.5 || (frac == 0.5 && d & 1 != 0)) {
				for {
					end -= 1
					if end == POINT { whole += 1; break }
					c := int(buf[end])
					if c + 1 < radix { buf[end] = u8(c + 1); end += 1; break }
				}
				break
			}
			if frac < delta { break }
		}
	}
	start := POINT
	if whole >= f64(1 << 53) {
		b := transmute(u64)whole
		big: Big = ---
		big.n = 1
		big.d[0] = b & (1 << 52 - 1) | 1 << 52
		big_shl(&big, int(b >> 52) - 1075)
		for big.n > 0 {
			start -= 1
			buf[start] = u8(big_div_small(&big, u64(radix)))
		}
	} else {
		w := u64(whole)
		for {
			q := w / u64(radix)
			start -= 1
			buf[start] = u8(w - q * u64(radix))
			w = q
			if q == 0 { break }
		}
	}
	if f < 0 { start -= 1; buf[start] = '-' }
	s, p := str_new_latin1(vm, end - start)
	for c, i in buf[start:end] { p[i] = c < 36 ? DIGITS[c] : c }
	return s
}

f64_floor :: #force_inline proc "contextless" (v: f64) -> f64 {
	if abs(v) >= f64(1 << 52) { return v }
	t := f64(i64(v))
	return t > v ? t - 1 : t
}

decimal_to_f64 :: proc "contextless" (w: u64, q: int) -> f64 {
	if w <= 1 << 53 && q >= -22 && q <= 22 {
		return q < 0 ? f64(w) / POW10_F64[-q] : f64(w) * POW10_F64[q]
	}
	return eisel_lemire(w, q)
}

@(private = "file") eisel_lemire :: proc "contextless" (w: u64, q: int) -> f64 {
	if w == 0 || q < POW10_MIN { return 0 }
	if q > 308 { return F64_INF }
	lz := uint(intrinsics.count_leading_zeros(w))
	m := w << lz
	g := POW10[q - POW10_MIN]
	if q < 0 {
		g[1] += 1
		if g[1] == 0 { g[0] += 1 }
	}
	first := u128(m) * u128(g[0])
	if u64(first >> 64) & 0x1ff == 0x1ff { first += u128(m) * u128(g[1]) >> 64 }
	lo, hi := u64(first), u64(first >> 64)
	upper := uint(hi >> 63)
	mant := hi >> (upper + 9)
	e := (q * 217706) >> 16 + 63 + int(upper) - int(lz) + 1023
	if e <= 0 {
		if -e + 1 >= 64 { return 0 }
		mant >>= uint(-e + 1)
		mant = (mant + mant & 1) >> 1
		return transmute(f64)mant
	}
	if lo <= 1 && q >= -4 && q <= 23 && mant & 3 == 1 && mant << (upper + 9) == hi { mant &~= 1 }
	mant = (mant + mant & 1) >> 1
	if mant >= 2 << 52 { mant = 1 << 52; e += 1 }
	if e >= 0x7ff { return F64_INF }
	return transmute(f64)(mant & (1 << 52 - 1) | u64(e) << 52)
}

@(private = "file") LIMBS :: 72
@(private = "file") Big :: struct { n: int, d: [LIMBS]u64 }

@(private = "file") big_mul_add :: proc "contextless" (b: ^Big, m, a: u64) {
	carry := u128(a)
	for i in 0 ..< b.n {
		carry += u128(b.d[i]) * u128(m)
		b.d[i] = u64(carry)
		carry >>= 64
	}
	if carry != 0 { b.d[b.n] = u64(carry); b.n += 1 }
}

@(private = "file") big_mul_pow5 :: proc "contextless" (b: ^Big, n: int) {
	n := n
	for ; n >= 27; n -= 27 { big_mul_add(b, 7450580596923828125, 0) }
	p := u64(1)
	for _ in 0 ..< n { p *= 5 }
	big_mul_add(b, p, 0)
}

@(private = "file") big_div_small :: proc "contextless" (b: ^Big, d: u64) -> u64 {
	r := u64(0)
	for i := b.n - 1; i >= 0; i -= 1 {
		t := u128(r) << 64 | u128(b.d[i])
		q := u64(t / u128(d))
		r = u64(t) - q * d
		b.d[i] = q
	}
	for b.n > 0 && b.d[b.n - 1] == 0 { b.n -= 1 }
	return r
}

@(private = "file") big_shl :: proc "contextless" (b: ^Big, n: int) {
	words, sh := n / 64, uint(n % 64)
	b.d[b.n] = 0
	for i := b.n; i >= 0; i -= 1 {
		v := b.d[i] << sh
		if sh != 0 && i > 0 { v |= b.d[i - 1] >> (64 - sh) }
		b.d[i + words] = v
	}
	for i in 0 ..< words { b.d[i] = 0 }
	b.n += words + 1
	for b.n > 0 && b.d[b.n - 1] == 0 { b.n -= 1 }
}

@(private = "file") MAX_DIGITS :: 770

@(private = "file") decimal_slow :: proc "contextless" (digits: string, exp10: int, low: f64) -> f64 {
	if low == F64_INF { return low }
	value, half: Big = ---, ---
	value.n, half.n = 0, 0
	taken := 0
	sticky := false
	chunk, chunk_n := u64(0), 0
	e := exp10
	for i in 0 ..< len(digits) {
		c := digits[i]
		if c == '.' { continue }
		if taken < MAX_DIGITS {
			if taken == 0 && c == '0' { continue }
			chunk = chunk * 10 + u64(c - '0')
			chunk_n += 1
			taken += 1
			if chunk_n == 19 { big_mul_add(&value, POW10_U64[19], chunk); chunk, chunk_n = 0, 0 }
		} else {
			sticky |= c != '0'
			e += 1
		}
	}
	if chunk_n > 0 { big_mul_add(&value, POW10_U64[chunk_n], chunk) }
	if sticky { big_mul_add(&value, 10, 1); e -= 1 }
	b := transmute(u64)low
	m, x := b & (1 << 52 - 1), int(b >> 52)
	if x == 0 { x = 1 } else { m |= 1 << 52 }
	half.n = 1
	half.d[0] = 2 * m + 1
	x -= 1076
	if e >= 0 { big_mul_pow5(&value, e) } else { big_mul_pow5(&half, -e) }
	shift := e - x
	if shift >= 0 { big_shl(&value, shift) } else { big_shl(&half, -shift) }
	order := value.n - half.n
	for i := value.n - 1; order == 0 && i >= 0; i -= 1 {
		if value.d[i] != half.d[i] { order = value.d[i] > half.d[i] ? 1 : -1 }
	}
	if order > 0 || (order == 0 && b & 1 != 0) { b += 1 }
	return transmute(f64)b
}

@(private = "file") eight_digits :: #force_inline proc "contextless" (v: u64) -> bool {
	return (v & 0xf0f0f0f0f0f0f0f0) | ((v + 0x0606060606060606) & 0xf0f0f0f0f0f0f0f0) >> 4 == 0x3333333333333333
}

@(private = "file") eight_value :: #force_inline proc "contextless" (v: u64) -> u64 {
	v := (v & 0x0f0f0f0f0f0f0f0f) * 2561 >> 8
	v = (v & 0x00ff00ff00ff00ff) * 6553601 >> 16
	return (v & 0x0000ffff0000ffff) * 42949672960001 >> 32
}

@(private = "file") take_digits :: #force_inline proc "contextless" (p: [^]u8, i, n: int, w: u64) -> (int, u64) {
	i, w := i, w
	for i + 8 <= n {
		v := load(u64, p[i:])
		if !eight_digits(v) { break }
		w = w * 100000000 + eight_value(v)
		i += 8
	}
	for i < n && p[i] - '0' <= 9 { w = w * 10 + u64(p[i] - '0'); i += 1 }
	return i, w
}

parse_f64 :: proc "contextless" (s: string) -> (v: f64, consumed: int) {
	p, n := raw_data(s), len(s)
	i := 0
	neg := false
	if n > 0 && (p[0] == '-' || p[0] == '+') { neg = p[0] == '-'; i = 1 }
	start := i
	w: u64
	i, w = take_digits(p, i, n, 0)
	count := i - start
	exp := 0
	if i < n && p[i] == '.' {
		dot := i
		i, w = take_digits(p, i + 1, n, w)
		exp = dot + 1 - i
		count -= exp
		if count == 0 { return 0, 0 }
	} else if count == 0 {
		if n - i >= 8 && s[i:i + 8] == "Infinity" { return neg ? -F64_INF : F64_INF, i + 8 }
		return 0, 0
	}
	end := i
	if i < n && p[i] | 0x20 == 'e' {
		j := i + 1
		eneg := false
		if j < n && (p[j] == '-' || p[j] == '+') { eneg = p[j] == '-'; j += 1 }
		if j < n && p[j] - '0' <= 9 {
			x := 0
			for ; j < n && p[j] - '0' <= 9; j += 1 { if x < 100000000 { x = x * 10 + int(p[j] - '0') } }
			exp += eneg ? -x : x
			i = j
		}
	}
	if count <= 19 {
		v = decimal_to_f64(w, exp)
	} else {
		v = parse_long(s[start:end], exp)
	}
	return neg ? -v : v, i
}

@(private = "file") parse_long :: proc "contextless" (digits: string, exp: int) -> f64 {
	w := u64(0)
	taken, dropped := 0, 0
	inexact := false
	for i in 0 ..< len(digits) {
		c := digits[i]
		if c == '.' || (taken == 0 && c == '0') { continue }
		if taken < 19 {
			w = w * 10 + u64(c - '0')
			taken += 1
		} else {
			dropped += 1
			inexact |= c != '0'
		}
	}
	low := decimal_to_f64(w, exp + dropped)
	if !inexact || low == decimal_to_f64(w + 1, exp + dropped) { return low }
	return decimal_slow(digits, exp, low)
}

parse_radix_digits :: proc "contextless" (v: Str_View, start, radix: int) -> (value: f64, end: int) {
	i := start
	w: u64
	limit := (max(u64) - u64(radix)) / u64(radix)
	for ; i < v.len && w <= limit; i += 1 {
		d := unit_digit(view_at(v, i))
		if d >= radix { return f64(w), i }
		w = w * u64(radix) + u64(d)
	}
	if i == v.len { return f64(w), i }
	end = i
	for end < v.len && unit_digit(view_at(v, end)) < radix { end += 1 }
	if end == i { return f64(w), i }
	if radix & (radix - 1) == 0 { return parse_pow2_digits(v, start, end, radix), end }
	value = f64(w)
	for k in i ..< end { value = value * f64(radix) + f64(unit_digit(view_at(v, k))) }
	return
}

@(private = "file") parse_pow2_digits :: proc "contextless" (v: Str_View, start, end, radix: int) -> f64 {
	shift := uint(intrinsics.count_trailing_zeros(radix))
	i := start
	for i < end && view_at(v, i) == '0' { i += 1 }
	w := u64(0)
	for ; i < end && w >> (64 - shift) == 0; i += 1 { w = w << shift | u64(unit_digit(view_at(v, i))) }
	sticky := false
	extra := (end - i) * int(shift)
	for ; i < end; i += 1 { sticky |= view_at(v, i) != '0' }
	lz := uint(intrinsics.count_leading_zeros(w))
	w <<= lz
	e := extra - int(lz)
	m := w >> 11
	rest := w & 0x7ff
	if rest > 0x400 || (rest == 0x400 && (sticky || m & 1 != 0)) { m += 1 }
	if e + 11 > 1024 { return F64_INF }
	return f64(m) * transmute(f64)(u64(min(e + 11, 971) + 1023) << 52) * (e + 11 > 971 ? F64_INF : 1)
}

unit_digit :: #force_inline proc "contextless" (c: u16) -> int {
	if c - '0' <= 9 { return int(c - '0') }
	l := c | 0x20
	if c < 0x80 && l >= 'a' && l <= 'z' { return int(l - 'a') + 10 }
	return 99
}

str_to_num :: proc "contextless" (vm: ^VM, s: ^String) -> f64 {
	if s.idx != NO_INDEX { return f64(s.idx) }
	v := str_view(vm, s)
	if v.len == 0 { return 0 }
	if v.l1 != nil && v.l1[0] - '0' > 9 || v.l1 == nil || v.l1[v.len - 1] <= ' ' || v.l1[v.len - 1] >= 0x80 {
		v = view_trim(v, true, true)
		if v.len == 0 { return 0 }
	}
	if v.len > 2 && view_at(v, 0) == '0' {
		radix := 0
		switch view_at(v, 1) | 0x20 {
		case 'x': radix = 16
		case 'o': radix = 8
		case 'b': radix = 2
		}
		if radix != 0 {
			f, end := parse_radix_digits(v, 2, radix)
			return end == v.len ? f : F64_NAN
		}
	}
	if v.l1 == nil {
		if !units_are_latin1(v.u16s, v.len) { return F64_NAN }
		v = str_view(vm, str_from_view(vm, v))
	}
	f, n := parse_f64(string(v.l1[:v.len]))
	return n == v.len ? f : F64_NAN
}
