package day

import "base:intrinsics"
import "core:time"

when ODIN_OS == .Darwin { foreign import libm "system:System" } else { foreign import libm "system:m" }

@(default_calling_convention="c")
foreign libm {
	@(link_name="acos")  c_acos  :: proc(x: f64) -> f64 ---
	@(link_name="acosh") c_acosh :: proc(x: f64) -> f64 ---
	@(link_name="asin")  c_asin  :: proc(x: f64) -> f64 ---
	@(link_name="asinh") c_asinh :: proc(x: f64) -> f64 ---
	@(link_name="atan")  c_atan  :: proc(x: f64) -> f64 ---
	@(link_name="atanh") c_atanh :: proc(x: f64) -> f64 ---
	@(link_name="atan2") c_atan2 :: proc(y, x: f64) -> f64 ---
	@(link_name="cbrt")  c_cbrt  :: proc(x: f64) -> f64 ---
	@(link_name="cos")   c_cos   :: proc(x: f64) -> f64 ---
	@(link_name="cosh")  c_cosh  :: proc(x: f64) -> f64 ---
	@(link_name="exp")   c_exp   :: proc(x: f64) -> f64 ---
	@(link_name="expm1") c_expm1 :: proc(x: f64) -> f64 ---
	@(link_name="hypot") c_hypot :: proc(x, y: f64) -> f64 ---
	@(link_name="log")   c_log   :: proc(x: f64) -> f64 ---
	@(link_name="log1p") c_log1p :: proc(x: f64) -> f64 ---
	@(link_name="log10") c_log10 :: proc(x: f64) -> f64 ---
	@(link_name="log2")  c_log2  :: proc(x: f64) -> f64 ---
	@(link_name="pow")   c_pow   :: proc(x, y: f64) -> f64 ---
	@(link_name="fmod")  c_fmod  :: proc(x, y: f64) -> f64 ---
	@(link_name="sin")   c_sin   :: proc(x: f64) -> f64 ---
	@(link_name="sinh")  c_sinh  :: proc(x: f64) -> f64 ---
	@(link_name="tan")   c_tan   :: proc(x: f64) -> f64 ---
	@(link_name="tanh")  c_tanh  :: proc(x: f64) -> f64 ---
}

js_pow :: proc "contextless" (x, y: f64) -> f64 {
	if y == 2 { return x * x }
	if y != y || (abs(x) == 1 && abs(y) == F64_INF) { return F64_NAN }
	return c_pow(x, y)
}

@(private="file")
num_arg :: #force_inline proc "contextless" (vm: ^VM, args: [^]Value, argc, i: int) -> (f64, bool) {
	if i >= argc { return F64_NAN, true }
	v := args[i]
	if is_number(v) { return as_num(v), true }
	return to_number(vm, v)
}

@(private="file")
unary :: proc($F: proc "c" (x: f64) -> f64) -> Native_Fn {
	return proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
		x := num_arg(vm, args, argc, 0) or_return
		return from_f64(F(x)), true
	}
}

@(private="file") f_floor :: proc "c" (x: f64) -> f64 { return intrinsics.simd_extract(intrinsics.simd_floor(#simd[1]f64{x}), 0) }
@(private="file") f_ceil  :: proc "c" (x: f64) -> f64 { return intrinsics.simd_extract(intrinsics.simd_ceil(#simd[1]f64{x}), 0) }
@(private="file") f_trunc :: proc "c" (x: f64) -> f64 { return intrinsics.simd_extract(intrinsics.simd_trunc(#simd[1]f64{x}), 0) }
@(private="file") f_sqrt  :: proc "c" (x: f64) -> f64 { return intrinsics.sqrt(x) }
@(private="file") f_fround   :: proc "c" (x: f64) -> f64 { return f64(f32(x)) }
@(private="file") f_f16round :: proc "c" (x: f64) -> f64 { return f64(f16(x)) }
@(private="file") f_sign :: proc "c" (x: f64) -> f64 { return x > 0 ? 1 : x < 0 ? -1 : x }

f64_copysign :: #force_inline proc "contextless" (x, sign: f64) -> f64 {
	return transmute(f64)(transmute(u64)x & ~u64(1 << 63) | transmute(u64)sign & (1 << 63))
}

js_round :: #force_inline proc "c" (x: f64) -> f64 {
	r := intrinsics.simd_extract(intrinsics.simd_floor(#simd[1]f64{x}), 0)
	if x - r >= 0.5 { r += 1 }
	return f64_copysign(r, x)
}

@(private="file")
rounding :: proc($F: proc "c" (x: f64) -> f64) -> Native_Fn {
	return proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
		if argc > 0 && is_int(args[0]) { return args[0], true }
		x := num_arg(vm, args, argc, 0) or_return
		return from_f64(F(x)), true
	}
}

math_abs :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	if argc > 0 && is_int(args[0]) { return from_i64(abs(i64(as_int(args[0])))), true }
	x := num_arg(vm, args, argc, 0) or_return
	return from_f64(abs(x)), true
}

math_atan2 :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	y := num_arg(vm, args, argc, 0) or_return
	x := num_arg(vm, args, argc, 1) or_return
	return from_f64(c_atan2(y, x)), true
}

math_pow :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	x := num_arg(vm, args, argc, 0) or_return
	y := num_arg(vm, args, argc, 1) or_return
	return from_f64(js_pow(x, y)), true
}

math_clz32 :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	x := to_int32(vm, arg(args, argc, 0)) or_return
	return from_int(i32(intrinsics.count_leading_zeros(u32(x)))), true
}

math_imul :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	x := to_int32(vm, arg(args, argc, 0)) or_return
	y := to_int32(vm, arg(args, argc, 1)) or_return
	return from_int(x * y), true
}

f64_max :: #force_inline proc "contextless" (a, b: f64) -> f64 {
	if a > b { return a }
	if b > a { return b }
	return a == b ? transmute(f64)(transmute(u64)a & transmute(u64)b) : F64_NAN
}
f64_min :: #force_inline proc "contextless" (a, b: f64) -> f64 {
	if a < b { return a }
	if b < a { return b }
	return a == b ? transmute(f64)(transmute(u64)a | transmute(u64)b) : F64_NAN
}

@(private="file")
extremum :: #force_inline proc "contextless" (vm: ^VM, args: [^]Value, argc: int, $largest: bool) -> (res: Value, ok: bool) {
	if argc == 2 && both_int(args[0], args[1]) {
		a, b := as_int(args[0]), as_int(args[1])
		when largest { return from_int(max(a, b)), true } else { return from_int(min(a, b)), true }
	}
	best := largest ? -F64_INF : F64_INF
	for i in 0 ..< argc {
		x := num_arg(vm, args, argc, i) or_return
		when largest { best = f64_max(best, x) } else { best = f64_min(best, x) }
	}
	return from_f64(best), true
}

math_max :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return extremum(vm, args, argc, true) }
math_min :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return extremum(vm, args, argc, false) }

math_hypot :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	if argc == 2 && is_number(args[0]) && is_number(args[1]) { return from_f64(c_hypot(as_num(args[0]), as_num(args[1]))), true }
	peak: f64
	infinite, nan := false, false
	for i in 0 ..< argc {
		x := abs(num_arg(vm, args, argc, i) or_return)
		args[i] = box_double(x != x ? F64_NAN : x)
		infinite ||= x == F64_INF
		nan ||= x != x
		peak = max(peak, x)
	}
	if infinite { return from_f64(F64_INF), true }
	if nan { return NAN_VALUE, true }
	if peak == 0 { return from_int(0), true }
	exponent := transmute(u64)peak & (0x7ff << 52)
	scale := transmute(f64)(clamp(exponent, 1 << 52, 2045 << 52))
	sum, lost: f64
	for i in 0 ..< argc {
		x := as_double(args[i]) / scale
		y := x * x - lost
		next := sum + y
		lost = (next - sum) - y
		sum = next
	}
	return from_f64(intrinsics.sqrt(sum) * scale), true
}

math_random :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	s := &vm.builtins.random
	a, b := s[0], s[1]
	s[0] = b
	a ~= a << 23
	s[1] = a ~ b ~ (a >> 18) ~ (b >> 5)
	return box_double(transmute(f64)((s[1] + b) >> 12 | 1023 << 52) - 1), true
}

Exact_Sum :: struct { limbs: [36]u64 }

exact_sum_add :: proc "contextless" (s: ^Exact_Sum, x: f64) {
	m, e := f64_split(abs(x))
	at := uint(e + 1074)
	limb, off := at / 64, at % 64
	wide := u128(m) << off
	carry: u64
	if x < 0 {
		s.limbs[limb], carry = limb_sbb(s.limbs[limb], u64(wide), 0)
		s.limbs[limb + 1], carry = limb_sbb(s.limbs[limb + 1], u64(wide >> 64), carry)
		for i := limb + 2; carry != 0 && i < len(s.limbs); i += 1 { s.limbs[i], carry = limb_sbb(s.limbs[i], 0, carry) }
	} else {
		s.limbs[limb], carry = limb_adc(s.limbs[limb], u64(wide), 0)
		s.limbs[limb + 1], carry = limb_adc(s.limbs[limb + 1], u64(wide >> 64), carry)
		for i := limb + 2; carry != 0 && i < len(s.limbs); i += 1 { s.limbs[i], carry = limb_adc(s.limbs[i], 0, carry) }
	}
}

exact_sum_round :: proc "contextless" (s: ^Exact_Sum) -> f64 {
	p := raw_data(s.limbs[:])
	sign := s.limbs[len(s.limbs) - 1] >> 63
	if sign != 0 {
		for &x in s.limbs { x = ~x }
		limbs_add_1(p, p, len(s.limbs), 1)
	}
	n := limbs_trim(p, len(s.limbs))
	bits := limbs_bit_length(p, n)
	if bits <= 53 { return transmute(f64)(sign << 63 | s.limbs[0]) }
	drop := bits - 53
	round_at := drop - 1
	rounded := s.limbs[round_at / 64] >> uint(round_at % 64) & 1
	sticky := s.limbs[round_at / 64] & (1 << uint(round_at % 64) - 1) != 0 || limbs_trim(p, round_at / 64) != 0
	limb, off := drop / 64, uint(drop % 64)
	mantissa := s.limbs[limb] >> off
	if off > 11 { mantissa |= s.limbs[limb + 1] << (64 - off) }
	mantissa &= 1 << 53 - 1
	if rounded == 1 && (sticky || mantissa & 1 == 1) { mantissa += 1 }
	out := u64(drop) << 52 + mantissa
	return transmute(f64)(sign << 63 | min(out, 0x7ff << 52))
}

math_sum_precise :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	items := arg(args, argc, 0)
	if is_nullish(items) { return throw_type(vm, "%s is not iterable", items) }
	it := iter_open(vm, items) or_return
	sum: Exact_Sum
	special: f64
	only_minus_zero := true
	count := 0
	for {
		v, done := iter_next(vm, &it) or_return
		if done { break }
		count += 1
		if !is_number(v) || count >= 1 << 53 {
			if is_number(v) { throw_range(vm, "Too many values to sum") } else { throw_type(vm, "%s is not a number", v) }
			iter_close(vm, &it, true)
			return EXC, false
		}
		x := as_num(v)
		if x - x != 0 { special += x }
		if x != 0 {
			only_minus_zero = false
			if x - x == 0 { exact_sum_add(&sum, x) }
		} else if transmute(u64)x == 0 { only_minus_zero = false }
	}
	if special != 0 { return from_f64(special), true }
	return from_f64(only_minus_zero ? -0.0 : exact_sum_round(&sum)), true
}

init_math :: proc(vm: ^VM) {
	now := time.now()
	seed := u64(now._nsec) ~ u64(uintptr(vm))
	for &word in vm.builtins.random {
		seed += 0x9e3779b97f4a7c15
		z := (seed ~ seed >> 30) * 0xbf58476d1ce4e5b9
		z = (z ~ z >> 27) * 0x94d049bb133111eb
		word = z ~ z >> 31
	}
	m := new_object(vm, vm.protos[.Object])
	def_value(vm, vm.global, "Math", from_cell(m))
	constants := [?]struct { name: string, value: f64 } {
		{"E", 2.718281828459045}, {"LN10", 2.302585092994046}, {"LN2", 0.6931471805599453}, {"LOG10E", 0.4342944819032518},
		{"LOG2E", 1.4426950408889634}, {"PI", 3.141592653589793}, {"SQRT1_2", 0.7071067811865476}, {"SQRT2", 1.4142135623730951},
	}
	for c in constants { def_value(vm, m, c.name, from_f64(c.value), {}) }
	def_fn(vm, m, "abs", 1, math_abs, .Math_Abs)
	def_fn(vm, m, "ceil", 1, rounding(f_ceil), .Math_Ceil)
	def_fn(vm, m, "floor", 1, rounding(f_floor), .Math_Floor)
	def_fn(vm, m, "round", 1, rounding(js_round), .Math_Round)
	def_fn(vm, m, "trunc", 1, rounding(f_trunc), .Math_Trunc)
	def_fn(vm, m, "sqrt", 1, unary(f_sqrt), .Math_Sqrt)
	def_fn(vm, m, "sign", 1, unary(f_sign), .Math_Sign)
	def_fn(vm, m, "fround", 1, unary(f_fround), .Math_Fround)
	def_fn(vm, m, "min", 2, math_min, .Math_Min)
	def_fn(vm, m, "max", 2, math_max, .Math_Max)
	def_fn(vm, m, "imul", 2, math_imul, .Math_Imul)
	def_fn(vm, m, "clz32", 1, math_clz32, .Math_Clz32)
	def_fns(vm, m, {
		{"acos", 1, unary(c_acos)}, {"acosh", 1, unary(c_acosh)}, {"asin", 1, unary(c_asin)},
		{"asinh", 1, unary(c_asinh)}, {"atan", 1, unary(c_atan)}, {"atanh", 1, unary(c_atanh)}, {"atan2", 2, math_atan2},
		{"cbrt", 1, unary(c_cbrt)}, {"expm1", 1, unary(c_expm1)},
		{"cos", 1, unary(c_cos)}, {"cosh", 1, unary(c_cosh)}, {"exp", 1, unary(c_exp)},
		{"f16round", 1, unary(f_f16round)}, {"hypot", 2, math_hypot},
		{"log", 1, unary(c_log)}, {"log1p", 1, unary(c_log1p)}, {"log2", 1, unary(c_log2)}, {"log10", 1, unary(c_log10)},
		{"pow", 2, math_pow}, {"random", 0, math_random},
		{"sin", 1, unary(c_sin)}, {"sinh", 1, unary(c_sinh)},
		{"sumPrecise", 1, math_sum_precise}, {"tan", 1, unary(c_tan)}, {"tanh", 1, unary(c_tanh)},
	})
	def_tag(vm, m, "Math")
}
