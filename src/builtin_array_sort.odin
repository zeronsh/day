package day

import "base:intrinsics"

@(private="file")
Compare_Context :: struct { vm: ^VM, buf, scratch: ^Object, cb: Callback }

@(private="file")
comparator_greater :: proc "contextless" (ctx: ^Compare_Context, a, b: Value) -> (greater: bool, ok: bool) {
	if intrinsics.expect((ctx.buf.gc | ctx.scratch.gc) & GC_BLACK != 0, false) {
		barrier_cell(ctx.vm, ctx.buf)
		barrier_cell(ctx.vm, ctx.scratch)
	}
	r := callback_pair(ctx.vm, &ctx.cb, a, b) or_return
	if is_int(r) { return as_int(r) > 0, true }
	f := to_number(ctx.vm, r) or_return
	return f > 0, true
}

@(private="file")
String_Entry :: struct { prefix: u64, index: u32 }
@(private="file")
String_Context :: struct { vm: ^VM, strings: [^]Value }

@(private="file")
string_greater :: proc "contextless" (ctx: ^String_Context, a, b: String_Entry) -> (greater: bool, ok: bool) {
	if a.prefix != b.prefix { return a.prefix > b.prefix, true }
	return str_cmp(ctx.vm, as_string(ctx.strings[a.index]), as_string(ctx.strings[b.index])) > 0, true
}


@(private="file")
Element_Class :: struct { ints, numbers, strings, irregular_number: bool }

@(private="file")
classify :: #force_inline proc "contextless" (vals: []Value) -> Element_Class {
	c := Element_Class{true, true, true, false}
	for v in vals {
		if is_int(v) { c.strings = false; continue }
		c.ints = false
		if is_number(v) {
			c.strings = false
			f := as_double(v)
			if f != f || (f == 0 && transmute(u64)f != 0) { c.irregular_number = true }
			continue
		}
		c.numbers = false
		if !is_string(v) { return {} }
		if !c.strings { return {} }
	}
	return c
}

@(rodata, private="file")
POWERS := [11]u64{1, 10, 100, 1000, 10000, 100000, 1000000, 10000000, 100000000, 1000000000, 10000000000}

decimal_sort_key :: proc "contextless" (i: i32) -> u64 {
	x := u64(abs(i64(i)))
	digits := 1
	for digits < 10 && x >= POWERS[digits] { digits += 1 }
	return u64(i >= 0) << 38 | (x * POWERS[10 - digits]) << 4 | u64(digits)
}

decimal_from_sort_key :: proc "contextless" (key: u64) -> i32 {
	x := i64((key >> 4 & (1 << 34 - 1)) / POWERS[10 - (key & 15)])
	return i32(key >> 38 != 0 ? x : -x)
}

@(private="file")
in_place :: #force_inline proc "contextless" (vm: ^VM, vals: []Value) -> (keys: []u64, scratch: [^]u64) {
	if len(vals) >= RADIX_THRESHOLD { scratch = sort_scratch(vm, u64, len(vals)) }
	return ([^]u64)(raw_data(vals))[:len(vals)], scratch
}

@(private="file")
sort_ints_as_strings :: proc(vm: ^VM, vals: []Value) {
	keys, scratch := in_place(vm, vals)
	defer sort_scratch_free(vm, scratch)
	for v, i in vals { keys[i] = decimal_sort_key(as_int(v)) }
	radix_sort(keys, scratch)
	for k, i in keys { vals[i] = from_int(decimal_from_sort_key(k)) }
}

@(private="file")
sort_numbers :: proc(vm: ^VM, vals: []Value, ints, descending: bool) {
	keys, scratch := in_place(vm, vals)
	defer sort_scratch_free(vm, scratch)
	flip := descending ? ~u64(0) : 0
	if ints {
		for v, i in vals { keys[i] = u64(u32(as_int(v)) ~ 0x8000_0000) ~ flip }
		radix_sort(keys, scratch)
		for k, i in keys { vals[i] = from_int(i32(u32(k ~ flip) ~ 0x8000_0000)) }
	} else {
		for v, i in vals { keys[i] = f64_sort_key(as_num(v)) ~ flip }
		radix_sort(keys, scratch)
		for k, i in keys { vals[i] = from_f64(f64_from_sort_key(k ~ flip)) }
	}
}

@(private="file")
string_prefix :: #force_inline proc "contextless" (vm: ^VM, s: ^String, wide: bool, from: int) -> u64 {
	view := str_view(vm, s)
	left := view.len - from
	if left <= 0 { return 0 }
	key := u64(0)
	if wide {
		for i in 0 ..< 4 {
			key <<= 16
			if i < left { key |= u64(view.l1 != nil ? u16(view.l1[from + i]) : view.u16s[from + i]) }
		}
		return key
	}
	if left >= 8 { return intrinsics.byte_swap(load(u64, view.l1[from:])) }
	for i in 0 ..< left { key |= u64(view.l1[from + i]) << uint(56 - 8 * i) }
	return key
}

@(private="file")
shared_prefix :: proc "contextless" (ctx: ^String_Context, entries: []String_Entry, from: int) -> int {
	first := str_view(ctx.vm, as_string(ctx.strings[entries[0].index]))
	n := first.len
	for e in entries[1:] {
		v := str_view(ctx.vm, as_string(ctx.strings[e.index]))
		n = min(n, v.len)
		i := from
		if v.l1 != nil && first.l1 != nil {
			for ; i + 8 <= n; i += 8 { if load(u64, first.l1[i:]) != load(u64, v.l1[i:]) { break } }
		}
		for i < n && view_at(first, i) == view_at(v, i) { i += 1 }
		n = i
	}
	return n
}

STRING_RADIX_MIN :: 48
STRING_SORT_DEPTH :: 64

@(private="file")
radix_pass :: proc "contextless" (to, from: [^]String_Entry, n: int, shift: uint) {
	counts: [256]u32
	for i in 0 ..< n { counts[from[i].prefix >> shift & 0xff] += 1 }
	total := u32(0)
	for &c in counts { c, total = total, total + c }
	for i in 0 ..< n {
		e := from[i]
		bucket := e.prefix >> shift & 0xff
		to[counts[bucket]] = e
		counts[bucket] += 1
	}
}

@(private="file")
sort_string_entries :: proc "contextless" (ctx: ^String_Context, entries, scratch: []String_Entry, wide: bool, from, depth: int) {
	n := len(entries)
	from, varying := from, u64(0)
	for {
		ended, ordered := false, true
		last := wide ? u64(0xffff) : 0xff
		for e, i in entries {
			ordered &= i == 0 || entries[i - 1].prefix < e.prefix
			varying |= e.prefix ~ entries[0].prefix
			ended |= e.prefix & last == 0
		}
		if ordered { return }
		if varying != 0 || ended || n < 3 { break }
		from = shared_prefix(ctx, entries, from + (wide ? 4 : 8))
		for &e in entries { e.prefix = string_prefix(ctx.vm, as_string(ctx.strings[e.index]), wide, from) }
	}
	if n < STRING_RADIX_MIN || varying == 0 || depth > STRING_SORT_DEPTH {
		merge_sort(ctx, raw_data(entries), n, raw_data(scratch), string_greater)
		return
	}
	shifts: [4]uint = ---
	passes := 0
	most := n <= 256 ? 2 : n <= 1 << 16 ? 3 : 4
	for shift := 56; shift >= 0 && passes < most; shift -= 8 {
		if varying >> uint(shift) & 0xff == 0 { continue }
		shifts[passes] = uint(shift)
		passes += 1
	}
	a, b := raw_data(entries), raw_data(scratch)
	#reverse for shift in shifts[:passes] {
		radix_pass(b, a, n, shift)
		a, b = b, a
	}
	if a != raw_data(entries) { copy_bytes(raw_data(entries), a, n * size_of(String_Entry)) }
	ignored := shifts[passes - 1]
	for lo := 0; lo < n; {
		hi := lo + 1
		top := entries[lo].prefix >> ignored
		for hi < n && entries[hi].prefix >> ignored == top { hi += 1 }
		if hi - lo > 1 { sort_string_entries(ctx, entries[lo:hi], scratch, wide, from, depth + 1) }
		lo = hi
	}
}

@(private="file")
sort_by_strings :: proc(vm: ^VM, vals: []Value, strings, original: ^Object) -> bool {
	n := len(vals)
	wide := false
	for v in elements(strings) {
		if str_view(vm, as_string(v)).l1 == nil { wide = true }
		heap_ok(vm) or_return
	}
	heap_require(vm, n * 2 * size_of(String_Entry)) or_return
	small: [STRING_RADIX_MIN * 2]String_Entry = ---
	entries := small[:]
	if n > STRING_RADIX_MIN { entries = sort_scratch(vm, String_Entry, n * 2)[:n * 2] }
	defer if n > STRING_RADIX_MIN { sort_scratch_free(vm, raw_data(entries)) }
	for v, i in elements(strings) { entries[i] = {string_prefix(vm, as_string(v), wide, 0), u32(i)} }
	ctx := String_Context{vm, strings.bf}
	sort_string_entries(&ctx, entries[:n], entries[n:], wide, 0, 0)
	for i in 0 ..< n { vals[i] = original.bf[entries[i].index] }
	return true
}

sort_values :: proc "contextless" (vm: ^VM, buf: ^Object, comparator: Value) -> (ok: bool) {
	n := 0
	total := int(elem_hdr(buf).len)
	for i in 0 ..< total {
		v := buf.bf[i]
		if v == UNDEFINED { continue }
		buf.bf[n] = v
		n += 1
	}
	for i in n ..< total { buf.bf[i] = UNDEFINED }
	barrier_moved(vm, buf)
	if n < 2 { return true }
	defer barrier_moved(vm, buf)
	vals := buf.bf[:n]

	heap_require(vm, n * 24) or_return
	if comparator != UNDEFINED {
		if order := numeric_comparator_order(vm, comparator); order != 0 {
			c := classify(vals)
			if c.numbers && !c.irregular_number {
				context = vm.ctx
				sort_numbers(vm, vals, c.ints, order < 0)
				return true
			}
		}
		scratch := new_dense(vm, n / 2 + 1) or_return
		ctx: Compare_Context = ---
		ctx.vm, ctx.buf, ctx.scratch = vm, buf, scratch
		callback_init(vm, &ctx.cb, comparator, UNDEFINED, 2) or_return
		defer callback_end(vm, &ctx.cb)
		return merge_sort(&ctx, buf.bf, n, scratch.bf, comparator_greater)
	}

	c := classify(vals)
	context = vm.ctx
	if c.ints { sort_ints_as_strings(vm, vals); return true }
	if c.strings {
		original := new_array_copy(vm, vals) or_return
		return sort_by_strings(vm, vals, original, original)
	}
	converted := new_array(vm, 0, u32(n))
	for i in 0 ..< n {
		s := to_str(vm, buf.bf[i]) or_return
		array_append(vm, converted, from_cell(s)) or_return
	}
	return sort_by_strings(vm, vals, converted, new_array_copy(vm, vals) or_return)
}

numeric_comparator_order :: proc "contextless" (vm: ^VM, comparator: Value) -> int {
	o := as_object(comparator)
	if o.kind != .Function || .Class_Ctor in o.flags { return 0 }
	code := (^Function)(o).code
	if !code_load(vm, code) { vm.exception = EMPTY }
	if code.nparams != 2 || code.n_ins < 2 || code.cflags & {.Generator, .Async} != {} { return 0 }
	difference, ret := code.ins[0], code.ins[1]
	if ins_op(difference) != .Sub || ins_op(ret) != .Return || ins_a(difference) != ins_a(ret) { return 0 }
	left, right := ins_b(difference), ins_c(difference)
	if left == 1 && right == 2 { return 1 }
	return left == 2 && right == 1 ? -1 : 0
}

array_sort :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	comparator := arg(args, argc, 0)
	if comparator != UNDEFINED && !is_callable(comparator) { return throw_type(vm, "The comparison function must be either a function or undefined") }
	o, len := this_array(vm, this) or_return
	if len <= 1 { return from_cell(o), true }
	buf := new_array(vm, 0, is_dense(o) ? u32(min(len, i64(elem_hdr(o).len))) : 0)
	w: Hole_Walk
	for i := i64(0); i < len; i += 1 {
		v := element_if_present(vm, o, i) or_return
		if v == EMPTY { i = skip_holes(vm, &w, o, i, len); continue }
		array_append(vm, buf, v) or_return
	}
	sort_values(vm, buf, comparator) or_return
	n := i64(elem_hdr(buf).len)
	i := i64(0)
	if is_growable_array(vm, o) && n <= i64(elem_hdr(o).len) {
		copy_values(vm, o, o.bf, buf.bf, int(n))
		i = n
	}
	for ; i < n; i += 1 { set_index(vm, from_cell(o), i, buf.bf[i]) or_return }
	tail: Hole_Walk
	for ; i < len; i += 1 {
		element_delete(vm, o, i) or_return
		i = skip_holes(vm, &tail, o, i, len)
	}
	return from_cell(o), true
}

array_to_sorted :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	comparator := arg(args, argc, 0)
	if comparator != UNDEFINED && !is_callable(comparator) { return throw_type(vm, "The comparison function must be either a function or undefined") }
	o, len := this_array(vm, this) or_return
	if len > i64(max(u32)) { return throw_range(vm, "Invalid array length") }
	a := snapshot(vm, o, len) or_return
	sort_values(vm, a, comparator) or_return
	return from_cell(a), true
}
