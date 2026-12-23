package day

import "base:intrinsics"

@(private="file")
this_number :: proc "contextless" (vm: ^VM, this: Value) -> (f: f64, ok: bool) {
	if is_number(this) { return as_num(this), true }
	if is_kind(this, .Number) { return as_num((^Wrapper)(uintptr(this)).value), true }
	throw_type(vm, "not a number")
	return
}

@(private="file")
number_from_args :: proc "contextless" (vm: ^VM, args: [^]Value, argc: int) -> (v: Value, ok: bool) {
	if argc == 0 { return from_int(0), true }
	n := to_numeric(vm, args[0]) or_return
	return is_bigint(n) ? from_f64(big_to_f64(as_bigint(n))) : n, true
}

number_call :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return number_from_args(vm, args, argc)
}

number_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	v := number_from_args(vm, args, argc) or_return
	proto := proto_from_ctor(vm, this, .Number) or_return
	w := cast(^Wrapper)new_object_kind(vm, .Number, size_of(Wrapper), proto)
	w.value = v
	return from_cell(w), true
}

number_is_finite :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	v := arg(args, argc, 0)
	return from_bool(is_number(v) && as_num(v) - as_num(v) == 0), true
}
number_is_nan :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	v := arg(args, argc, 0)
	return from_bool(is_number(v) && as_num(v) != as_num(v)), true
}
number_is_integer :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	v := arg(args, argc, 0)
	return from_bool(is_int(v) || is_double(v) && is_integral(as_double(v))), true
}
number_is_safe_integer :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	v := arg(args, argc, 0)
	return from_bool(is_number(v) && is_integral(as_num(v)) && abs(as_num(v)) <= 9007199254740991), true
}

global_is_finite :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	f := to_number(vm, arg(args, argc, 0)) or_return
	return from_bool(f - f == 0), true
}
global_is_nan :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	f := to_number(vm, arg(args, argc, 0)) or_return
	return from_bool(f != f), true
}

@(private="file")
view_ascii_run :: proc "contextless" (v: Str_View, start: int, out: []u8) -> (n: int) {
	for i := start; i < v.len && n < len(out); i += 1 {
		c := v.l1 != nil ? u16(v.l1[i]) : v.u16s[i]
		if c > 127 { return }
		out[n] = u8(c)
		n += 1
	}
	return
}

NAN_VALUE :: Value(0x7ff8_0000_0000_0000 + DOUBLE_OFFSET)

global_parse_float :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	v := arg(args, argc, 0)
	if is_int(v) { return v, true }
	if is_double(v) { return from_f64(as_double(v) + 0), true }
	view := view_trim(str_view(vm, to_str(vm, v) or_return), true, false)
	text: string
	small: [512]u8 = ---
	big: [^]u64
	if view.l1 != nil {
		text = string(view.l1[:view.len])
	} else if view.len <= len(small) {
		text = string(small[:view_ascii_run(view, 0, small[:])])
	} else {
		big = limb_scratch_or_short((view.len) / 8 + 1)
		limbs_sound(vm) or_return
		out := ([^]u8)(big)[:view.len]
		text = string(out[:view_ascii_run(view, 0, out)])
	}
	defer if big != nil { limb_release(big) }
	f, consumed := parse_f64(text)
	return consumed == 0 ? NAN_VALUE : from_f64(f), true
}

@(private="file")
view_digits_to_f64 :: proc "contextless" (view: Str_View, start, n, radix: int) -> f64 {
	text: [700]u8 = ---
	view_ascii_run(view, start, text[:n])
	storage: [80]u64 = ---
	b := (^BigInt)(&storage)
	b.aux = 0
	b.n = u32(limbs_from_digits(string(text[:n]), radix, big_limbs(b)))
	return big_to_f64(b)
}

global_parse_int :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	v := arg(args, argc, 0)
	if is_number(v) && (argc < 2 || args[1] == from_int(10)) {
		if is_int(v) { return v, true }
		f := as_double(v)
		if abs(f) >= 1e-6 && abs(f) < 1e21 { return from_f64(f64_copysign(f64_trunc(f), f)), true }
	}
	view := view_trim(str_view(vm, to_str(vm, v) or_return), true, false)
	radix := argc > 1 ? int(to_int32(vm, args[1]) or_return) : 0
	unit :: #force_inline proc "contextless" (v: Str_View, i: int) -> u16 { return i < v.len ? view_at(v, i) : 0 }
	at := 0
	negative := unit(view, 0) == '-'
	if negative || unit(view, 0) == '+' { at += 1 }
	if (radix == 0 || radix == 16) && unit(view, at) == '0' && unit(view, at + 1) | 0x20 == 'x' {
		at += 2
		radix = 16
	}
	if radix == 0 { radix = 10 }
	if radix < 2 || radix > 36 { return NAN_VALUE, true }
	f, end := parse_radix_digits(view, at, radix)
	if end == at { return NAN_VALUE, true }
	if f >= 1 << 53 && radix & (radix - 1) != 0 {
		for view_at(view, at) == '0' { at += 1 }
		f = end - at > 700 ? F64_INF : view_digits_to_f64(view, at, end - at, radix)
		limbs_sound(vm) or_return
	}
	return from_f64(negative ? -f : f), true
}

number_proto_to_string :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	f := this_number(vm, this) or_return
	radix := radix_arg(vm, arg(args, argc, 0)) or_return
	return from_cell(num_to_str(vm, f, radix)), true
}

number_proto_to_locale_string :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	f := this_number(vm, this) or_return
	lowest, highest := fraction_limits(vm, arg(args, argc, 1)) or_return
	if f != f { return non_finite_str(vm, f), true }
	sb: Str_Builder
	sb_init(vm, &sb)
	if transmute(u64)f >> 63 != 0 { sb_unit(&sb, '-') }
	if f - f != 0 {
		sb_unit(&sb, 0x221e)
	} else {
		digits: [20]u8 = ---
		n, exponent := 0, 0
		if f != 0 { n, exponent = shortest_digits(abs(f), digits[1:]) }
		put_grouped(&sb, digits[:n + 1], exponent, lowest, highest)
	}
	s := sb_finish(&sb) or_return
	return from_cell(s), true
}

@(private="file")
fraction_limits :: proc "contextless" (vm: ^VM, options: Value) -> (lowest, highest: int, ok: bool) {
	if !is_object(options) { return 0, 3, true }
	names := [2]string{"minimumFractionDigits", "maximumFractionDigits"}
	given := [2]int{-1, -1}
	for name, i in names {
		v := get(vm, options, atom(vm, name)) or_return
		if is_undefined(v) { continue }
		f := to_number(vm, v) or_return
		if !(f >= 0 && f <= 100) {
			throw_range(vm, "%s value is out of range", name)
			return
		}
		given[i] = int(f)
	}
	lowest, highest = given[0], given[1]
	switch {
	case lowest < 0 && highest < 0: lowest, highest = 0, 3
	case lowest < 0:                lowest = 0
	case highest < 0:               highest = max(lowest, 3)
	case lowest > highest:
		throw_range(vm, "maximumFractionDigits value is out of range")
		return
	}
	return lowest, highest, true
}

@(private="file")
put_grouped :: proc "contextless" (sb: ^Str_Builder, padded: []u8, exponent, lowest, highest: int) {
	padded, exponent := padded, exponent
	n := len(padded) - 1
	keep := exponent + 1 + highest
	if keep < n {
		up := keep >= 0 && padded[1 + keep] >= '5'
		n = max(keep, 0)
		padded[0] = '0'
		if up {
			for i := n; ; i -= 1 {
				if padded[i] != '9' {
					padded[i] += 1
					break
				}
				padded[i] = '0'
			}
		}
	}
	digits := padded[1:][:n]
	if padded[0] == '1' && n < len(padded) - 1 {
		digits = padded[:n + 1]
		exponent += 1
	}
	if len(digits) == 0 { exponent = -1 }
	for i in 0 ..= max(exponent, 0) {
		left := max(exponent, 0) - i
		sb_byte(sb, exponent >= 0 && i < len(digits) ? digits[i] : '0')
		if left != 0 && left % 3 == 0 { sb_byte(sb, ',') }
	}
	last := len(digits)
	for last > 0 && digits[last - 1] == '0' { last -= 1 }
	places := max(last - exponent - 1, 0)
	if last == 0 { places = 0 }
	places = max(places, lowest)
	if places == 0 { return }
	sb_byte(sb, '.')
	for i in 0 ..< places {
		at := exponent + 1 + i
		sb_byte(sb, at >= 0 && at < len(digits) ? digits[at] : '0')
	}
}

number_proto_value_of :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	f := this_number(vm, this) or_return
	return from_f64(f), true
}

@(private="file", rodata)
pow10_table := [20]u64{
	1e0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18, 1e19,
}

@(private="file")
limbs_scale_pow10 :: proc "contextless" (a: [^]u64, n, power: int) -> int {
	n, power := n, power
	for power > 0 {
		step := min(power, 19)
		carry := limbs_mul_1(a, a, n, pow10_table[step], 0)
		if carry != 0 {
			a[n] = carry
			n += 1
		}
		power -= step
	}
	return n
}

@(private="file")
limbs_shift_left_by :: proc "contextless" (a: [^]u64, n, count: int) -> int {
	limb, off := count / 64, uint(count % 64)
	out := a[n - 1] >> 1 >> (63 - off)
	for i := n - 1; i >= 0; i -= 1 { a[i + limb] = a[i] << off | (i > 0 ? a[i - 1] >> 1 >> (63 - off) : 0) }
	limbs_zero(a, limb)
	a[n + limb] = out
	return n + limb + int(out != 0)
}

@(private="file")
write_u128 :: proc "contextless" (out: []u8, x: u128) -> int {
	if x >> 64 == 0 {
		n := decimal_len(u64(x))
		put_digits(raw_data(out), u64(x), n)
		return n
	}
	buf: [40]u8 = ---
	at := len(buf)
	x := x
	for x >> 64 != 0 {
		q: [2]u64 = ---
		wide := [2]u64{u64(x), u64(x >> 64)}
		low := limbs_div_1(raw_data(q[:]), raw_data(wide[:]), 2, pow10_table[19])
		x = u128(q[1]) << 64 | u128(q[0])
		stop := at - 19
		at = u64_digits(raw_data(buf[:]), at, low, 10)
		for at > stop {
			at -= 1
			buf[at] = '0'
		}
	}
	at = u64_digits(raw_data(buf[:]), at, u64(x), 10)
	if at == len(buf) {
		at -= 1
		buf[at] = '0'
	}
	return copy(out, buf[at:])
}

f64_split :: #force_inline proc "contextless" (f: f64) -> (mantissa: u64, exponent: int) {
	bits := transmute(u64)f
	e := int(bits >> 52 & 0x7ff)
	mantissa = bits & (1 << 52 - 1)
	if e == 0 { return mantissa, -1074 }
	return mantissa | 1 << 52, e - 1075
}

f64_round_scaled :: proc "contextless" (x: f64, power: int, out: []u8) -> int {
	m, e := f64_split(x)
	if zeros := int(intrinsics.count_trailing_zeros(m)); m != 0 {
		m >>= uint(zeros)
		e += zeros
	}
	if power >= 0 && power <= 22 && e <= 0 {
		scaled := u128(m)
		if power > 19 { scaled *= u128(pow10_table[power - 19]) }
		scaled *= u128(pow10_table[min(power, 19)])
		if e < -127 { scaled = 0 } else if e < 0 { scaled = (scaled >> uint(-e - 1) + 1) >> 1 }
		return write_u128(out, scaled)
	}
	num: [64]u64 = ---
	n := 1
	num[0] = m
	if power > 0 { n = limbs_scale_pow10(raw_data(num[:]), n, power) }
	if e > 0 { n = limbs_shift_left_by(raw_data(num[:]), n, e) }
	if power < 0 {
		den, q, r: [32]u64 = ---, ---, ---
		den[0] = 1
		nd := limbs_scale_pow10(raw_data(den[:]), 1, -power)
		if e < 0 { nd = limbs_shift_left_by(raw_data(den[:]), nd, -e) }
		if n < nd {
			limbs_zero(raw_data(num[n:]), nd - n)
			n = nd
		}
		limbs_divrem(raw_data(q[:]), raw_data(r[:]), raw_data(num[:]), n, raw_data(den[:]), nd)
		nq := n - nd + 1
		top := r[nd - 1] >> 63
		limbs_shl(raw_data(r[:]), raw_data(r[:]), nd, 1)
		if top != 0 || limbs_cmp(raw_data(r[:]), raw_data(den[:]), nd) >= 0 { limbs_add_1(raw_data(q[:]), raw_data(q[:]), nq, 1) }
		limbs_copy(raw_data(num[:]), raw_data(q[:]), nq)
		n = nq
	} else if e < 0 {
		limb, off := (-e - 1) / 64, uint(-e - 1) % 64
		if limb >= n {
			n = 0
		} else {
			n -= limb
			limbs_shr(raw_data(num[:]), raw_data(num[limb:]), n, off)
			num[n] = limbs_add_1(raw_data(num[:]), raw_data(num[:]), n, 1)
			limbs_shr(raw_data(num[:]), raw_data(num[:]), n + 1, 1)
		}
	}
	n = limbs_trim(raw_data(num[:]), n)
	if n == 0 {
		out[0] = '0'
		return 1
	}
	digits: [1300]u8 = ---
	width := limbs_digits_bound(raw_data(num[:]), n, 10)
	limbs_to_digits(raw_data(num[:]), n, 10, raw_data(digits[:]), width)
	skip := 0
	for digits[skip] == '0' { skip += 1 }
	return copy(out, digits[skip:width])
}

f64_precision_digits :: proc "contextless" (x: f64, precision: int, out: []u8) -> (exponent: int) {
	_, e2 := f64_split(x)
	bits := 63 - int(intrinsics.count_leading_zeros(transmute(u64)x & (1 << 52 - 1) | 1))
	binary := transmute(u64)x >> 52 != 0 ? e2 + 52 : e2 + bits
	exponent = int(f64(binary) * 0.30102999566398120 + 400) - 400
	for {
		n := f64_round_scaled(x, precision - 1 - exponent, out)
		if n < precision || (n == 1 && out[0] == '0') {
			exponent -= 1
		} else if n > precision {
			exponent += 1
		} else {
			return
		}
	}
}

@(private="file")
number_format_arg :: proc "contextless" (vm: ^VM, digits: f64, low, high: f64, name: string) -> bool {
	if digits >= low && digits <= high { return true }
	throw_range(vm, "%s argument must be between %s and 100", name, low == 0 ? "0" : "1")
	return false
}

@(private="file")
non_finite_str :: proc "contextless" (vm: ^VM, f: f64) -> Value { return from_cell(num_to_str(vm, f)) }

number_proto_to_fixed :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	f := this_number(vm, this) or_return
	digits := to_integer(vm, arg(args, argc, 0)) or_return
	number_format_arg(vm, digits, 0, 100, "toFixed() digits") or_return
	x := abs(f)
	if !(x < 1e21) { return non_finite_str(vm, f), true }
	places := int(digits)
	buf: [128]u8 = ---
	n := f64_round_scaled(x, places, buf[:])
	whole := max(n - places, 0)
	t := text_open(vm, f < 0, max(whole, 1) + (places > 0 ? places + 1 : 0))
	if whole == 0 { text_put(&t, '0') }
	for d in buf[:whole] { text_put(&t, d) }
	if places > 0 {
		text_put(&t, '.')
		for _ in n ..< places { text_put(&t, '0') }
		for d in buf[whole:n] { text_put(&t, d) }
	}
	return text_finish(vm, &t), true
}

@(private="file")
Text :: struct { str: ^String, p: [^]u8, n: int }

@(private="file")
text_open :: proc "contextless" (vm: ^VM, negative: bool, n: int) -> (t: Text) {
	t.str, t.p = str_new_latin1(vm, n + int(negative))
	if negative { text_put(&t, '-') }
	return
}

@(private="file")
text_put :: #force_inline proc "contextless" (t: ^Text, c: u8) {
	t.p[t.n] = c
	t.n += 1
}

@(private="file")
text_finish :: #force_inline proc "contextless" (vm: ^VM, t: ^Text) -> Value {
	return from_cell(t.n == 1 ? vm.atoms.chars[t.p[0]] : t.str)
}

@(private="file")
text_exponential :: proc "contextless" (vm: ^VM, negative: bool, digits: []u8, exponent: int) -> Value {
	size := u64(abs(exponent))
	width := decimal_len(size)
	t := text_open(vm, negative, len(digits) + int(len(digits) > 1) + 2 + width)
	text_put(&t, digits[0])
	if len(digits) > 1 {
		text_put(&t, '.')
		for d in digits[1:] { text_put(&t, d) }
	}
	text_put(&t, 'e')
	text_put(&t, exponent < 0 ? '-' : '+')
	put_digits(t.p[t.n:], size, width)
	return from_cell(t.str)
}

shortest_digits :: proc "contextless" (x: f64, out: []u8) -> (n, exponent: int) {
	digits, scale := shortest_decimal(x)
	n = u64_write(raw_data(out), digits)
	exponent = scale + n - 1
	for n > 1 && out[n - 1] == '0' { n -= 1 }
	return
}

number_proto_to_exponential :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	f := this_number(vm, this) or_return
	digits := to_integer(vm, arg(args, argc, 0)) or_return
	if f - f != 0 { return non_finite_str(vm, f), true }
	number_format_arg(vm, digits, 0, 100, "toExponential()") or_return
	x := abs(f)
	buf: [128]u8 = ---
	n := int(digits) + 1
	exponent := 0
	if x == 0 {
		if is_undefined(arg(args, argc, 0)) { n = 1 }
		for i in 0 ..< n { buf[i] = '0' }
	} else if is_undefined(arg(args, argc, 0)) {
		n, exponent = shortest_digits(x, buf[:])
	} else {
		exponent = f64_precision_digits(x, n, buf[:])
	}
	return text_exponential(vm, f < 0, buf[:n], exponent), true
}

number_proto_to_precision :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	f := this_number(vm, this) or_return
	if is_undefined(arg(args, argc, 0)) { return from_cell(num_to_str(vm, f)), true }
	digits := to_integer(vm, args[0]) or_return
	if f - f != 0 { return non_finite_str(vm, f), true }
	number_format_arg(vm, digits, 1, 100, "toPrecision()") or_return
	p := int(digits)
	x := abs(f)
	buf: [128]u8 = ---
	exponent := 0
	if x == 0 {
		for i in 0 ..< p { buf[i] = '0' }
	} else {
		exponent = f64_precision_digits(x, p, buf[:])
	}
	if exponent < -6 || exponent >= p {
		return text_exponential(vm, f < 0, buf[:p], exponent), true
	}
	t := text_open(vm, f < 0, exponent < 0 ? p + 1 - exponent : p + int(exponent + 1 < p))
	if exponent >= 0 {
		for i in 0 ..< p {
			if i == exponent + 1 { text_put(&t, '.') }
			text_put(&t, buf[i])
		}
	} else {
		text_put(&t, '0')
		text_put(&t, '.')
		for _ in 0 ..< -exponent - 1 { text_put(&t, '0') }
		for d in buf[:p] { text_put(&t, d) }
	}
	return text_finish(vm, &t), true
}

@(private="file")
build_number_ctor :: proc "contextless" (vm: ^VM, o: ^Object) {
	@(static, rodata) constants := [?]struct { name: string, value: f64 } {
		{"MAX_SAFE_INTEGER", 9007199254740991}, {"MIN_SAFE_INTEGER", -9007199254740991},
		{"MAX_VALUE", max(f64)}, {"MIN_VALUE", 0h0000_0000_0000_0001}, {"EPSILON", 0h3cb0_0000_0000_0000},
		{"POSITIVE_INFINITY", F64_INF}, {"NEGATIVE_INFINITY", -F64_INF}, {"NaN", F64_NAN},
	}
	ctor_open(vm, o, len(constants) + 6)
	for c in constants { def_value(vm, o, c.name, from_f64(c.value), {}) }
	def_value(vm, o, "parseFloat", vm.builtins.parse_float)
	def_value(vm, o, "parseInt", vm.builtins.parse_int)
	def_fns(vm, o, {
		{"isFinite", 1, number_is_finite}, {"isInteger", 1, number_is_integer},
		{"isNaN", 1, number_is_nan}, {"isSafeInteger", 1, number_is_safe_integer},
	})
}

@(private="file")
build_number_proto :: proc "contextless" (vm: ^VM, o: ^Object) {
	proto_open(vm, o, 6)
	def_fns(vm, o, {
		{"toExponential", 1, number_proto_to_exponential}, {"toFixed", 1, number_proto_to_fixed},
		{"toLocaleString", 0, number_proto_to_locale_string}, {"toPrecision", 1, number_proto_to_precision},
		{"toString", 1, number_proto_to_string}, {"valueOf", 0, number_proto_value_of},
	})
}

init_number :: proc(vm: ^VM) {
	wrapper_lazy(vm, .Number, .Number, from_int(0), build_number_proto)
	ctor_global(vm, .Number, "Number", 1, number_call, number_construct, build_number_ctor)
	vm.builtins.parse_float = from_cell(def_fn(vm, vm.global, "parseFloat", 1, global_parse_float))
	vm.builtins.parse_int = from_cell(def_fn(vm, vm.global, "parseInt", 2, global_parse_int))
	def_fn(vm, vm.global, "isFinite", 1, global_is_finite)
	def_fn(vm, vm.global, "isNaN", 1, global_is_nan)
}
