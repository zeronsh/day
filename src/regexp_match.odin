package day

import "base:intrinsics"
import "core:simd"

Re_Op :: #type proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr

RE_WIDE_INDEX :: 256
RE_END_INDEX :: 257
RE_STACK_MARGIN :: 16
RE_TOO_COMPLEX :: uintptr(1)
RE_SPENT :: uintptr(2)
RE_FIXED_REGS :: 4 when EMBED else 3

Re_Bits :: [5]u64

Re_Class :: struct #align (16) {
	bits:     Re_Bits,
	n_wide:   u32,
	n_astral: u32,
	low_rows, high_rows: [16]u8,
	wide:     [^]u16,
	astral:   [^]u32,
	pages:    [^]u8,
	blocks:   [^][4]u64,
}

RE_NARROW_CLASS :: int(offset_of(Re_Class, wide))

Re_Scan_Kind :: enum u8 { One, Few, Inside, Outside, Set, Never, Always, Points, Line, Pair, Two_Sets }

@(private="file")
Vec :: #simd[16]u8
@(private="file")
Vec16 :: #simd[8]u16

@(private="file")
bit :: #force_inline proc "contextless" (bits: ^Re_Bits, i: u32) -> bool { return bits[i >> 6] >> (i & 63) & 1 != 0 }

@(private="file")
class_bits :: #force_inline proc "contextless" (word: u64) -> ^Re_Bits { return (^Re_Bits)(uintptr(word)) }

@(private="file")
index_at :: #force_inline proc "contextless" (p, end: [^]$T) -> u32 {
	if p == end { return RE_END_INDEX }
	when T == u8 { return u32(p[0]) } else { return min(u32(p[0]), RE_WIDE_INDEX) }
}

@(private="file")
wide_has :: proc "contextless" (class: ^Re_Class, c: u32) -> bool {
	if class.pages != nil {
		block := &class.blocks[class.pages[c >> 8]]
		return block[c >> 6 & 3] >> (c & 63) & 1 != 0
	}
	lo, hi := u32(0), class.n_wide
	for lo < hi {
		mid := (lo + hi) / 2
		if u32(class.wide[mid]) <= c { lo = mid + 1 } else { hi = mid }
	}
	return lo & 1 != 0
}

@(private="file")
class_has_unit :: #force_inline proc "contextless" (class: ^Re_Class, c: $T) -> bool {
	when T == u16 { if c >= 256 { return wide_has(class, u32(c)) } }
	return class.bits[c >> 6] >> (c & 63) & 1 != 0
}

@(private="file")
class_has_point :: proc "contextless" (class: ^Re_Class, c: u32) -> bool {
	if c < 0x10000 { return class_has_unit(class, u16(c)) }
	lo, hi := u32(0), class.n_astral
	for lo < hi {
		mid := (lo + hi) / 2
		if class.astral[mid] <= c { lo = mid + 1 } else { hi = mid }
	}
	return lo & 1 != 0
}

@(private="file")
is_lead :: #force_inline proc "contextless" (c: u16) -> bool { return c & 0xfc00 == 0xd800 }
@(private="file")
is_trail :: #force_inline proc "contextless" (c: u16) -> bool { return c & 0xfc00 == 0xdc00 }

@(private="file")
splits_pair :: #force_inline proc "contextless" (p, end, start: [^]u16) -> bool {
	return uintptr(p) > uintptr(start) && p != end && is_trail(p[0]) && is_lead(p[-1])
}

@(private="file")
point_at :: #force_inline proc "contextless" (p, end: [^]u16) -> (c: u32, width: int) {
	c = u32(p[0])
	if is_lead(p[0]) && p[1:] != end && is_trail(p[1]) { return 0x10000 + (c - 0xd800) << 10 + (u32(p[1]) - 0xdc00), 2 }
	return c, 1
}

@(private="file")
is_newline :: #force_inline proc "contextless" (c: $T) -> bool {
	when T == u8 { return c == 10 || c == 13 } else { return c == 10 || c == 13 || c & 0xfffe == 0x2028 }
}

@(private="file")
is_stop :: #force_inline proc "contextless" ($T: typeid, $K: Re_Scan_Kind, operand: u64, c: T) -> bool {
	when K == .One { return c == T(operand) }
	else when K == .Few { return c == T(operand) || c == T(operand >> 16) || c == T(operand >> 32) || c == T(operand >> 48) }
	else when K == .Inside { return c - T(operand) <= T(operand >> 32) }
	else when K == .Outside { return c - T(operand) > T(operand >> 32) }
	else when K == .Set { return class_has_unit((^Re_Class)(uintptr(operand)), c) }
	else when K == .Never { return false }
	else { return true }
}

@(private="file")
load :: #force_inline proc "contextless" ($V: typeid, p: rawptr) -> V { return intrinsics.unaligned_load((^V)(p)) }

@(private="file")
stop_lanes :: #force_inline proc "contextless" ($V, $T: typeid, $K: Re_Scan_Kind, operand: u64, p: [^]T) -> V {
	v := transmute(V)load_past_end(p)
	when K == .One { return transmute(V)simd.lanes_eq(v, V(T(operand))) }
	else when K == .Few {
		return transmute(V)(simd.lanes_eq(v, V(T(operand))) | simd.lanes_eq(v, V(T(operand >> 16))) | simd.lanes_eq(v, V(T(operand >> 32))) | simd.lanes_eq(v, V(T(operand >> 48))))
	}
	else when K == .Inside { return transmute(V)simd.lanes_le(v - V(T(operand)), V(T(operand >> 32))) }
	else when K == .Outside { return transmute(V)simd.lanes_gt(v - V(T(operand)), V(T(operand >> 32))) }
	else { return transmute(V)set_lanes((^Re_Class)(uintptr(operand)), transmute(Vec)v) }
}

@(private="file")
set_lanes :: #force_inline proc "contextless" (class: ^Re_Class, v: Vec) -> Vec {
	low := v & Vec(15)
	row := simd.runtime_swizzle(Vec{1, 2, 4, 8, 16, 32, 64, 128, 1, 2, 4, 8, 16, 32, 64, 128}, simd.shr(v, Vec(4)))
	members := simd.select(simd.lanes_ge(v, Vec(128)), simd.runtime_swizzle(transmute(Vec)class.high_rows, low), simd.runtime_swizzle(transmute(Vec)class.low_rows, low))
	return transmute(Vec)simd.lanes_ne(members & row, Vec(0))
}

@(private="file")
first_lane :: #force_inline proc "contextless" (mask: $V) -> (index: int, found: bool) {
	when V == Vec {
		when ODIN_ARCH == .amd64 {
			bits := transmute(u16)simd.extract_msbs(mask)
			return int(intrinsics.count_trailing_zeros(bits)), bits != 0
		} else {
			bits := transmute(u64)(#simd[8]u8)(simd.shr(transmute(#simd[8]u16)mask, (#simd[8]u16)(4)))
			return int(intrinsics.count_trailing_zeros(bits) >> 2), bits != 0
		}
	} else {
		bits := transmute(u64)(#simd[8]u8)(mask)
		return int(intrinsics.count_trailing_zeros(bits) >> 3), bits != 0
	}
}

@(private="file")
lane_bits :: #force_inline proc "contextless" (mask: Vec) -> u64 {
	when ODIN_ARCH == .amd64 { return u64(transmute(u16)simd.extract_msbs(mask)) } else {
		return transmute(u64)(#simd[8]u8)(simd.shr(transmute(#simd[8]u16)mask, (#simd[8]u16)(4))) & 0x1111_1111_1111_1111
	}
}
@(private="file")
LANE_SHIFT :: 0 when ODIN_ARCH == .amd64 else 2

@(private="file")
last_lane :: #force_inline proc "contextless" (mask: Vec) -> (index: int, found: bool) {
	when ODIN_ARCH == .amd64 {
		bits := transmute(u16)simd.extract_msbs(mask)
		return 15 - int(intrinsics.count_leading_zeros(bits)), bits != 0
	} else {
		bits := transmute(u64)(#simd[8]u8)(simd.shr(transmute(#simd[8]u16)mask, (#simd[8]u16)(4)))
		return 15 - int(intrinsics.count_leading_zeros(bits) >> 2), bits != 0
	}
}

@(private="file")
run_before :: #force_no_inline proc "contextless" ($T: typeid, class: ^Re_Class, p, end: [^]T) -> [^]T {
	LANES :: 16 / size_of(T)
	q := end
	for uintptr(q) - uintptr(p) >= 16 {
		v := load(Vec, q[-LANES:])
		when T == u8 {
			if i, found := last_lane(transmute(Vec)simd.lanes_eq(set_lanes(class, v), Vec(0))); found { return q[i + 1 - LANES:] }
		} else {
			members := simd.lanes_ne(transmute(Vec16)set_lanes(class, v) & Vec16(0xff), Vec16(0)) & simd.lanes_lt(transmute(Vec16)v, Vec16(256))
			if _, found := first_lane(transmute(Vec)simd.lanes_eq(members, Vec16(0))); found {
				for i in 1 ..= LANES { if !class_has_unit(class, q[-i]) { return q[1 - i:] } }
			}
		}
		q = q[-LANES:]
	}
	for q != p && class_has_unit(class, q[-1]) { q = q[-1:] }
	return q
}

@(private="file")
WARMUP :: 2
@(private="file")
WIDE_WARMUP :: 6

@(private="file")
find_wide_stop :: proc "contextless" (class: ^Re_Class, from, end: [^]u16) -> [^]u16 {
	p := from
	#unroll for _ in 0 ..< WIDE_WARMUP {
		if p == end || class_has_unit(class, p[0]) { return p }
		p = p[1:]
	}
	above := Vec16(class.n_wide == 0 ? 0 : 0xffff)
	for {
		for ; p != end && p[0] >= 256; p = p[1:] { if wide_has(class, u32(p[0])) { return p } }
		for {
			if uintptr(p) >= uintptr(end) { return end }
			v := transmute(Vec16)load_past_end(p)
			members := simd.lanes_ne(transmute(Vec16)set_lanes(class, transmute(Vec)v) & Vec16(0xff), Vec16(0))
			i, found := first_lane(transmute(Vec16)simd.select(simd.lanes_gt(v, Vec16(255)), above, transmute(Vec16)members))
			if !found { p = p[8:]; continue }
			p = p[i:]
			if uintptr(p) >= uintptr(end) { return end }
			if p[0] < 256 { return p }
			break
		}
	}
}

@(private="file")
BLOCK :: 64

@(private="file")
skip_unit :: #force_no_inline proc "contextless" ($T: typeid, value, mask: T, from, stop: [^]T) -> [^]T {
	N :: BLOCK / size_of(T)
	V :: #simd[N]T
	v, m := V(value), V(mask)
	p := from
	for ; uintptr(stop) - uintptr(p) >= 4 * BLOCK; p = p[4 * N:] {
		near := simd.min((load(V, p) | m) ~ v, (load(V, p[N:]) | m) ~ v)
		next := simd.min((load(V, p[2 * N:]) | m) ~ v, (load(V, p[3 * N:]) | m) ~ v)
		if simd.reduce_or(transmute(#simd[BLOCK / 8]u64)simd.lanes_eq(simd.min(near, next), V(0))) != 0 { break }
	}
	return p
}

@(private="file")
skip_pairs :: #force_no_inline proc "contextless" ($T: typeid, pair: ^Re_Pair, from, stop: [^]T) -> [^]T {
	V :: #simd[BLOCK / size_of(T)]T
	a, b := int(pair.offsets[0]), int(pair.offsets[1])
	if a == b { return skip_unit(T, T(pair.values[0]), T(pair.masks[0]), from[a:], stop[a:])[-a:] }
	va, vb, ma, mb := V(T(pair.values[0])), V(T(pair.values[1])), V(T(pair.masks[0])), V(T(pair.masks[1]))
	p := from
	for ; uintptr(stop) - uintptr(p) >= BLOCK; p = p[BLOCK / size_of(T):] {
		hits := simd.lanes_eq(load(V, p[a:]) | ma, va) & simd.lanes_eq(load(V, p[b:]) | mb, vb)
		if simd.reduce_or(transmute(#simd[BLOCK / 8]u64)hits) != 0 { break }
	}
	return p
}

@(private="file")
find_stop :: #force_inline proc "contextless" ($T: typeid, $K: Re_Scan_Kind, operand: u64, from, end: [^]T) -> [^]T {
	p := from
	when K == .Never { return end }
	else when K == .Always { return p }
	else when K == .Set && T == u16 {
		return find_wide_stop((^Re_Class)(uintptr(operand)), p, end)
	} else {
		V :: Vec when T == u8 else Vec16
		LANES :: 16 / size_of(T)
		when WARMUP > 0 {
			#unroll for _ in 0 ..< WARMUP {
				if p == end || is_stop(T, K, operand, p[0]) { return p }
				p = p[1:]
			}
		}
		when K == .One { far := p[BLOCK / size_of(T):] }
		for {
			when K == .One { if p == far { if p = skip_unit(T, T(operand), 0, p, end); p == end { return end } } }
			if i, found := first_lane(stop_lanes(V, T, K, operand, p)); found { return ([^]T)(min(uintptr(p[i:]), uintptr(end))) }
			p = p[LANES:]
			if uintptr(p) >= uintptr(end) { return end }
		}
	}
}

Re_Pair :: struct { offsets: [2]u32, values, masks: [2]u16, last: u32 }

RE_TEXT_MAX :: 64

Re_Direct :: enum u8 { None, Unit, Run, Text }

Re_Text :: struct { using pair: Re_Pair, length: u32 }

@(private="file")
same_text :: #force_inline proc "contextless" (p, values, masks: [^]u8, n: int) -> bool {
	differs :: #force_inline proc "contextless" ($W: typeid, p, values, masks: [^]u8, i: int) -> W {
		return (load(W, p[i:]) | load(W, masks[i:])) ~ load(W, values[i:])
	}
	if n >= 8 {
		for i := 0; i + 8 < n; i += 8 { if differs(u64, p, values, masks, i) != 0 { return false } }
		return differs(u64, p, values, masks, n - 8) == 0
	}
	if n >= 4 { return differs(u32, p, values, masks, 0) | differs(u32, p, values, masks, n - 4) == 0 }
	return differs(u16, p, values, masks, 0) | differs(u16, p, values, masks, n - 2) == 0
}

re_find_direct :: #force_inline proc "contextless" (direct: Re_Direct, operand: uintptr, p, end: [^]u8) -> (from, to: [^]u8) {
	if direct == .Text { return find_text(operand, p, end) }
	return find_run(operand, direct == .Run, p, end)
}

@(private="file")
find_text :: #force_no_inline proc "contextless" (operand: uintptr, p, end: [^]u8) -> (from, to: [^]u8) {
	text := (^Re_Text)(operand)
	n := int(text.length)
	values := ([^]u8)(operand + size_of(Re_Text))
	for at := p; int(uintptr(end) - uintptr(at)) >= n; at = from[1:] {
		from = find_start(u8, .Pair, u64(operand), at, end, nil)
		if from == nil { return }
		if n <= 2 || same_text(from, values, values[n:], n) { return from, from[n:] }
	}
	return nil, nil
}

@(private="file")
find_run :: #force_no_inline proc "contextless" (operand: uintptr, whole: bool, p, end: [^]u8) -> (from, to: [^]u8) {
	class := (^Re_Class)(operand)
	from = find_stop(u8, .Set, u64(operand), p, end)
	if from == end { return nil, nil }
	to = from[1:]
	if !whole || to == end || !class_has_unit(class, to[0]) { return from, to }
	for to = to[1:]; uintptr(to) < uintptr(end); to = to[16:] {
		if i, found := first_lane(transmute(Vec)simd.lanes_eq(set_lanes(class, transmute(Vec)load_past_end(to)), Vec(0))); found { return from, ([^]u8)(min(uintptr(to[i:]), uintptr(end))) }
	}
	return from, end
}

Re_Copy :: struct { from, to, last: [^]u8 }

re_replace_units :: proc "contextless" (operand: uintptr, end, room: [^]u8, text: #simd[16]u8, length: int, c: ^Re_Copy) {
	put :: #force_inline proc "contextless" (p: rawptr, v: Vec) { intrinsics.unaligned_store((^Vec)(p), v) }
	class := (^Re_Class)(operand)
	p, out := c.from, c.to
	for uintptr(end) - uintptr(p) >= 32 {
		v := load(Vec, p)
		hits := lane_bits(set_lanes(class, v))
		if int(uintptr(room) - uintptr(out)) < 32 + int(intrinsics.count_ones(hits)) * length { break }
		put(out, v)
		at := 0
		for ; hits != 0; hits &= hits - 1 {
			i := int(intrinsics.count_trailing_zeros(hits)) >> LANE_SHIFT
			out = out[i - at:]
			put(out, text)
			out = out[length:]
			at = i + 1
			c.last = p[i:]
			put(out, load(Vec, p[at:]))
		}
		out = out[16 - at:]
		p = p[16:]
	}
	c.from, c.to = p, out
}

@(private="file")
find_start :: #force_inline proc "contextless" ($T: typeid, $K: Re_Scan_Kind, operand: u64, from, end, start: [^]T) -> [^]T {
	p := from
	V :: Vec when T == u8 else Vec16
	LANES :: 16 / size_of(T)
	when K == .Line {
		if p == start { return p }
		p = p[-1:]
		when T == u8 { p = find_stop(T, .Few, 0x000d_000a_000d_000a, p, end) } else { p = find_stop(T, .Few, 0x2029_2028_000d_000a, p, end) }
		return p == end ? nil : p[1:]
	} else when K == .Pair {
		pair := (^Re_Pair)(uintptr(operand))
		a, b := int(pair.offsets[0]), int(pair.offsets[1])
		va, vb, ma, mb := T(pair.values[0]), T(pair.values[1]), T(pair.masks[0]), T(pair.masks[1])
		stop := end[-int(pair.last):]
		far := p[BLOCK / size_of(T):]
		for ; uintptr(p) < uintptr(stop); p = p[LANES:] {
			if p == far { if p = skip_pairs(T, pair, p, stop); uintptr(p) >= uintptr(stop) { break } }
			hit := simd.lanes_eq(transmute(V)load_past_end(p[a:]) | V(ma), V(va)) & simd.lanes_eq(transmute(V)load_past_end(p[b:]) | V(mb), V(vb))
			if i, found := first_lane(transmute(V)hit); found { return uintptr(p[i:]) < uintptr(stop) ? p[i:] : nil }
		}
		return nil
	} else when K == .Two_Sets {
		first, second := (^Re_Class)(uintptr(operand)), (^Re_Class)(uintptr(operand) + uintptr(RE_NARROW_CLASS))
		stop := end[-1:]
		when T == u8 {
			for ; uintptr(p) < uintptr(stop); p = p[16:] {
				if i, found := first_lane(set_lanes(first, transmute(Vec)load_past_end(p)) & set_lanes(second, transmute(Vec)load_past_end(p[1:]))); found { return uintptr(p[i:]) < uintptr(stop) ? p[i:] : nil }
			}
		} else {
			for ; uintptr(p) < uintptr(stop); p = p[1:] { if class_has_unit(first, p[0]) && class_has_unit(second, p[1]) { return p } }
		}
		return nil
	} else when K == .Always {
		return p
	} else {
		p = find_stop(T, K, operand, p, end)
		return p == end ? nil : p
	}
}

@(private="file")
op_at :: #force_inline proc "contextless" (pc: [^]u64) -> Re_Op { return transmute(Re_Op)pc[0] }
@(private="file")
to_pc :: #force_inline proc "contextless" (word: u64) -> [^]u64 { return ([^]u64)(uintptr(word)) }
@(private="file")
to_ptr :: #force_inline proc "contextless" (word: u64) -> rawptr { return rawptr(uintptr(word)) }
@(private="file")
to_word :: #force_inline proc "contextless" (p: rawptr) -> u64 { return u64(uintptr(p)) }
@(private="file")
is_full :: #force_inline proc "contextless" (bt: [^]u64, limit: rawptr) -> bool { return intrinsics.expect(uintptr(bt) > uintptr(limit), false) }
@(private="file")
is_spent :: #force_inline proc "contextless" (regs: [^]u64) -> bool {
	regs[-2] -= 1
	return intrinsics.expect(regs[-2] == 0, false)
}

RE_SCAN_PER_FUEL :: 6
RE_LONG_SPAN :: 1024

@(private="file")
is_spent_on_scan :: #force_inline proc "contextless" (regs: [^]u64, from, to: rawptr) -> bool {
	length := uintptr(to) - uintptr(from)
	if intrinsics.expect(length <= RE_LONG_SPAN, true) { return false }
	cost := u64(length) >> RE_SCAN_PER_FUEL
	if cost >= regs[-2] { return true }
	regs[-2] -= cost
	return false
}

@(private="file")
spent :: #force_no_inline proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
	when EMBED { if refuel(regs, RE_PORTION) { return #must_tail op_at(pc)(pc[1:], p, end, start, bt, regs, limit) } }
	return rawptr(RE_SPENT)
}

@(private="file")
overrun :: #force_no_inline proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
	when EMBED {
		portion := u64(uintptr(end) - uintptr(start)) >> RE_SCAN_PER_FUEL + RE_PORTION
		if refuel(regs, portion) { return #must_tail op_at(pc)(pc[1:], p, end, start, bt, regs, limit) }
	}
	return rawptr(RE_SPENT)
}

when EMBED {
	RE_PORTION :: min(256, RE_FUEL)
	RE_STARTS :: 64
	@(private="file")
	refuel :: #force_inline proc "contextless" (regs: [^]u64, portion: u64) -> bool {
		ctx := (^Re_Context)(to_ptr(regs[-1]))
		if ctx.fuel <= portion || interrupt_pending(ctx.vm) { return false }
		if ctx.fuel != max(u64) { ctx.fuel -= portion }
		regs[-2] = portion
		return true
	}
	@(private="file")
	restart :: #force_no_inline proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		if interrupt_pending((^Re_Context)(to_ptr(regs[-1])).vm) { return rawptr(RE_SPENT) }
		regs[-4] = RE_STARTS
		return #must_tail op_at(pc)(pc[1:], p, end, start, bt, regs, limit)
	}
}
@(private="file")
push :: #force_inline proc "contextless" (bt: [^]u64, data: $D, pc: $P) -> [^]u64 {
	when D == u64 { bt[0] = data } else { bt[0] = to_word(data) }
	when P == u64 { bt[1] = pc } else { bt[1] = to_word(pc) }
	return bt[2:]
}

re_op_fail :: proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
	q := to_pc(bt[-1])
	return #must_tail op_at(q)(q[1:], to_ptr(bt[-2]), end, start, bt[-2:], regs, limit)
}

re_op_no_match :: proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr { return nil }
re_op_match :: proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr { return p }

@(private="file")
grow :: #force_no_inline proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
	limit := re_grow_stack((^Re_Context)(to_ptr(regs[-1])))
	if limit == nil { return rawptr(RE_TOO_COMPLEX) }
	return #must_tail op_at(pc)(pc[1:], p, end, start, bt, regs, limit)
}

re_op_jump :: proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
	q := to_pc(pc[0])
	return #must_tail op_at(q)(q[1:], p, end, start, bt, regs, limit)
}

re_op_char :: proc "contextless" ($T: typeid, $MASKED: bool) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		s := ([^]T)(p)
		when MASKED { WORDS :: 2 } else { WORDS :: 1 }
		if p != end {
			when MASKED { hit := s[0] | T(pc[1]) == T(pc[0]) } else { hit := s[0] == T(pc[0]) }
			if hit { return #must_tail op_at(pc[WORDS:])(pc[WORDS + 1:], s[1:], end, start, bt, regs, limit) }
		}
		q := to_pc(bt[-1])
		return #must_tail op_at(q)(q[1:], to_ptr(bt[-2]), end, start, bt[-2:], regs, limit)
	}
}

re_op_string :: proc "contextless" ($W: typeid, $MASKED: bool) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		when MASKED { WORDS :: 5 } else { WORDS :: 3 }
		n := uintptr(pc[0])
		if uintptr(end) - uintptr(p) >= n {
			a, b := load(W, p), load(W, rawptr(uintptr(p) + n - size_of(W)))
			when MASKED { a |= W(pc[3]); b |= W(pc[4]) }
			if (a ~ W(pc[1])) | (b ~ W(pc[2])) == 0 {
				return #must_tail op_at(pc[WORDS:])(pc[WORDS + 1:], rawptr(uintptr(p) + n), end, start, bt, regs, limit)
			}
		}
		q := to_pc(bt[-1])
		return #must_tail op_at(q)(q[1:], to_ptr(bt[-2]), end, start, bt[-2:], regs, limit)
	}
}

re_op_long_string :: proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
	n := uintptr(pc[0])
	if uintptr(end) - uintptr(p) >= n {
		values, masks := uintptr(pc[1]), uintptr(pc[2])
		diff := u64(0)
		for i := uintptr(0); i + 8 < n && diff == 0; i += 8 {
			diff = (load(u64, rawptr(uintptr(p) + i)) | load(u64, rawptr(masks + i))) ~ load(u64, rawptr(values + i))
		}
		i := n - 8
		diff |= (load(u64, rawptr(uintptr(p) + i)) | load(u64, rawptr(masks + i))) ~ load(u64, rawptr(values + i))
		if diff == 0 { return #must_tail op_at(pc[3:])(pc[4:], rawptr(uintptr(p) + n), end, start, bt, regs, limit) }
	}
	q := to_pc(bt[-1])
	return #must_tail op_at(q)(q[1:], to_ptr(bt[-2]), end, start, bt[-2:], regs, limit)
}

re_op_unit :: proc "contextless" ($T: typeid, $K: Re_Scan_Kind) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		s := ([^]T)(p)
		if p != end && !is_stop(T, K, pc[0], s[0]) { return #must_tail op_at(pc[1:])(pc[2:], s[1:], end, start, bt, regs, limit) }
		q := to_pc(bt[-1])
		return #must_tail op_at(q)(q[1:], to_ptr(bt[-2]), end, start, bt[-2:], regs, limit)
	}
}

re_op_optional_unit :: proc "contextless" ($T: typeid, $K: Re_Scan_Kind) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		s := ([^]T)(p)
		if p != end && !is_stop(T, K, pc[0], s[0]) { return #must_tail op_at(pc[1:])(pc[2:], s[1:], end, start, bt, regs, limit) }
		return #must_tail op_at(pc[1:])(pc[2:], p, end, start, bt, regs, limit)
	}
}

re_op_peek :: proc "contextless" ($T: typeid, $K: Re_Scan_Kind, $BEHIND, $NEGATED: bool) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		s := ([^]T)(p)
		when BEHIND { hit := p != start && !is_stop(T, K, pc[0], s[-1]) } else { hit := p != end && !is_stop(T, K, pc[0], s[0]) }
		if hit != NEGATED { return #must_tail op_at(pc[1:])(pc[2:], p, end, start, bt, regs, limit) }
		q := to_pc(bt[-1])
		return #must_tail op_at(q)(q[1:], to_ptr(bt[-2]), end, start, bt[-2:], regs, limit)
	}
}

re_op_repeat_unit :: proc "contextless" ($T: typeid, $K: Re_Scan_Kind) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		s := ([^]T)(p)
		n := uintptr(pc[1])
		if uintptr(end) - uintptr(p) >= n * size_of(T) {
			i := uintptr(0)
			for i < n && !is_stop(T, K, pc[0], s[i]) { i += 1 }
			if is_spent_on_scan(regs, p, s[i:]) { return #must_tail overrun(pc[-1:], p, end, start, bt, regs, limit) }
			if i == n { return #must_tail op_at(pc[2:])(pc[3:], s[n:], end, start, bt, regs, limit) }
		}
		q := to_pc(bt[-1])
		return #must_tail op_at(q)(q[1:], to_ptr(bt[-2]), end, start, bt[-2:], regs, limit)
	}
}

re_op_point :: proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
	s := ([^]u16)(p)
	if p != end {
		c, width := point_at(s, ([^]u16)(end))
		if class_has_point((^Re_Class)(to_ptr(pc[0])), c) { return #must_tail op_at(pc[1:])(pc[2:], s[width:], end, start, bt, regs, limit) }
	}
	q := to_pc(bt[-1])
	return #must_tail op_at(q)(q[1:], to_ptr(bt[-2]), end, start, bt[-2:], regs, limit)
}

@(private="file")
span_end :: #force_inline proc "contextless" ($T: typeid, $K: Re_Scan_Kind, operand, max_count: u64, p, end: [^]T) -> [^]T {
	stop := end
	if u64(uintptr(end) - uintptr(p)) > max_count * size_of(T) { stop = p[max_count:] }
	return find_stop(T, K, operand, p, stop)
}

@(private="file")
span_points :: proc "contextless" (class: ^Re_Class, max_count: u64, p, end: [^]u16) -> [^]u16 {
	e := p
	for left := max_count; e != end && left > 0; left -= 1 {
		c, width := point_at(e, end)
		if !class_has_point(class, c) { break }
		e = e[width:]
	}
	return e
}

re_op_span :: proc "contextless" ($T: typeid, $K: Re_Scan_Kind) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		s := ([^]T)(p)
		e := span_end(T, K, pc[0], pc[2], s, ([^]T)(end))
		length := uintptr(e) - uintptr(p)
		if is_spent_on_scan(regs, p, e) { return #must_tail overrun(pc[-1:], p, end, start, bt, regs, limit) }
		if length >= uintptr(pc[1]) * size_of(T) { return #must_tail op_at(pc[3:])(pc[4:], e, end, start, bt, regs, limit) }
		q := to_pc(bt[-1])
		return #must_tail op_at(q)(q[1:], to_ptr(bt[-2]), end, start, bt[-2:], regs, limit)
	}
}

re_op_skip :: proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
	regs[pc[0]] = to_word(p)
	return #must_tail op_at(pc[1:])(pc[2:], p, end, start, bt, regs, limit)
}

@(private="file")
retreat :: #force_inline proc "contextless" ($T: typeid, $POINTS: bool, e, low, end: [^]T, follow: u64) -> ([^]T, bool) {
	e := e
	bits := class_bits(follow)
	for {
		if bit(bits, index_at(e, end)) {
			when POINTS { if splits_pair(e, end, low) { e = e[-1:]; continue } }
			return e, true
		}
		if e == low { return e, false }
		e = e[-1:]
	}
}

re_op_span_push :: proc "contextless" ($T: typeid, $K: Re_Scan_Kind, $POINTS: bool) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		if is_full(bt, limit) { return #must_tail grow(pc[-1:], p, end, start, bt, regs, limit) }
		s := ([^]T)(p)
		when K == .Points {
			e := span_points((^Re_Class)(to_ptr(pc[0])), pc[2], ([^]u16)(s), ([^]u16)(end))
			low := s
			missing := pc[1]
			for missing > 0 && low != e {
				_, width := point_at(([^]u16)(low), ([^]u16)(end))
				low = low[width:]
				missing -= 1
			}
			enough := missing == 0
		} else {
			e := span_end(T, K, pc[0], pc[2], s, ([^]T)(end))
			low := s[pc[1]:]
			enough := uintptr(e) >= uintptr(low)
		}
		if is_spent_on_scan(regs, p, e) { return #must_tail overrun(pc[-1:], p, end, start, bt, regs, limit) }
		if enough {
			when POINTS { if splits_pair(low, ([^]T)(end), s) { low = low[1:] } }
			found: bool
			regs[pc[3]] = to_word(e)
			e, found = retreat(T, POINTS, e, low, ([^]T)(end), pc[4])
			if found {
				if e == low { return #must_tail op_at(pc[7:])(pc[8:], e, end, start, bt, regs, limit) }
				bt[0] = to_word(low)
				bt[1] = to_word(e)
				bt[2] = to_word(pc[5:])
				return #must_tail op_at(pc[7:])(pc[8:], e, end, start, bt[3:], regs, limit)
			}
		}
		q := to_pc(bt[-1])
		return #must_tail op_at(q)(q[1:], to_ptr(bt[-2]), end, start, bt[-2:], regs, limit)
	}
}

re_op_span_retry :: proc "contextless" ($T: typeid, $POINTS: bool) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		low := ([^]T)(to_ptr(bt[-1]))
		e, found := retreat(T, POINTS, ([^]T)(p)[-1:], low, ([^]T)(end), pc[0])
		if found && is_spent(regs) { return #must_tail spent(pc[-1:], p, end, start, bt, regs, limit) }
		if is_spent_on_scan(regs, e, p) { return #must_tail overrun(pc[-1:], p, end, start, bt, regs, limit) }
		if found {
			if e == low { return #must_tail op_at(pc[1:])(pc[2:], e, end, start, bt[-1:], regs, limit) }
			return #must_tail op_at(pc[1:])(pc[2:], e, end, start, push(bt, e, pc[-1:]), regs, limit)
		}
		q := to_pc(bt[-2])
		return #must_tail op_at(q)(q[1:], to_ptr(bt[-3]), end, start, bt[-3:], regs, limit)
	}
}

re_op_lazy :: proc "contextless" ($T: typeid, $K: Re_Scan_Kind, $RESUME: bool) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		when RESUME {
			if is_spent(regs) { return #must_tail spent(pc[-1:], p, end, start, bt, regs, limit) }
			ops := pc[-5:]
			s := ([^]T)(p)[1:]
			when T == u16 {
				if s[-1] >= 256 && !wide_has((^Re_Class)(to_ptr(ops[2])), u32(s[-1])) {
					q := to_pc(bt[-1])
					return #must_tail op_at(q)(q[1:], to_ptr(bt[-2]), end, start, bt[-2:], regs, limit)
				}
			}
		} else {
			if is_full(bt, limit) { return #must_tail grow(pc[-1:], p, end, start, bt, regs, limit) }
			ops := pc
			s := ([^]T)(p)
		}
		e := find_stop(T, K, ops[0], s, ([^]T)(end))
		if is_spent_on_scan(regs, p, e) { return #must_tail overrun(pc[-1:], p, end, start, bt, regs, limit) }
		i := index_at(e, ([^]T)(end))
		if bit(class_bits(ops[1]), i) {
			if bit(class_bits(ops[2]), i) { return #must_tail op_at(ops[5:])(ops[6:], e, end, start, push(bt, e, ops[4:]), regs, limit) }
			return #must_tail op_at(ops[5:])(ops[6:], e, end, start, bt, regs, limit)
		}
		regs[ops[3]] = to_word(e)
		q := to_pc(bt[-1])
		return #must_tail op_at(q)(q[1:], to_ptr(bt[-2]), end, start, bt[-2:], regs, limit)
	}
}

re_op_capture :: proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
	if is_full(bt, limit) { return #must_tail grow(pc[-1:], p, end, start, bt, regs, limit) }
	r := pc[0]
	top := push(bt, regs[r], pc[1])
	regs[r] = to_word(p)
	return #must_tail op_at(pc[2:])(pc[3:], p, end, start, top, regs, limit)
}

re_op_capture_straight :: proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
	regs[pc[0]] = to_word(p)
	return #must_tail op_at(pc[1:])(pc[2:], p, end, start, bt, regs, limit)
}

re_op_restore :: proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
	regs[pc[0]] = to_word(p)
	q := to_pc(bt[-1])
	return #must_tail op_at(q)(q[1:], to_ptr(bt[-2]), end, start, bt[-2:], regs, limit)
}

RE_RESTORE_WORDS :: 2

re_op_save :: proc "contextless" ($CLEAR: bool) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		from, to, restore := pc[0], pc[1], pc[2]
		if is_full(bt[2 * (to - from):], limit) { return #must_tail grow(pc[-1:], p, end, start, bt, regs, limit) }
		top := bt
		for r in from ..< to {
			when CLEAR { if regs[r] == 0 { continue } }
			top = push(top, regs[r], restore + (r - from) * RE_RESTORE_WORDS * 8)
			when CLEAR { regs[r] = 0 }
		}
		return #must_tail op_at(pc[3:])(pc[4:], p, end, start, top, regs, limit)
	}
}

re_op_split :: proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
	if is_full(bt, limit) { return #must_tail grow(pc[-1:], p, end, start, bt, regs, limit) }
	if is_spent(regs) { return #must_tail spent(pc[-1:], p, end, start, bt, regs, limit) }
	q := to_pc(pc[0])
	return #must_tail op_at(q)(q[1:], p, end, start, push(bt, p, pc[1]), regs, limit)
}

@(private="file")
memo_bit :: #force_inline proc "contextless" ($T: typeid, $COUNTED: bool, ops: [^]u64, p, start: rawptr, regs: [^]u64) -> (word: ^u64, mask: u64) {
	i := u64(uintptr(p) - uintptr(start)) / size_of(T) * ops[1] + ops[0]
	when COUNTED { i += min(regs[ops[2]], ops[3]) }
	return &to_pc(regs[-3])[i >> 6], 1 << (i & 63)
}

Re_Run :: enum u8 { Lazy, Exclusive, Greedy, Greedy_Points }

@(private="file")
Known :: enum u8 { Unknown, Failed, Single, Several }

@(private="file")
known_run :: #force_no_inline proc "contextless" ($T: typeid, ops: [^]u64, p, end, start: rawptr, regs: [^]u64) -> (e: [^]T, known: Known) {
	class, s, minimum, kind := (^Re_Class)(to_ptr(ops[2])), ([^]T)(p), uintptr(ops[3]), Re_Run(ops[4])
	i := uintptr(0)
	for {
		if rawptr(s[i:]) == end || !class_has_unit(class, s[i]) { return nil, .Unknown }
		i += 1
		word, mask := memo_bit(T, false, ops, s[i:], start, regs)
		if word^ & mask != 0 { break }
		if kind == .Lazy { return nil, .Unknown }
	}
	most := i + minimum - 1
	for i < most && rawptr(s[i:]) != end && class_has_unit(class, s[i]) { i += 1 }
	if i < minimum { return nil, .Failed }
	e = s[min(i, most):]
	switch kind {
	case .Lazy: return e, .Single
	case .Exclusive:
		if i < most || rawptr(e) == end || !class_has_unit(class, e[0]) { return nil, .Unknown }
		return nil, .Failed
	case .Greedy, .Greedy_Points:
	}
	low := s[minimum:]
	retry := to_pc(ops[5])
	found: bool
	when T == u16 {
		if kind == .Greedy_Points { e, found = retreat(T, true, e, low, ([^]T)(end), retry[1]) } else { e, found = retreat(T, false, e, low, ([^]T)(end), retry[1]) }
	} else { e, found = retreat(T, false, e, low, ([^]T)(end), retry[1]) }
	return e, found ? .Several : .Failed
}

re_op_memo :: proc "contextless" ($T: typeid, $COUNTED, $RUN: bool) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		if is_full(bt, limit) { return #must_tail grow(pc[-1:], p, end, start, bt, regs, limit) }
		when COUNTED { WORDS :: 4 } else when RUN { WORDS :: 6 } else { WORDS :: 2 }
		word, mask := memo_bit(T, COUNTED, pc, p, start, regs)
		when RUN {
			if word^ & mask == 0 {
				if e, run := known_run(T, pc, p, end, start, regs); run != .Unknown {
					if run == .Failed {
						word^ |= mask
						q := to_pc(bt[-1])
						return #must_tail op_at(q)(q[1:], to_ptr(bt[-2]), end, start, bt[-2:], regs, limit)
					}
					top := push(bt, p, pc[WORDS:])
					q := to_pc(pc[5])
					if run == .Single { return #must_tail op_at(q)(q[1:], e, end, start, top, regs, limit) }
					if low := ([^]T)(p)[pc[3]:]; e != low {
						top[0], top[1], top[2] = to_word(low), to_word(e), to_word(q)
						top = top[3:]
					}
					return #must_tail op_at(q[2:])(q[3:], e, end, start, top, regs, limit)
				}
			}
		}
		if word^ & mask == 0 { return #must_tail op_at(pc[WORDS + 1:])(pc[WORDS + 2:], p, end, start, push(bt, p, pc[WORDS:]), regs, limit) }
		q := to_pc(bt[-1])
		return #must_tail op_at(q)(q[1:], to_ptr(bt[-2]), end, start, bt[-2:], regs, limit)
	}
}

re_op_memo_failed :: proc "contextless" ($T: typeid, $COUNTED: bool) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		word, mask := memo_bit(T, COUNTED, pc[-5 when COUNTED else -3:], p, start, regs)
		word^ |= mask
		q := to_pc(bt[-1])
		return #must_tail op_at(q)(q[1:], to_ptr(bt[-2]), end, start, bt[-2:], regs, limit)
	}
}

re_op_memo_failed_run :: proc "contextless" ($T: typeid) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		ops := pc[-7:]
		for s := ([^]T)(p); ; s = s[1:] {
			word, mask := memo_bit(T, false, ops, s, start, regs)
			if word^ & mask != 0 { break }
			word^ |= mask
			if rawptr(s) == end || !class_has_unit((^Re_Class)(to_ptr(ops[2])), s[0]) { break }
		}
		q := to_pc(bt[-1])
		return #must_tail op_at(q)(q[1:], to_ptr(bt[-2]), end, start, bt[-2:], regs, limit)
	}
}

re_op_split_if :: proc "contextless" ($T: typeid) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		if is_full(bt, limit) { return #must_tail grow(pc[-1:], p, end, start, bt, regs, limit) }
		if is_spent(regs) { return #must_tail spent(pc[-1:], p, end, start, bt, regs, limit) }
		if bit(class_bits(pc[2]), index_at(([^]T)(p), ([^]T)(end))) {
			q := to_pc(pc[0])
			return #must_tail op_at(q)(q[1:], p, end, start, push(bt, p, pc[1]), regs, limit)
		}
		q := to_pc(pc[1])
		return #must_tail op_at(q)(q[1:], p, end, start, bt, regs, limit)
	}
}

re_op_branch :: proc "contextless" ($T: typeid, $REPEATS: bool) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		when REPEATS { if is_spent(regs) { return #must_tail spent(pc[-1:], p, end, start, bt, regs, limit) } }
		if bit(class_bits(pc[2]), index_at(([^]T)(p), ([^]T)(end))) {
			q := to_pc(pc[0])
			return #must_tail op_at(q)(q[1:], p, end, start, bt, regs, limit)
		}
		q := to_pc(pc[1])
		return #must_tail op_at(q)(q[1:], p, end, start, bt, regs, limit)
	}
}

re_op_choose :: proc "contextless" ($T: typeid) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		if is_full(bt, limit) { return #must_tail grow(pc[-1:], p, end, start, bt, regs, limit) }
		if is_spent(regs) { return #must_tail spent(pc[-1:], p, end, start, bt, regs, limit) }
		i := index_at(([^]T)(p), ([^]T)(end))
		if bit(class_bits(pc[2]), i) {
			q := to_pc(pc[0])
			if bit(class_bits(pc[3]), i) {
				return #must_tail op_at(q)(q[1:], p, end, start, push(bt, p, pc[1]), regs, limit)
			}
			return #must_tail op_at(q)(q[1:], p, end, start, bt, regs, limit)
		}
		if bit(class_bits(pc[3]), i) {
			q := to_pc(pc[1])
			return #must_tail op_at(q)(q[1:], p, end, start, bt, regs, limit)
		}
		q := to_pc(bt[-1])
		return #must_tail op_at(q)(q[1:], to_ptr(bt[-2]), end, start, bt[-2:], regs, limit)
	}
}

re_op_dispatch :: proc "contextless" ($T: typeid) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		q := to_pc(pc[1 + int(([^]u8)(to_ptr(pc[0]))[index_at(([^]T)(p), ([^]T)(end))])])
		return #must_tail op_at(q)(q[1:], p, end, start, bt, regs, limit)
	}
}

re_op_words :: proc "contextless" ($T: typeid, $RETRY: bool) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		when RETRY {
			ops, rest := pc[-3:], bt[-1:]
			item := ([^]T)(to_ptr(rest[0]))
			if is_spent(regs) { return #must_tail spent(pc[-1:], p, end, start, bt, regs, limit) }
		} else {
			if is_full(bt, limit) { return #must_tail grow(pc[-1:], p, end, start, bt, regs, limit) }
			ops, rest := pc, bt
			item := ([^]T)(to_ptr(ops[0]))
		}
		s, fold := ([^]T)(p), T(ops[1])
		room := (uintptr(end) - uintptr(p)) / size_of(T)
		for item[0] != 0 {
			n := uintptr(item[0])
			i := uintptr(0)
			if n <= room { for i < n && (s[i] == item[1 + i] || s[i] | fold == item[1 + i] && item[1 + i] - 'a' < 26) { i += 1 } }
			item = item[n + 1:]
			if i < n { continue }
			top := rest
			if item[0] != 0 {
				top[0], top[1], top[2] = to_word(item), to_word(p), to_word(ops[2:])
				top = top[3:]
			}
			return #must_tail op_at(ops[3:])(ops[4:], s[n:], end, start, top, regs, limit)
		}
		q := to_pc(rest[-1])
		return #must_tail op_at(q)(q[1:], to_ptr(rest[-2]), end, start, rest[-2:], regs, limit)
	}
}

RE_SWITCH_BYTES :: 16

re_op_switch :: proc "contextless" ($T: typeid) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		if p != end {
			V :: Vec when T == u8 else Vec16
			if i, found := first_lane(transmute(V)simd.lanes_eq(load(V, pc), V(([^]T)(p)[0]))); found {
				q := to_pc(pc[RE_SWITCH_BYTES / 8 + i])
				return #must_tail op_at(q)(q[1:], p, end, start, bt, regs, limit)
			}
		}
		q := to_pc(bt[-1])
		return #must_tail op_at(q)(q[1:], to_ptr(bt[-2]), end, start, bt[-2:], regs, limit)
	}
}

re_op_counter_zero :: proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
	if is_full(bt, limit) { return #must_tail grow(pc[-1:], p, end, start, bt, regs, limit) }
	r := pc[0]
	top := push(bt, regs[r], pc[1])
	regs[r] = max(pc[2], u64(uintptr(end) - uintptr(start)) + 2) - u64(uintptr(end) - uintptr(start)) - 2
	return #must_tail op_at(pc[3:])(pc[4:], p, end, start, top, regs, limit)
}

RE_COUNTER_WORDS :: 7

re_op_counter_loop :: proc "contextless" ($GREEDY: bool) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		if is_full(bt, limit) { return #must_tail grow(pc[-1:], p, end, start, bt, regs, limit) }
		if is_spent(regs) { return #must_tail spent(pc[-1:], p, end, start, bt, regs, limit) }
		r := pc[0]
		n := regs[r]
		top := bt
		if n >= pc[2] {
			q := to_pc(pc[5])
			if n >= pc[3] { return #must_tail op_at(q)(q[1:], p, end, start, bt, regs, limit) }
			when GREEDY {
				top = push(top, p, q)
			} else {
				return #must_tail op_at(q)(q[1:], p, end, start, push(bt, p, pc[6:]), regs, limit)
			}
		}
		top = push(top, n, pc[1])
		regs[r] = n + 1
		q := to_pc(pc[4])
		return #must_tail op_at(q)(q[1:], p, end, start, top, regs, limit)
	}
}

re_op_counter_enter :: proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
	ops := pc[-RE_COUNTER_WORDS:]
	r := ops[0]
	top := push(bt, regs[r], ops[1])
	regs[r] += 1
	q := to_pc(ops[4])
	return #must_tail op_at(q)(q[1:], p, end, start, top, regs, limit)
}

re_op_progress :: proc "contextless" ($COUNTED: bool) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		when COUNTED { WORDS :: 3; stuck := to_word(p) == regs[pc[0]] && regs[pc[1]] > pc[2] } else { WORDS :: 1; stuck := to_word(p) == regs[pc[0]] }
		if !stuck { return #must_tail op_at(pc[WORDS:])(pc[WORDS + 1:], p, end, start, bt, regs, limit) }
		q := to_pc(bt[-1])
		return #must_tail op_at(q)(q[1:], to_ptr(bt[-2]), end, start, bt[-2:], regs, limit)
	}
}

re_op_look_begin :: proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
	r := pc[0]
	regs[r] = to_word(bt)
	regs[r + 1] = to_word(p)
	return #must_tail op_at(pc[1:])(pc[2:], p, end, start, bt, regs, limit)
}

re_op_look_end :: proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
	r := pc[0]
	return #must_tail op_at(pc[1:])(pc[2:], to_ptr(regs[r + 1]), end, start, to_pc(regs[r]), regs, limit)
}

re_op_refute_begin :: proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
	if is_full(bt, limit) { return #must_tail grow(pc[-1:], p, end, start, bt, regs, limit) }
	regs[pc[0]] = to_word(bt)
	return #must_tail op_at(pc[2:])(pc[3:], p, end, start, push(bt, p, pc[1]), regs, limit)
}

re_op_refute_end :: proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
	mark := to_pc(regs[pc[0]])
	q := to_pc(mark[-1])
	return #must_tail op_at(q)(q[1:], to_ptr(mark[-2]), end, start, mark[-2:], regs, limit)
}

re_op_step_back :: proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
	n := uintptr(pc[0])
	if uintptr(p) - uintptr(start) >= n { return #must_tail op_at(pc[1:])(pc[2:], rawptr(uintptr(p) - n), end, start, bt, regs, limit) }
	q := to_pc(bt[-1])
	return #must_tail op_at(q)(q[1:], to_ptr(bt[-2]), end, start, bt[-2:], regs, limit)
}

re_op_step_back_point :: proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
	if p != start {
		s := ([^]u16)(p)[-1:]
		if splits_pair(s, ([^]u16)(end), ([^]u16)(start)) { s = s[-1:] }
		return #must_tail op_at(pc)(pc[1:], s, end, start, bt, regs, limit)
	}
	q := to_pc(bt[-1])
	return #must_tail op_at(q)(q[1:], to_ptr(bt[-2]), end, start, bt[-2:], regs, limit)
}

RE_REF_FOLD :: u64(1)
RE_REF_UNICODE :: u64(2)
RE_REF_BEHIND :: u64(4)

@(private="file")
same_folded :: proc "contextless" (a, b: [^]$T, n: int, unicode: bool) -> (i: int) {
	for i < n {
		x, y := u32(a[i]), u32(b[i])
		width := 1
		when T == u16 {
			if unicode {
				wx, wy: int
				x, wx = point_at(a[i:], a[n:])
				y, wy = point_at(b[i:], b[n:])
				if wx != wy { return }
				width = wx
			}
		}
		if x != y && re_canonicalize(x, unicode) != re_canonicalize(y, unicode) { return }
		i += width
	}
	return
}

@(private="file")
match_reference :: #force_no_inline proc "contextless" ($T: typeid, pc: [^]u64, p, end, start: [^]T, regs: [^]u64) -> (e: [^]T, compared: int, ok: bool) {
	flags, count := pc[0], int(pc[1])
	for g in pc[2:][:count] {
		from, to := ([^]T)(to_ptr(regs[2 * g])), ([^]T)(to_ptr(regs[2 * g + 1]))
		if from == nil || to == nil { continue }
		n := int(uintptr(to) - uintptr(from)) / size_of(T)
		at := p
		if flags & RE_REF_BEHIND != 0 {
			if int(uintptr(p) - uintptr(start)) / size_of(T) < n { return nil, 0, false }
			at = p[-n:]
		} else if int(uintptr(end) - uintptr(p)) / size_of(T) < n { return nil, 0, false }
		if flags & RE_REF_FOLD != 0 {
			compared = same_folded(from, at, n, flags & RE_REF_UNICODE != 0)
		} else {
			for compared < n && from[compared] == at[compared] { compared += 1 }
		}
		if compared < n { return nil, compared, false }
		result := flags & RE_REF_BEHIND != 0 ? at : at[n:]
		when T == u16 { if n > 0 && flags & RE_REF_UNICODE != 0 && splits_pair(result, end, start) { return nil, n, false } }
		return result, n, true
	}
	return p, 0, true
}

re_op_reference :: proc "contextless" ($T: typeid) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		e, compared, ok := match_reference(T, pc, ([^]T)(p), ([^]T)(end), ([^]T)(start), regs)
		if is_spent_on_scan(regs, nil, rawptr(uintptr(compared) * size_of(T))) { return #must_tail overrun(pc[-1:], p, end, start, bt, regs, limit) }
		if ok {
			next := pc[2 + pc[1]:]
			return #must_tail op_at(next)(next[1:], e, end, start, bt, regs, limit)
		}
		q := to_pc(bt[-1])
		return #must_tail op_at(q)(q[1:], to_ptr(bt[-2]), end, start, bt[-2:], regs, limit)
	}
}

re_op_simple_reference :: proc "contextless" ($T: typeid) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		r := pc[0]
		from, to := uintptr(regs[r]), uintptr(regs[r + 1])
		n := from == 0 || to == 0 ? 0 : to - from
		if uintptr(end) - uintptr(p) >= n {
			a, b := ([^]T)(from), ([^]T)(p)
			i := uintptr(0)
			for i < n / size_of(T) && a[i] == b[i] { i += 1 }
			if is_spent_on_scan(regs, b, b[i:]) { return #must_tail overrun(pc[-1:], p, end, start, bt, regs, limit) }
			if i == n / size_of(T) { return #must_tail op_at(pc[1:])(pc[2:], b[i:], end, start, bt, regs, limit) }
		}
		q := to_pc(bt[-1])
		return #must_tail op_at(q)(q[1:], to_ptr(bt[-2]), end, start, bt[-2:], regs, limit)
	}
}

@(private="file", rodata)
WORD_BITS := Re_Bits{0x03ff_0000_0000_0000, 0x07ff_fffe_87ff_fffe, 0, 0, 0}

@(private="file")
is_word :: #force_inline proc "contextless" ($T: typeid, $FOLD: bool, c: T) -> bool {
	when T == u16 {
		if c >= 256 {
			when FOLD { return c == 0x17f || c == 0x212a } else { return false }
		}
	}
	return WORD_BITS[c >> 6] >> (c & 63) & 1 != 0
}

re_op_word_boundary :: proc "contextless" ($T: typeid, $NEGATED, $FOLD: bool) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		s := ([^]T)(p)
		before := p != start && is_word(T, FOLD, s[-1])
		after := p != end && is_word(T, FOLD, s[0])
		if (before != after) != NEGATED { return #must_tail op_at(pc)(pc[1:], p, end, start, bt, regs, limit) }
		q := to_pc(bt[-1])
		return #must_tail op_at(q)(q[1:], to_ptr(bt[-2]), end, start, bt[-2:], regs, limit)
	}
}

re_op_line_start :: proc "contextless" ($T: typeid, $MULTILINE: bool) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		when MULTILINE { hit := p == start || is_newline(([^]T)(p)[-1]) } else { hit := p == start }
		if hit { return #must_tail op_at(pc)(pc[1:], p, end, start, bt, regs, limit) }
		q := to_pc(bt[-1])
		return #must_tail op_at(q)(q[1:], to_ptr(bt[-2]), end, start, bt[-2:], regs, limit)
	}
}

re_op_line_end :: proc "contextless" ($T: typeid, $MULTILINE: bool) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		when MULTILINE { hit := p == end || is_newline(([^]T)(p)[0]) } else { hit := p == end }
		if hit { return #must_tail op_at(pc)(pc[1:], p, end, start, bt, regs, limit) }
		q := to_pc(bt[-1])
		return #must_tail op_at(q)(q[1:], to_ptr(bt[-2]), end, start, bt[-2:], regs, limit)
	}
}

re_op_first_start :: proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
	if p != start {
		later := to_pc(pc[0])
		return #must_tail op_at(later)(later[1:], p, end, start, bt, regs, limit)
	}
	regs[0] = to_word(p)
	body := to_pc(pc[1])
	return #must_tail op_at(body)(body[1:], p, end, start, push(bt, p, pc[2:]), regs, limit)
}

re_op_advance :: proc "contextless" ($T: typeid) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		if p == end { return nil }
		return #must_tail op_at(pc)(pc[1:], ([^]T)(p)[1:], end, start, bt, regs, limit)
	}
}

re_op_near_end :: proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
	p := p
	if uintptr(end) - uintptr(p) > uintptr(pc[0]) { p = rawptr(uintptr(end) - uintptr(pc[0])) }
	return #must_tail op_at(pc[1:])(pc[2:], p, end, start, bt, regs, limit)
}

re_op_near_last_run :: proc "contextless" ($T: typeid) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		before, after := uintptr(pc[1]), uintptr(pc[2])
		p := p
		if uintptr(end) - uintptr(p) > before + after {
			last := rawptr(uintptr(end) - after)
			run := run_before(T, (^Re_Class)(to_ptr(pc[0])), ([^]T)(p), ([^]T)(last))
			if is_spent_on_scan(regs, run, last) { return #must_tail overrun(pc[-1:], p, end, start, bt, regs, limit) }
			if uintptr(run) - uintptr(p) > before { p = rawptr(uintptr(run) - before) }
		}
		return #must_tail op_at(pc[3:])(pc[4:], p, end, start, bt, regs, limit)
	}
}

RE_REQUIRE_LENGTH :: #config(DAY_RE_REQUIRE_LENGTH, 64)

re_op_require :: proc "contextless" ($T: typeid) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		if uintptr(end) - uintptr(p) >= RE_REQUIRE_LENGTH {
			when T == u8 { found, _ := re_find_direct(.Text, uintptr(pc[0]), ([^]u8)(p), ([^]u8)(end)) } else { found := find_start(T, .Pair, pc[0], ([^]T)(p), ([^]T)(end), nil) }
			if found == nil { return nil }
		}
		return #must_tail op_at(pc[1:])(pc[2:], p, end, start, bt, regs, limit)
	}
}

re_op_scan :: proc "contextless" ($T: typeid, $K: Re_Scan_Kind, $NEXT, $POINTS: bool) -> Re_Op {
	return proc "preserve/none" (pc: [^]u64, p, end, start: rawptr, bt, regs: [^]u64, limit: rawptr) -> rawptr {
		s := ([^]T)(p)
		when NEXT {
			ops := pc[-3:]
			if p == end { return nil }
			when EMBED {
				regs[-4] -= 1
				if intrinsics.expect(regs[-4] == 0, false) { return #must_tail restart(pc[-1:], p, end, start, bt, regs, limit) }
			}
			s = s[1:]
		} else {
			ops := pc
		}
		for {
			if uintptr(end) - uintptr(s) < uintptr(ops[1]) { return nil }
			s = find_start(T, K, ops[0], s, ([^]T)(end), ([^]T)(start))
			if s == nil {
				if ops[1] != 0 { return nil }
				s = ([^]T)(end)
			}
			if uintptr(end) - uintptr(s) < uintptr(ops[1]) { return nil }
			when POINTS {
				if splits_pair(s, ([^]T)(end), ([^]T)(start)) {
					s = s[1:]
					continue
				}
			}
			break
		}
		regs[0] = to_word(s)
		return #must_tail op_at(ops[3:])(ops[4:], s, end, start, push(bt, s, ops[2:]), regs, limit)
	}
}
