package day

import "base:intrinsics"
import "base:runtime"

KARATSUBA_LIMBS     :: 32
KARATSUBA_SQR_LIMBS :: 64
RECURSIVE_DIV_LIMBS :: 40
RADIX_SPLIT_LIMBS   :: 20

LIMBS_POLL :: 512
when EMBED {
	@(thread_local) running_vm: ^VM
	limbs_stopped :: proc "contextless" () -> bool { return running_vm != nil && interrupt_cut(running_vm) }
} else {
	limbs_stopped :: #force_inline proc "contextless" () -> bool { return false }
}

@(thread_local) limbs_short: bool

limb_scratch :: #force_inline proc "contextless" (n: int) -> [^]u64 {
	return ([^]u64)(runtime.heap_alloc(max(n, 1) * 8, false))
}
limb_scratch_or_short :: #force_no_inline proc "contextless" (n: int) -> [^]u64 {
	p := limb_scratch(n)
	if p == nil { limbs_short = true }
	return p
}
limbs_sound :: #force_no_inline proc "contextless" (vm: ^VM) -> bool {
	if !limbs_short { return true }
	limbs_short = false
	memory_throw(vm)
	return false
}
limb_release :: #force_inline proc "contextless" (p: [^]u64) { runtime.heap_free(p) }

limbs_copy :: #force_inline proc "contextless" (r, a: [^]u64, n: int) { intrinsics.mem_copy(r, a, n * 8) }
limbs_zero :: #force_inline proc "contextless" (r: [^]u64, n: int) { intrinsics.mem_zero(r, n * 8) }

limbs_trim :: #force_inline proc "contextless" (a: [^]u64, n: int) -> int {
	n := n
	for n > 0 && a[n - 1] == 0 { n -= 1 }
	return n
}

limbs_cmp :: proc "contextless" (a, b: [^]u64, n: int) -> int {
	for i := n - 1; i >= 0; i -= 1 {
		if a[i] != b[i] { return a[i] < b[i] ? -1 : 1 }
	}
	return 0
}

limbs_cmp_sized :: proc "contextless" (a: [^]u64, na: int, b: [^]u64, nb: int) -> int {
	if na != nb { return na < nb ? -1 : 1 }
	return limbs_cmp(a, b, na)
}

limb_adc :: #force_inline proc "contextless" (x, y, carry: u64) -> (u64, u64) {
	s, c1 := intrinsics.overflow_add(x, y)
	t, c2 := intrinsics.overflow_add(s, carry)
	return t, u64(c1 | c2)
}
limb_sbb :: #force_inline proc "contextless" (x, y, borrow: u64) -> (u64, u64) {
	s, c1 := intrinsics.overflow_sub(x, y)
	t, c2 := intrinsics.overflow_sub(s, borrow)
	return t, u64(c1 | c2)
}

limbs_add_n :: proc "contextless" (r, a, b: [^]u64, n: int) -> (carry: u64) {
	i := 0
	for ; i + 8 <= n; i += 8 {
		x, y := (^[8]u64)(a[i:])^, (^[8]u64)(b[i:])^
		#unroll for k in 0 ..< 8 { x[k], carry = limb_adc(x[k], y[k], carry) }
		(^[8]u64)(r[i:])^ = x
	}
	for ; i < n; i += 1 { r[i], carry = limb_adc(a[i], b[i], carry) }
	return
}

limbs_sub_n :: proc "contextless" (r, a, b: [^]u64, n: int) -> (borrow: u64) {
	i := 0
	for ; i + 8 <= n; i += 8 {
		x, y := (^[8]u64)(a[i:])^, (^[8]u64)(b[i:])^
		#unroll for k in 0 ..< 8 { x[k], borrow = limb_sbb(x[k], y[k], borrow) }
		(^[8]u64)(r[i:])^ = x
	}
	for ; i < n; i += 1 { r[i], borrow = limb_sbb(a[i], b[i], borrow) }
	return
}

limbs_add_1 :: proc "contextless" (r, a: [^]u64, n: int, x: u64) -> u64 {
	x := x
	for i in 0 ..< n {
		s, c := intrinsics.overflow_add(a[i], x)
		r[i] = s
		x = u64(c)
	}
	return x
}

limbs_sub_1 :: proc "contextless" (r, a: [^]u64, n: int, x: u64) -> u64 {
	x := x
	for i in 0 ..< n {
		s, c := intrinsics.overflow_sub(a[i], x)
		r[i] = s
		x = u64(c)
	}
	return x
}

limbs_add :: proc "contextless" (r, a: [^]u64, na: int, b: [^]u64, nb: int) -> u64 {
	c := limbs_add_n(r, a, b, nb)
	return limbs_add_1(r[nb:], a[nb:], na - nb, c)
}

limbs_sub :: proc "contextless" (r, a: [^]u64, na: int, b: [^]u64, nb: int) -> u64 {
	c := limbs_sub_n(r, a, b, nb)
	return limbs_sub_1(r[nb:], a[nb:], na - nb, c)
}

limbs_mul_1 :: proc "contextless" (r, a: [^]u64, n: int, m, carry: u64) -> u64 {
	carry := carry
	for i in 0 ..< n {
		t := u128(a[i]) * u128(m) + u128(carry)
		r[i] = u64(t)
		carry = u64(t >> 64)
	}
	return carry
}

limb_wide_mul :: #force_inline proc "contextless" (x, y: u64) -> (lo, hi: u64) {
	t := u128(x) * u128(y)
	return u64(t), u64(t >> 64)
}

limbs_mul_accumulate :: #force_inline proc "contextless" (r, a: [^]u64, n: int, m: u64, $flip: u64) -> (carry: u64) {
	i := 0
	for ; i + 4 <= n; i += 4 {
		l0, h0 := limb_wide_mul(a[i], m)
		l1, h1 := limb_wide_mul(a[i + 1], m)
		l2, h2 := limb_wide_mul(a[i + 2], m)
		l3, h3 := limb_wide_mul(a[i + 3], m)
		c: u64
		l1, c = limb_adc(l1, h0, 0)
		l2, c = limb_adc(l2, h1, c)
		l3, c = limb_adc(l3, h2, c)
		h3 += c
		l0, c = limb_adc(l0, r[i] ~ flip, 0)
		l1, c = limb_adc(l1, r[i + 1] ~ flip, c)
		l2, c = limb_adc(l2, r[i + 2] ~ flip, c)
		l3, c = limb_adc(l3, r[i + 3] ~ flip, c)
		h3 += c
		l0, c = limb_adc(l0, carry, 0)
		l1, c = limb_adc(l1, 0, c)
		l2, c = limb_adc(l2, 0, c)
		l3, c = limb_adc(l3, 0, c)
		carry = h3 + c
		r[i], r[i + 1], r[i + 2], r[i + 3] = l0 ~ flip, l1 ~ flip, l2 ~ flip, l3 ~ flip
	}
	for ; i < n; i += 1 {
		t := u128(a[i]) * u128(m) + u128(r[i] ~ flip) + u128(carry)
		r[i] = u64(t) ~ flip
		carry = u64(t >> 64)
	}
	return
}

limbs_addmul_1 :: proc "contextless" (r, a: [^]u64, n: int, m: u64) -> u64 { return limbs_mul_accumulate(r, a, n, m, 0) }
limbs_submul_1 :: proc "contextless" (r, a: [^]u64, n: int, m: u64) -> u64 { return limbs_mul_accumulate(r, a, n, m, max(u64)) }

limbs_shl :: proc "contextless" (r, a: [^]u64, n: int, s: uint) -> u64 {
	if s == 0 {
		intrinsics.mem_copy(r, a, n * 8)
		return 0
	}
	out := a[n - 1] >> (64 - s)
	for i := n - 1; i > 0; i -= 1 { r[i] = a[i] << s | a[i - 1] >> (64 - s) }
	r[0] = a[0] << s
	return out
}

limbs_shr :: proc "contextless" (r, a: [^]u64, n: int, s: uint) {
	if s == 0 {
		intrinsics.mem_copy(r, a, n * 8)
		return
	}
	for i in 0 ..< n - 1 { r[i] = a[i] >> s | a[i + 1] << (64 - s) }
	r[n - 1] = a[n - 1] >> s
}

limbs_mul_school :: proc "contextless" (r, a: [^]u64, na: int, b: [^]u64, nb: int) {
	r[na] = limbs_mul_1(r, a, na, b[0], 0)
	for i in 1 ..< nb { r[na + i] = limbs_addmul_1(r[i:], a, na, b[i]) }
}

limbs_sqr_school :: proc "contextless" (r, a: [^]u64, n: int) {
	r[0] = 0
	if n > 1 {
		r[n] = limbs_mul_1(r[1:], a[1:], n - 1, a[0], 0)
		for i in 1 ..< n - 1 { r[n + i] = limbs_addmul_1(r[2 * i + 1:], a[i + 1:], n - 1 - i, a[i]) }
	}
	r[2 * n - 1] = 0
	carry, high: u64
	for i in 0 ..< n {
		sq := u128(a[i]) * u128(a[i])
		lo, hi := r[2 * i], r[2 * i + 1]
		t := u128(lo << 1 | high) + u128(u64(sq)) + u128(carry)
		u := u128(hi << 1 | lo >> 63) + (sq >> 64) + (t >> 64)
		high = hi >> 63
		r[2 * i] = u64(t)
		r[2 * i + 1] = u64(u)
		carry = u64(u >> 64)
	}
}

limbs_abs_diff :: proc "contextless" (r, a: [^]u64, na: int, b: [^]u64, nb: int) -> (negative: bool) {
	if limbs_trim(a[nb:], na - nb) == 0 && limbs_cmp(a, b, nb) < 0 {
		limbs_sub_n(r, b, a, nb)
		limbs_zero(r[nb:], na - nb)
		return true
	}
	limbs_sub(r, a, na, b, nb)
	return false
}

karatsuba_scratch :: #force_inline proc "contextless" (n: int) -> int { return 4 * n + 256 }

limbs_mul_n :: proc "contextless" (r, a, b: [^]u64, n: int, scratch: [^]u64) {
	if a == b {
		if n < KARATSUBA_SQR_LIMBS {
			limbs_sqr_school(r, a, n)
			return
		}
	} else if n < KARATSUBA_LIMBS {
		limbs_mul_school(r, a, n, b, n)
		return
	}
	if n >= LIMBS_POLL && limbs_stopped() { return }
	h := (n + 1) / 2
	l := n - h
	negative := false
	middle_b := r
	if limbs_abs_diff(r, a, h, a[h:], l) { negative = !negative }
	if a == b {
		negative = false
	} else {
		middle_b = r[h:]
		if limbs_abs_diff(middle_b, b, h, b[h:], l) { negative = !negative }
	}
	middle, rest := scratch, scratch[2 * h:]
	limbs_mul_n(middle, r, middle_b, h, rest)
	limbs_mul_n(r, a, b, h, rest)
	limbs_mul_n(r[2 * h:], a[h:], b[h:], l, rest)
	rest[2 * h] = limbs_add(rest, r, 2 * h, r[2 * h:], 2 * l)
	if negative {
		rest[2 * h] += limbs_add_n(rest, rest, middle, 2 * h)
	} else {
		rest[2 * h] -= limbs_sub_n(rest, rest, middle, 2 * h)
	}
	tail := 2 * n - h
	count := min(2 * h + 1, tail)
	limbs_add(r[h:], r[h:], tail, rest, count)
}

limbs_mul :: proc "contextless" (r, a: [^]u64, na: int, b: [^]u64, nb: int) {
	a, b, na, nb := a, b, na, nb
	if na < nb { a, b, na, nb = b, a, nb, na }
	if nb == 0 {
		limbs_zero(r, na)
		return
	}
	if nb < KARATSUBA_LIMBS {
		if a == b && na == nb { limbs_sqr_school(r, a, na) } else { limbs_mul_school(r, a, na, b, nb) }
		return
	}
	scratch := limb_scratch_or_short(karatsuba_scratch(nb) + 2 * nb)
	if scratch == nil {
		limbs_zero(r, na + nb)
		return
	}
	defer limb_release(scratch)
	when EMBED { defer if limbs_stopped() { r[na + nb - 1] = max(u64) } }
	limbs_mul_n(r, a, b, nb, scratch)
	if na == nb { return }
	part, rest := scratch, scratch[2 * nb:]
	limbs_zero(r[2 * nb:], na - nb)
	at := nb
	for ; at + nb <= na; at += nb {
		limbs_mul_n(part, a[at:], b, nb, rest)
		limbs_add(r[at:], r[at:], na + nb - at, part, 2 * nb)
	}
	if at < na {
		left := na - at
		limbs_mul(part, b, nb, a[at:], left)
		limbs_add(r[at:], r[at:], nb + left, part, nb + left)
	}
}

limb_reciprocal :: proc "contextless" (d: u64) -> u64 {
	return u64((u128(~d) << 64 | u128(max(u64))) / u128(d))
}

limb_reciprocal_3by2 :: proc "contextless" (d1, d0: u64) -> u64 {
	v := limb_reciprocal(d1)
	p := d1 * v + d0
	if p < d0 {
		v -= 1
		if p >= d1 {
			v -= 1
			p -= d1
		}
		p -= d1
	}
	t := u128(v) * u128(d0)
	t1, t0 := u64(t >> 64), u64(t)
	p += t1
	if p < t1 {
		v -= 1
		if p > d1 || (p == d1 && t0 >= d0) { v -= 1 }
	}
	return v
}

limb_div_2by1 :: #force_inline proc "contextless" (u1, u0, d, v: u64) -> (q, r: u64) {
	t := u128(v) * u128(u1) + (u128(u1) << 64 | u128(u0))
	q = u64(t >> 64) + 1
	r = u0 - q * d
	if r > u64(t) {
		q -= 1
		r += d
	}
	if intrinsics.unlikely(r >= d) {
		q += 1
		r -= d
	}
	return
}

limb_div_3by2 :: #force_inline proc "contextless" (u2, u1, u0, d1, d0, v: u64) -> (q: u64, r: u128) {
	d := u128(d1) << 64 | u128(d0)
	t := u128(v) * u128(u2) + (u128(u2) << 64 | u128(u1))
	q = u64(t >> 64)
	r1 := u1 - q * d1
	r = (u128(r1) << 64 | u128(u0)) - u128(d0) * u128(q) - d
	q += 1
	if u64(r >> 64) >= u64(t) {
		q -= 1
		r += d
	}
	if intrinsics.unlikely(r >= d) {
		q += 1
		r -= d
	}
	return
}

limbs_div_1 :: proc "contextless" (q, a: [^]u64, n: int, d: u64) -> (rem: u64) {
	if n == 1 {
		x := a[0]
		q[0] = x / d
		return x % d
	}
	s := uint(intrinsics.count_leading_zeros(d))
	return limbs_div_1_by(q, a, n, d << s, s, limb_reciprocal(d << s))
}

limbs_div_1_by :: proc "contextless" (q, a: [^]u64, n: int, d: u64, s: uint, v: u64) -> (rem: u64) {
	if s == 0 {
		for i := n - 1; i >= 0; i -= 1 { q[i], rem = limb_div_2by1(rem, a[i], d, v) }
		return
	}
	upper := a[n - 1]
	rem = upper >> (64 - s)
	for i := n - 1; i >= 0; i -= 1 {
		lower := i > 0 ? a[i - 1] : 0
		q[i], rem = limb_div_2by1(rem, upper << s | lower >> (64 - s), d, v)
		upper = lower
	}
	return rem >> s
}

limbs_div_school :: proc "contextless" (q, a: [^]u64, na: int, d: [^]u64, nd: int, v: u64) -> (top: u64) {
	nq := na - nd
	if limbs_cmp(a[nq:], d, nd) >= 0 {
		limbs_sub_n(a[nq:], a[nq:], d, nd)
		top = 1
	}
	d1, d0 := d[nd - 1], d[nd - 2]
	for i := nq - 1; i >= 0; i -= 1 {
		w := a[i:]
		digit: u64
		borrow: bool
		if intrinsics.unlikely(w[nd] == d1 && w[nd - 1] == d0) {
			digit = max(u64)
			borrow = w[nd] < limbs_submul_1(w, d, nd, digit)
		} else {
			rem: u128
			digit, rem = limb_div_3by2(w[nd], w[nd - 1], w[nd - 2], d1, d0, v)
			carry := u128(limbs_submul_1(w, d, nd - 2, digit))
			borrow = rem < carry
			rem -= carry
			w[nd - 1], w[nd - 2] = u64(rem >> 64), u64(rem)
		}
		if intrinsics.unlikely(borrow) {
			digit -= 1
			limbs_add_n(w, w, d, nd)
		}
		q[i] = digit
	}
	return
}

limbs_div_fix :: proc "contextless" (q: [^]u64, nq: int, a, d: [^]u64, nd: int, borrow, top: u64) -> u64 {
	borrow, top := borrow, top
	for borrow != 0 {
		top -= limbs_sub_1(q, q, nq, 1)
		borrow -= limbs_add_n(a, a, d, nd)
	}
	return top
}

limbs_div_recursive :: proc "contextless" (q, a, d: [^]u64, n: int, v: u64, scratch: [^]u64) -> (top: u64) {
	if n < RECURSIVE_DIV_LIMBS { return limbs_div_school(q, a, 2 * n, d, n, v) }
	if n >= LIMBS_POLL && limbs_stopped() { return 0 }
	l := n / 2
	h := n - l
	top = limbs_div_recursive(q[l:], a[2 * l:], d[l:], h, v, scratch)
	limbs_mul(scratch, q[l:], h, d, l)
	borrow := limbs_sub_n(a[l:], a[l:], scratch, n)
	if top != 0 { borrow += limbs_sub_n(a[n:], a[n:], d, l) }
	top = limbs_div_fix(q[l:], h, a[l:], d, n, borrow, top)

	low_top := limbs_div_recursive(q, a[h:], d[h:], l, v, scratch)
	limbs_mul(scratch, d, h, q, l)
	borrow = limbs_sub_n(a, a, scratch, n)
	if low_top != 0 { borrow += limbs_sub_n(a[l:], a[l:], d, h) }
	limbs_div_fix(q, l, a, d, n, borrow, low_top)
	return
}

limbs_div_short_quotient :: proc "contextless" (q, a: [^]u64, nq: int, d: [^]u64, nd: int, v: u64, scratch: [^]u64) -> (top: u64) {
	if nq < RECURSIVE_DIV_LIMBS { return limbs_div_school(q, a, nq + nd, d, nd, v) }
	k := nd - nq
	top = limbs_div_recursive(q, a[k:], d[k:], nq, v, scratch)
	if k == 0 { return }
	limbs_mul(scratch, q, nq, d, k)
	borrow := limbs_sub_n(a, a, scratch, nd)
	if top != 0 { borrow += limbs_sub_n(a[nq:], a[nq:], d, k) }
	return limbs_div_fix(q, nq, a, d, nd, borrow, top)
}

limbs_divrem :: proc "contextless" (q, r, a: [^]u64, na: int, d: [^]u64, nd: int) {
	if nd == 1 {
		rem := limbs_div_1(q, a, na, d[0])
		if r != nil { r[0] = rem }
		return
	}
	s := uint(intrinsics.count_leading_zeros(d[nd - 1]))
	small: [96]u64 = ---
	total := na + 1 + nd + nd
	work := total <= len(small) ? raw_data(small[:]) : limb_scratch_or_short(total)
	if work == nil {
		limbs_zero(q, na + 1 - nd)
		if r != nil { limbs_zero(r, nd) }
		return
	}
	defer if total > len(small) { limb_release(work) }
	den := work[na + 1:]
	scratch := den[nd:]
	limbs_shl(den, d, nd, s)
	work[na] = limbs_shl(work, a, na, s)
	v := limb_reciprocal_3by2(den[nd - 1], den[nd - 2])
	nq := na + 1 - nd
	if nd < RECURSIVE_DIV_LIMBS || nq < RECURSIVE_DIV_LIMBS {
		limbs_div_school(q, work, na + 1, den, nd, v)
	} else {
		first := nq % nd
		at := nq - first
		if first != 0 { limbs_div_short_quotient(q[at:], work[at:], first, den, nd, v, scratch) }
		for at > 0 {
			at -= nd
			limbs_div_recursive(q[at:], work[at:], den, nd, v, scratch)
		}
	}
	if r != nil { limbs_shr(r, work, nd, s) }
}

Radix_Tower :: struct {
	radix:  u64,
	digits: int,
	chunk:  u64,
	powers: [40][^]u64,
	sizes:  [40]int,
	count:  int,
}

radix_tower_init :: proc "contextless" (t: ^Radix_Tower, radix: int) {
	t.radix = u64(radix)
	t.chunk, t.digits, t.count = t.radix, 1, 0
	for {
		next, over := intrinsics.overflow_mul(t.chunk, t.radix)
		if over { break }
		t.chunk = next
		t.digits += 1
	}
}

radix_tower_grow :: proc "contextless" (t: ^Radix_Tower) -> bool {
	k := t.count
	if k == 0 {
		t.powers[0] = &t.chunk
		t.sizes[0] = 1
	} else {
		n := t.sizes[k - 1]
		p := limb_scratch_or_short(2 * n)
		if p == nil { return false }
		limbs_mul(p, t.powers[k - 1], n, t.powers[k - 1], n)
		t.powers[k] = p
		t.sizes[k] = limbs_trim(p, 2 * n)
	}
	t.count = k + 1
	return !limbs_short
}

radix_tower_free :: proc "contextless" (t: ^Radix_Tower) {
	for i in 1 ..< t.count { limb_release(t.powers[i]) }
}

u64_digits :: #force_inline proc "contextless" (out: [^]u8, end: int, x, radix: u64) -> int {
	if x == 0 { return end }
	if radix == 10 {
		n := decimal_len(x)
		put_digits(out[end - n:], x, n)
		return end - n
	}
	x, end := x, end
	for x != 0 {
		q := x / radix
		end -= 1
		out[end] = DIGITS[x - q * radix]
		x = q
	}
	return end
}

limbs_to_digits_school :: proc "contextless" (t: ^Radix_Tower, a: [^]u64, n: int, out: [^]u8, width: int) {
	s := uint(intrinsics.count_leading_zeros(t.chunk))
	d := t.chunk << s
	v := limb_reciprocal(d)
	end := width
	n := limbs_trim(a, n)
	for n > 0 {
		rem := limbs_div_1_by(a, a, n, d, s, v)
		n = limbs_trim(a, n)
		stop := max(end - t.digits, 0)
		at := u64_digits(out, end, rem, t.radix)
		for at > stop {
			at -= 1
			out[at] = '0'
		}
		end = stop
	}
	for end > 0 {
		end -= 1
		out[end] = '0'
	}
}

limbs_to_digits_split :: proc "contextless" (t: ^Radix_Tower, a: [^]u64, n, level: int, out: [^]u8, width: int) {
	n, level := limbs_trim(a, n), level
	if n > RADIX_SPLIT_LIMBS && limbs_stopped() { return }
	if n <= RADIX_SPLIT_LIMBS || level < 0 {
		limbs_to_digits_school(t, a, n, out, width)
		return
	}
	low_width := t.digits << uint(level)
	if width <= low_width {
		limbs_to_digits_split(t, a, n, level - 1, out, width)
		return
	}
	p, np := t.powers[level], t.sizes[level]
	if limbs_cmp_sized(a, n, p, np) < 0 {
		for i in 0 ..< width - low_width { out[i] = '0' }
		limbs_to_digits_split(t, a, n, level - 1, out[width - low_width:], low_width)
		return
	}
	work := limb_scratch_or_short(n + 1)
	if work == nil { return }
	defer limb_release(work)
	q, r := work, work[n - np + 1:]
	limbs_divrem(q, r, a, n, p, np)
	limbs_to_digits_split(t, q, n - np + 1, level - 1, out, width - low_width)
	limbs_to_digits_split(t, r, np, level - 1, out[width - low_width:], low_width)
}

limbs_bit_length :: #force_inline proc "contextless" (a: [^]u64, n: int) -> int {
	return n == 0 ? 0 : n * 64 - int(intrinsics.count_leading_zeros(a[n - 1]))
}

limbs_digits_bound :: proc "contextless" (a: [^]u64, n, radix: int) -> int {
	r := u64(radix)
	log2 := 63 - int(intrinsics.count_leading_zeros(r))
	bits := limbs_bit_length(a, n)
	if r & (r - 1) == 0 { return (bits + log2 - 1) / log2 }
	r4 := r * r * r * r
	r12 := r4 * r4 * r4
	return bits * 12 / (63 - int(intrinsics.count_leading_zeros(r12))) + 13
}

limbs_to_digits :: proc "contextless" (a: [^]u64, n, radix: int, out: [^]u8, width: int) {
	r := u64(radix)
	if r & (r - 1) == 0 {
		bits := uint(63 - intrinsics.count_leading_zeros(r))
		at: uint
		for i := width - 1; i >= 0; i -= 1 {
			limb, off := at >> 6, at & 63
			x := a[limb] >> off
			if off + bits > 64 && int(limb) + 1 < n { x |= a[limb + 1] << (64 - off) }
			out[i] = DIGITS[x & (r - 1)]
			at += bits
		}
		return
	}
	t: Radix_Tower = ---
	radix_tower_init(&t, radix)
	defer radix_tower_free(&t)
	small: [RADIX_SPLIT_LIMBS]u64 = ---
	work := n <= len(small) ? raw_data(small[:]) : limb_scratch_or_short(n)
	if work == nil { return }
	defer if n > len(small) { limb_release(work) }
	limbs_copy(work, a, n)
	if n <= RADIX_SPLIT_LIMBS {
		limbs_to_digits_school(&t, work, n, out, width)
		return
	}
	for t.count == 0 || 2 * t.sizes[t.count - 1] - 1 <= n { if !radix_tower_grow(&t) { return } }
	limbs_to_digits_split(&t, work, n, t.count - 1, out, width)
}

limbs_from_digits_school :: proc "contextless" (t: ^Radix_Tower, s: string, r: [^]u64) -> (n: int) {
	first := len(s) % t.digits
	at := 0
	for at < len(s) {
		take := at == 0 && first != 0 ? first : t.digits
		x: u64
		for i in at ..< at + take { x = x * t.radix + u64(unit_digit(u16(s[i]))) }
		carry := limbs_mul_1(r, r, n, t.chunk, x)
		if carry != 0 {
			r[n] = carry
			n += 1
		}
		at += take
	}
	return
}

limbs_from_digits_split :: proc "contextless" (t: ^Radix_Tower, s: string, level: int, r: [^]u64) -> int {
	if limbs_short || len(s) > t.digits * RADIX_SPLIT_LIMBS && limbs_stopped() { return 0 }
	if len(s) <= t.digits * RADIX_SPLIT_LIMBS || level < 0 { return limbs_from_digits_school(t, s, r) }
	low := t.digits << uint(level)
	if len(s) <= low { return limbs_from_digits_split(t, s, level - 1, r) }
	cut := len(s) - low
	np := t.sizes[level]
	parts := limb_scratch_or_short(cut / t.digits + low / t.digits + 4)
	if parts == nil { return 0 }
	defer limb_release(parts)
	hi, lo := parts, parts[cut / t.digits + 2:]
	nh := limbs_from_digits_split(t, s[:cut], level - 1, hi)
	nl := limbs_from_digits_split(t, s[cut:], level - 1, lo)
	if nh == 0 {
		limbs_copy(r, lo, nl)
		return nl
	}
	limbs_mul(r, hi, nh, t.powers[level], np)
	limbs_add(r, r, nh + np, lo, nl)
	return limbs_trim(r, nh + np)
}

limbs_from_digits_size :: proc "contextless" (count, radix: int) -> int {
	bits := 64 - int(intrinsics.count_leading_zeros(u64(radix - 1)))
	return count * bits / 64 + 3
}

@(private = "file")
hex_value :: #force_inline proc "contextless" (p: [^]u8) -> u32 {
	x := intrinsics.byte_swap(load(u64, p))
	d := x & 0x0f0f_0f0f_0f0f_0f0f + (x >> 6 & 0x0101_0101_0101_0101) * 9
	d = (d | d >> 4) & 0x00ff_00ff_00ff_00ff
	d = (d | d >> 8) & 0x0000_ffff_0000_ffff
	return u32(d | d >> 16)
}

limbs_from_digits :: proc "contextless" (s: string, radix: int, r: [^]u64) -> int {
	if radix & (radix - 1) == 0 {
		bits := uint(63 - intrinsics.count_leading_zeros(u64(radix)))
		size := limbs_from_digits_size(len(s), radix)
		limbs_zero(r, size)
		at: uint
		last := len(s) - 1
		if radix == 16 {
			for ; last >= 15; last -= 16 {
				r[at >> 6] = u64(hex_value(raw_data(s[last - 15:]))) << 32 | u64(hex_value(raw_data(s[last - 7:])))
				at += 64
			}
		}
		for i := last; i >= 0; i -= 1 {
			x := u64(unit_digit(u16(s[i])))
			limb, off := at >> 6, at & 63
			r[limb] |= x << off
			if off + bits > 64 { r[limb + 1] |= x >> (64 - off) }
			at += bits
		}
		return limbs_trim(r, size)
	}
	t: Radix_Tower = ---
	radix_tower_init(&t, radix)
	defer radix_tower_free(&t)
	if len(s) > t.digits * RADIX_SPLIT_LIMBS {
		for t.count == 0 || t.digits << uint(t.count) < len(s) { if !radix_tower_grow(&t) { return 0 } }
	}
	return limbs_from_digits_split(&t, s, t.count - 1, r)
}
