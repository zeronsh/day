package day

import "base:intrinsics"
import "core:mem"
import "core:simd"

CONVERT_CHUNK :: 128

@(private="file")
widen_loop :: proc "contextless" (dst: [^]f64, src: [^]u8, n: int, $T: typeid) {
	p := ([^]T)(src)
	for i in 0 ..< n { dst[i] = f64(intrinsics.unaligned_load(&p[i])) }
}

elems_to_f64 :: proc "contextless" (dst: [^]f64, src: [^]u8, e: Elem_Type, n: int) {
	switch e {
	case .Int8:                  widen_loop(dst, src, n, i8)
	case .Uint8, .Uint8_Clamped: widen_loop(dst, src, n, u8)
	case .Int16:                 widen_loop(dst, src, n, i16)
	case .Uint16:                widen_loop(dst, src, n, u16)
	case .Int32:                 widen_loop(dst, src, n, i32)
	case .Uint32:                widen_loop(dst, src, n, u32)
	case .Float16:               widen_loop(dst, src, n, f16)
	case .Float32:               widen_loop(dst, src, n, f32)
	case .Float64:               mem.copy_non_overlapping(dst, src, n * 8)
	case .BigInt64, .BigUint64:
	}
}

@(private="file")
narrow_int_loop :: proc "contextless" (dst: [^]u8, src: [^]f64, n: int, $T: typeid) {
	p := ([^]T)(dst)
	outside := false
	for i in 0 ..< n { outside |= !(abs(src[i]) < 9223372036854775808.0) }
	if outside {
		for i in 0 ..< n { intrinsics.unaligned_store(&p[i], T(f64_wrap_u64(src[i]))) }
	} else {
		for i in 0 ..< n { intrinsics.unaligned_store(&p[i], T(u64(i64(src[i])))) }
	}
}

@(private="file")
narrow_float_loop :: proc "contextless" (dst: [^]u8, src: [^]f64, n: int, $T: typeid) {
	p := ([^]T)(dst)
	for i in 0 ..< n { intrinsics.unaligned_store(&p[i], T(src[i])) }
}

elems_from_f64 :: proc "contextless" (dst: [^]u8, e: Elem_Type, src: [^]f64, n: int) {
	switch e {
	case .Int8, .Uint8:   narrow_int_loop(dst, src, n, u8)
	case .Uint8_Clamped:  for i in 0 ..< n { dst[i] = f64_clamp_u8(src[i]) }
	case .Int16, .Uint16: narrow_int_loop(dst, src, n, u16)
	case .Int32, .Uint32: narrow_int_loop(dst, src, n, u32)
	case .Float16:        narrow_float_loop(dst, src, n, f16)
	case .Float32:        narrow_float_loop(dst, src, n, f32)
	case .Float64:        mem.copy_non_overlapping(dst, src, n * 8)
	case .BigInt64, .BigUint64:
	}
}

elems_same_bits :: proc "contextless" (dst, src: Elem_Type) -> bool {
	if dst == src { return true }
	#partial switch dst {
	case .Int8, .Uint8:         return src <= .Uint8_Clamped
	case .Uint8_Clamped:        return src == .Uint8
	case .Int16, .Uint16:       return src == .Int16 || src == .Uint16
	case .Int32, .Uint32:       return src == .Int32 || src == .Uint32
	case .BigInt64, .BigUint64: return elem_is_big(src)
	}
	return false
}

elems_copy :: proc "contextless" (dst: [^]u8, de: Elem_Type, src: [^]u8, se: Elem_Type, n: int) {
	if elems_same_bits(de, se) {
		mem.copy(dst, src, n << elem_shift[de])
		return
	}
	chunk: [CONVERT_CHUNK]f64 = ---
	for i := 0; i < n; i += CONVERT_CHUNK {
		m := min(CONVERT_CHUNK, n - i)
		elems_to_f64(raw_data(&chunk), src[i << elem_shift[se]:], se, m)
		elems_from_f64(dst[i << elem_shift[de]:], de, raw_data(&chunk), m)
	}
}

@(private="file")
narrow_ints :: proc "contextless" (dst: [^]u8, src: [^]Value, n: int, $T: typeid) -> int {
	LANES :: 8
	V :: #simd[LANES]u64
	i := 0
	for ; i + LANES <= n; i += LANES {
		x := intrinsics.unaligned_load((^V)(&src[i]))
		if intrinsics.simd_reduce_or(intrinsics.simd_lanes_lt(x, V(TAG_INT))) != 0 { break }
		intrinsics.unaligned_store((^#simd[LANES]T)(&([^]T)(dst)[i]), (#simd[LANES]T)(x))
	}
	return i
}

elems_from_values :: proc "contextless" (dst: [^]u8, e: Elem_Type, src: [^]Value, n: int) -> (converted: int) {
	if elem_is_big(e) {
		for i in 0 ..< n {
			if !is_bigint(src[i]) { return i }
			store(dst[i << 3:], big_to_u64(as_bigint(src[i])))
		}
		return n
	}
	chunk: [CONVERT_CHUNK]f64 = ---
	first := 0
	if e != .Uint8_Clamped {
		switch elem_shift[e] {
		case 0: first = narrow_ints(dst, src, n, u8)
		case 1: if e != .Float16 { first = narrow_ints(dst, src, n, u16) }
		case 2: if e != .Float32 { first = narrow_ints(dst, src, n, u32) }
		}
	}
	for i := first; i < n; i += CONVERT_CHUNK {
		m := min(CONVERT_CHUNK, n - i)
		vals := src[i:]
		numbers := true
		for j in 0 ..< m { numbers &= u64(vals[j]) & TAG_INT != 0 }
		if !numbers {
			m = 0
			for is_number(vals[m]) { m += 1 }
		}
		for j in 0 ..< m {
			v := u64(vals[j])
			as_i, as_d := f64(i32(u32(v))), transmute(f64)(v - DOUBLE_OFFSET)
			chunk[j] = v >= TAG_INT ? as_i : as_d
		}
		elems_from_f64(dst[i << elem_shift[e]:], e, raw_data(&chunk), m)
		if !numbers { return i + m }
	}
	return n
}

elems_to_values :: proc "contextless" (vm: ^VM, dst: [^]Value, src: [^]u8, e: Elem_Type, n: int) {
	run :: proc "contextless" ($E: Elem_Type, dst: [^]Value, src: [^]u8, n: int) {
		for i in 0 ..< n { dst[i] = elem_load_as(E, src[i << elem_shift[E]:], TAG_INT) }
	}
	switch e {
	case .Int8:                  run(.Int8, dst, src, n)
	case .Uint8, .Uint8_Clamped: run(.Uint8, dst, src, n)
	case .Int16:                 run(.Int16, dst, src, n)
	case .Uint16:                run(.Uint16, dst, src, n)
	case .Int32:                 run(.Int32, dst, src, n)
	case .Uint32:                run(.Uint32, dst, src, n)
	case .Float16:               run(.Float16, dst, src, n)
	case .Float32:               run(.Float32, dst, src, n)
	case .Float64:               run(.Float64, dst, src, n)
	case .BigInt64, .BigUint64:
		for i in 0 ..< n { dst[i] = elem_load(vm, src[i << 3:], e) }
	}
}

elems_fill :: proc "contextless" (dst: [^]u8, shift: u8, bits: u64, n: int) {
	x := bits
	if shift == 0 { x = u64(u8(x)) * 0x0101_0101_0101_0101 }
	if shift == 1 { x = u64(u16(x)) * 0x0001_0001_0001_0001 }
	if shift == 2 { x = u64(u32(x)) * 0x0000_0001_0000_0001 }
	bytes := n << shift
	if x == u64(u8(x)) * 0x0101_0101_0101_0101 {
		mem.set(dst, u8(x), bytes)
		return
	}
	if bytes < 16 {
		for i := 0; i < bytes; i += 1 << shift { mem.copy_non_overlapping(dst[i:], &x, 1 << shift) }
		return
	}
	v := simd.u64x2{x, x}
	i := 0
	for ; i + 64 <= bytes; i += 64 {
		store(dst[i:], v)
		store(dst[i + 16:], v)
		store(dst[i + 32:], v)
		store(dst[i + 48:], v)
	}
	for ; i + 16 <= bytes; i += 16 { store(dst[i:], v) }
	if i < bytes { store(dst[bytes - 16:], v) }
}

Find_Pattern :: struct { bits, mask: u64, possible, nan: bool }

find_pattern_for :: proc "contextless" (e: Elem_Type, v: Value) -> (p: Find_Pattern) {
	p.mask = ~u64(0)
	if elem_is_big(e) {
		if !is_bigint(v) { return }
		b := as_bigint(v)
		if b.n > 1 { return }
		p.bits = big_to_u64(b)
		if e == .BigUint64 { p.possible = !big_is_neg(b) || b.n == 0 } else { p.possible = b.n == 0 || i64(p.bits) < 0 == big_is_neg(b) }
		return
	}
	if !is_number(v) { return }
	f := as_num(v)
	if f != f {
		p.nan = elem_is_float(e)
		return
	}
	p.bits = elem_raw_bits(e, v)
	back := elem_load_num(([^]u8)(&p.bits), e)
	p.possible = as_num(back) == f
	if f == 0 && elem_is_float(e) { p.mask = ~(u64(1) << (8 << elem_shift[e] - 1)) }
	return
}

@(private="file")
find_units :: proc "contextless" (p: [^]$T, n: int, pat: Find_Pattern) -> int {
	LANES :: SCAN_BYTES / size_of(T)
	V :: #simd[LANES]T
	want, mask := V(T(pat.bits & pat.mask)), V(T(pat.mask))
	i := 0
	for ; i + LANES <= n; i += LANES { if simd.reduce_max(simd.lanes_eq(simd.bit_and(load(V, p[i:]), mask), want)) != 0 { break } }
	for ; i < n; i += 1 { if intrinsics.unaligned_load(&p[i]) & T(pat.mask) == T(pat.bits & pat.mask) { return i } }
	return -1
}

@(private="file")
find_units_last :: proc "contextless" (p: [^]$T, n: int, pat: Find_Pattern) -> int {
	LANES :: SCAN_BYTES / size_of(T)
	V :: #simd[LANES]T
	want, mask := V(T(pat.bits & pat.mask)), V(T(pat.mask))
	i := n
	for ; i >= LANES; i -= LANES { if simd.reduce_max(simd.lanes_eq(simd.bit_and(load(V, p[i - LANES:]), mask), want)) != 0 { break } }
	for i -= 1; i >= 0; i -= 1 { if intrinsics.unaligned_load(&p[i]) & T(pat.mask) == T(pat.bits & pat.mask) { return i } }
	return -1
}

elems_find :: proc "contextless" (p: [^]u8, shift: u8, n: int, pat: Find_Pattern) -> int {
	switch shift {
	case 0: return find_units(([^]u8)(p), n, pat)
	case 1: return find_units(([^]u16)(p), n, pat)
	case 2: return find_units(([^]u32)(p), n, pat)
	}
	return find_units(([^]u64)(p), n, pat)
}

elems_find_last :: proc "contextless" (p: [^]u8, shift: u8, n: int, pat: Find_Pattern) -> int {
	switch shift {
	case 0: return find_units_last(([^]u8)(p), n, pat)
	case 1: return find_units_last(([^]u16)(p), n, pat)
	case 2: return find_units_last(([^]u32)(p), n, pat)
	}
	return find_units_last(([^]u64)(p), n, pat)
}

elems_have_nan :: proc "contextless" (p: [^]u8, e: Elem_Type, n: int) -> bool {
	chunk: [CONVERT_CHUNK]f64 = ---
	for i := 0; i < n; i += CONVERT_CHUNK {
		m := min(CONVERT_CHUNK, n - i)
		elems_to_f64(raw_data(&chunk), p[i << elem_shift[e]:], e, m)
		found := false
		for j in 0 ..< m { found |= chunk[j] != chunk[j] }
		if found { return true }
	}
	return false
}

@(private="file")
reverse_units :: proc "contextless" (dst, src: [^]$T, n: int) {
	LANES :: 16 / size_of(T)
	V :: #simd[LANES]T
	i, j := 0, n
	for ; j - i >= 2 * LANES; i, j = i + LANES, j - LANES {
		a, b := load(V, src[i:]), load(V, src[j - LANES:])
		store(dst[n - j:], simd.lanes_reverse(b))
		store(dst[n - i - LANES:], simd.lanes_reverse(a))
	}
	for ; j - i >= 2; i, j = i + 1, j - 1 {
		a, b := intrinsics.unaligned_load(&src[i]), intrinsics.unaligned_load(&src[j - 1])
		intrinsics.unaligned_store(&dst[n - j], b)
		intrinsics.unaligned_store(&dst[n - i - 1], a)
	}
	if j > i { intrinsics.unaligned_store(&dst[n - j], intrinsics.unaligned_load(&src[i])) }
}

elems_reverse :: proc "contextless" (dst, src: [^]u8, shift: u8, n: int) {
	switch shift {
	case 0: reverse_units(dst, src, n)
	case 1: reverse_units(([^]u16)(dst), ([^]u16)(src), n)
	case 2: reverse_units(([^]u32)(dst), ([^]u32)(src), n)
	case 3: reverse_units(([^]u64)(dst), ([^]u64)(src), n)
	}
}

@(private="file")
SMALL_SORT :: 24

@(private="file")
insertion_sort :: proc "contextless" (p: [^]$T, n: int) {
	for i in 1 ..< n {
		k := p[i]
		j := i
		for ; j > 0 && p[j - 1] > k; j -= 1 { p[j] = p[j - 1] }
		p[j] = k
	}
}

@(private="file")
sift_down :: proc "contextless" (p: [^]$T, start, n: int) {
	root := start
	for {
		child := 2 * root + 1
		if child >= n { return }
		if child + 1 < n && p[child] < p[child + 1] { child += 1 }
		if p[root] >= p[child] { return }
		p[root], p[child] = p[child], p[root]
		root = child
	}
}

@(private="file")
heap_sort :: proc "contextless" (p: [^]$T, n: int) {
	for i := n / 2 - 1; i >= 0; i -= 1 { sift_down(p, i, n) }
	for i := n - 1; i > 0; i -= 1 {
		p[0], p[i] = p[i], p[0]
		sift_down(p, 0, i)
	}
}

@(private="file")
median3 :: #force_inline proc "contextless" (a, b, c: $T) -> T { return max(min(a, b), min(max(a, b), c)) }

@(private="file")
partition :: #force_inline proc "contextless" (p: [^]$T, n: int, pivot: T, $or_equal: bool) -> int {
	at := 0
	for i in 0 ..< n {
		x := p[i]
		p[i] = p[at]
		p[at] = x
		when or_equal { at += int(x <= pivot) } else { at += int(x < pivot) }
	}
	return at
}

@(private="file")
quick_sort :: proc "contextless" (p: [^]$T, n: int, budget: int) {
	p, n, budget := p, n, budget
	for n > SMALL_SORT {
		if budget == 0 {
			heap_sort(p, n)
			return
		}
		budget -= 1
		m := n / 2
		pivot := median3(p[n / 4], p[m], p[n - 1 - n / 4])
		if n > 512 {
			q := n / 8
			pivot = median3(median3(p[0], p[q], p[2 * q]), median3(p[m - q / 2], p[m], p[m + q / 2]), median3(p[n - 1 - 2 * q], p[n - 1 - q], p[n - 1]))
		}
		at := partition(p, n, pivot, false)
		if at == 0 {
			at = partition(p, n, pivot, true)
			p, n = p[at:], n - at
			continue
		}
		if at < n - at {
			quick_sort(p, at, budget)
			p, n = p[at:], n - at
		} else {
			quick_sort(p[at:], n - at, budget)
			n = at
		}
	}
	insertion_sort(p, n)
}

@(private="file")
radix_units :: proc "contextless" (vm: ^VM, p: [^]$T, n: int) {
	scratch := sort_scratch(vm, T, n)
	defer sort_scratch_free(vm, scratch)
	PASSES :: size_of(T)
	counts: [PASSES][256]u32
	for i in 0 ..< n {
		k := p[i]
		for b in 0 ..< PASSES { counts[b][u8(k >> (uint(b) * 8))] += 1 }
	}
	src, dst := p, scratch
	for b in 0 ..< PASSES {
		shift := uint(b) * 8
		c := &counts[b]
		if int(c[u8(src[0] >> shift)]) == n { continue }
		total := u32(0)
		for &x in c { x, total = total, total + x }
		for i in 0 ..< n {
			k := src[i]
			d := u8(k >> shift)
			dst[c[d]] = k
			c[d] += 1
		}
		src, dst = dst, src
	}
	if src != p { mem.copy_non_overlapping(p, src, n * size_of(T)) }
}

@(private="file", rodata)
RADIX_MIN := [4]int{0, 40, 80, 160}

@(private="file")
sort_units :: #force_no_inline proc "contextless" (vm: ^VM, p: [^]$T, n: int, flip: T, float: bool) {
	SIGN :: T(1) << (size_of(T) * 8 - 1)
	when size_of(T) == 8 { INF, QUIET :: T(0x7ff0_0000_0000_0000), T(0x7ff8_0000_0000_0000) }
	else when size_of(T) == 4 { INF, QUIET :: T(0x7f80_0000), T(0x7fc0_0000) }
	else { INF, QUIET :: T(0x7c00), T(0x7e00) }
	if float {
		for i in 0 ..< n {
			k := p[i]
			if k & ~SIGN > INF { k = QUIET }
			p[i] = k & SIGN != 0 ? ~k : k | SIGN
		}
	} else if flip != 0 {
		for i in 0 ..< n { p[i] ~= flip }
	}
	sorted, reversed := true, true
	for i in 1 ..< n {
		sorted &= p[i - 1] <= p[i]
		reversed &= p[i - 1] >= p[i]
	}
	if !sorted {
		if reversed {
			reverse_units(p, p, n)
		} else if size_of(T) > 1 && n >= RADIX_MIN[size_of(T) == 2 ? 1 : size_of(T) == 4 ? 2 : 3] {
			radix_units(vm, p, n)
		} else {
			quick_sort(p, n, 2 * (64 - int(intrinsics.count_leading_zeros(u64(n)))))
		}
	}
	if float {
		for i in 0 ..< n {
			k := p[i]
			p[i] = k & SIGN != 0 ? k & ~SIGN : ~k
		}
	} else if flip != 0 {
		for i in 0 ..< n { p[i] ~= flip }
	}
}

@(private="file")
sort_bytes :: #force_no_inline proc "contextless" (p: [^]u8, n: int, flip: u8) {
	if n <= SMALL_SORT {
		for i in 0 ..< n { p[i] ~= flip }
		insertion_sort(p, n)
		for i in 0 ..< n { p[i] ~= flip }
		return
	}
	counts: [256]u32
	for i in 0 ..< n { counts[p[i]] += 1 }
	at := 0
	for i in 0 ..< 256 {
		b := u8(i) ~ flip
		c := int(counts[b])
		if c == 0 { continue }
		if at + 16 <= n { store(p[at:], simd.u8x16(b)) }
		if c > 16 || at + 16 > n { mem.set(p[at:], b, c) }
		at += c
	}
}

elems_sort :: proc "contextless" (vm: ^VM, p: [^]u8, e: Elem_Type, n: int) {
	if n < 2 { return }
	switch e {
	case .Int8:                  sort_bytes(p, n, 0x80)
	case .Uint8, .Uint8_Clamped: sort_bytes(p, n, 0)
	case .Int16:                 sort_units(vm, ([^]u16)(p), n, 0x8000, false)
	case .Uint16:                sort_units(vm, ([^]u16)(p), n, 0, false)
	case .Int32:                 sort_units(vm, ([^]u32)(p), n, 0x8000_0000, false)
	case .Uint32:                sort_units(vm, ([^]u32)(p), n, 0, false)
	case .BigInt64:              sort_units(vm, ([^]u64)(p), n, 1 << 63, false)
	case .BigUint64:             sort_units(vm, ([^]u64)(p), n, 0, false)
	case .Float16:               sort_units(vm, ([^]u16)(p), n, 0, true)
	case .Float32:               sort_units(vm, ([^]u32)(p), n, 0, true)
	case .Float64:               sort_units(vm, ([^]u64)(p), n, 0, true)
	}
}
