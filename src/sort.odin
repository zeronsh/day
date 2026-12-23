package day

import "base:intrinsics"
import "core:mem"

RADIX_THRESHOLD :: 64
MIN_MERGE :: 32
MAX_RUNS :: 64

sort_scratch :: proc "contextless" (vm: ^VM, $T: typeid, n: int) -> [^]T {
	return ([^]T)(uintptr(alloc_data(vm, 16 + n * size_of(T), .Bytes)) + 16)
}

sort_scratch_free :: proc "contextless" (vm: ^VM, scratch: rawptr) {
	if scratch != nil { large_free(vm, (^Cell)(uintptr(scratch) - 16)) }
}

radix_sort :: proc(keys: []u64, scratch: [^]u64) {
	LANES :: 8
	n := len(keys)
	if n <= LANES {
		for i in 1 ..< n {
			k := keys[i]
			j := i
			for ; j > 0 && keys[j - 1] > k; j -= 1 { keys[j] = keys[j - 1] }
			keys[j] = k
		}
		return
	}
	varying := u64(0)
	sorted := true
	for i in 1 ..< len(keys) {
		varying |= keys[i] ~ keys[i - 1]
		sorted &= keys[i - 1] <= keys[i]
	}
	if sorted { return }
	if n < RADIX_THRESHOLD {
		V :: #simd[LANES]u64
		from: [RADIX_THRESHOLD + LANES]u64 = max(u64)
		mem.copy_non_overlapping(&from, raw_data(keys), n * size_of(u64))
		taken := u64(0)
		for k in from[:n] {
			below: V
			for j := 0; j < n; j += LANES { below -= intrinsics.simd_lanes_lt(intrinsics.unaligned_load((^V)(&from[j])), V(k)) }
			at := intrinsics.simd_reduce_add_ordered(below)
			at += intrinsics.count_trailing_zeros(~(taken >> at))
			taken |= 1 << at
			keys[at] = k
		}
		return
	}
	src, dst := raw_data(keys), scratch
	for shift := uint(0); shift < 64; shift += 8 {
		if varying >> shift & 0xff == 0 { continue }
		counts: [256]int
		for i in 0 ..< len(keys) { counts[src[i] >> shift & 0xff] += 1 }
		total := 0
		for &c in counts { c, total = total, total + c }
		for i in 0 ..< len(keys) {
			k := src[i]
			bucket := k >> shift & 0xff
			dst[counts[bucket]] = k
			counts[bucket] += 1
		}
		src, dst = dst, src
	}
	if src != raw_data(keys) { mem.copy_non_overlapping(raw_data(keys), src, len(keys) * size_of(u64)) }
}

f64_sort_key :: #force_inline proc "contextless" (f: f64) -> u64 {
	bits := transmute(u64)f
	return bits ~ (u64(i64(bits) >> 63) | 1 << 63)
}
f64_from_sort_key :: #force_inline proc "contextless" (key: u64) -> f64 {
	return transmute(f64)(key ~ (~u64(i64(key) >> 63) | 1 << 63))
}

merge_sort :: proc "contextless" (ctx: ^$C, a: [^]$T, n: int, tmp: [^]T, $greater: proc "contextless" (ctx: ^C, x, y: T) -> (bool, bool)) -> (ok: bool) {
	Run :: struct { start, len: int }
	runs: [MAX_RUNS]Run = ---
	n_runs := 0
	min_run, odd_bits := n, 0
	for min_run >= MIN_MERGE {
		odd_bits |= min_run & 1
		min_run >>= 1
	}
	min_run += odd_bits
	for lo := 0; lo < n; {
		hi := lo + 1
		if hi < n {
			if greater(ctx, a[lo], a[hi]) or_return {
				hi += 1
				for hi < n && (greater(ctx, a[hi - 1], a[hi]) or_return) { hi += 1 }
				for i, j := lo, hi - 1; i < j; i, j = i + 1, j - 1 { a[i], a[j] = a[j], a[i] }
			} else {
				hi += 1
				for hi < n && !(greater(ctx, a[hi - 1], a[hi]) or_return) { hi += 1 }
			}
		}
		want := min(lo + min_run, n)
		for ; hi < want; hi += 1 {
			pivot := a[hi]
			l, r := lo, hi
			for l < r {
				m := int(uint(l + r) >> 1)
				if greater(ctx, a[m], pivot) or_return { r = m } else { l = m + 1 }
			}
			for i := hi; i > l; i -= 1 { a[i] = a[i - 1] }
			a[l] = pivot
		}
		runs[n_runs] = {lo, hi - lo}
		n_runs += 1
		lo = hi
		for n_runs > 1 {
			i := n_runs - 2
			if (i > 0 && runs[i - 1].len <= runs[i].len + runs[i + 1].len) || (i > 1 && runs[i - 2].len <= runs[i - 1].len + runs[i].len) {
				if runs[i - 1].len < runs[i + 1].len { i -= 1 }
			} else if runs[i].len > runs[i + 1].len && lo < n {
				break
			}
			merge_runs(ctx, a, runs[i].start, runs[i].len, runs[i + 1].len, tmp, greater) or_return
			runs[i].len += runs[i + 1].len
			if i == n_runs - 3 { runs[i + 1] = runs[i + 2] }
			n_runs -= 1
		}
	}
	return true
}

@(private="file")
merge_runs :: proc "contextless" (ctx: ^$C, base: [^]$T, start, na, nb: int, tmp: [^]T, $greater: proc "contextless" (ctx: ^C, x, y: T) -> (bool, bool)) -> (ok: bool) {
	a, b := base[start:], base[start + na:]
	if !(greater(ctx, a[na - 1], b[0]) or_return) { return true }
	if na <= nb {
		mem.copy_non_overlapping(tmp, a, na * size_of(T))
		i, j, k := 0, 0, 0
		for i < na && j < nb {
			if greater(ctx, tmp[i], b[j]) or_return { a[k] = b[j]; j += 1 } else { a[k] = tmp[i]; i += 1 }
			k += 1
		}
		mem.copy_non_overlapping(a[k:], tmp[i:], (na - i) * size_of(T))
	} else {
		mem.copy_non_overlapping(tmp, b, nb * size_of(T))
		i, j, k := na - 1, nb - 1, na + nb - 1
		for i >= 0 && j >= 0 {
			if greater(ctx, a[i], tmp[j]) or_return { a[k] = a[i]; i -= 1 } else { a[k] = tmp[j]; j -= 1 }
			k -= 1
		}
		mem.copy_non_overlapping(a, tmp, (j + 1) * size_of(T))
	}
	return true
}

sort_stable :: proc(items: []$T, ctx: rawptr, after: proc "contextless" (ctx: rawptr, a, b: ^T) -> bool) {
	sort_erased(raw_data(items), len(items), size_of(T), ctx, transmute(proc "contextless" (ctx, a, b: rawptr) -> bool)after)
}

@(private = "file")
sort_erased :: proc(items: rawptr, n, size: int, ctx: rawptr, after: proc "contextless" (ctx, a, b: rawptr) -> bool) {
	if n < 2 { return }
	base := uintptr(items)
	order := make([]u32, n * 2)
	defer delete(order)
	from, to := order[:n], order[n:]
	for &x, i in from { x = u32(i) }
	for width := 1; width < n; width *= 2 {
		for lo := 0; lo < n; lo += width * 2 {
			mid, hi := min(lo + width, n), min(lo + width * 2, n)
			i, j := lo, mid
			for k in lo ..< hi {
				if i < mid && (j == hi || !after(ctx, rawptr(base + uintptr(int(from[i]) * size)), rawptr(base + uintptr(int(from[j]) * size)))) {
					to[k] = from[i]
					i += 1
				} else {
					to[k] = from[j]
					j += 1
				}
			}
		}
		from, to = to, from
	}
	copied := make([]u8, n * size)
	defer delete(copied)
	mem.copy_non_overlapping(raw_data(copied), items, n * size)
	for at, i in from { mem.copy_non_overlapping(rawptr(base + uintptr(i * size)), &copied[int(at) * size], size) }
}
