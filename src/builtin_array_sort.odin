package day

@(private="file")
Compare_Context :: struct { vm: ^VM, cb: Callback }

@(private="file")
comparator_greater :: proc "contextless" (ctx: ^Compare_Context, a, b: Value) -> (greater: bool, ok: bool) {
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
sort_ints_as_strings :: proc(vals: []Value) {
	keys := make([]u64, len(vals))
	defer delete(keys)
	for v, i in vals { keys[i] = decimal_sort_key(as_int(v)) }
	radix_sort(keys)
	for k, i in keys { vals[i] = from_int(decimal_from_sort_key(k)) }
}

@(private="file")
sort_numbers :: proc(vals: []Value, ints, descending: bool) {
	keys := make([]u64, len(vals))
	defer delete(keys)
	flip := descending ? ~u64(0) : 0
	if ints {
		for v, i in vals { keys[i] = u64(u32(as_int(v)) ~ 0x8000_0000) ~ flip }
		radix_sort(keys)
		for k, i in keys { vals[i] = from_int(i32(u32(k ~ flip) ~ 0x8000_0000)) }
	} else {
		for v, i in vals { keys[i] = f64_sort_key(as_num(v)) ~ flip }
		radix_sort(keys)
		for k, i in keys { vals[i] = from_f64(f64_from_sort_key(k ~ flip)) }
	}
}

@(private="file")
string_prefix :: proc "contextless" (vm: ^VM, s: ^String, wide: bool) -> u64 {
	view := str_view(vm, s)
	key := u64(0)
	if wide {
		for i in 0 ..< 4 {
			key <<= 16
			if i < view.len { key |= u64(view.l1 != nil ? u16(view.l1[i]) : view.u16s[i]) }
		}
	} else {
		for i in 0 ..< 8 {
			key <<= 8
			if i < view.len { key |= u64(view.l1[i]) }
		}
	}
	return key
}

@(private="file")
sort_by_strings :: proc(vm: ^VM, vals: []Value, strings: ^Object) {
	n := len(vals)
	wide := false
	for v in elements(strings) { if str_view(vm, as_string(v)).l1 == nil { wide = true; break } }
	entries := make([]String_Entry, n + n / 2 + 1)
	defer delete(entries)
	for v, i in elements(strings) { entries[i] = {string_prefix(vm, as_string(v), wide), u32(i)} }
	ctx := String_Context{vm, strings.bf}
	merge_sort(&ctx, raw_data(entries), n, raw_data(entries[n:]), string_greater)
	original := new_array_from(vm, vals)
	for i in 0 ..< n { vals[i] = original.bf[entries[i].index] }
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
	if n < 2 { return true }
	vals := buf.bf[:n]

	if comparator != UNDEFINED {
		if order := numeric_comparator_order(comparator); order != 0 {
			c := classify(vals)
			if c.numbers && !c.irregular_number {
				context = vm.ctx
				sort_numbers(vals, c.ints, order < 0)
				return true
			}
		}
		scratch := new_array(vm, u32(n / 2 + 1))
		ctx: Compare_Context = ---
		ctx.vm = vm
		callback_init(vm, &ctx.cb, comparator, UNDEFINED, 2) or_return
		defer callback_end(vm, &ctx.cb)
		return merge_sort(&ctx, buf.bf, n, scratch.bf, comparator_greater)
	}

	c := classify(vals)
	context = vm.ctx
	if c.ints { sort_ints_as_strings(vals); return true }
	if c.strings { sort_by_strings(vm, vals, new_array_from(vm, vals)); return true }
	converted := new_array(vm, 0, u32(n))
	for i in 0 ..< n {
		s := to_str(vm, buf.bf[i]) or_return
		array_push(vm, converted, from_cell(s))
	}
	sort_by_strings(vm, vals, converted)
	return true
}

numeric_comparator_order :: proc "contextless" (comparator: Value) -> int {
	o := as_object(comparator)
	if o.kind != .Function || .Class_Ctor in o.flags { return 0 }
	code := (^Function)(o).code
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
		array_push(vm, buf, v)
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
