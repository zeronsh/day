package day


MAX_SAFE :: i64(1) << 53 - 1

to_bool :: #force_inline proc "contextless" (v: Value) -> bool {
	if is_bool(v) { return v == TRUE }
	if is_int(v) { return as_int(v) != 0 }
	return to_bool_slow(v)
}

@(private = "file") to_bool_slow :: proc "contextless" (v: Value) -> bool {
	if is_number(v) { f := as_double(v); return f != 0 && f == f }
	if !is_cell(v) { return false }
	#partial switch cell_kind(v) {
	case .String: return as_string(v).len != 0
	case .BigInt: return (^BigInt)(as_cell(v)).n != 0
	}
	return true
}

to_number :: #force_inline proc "contextless" (vm: ^VM, v: Value) -> (ret: f64, ok: bool) {
	if is_int(v) { return f64(as_int(v)), true }
	if is_number(v) { return as_double(v), true }
	return to_number_slow(vm, v)
}

@(private = "file") to_number_slow :: #force_no_inline proc "contextless" (vm: ^VM, v: Value) -> (ret: f64, ok: bool) {
	switch v {
	case UNDEFINED: return F64_NAN, true
	case NULL, FALSE: return 0, true
	case TRUE: return 1, true
	}
	#partial switch cell_kind(v) {
	case .String: return str_to_num(vm, as_string(v)), true
	case .Symbol:
		throw_type(vm, "Cannot convert a Symbol value to a number")
		return 0, false
	case .BigInt:
		throw_type(vm, "Cannot convert a BigInt value to a number")
		return 0, false
	}
	p := to_primitive(vm, v, .Number) or_return
	if p == v { return F64_NAN, true }
	return to_number(vm, p)
}

to_numeric :: #force_inline proc "contextless" (vm: ^VM, v: Value) -> (ret: Value, ok: bool) {
	if is_number(v) { return v, true }
	return to_numeric_slow(vm, v)
}

@(private = "file") to_numeric_slow :: #force_no_inline proc "contextless" (vm: ^VM, v: Value) -> (ret: Value, ok: bool) {
	p := v
	if is_object(v) { p = to_primitive(vm, v, .Number) or_return }
	if is_bigint(p) || is_number(p) { return p, true }
	return from_f64(to_number(vm, p) or_return), true
}

TWO_62 :: f64(1 << 62)

f64_to_int32 :: #force_inline proc "contextless" (f: f64) -> i32 {
	if abs(f) < TWO_62 { return i32(u32(u64(i64(f)))) }
	return f64_to_int32_wrap(f)
}

f64_to_int32_wrap :: proc "contextless" (f: f64) -> i32 {
	b := transmute(u64)f
	e := int(b >> 52 & 0x7ff) - 1075
	m := b & (1 << 52 - 1) | 1 << 52
	r: u32
	switch {
	case e >= 32 || e <= -53: r = 0
	case e >= 0: r = u32(m << uint(e))
	case: r = u32(m >> uint(-e))
	}
	return b >> 63 != 0 ? i32(-r) : i32(r)
}

to_int32 :: #force_inline proc "contextless" (vm: ^VM, v: Value) -> (ret: i32, ok: bool) {
	if is_int(v) { return as_int(v), true }
	if is_number(v) { return f64_to_int32(as_double(v)), true }
	return to_int32_slow(vm, v)
}

@(private = "file") to_int32_slow :: #force_no_inline proc "contextless" (vm: ^VM, v: Value) -> (ret: i32, ok: bool) {
	return f64_to_int32(to_number(vm, v) or_return), true
}

to_uint32 :: #force_inline proc "contextless" (vm: ^VM, v: Value) -> (ret: u32, ok: bool) {
	return u32(to_int32(vm, v) or_return), true
}

f64_trunc :: #force_inline proc "contextless" (f: f64) -> f64 {
	if abs(f) < TWO_62 { return f64(i64(f)) }
	return f == f ? f : 0
}

to_integer :: #force_inline proc "contextless" (vm: ^VM, v: Value) -> (ret: f64, ok: bool) {
	if is_int(v) { return f64(as_int(v)), true }
	return f64_trunc(to_number(vm, v) or_return), true
}

to_length :: #force_inline proc "contextless" (vm: ^VM, v: Value) -> (ret: i64, ok: bool) {
	if is_int(v) { return i64(max(as_int(v), 0)), true }
	f := to_integer(vm, v) or_return
	return i64(clamp(f, 0, f64(MAX_SAFE))), true
}

to_index :: proc "contextless" (vm: ^VM, v: Value) -> (ret: i64, ok: bool) {
	if is_undefined(v) { return 0, true }
	f := to_integer(vm, v) or_return
	if f < 0 || f > f64(MAX_SAFE) {
		throw_range(vm, "Invalid index")
		return 0, false
	}
	return i64(f), true
}

to_str :: #force_inline proc "contextless" (vm: ^VM, v: Value) -> (ret: ^String, ok: bool) {
	if is_string(v) { return as_string(v), true }
	return to_str_slow(vm, v)
}

@(private = "file") to_str_slow :: #force_no_inline proc "contextless" (vm: ^VM, v: Value) -> (ret: ^String, ok: bool) {
	key_str :: #force_inline proc "contextless" (k: Key) -> ^String { return (^String)(uintptr(k)) }
	if is_int(v) { return int_to_str(vm, as_int(v)), true }
	if is_number(v) { return num_to_str(vm, as_double(v)), true }
	switch v {
	case UNDEFINED: return key_str(vm.names.undefined), true
	case NULL: return key_str(vm.names.null), true
	case TRUE: return key_str(vm.names.true_), true
	case FALSE: return key_str(vm.names.false_), true
	}
	#partial switch cell_kind(v) {
	case .Symbol:
		throw_type(vm, "Cannot convert a Symbol value to a string")
		return nil, false
	case .BigInt: return big_to_text(vm, (^BigInt)(as_cell(v)))
	}
	return to_str(vm, to_primitive(vm, v, .String) or_return)
}

to_object :: #force_inline proc "contextless" (vm: ^VM, v: Value) -> (ret: ^Object, ok: bool) {
	if is_object(v) { return as_object(v), true }
	return to_object_slow(vm, v)
}

@(private = "file") to_object_slow :: #force_no_inline proc "contextless" (vm: ^VM, v: Value) -> (ret: ^Object, ok: bool) {
	kind := Kind.Number
	proto := Proto.Number
	switch {
	case is_nullish(v):
		throw_type(vm, "Cannot convert undefined or null to object")
		return nil, false
	case is_number(v):
	case is_bool(v): kind, proto = .Boolean, .Boolean
	case is_string(v): return new_string_object(vm, as_string(v), vm.protos[.String]), true
	case is_symbol(v): kind, proto = .Symbol_Object, .Symbol
	case: kind, proto = .BigInt_Object, .BigInt
	}
	w := (^Wrapper)(new_object_kind(vm, kind, size_of(Wrapper), vm.protos[proto]))
	w.value = v
	return w, true
}

new_string_object :: proc "contextless" (vm: ^VM, s: ^String, proto: ^Object) -> ^Object {
	w := (^Wrapper)(new_object_kind(vm, .String_Object, size_of(Wrapper), proto))
	w.flags += {.Exotic, .Slow_Elements}
	w.value = from_cell(s)
	return w
}

Hint :: enum u8 { Default, Number, String }

to_primitive :: #force_inline proc "contextless" (vm: ^VM, v: Value, hint := Hint.Default) -> (ret: Value, ok: bool) {
	if !is_object(v) { return v, true }
	return to_primitive_slow(vm, v, hint)
}

@(private = "file") to_primitive_slow :: #force_no_inline proc "contextless" (vm: ^VM, v: Value, hint: Hint) -> (ret: Value, ok: bool) {
	if hint == .Number { if n := date_as_number(vm, as_object(v)); n != EMPTY { return n, true } }
	exotic := get_known(vm, v, vm.names.Symbol_toPrimitive) or_return
	if !is_nullish(exotic) {
		if !is_callable(exotic) { return throw_type(vm, "Symbol.toPrimitive is not a function") }
		if is_kind(exotic, .Native_Function) && (^Native_Function)(as_object(exotic)).call == date_to_primitive {
			return ordinary_to_primitive(vm, v, hint == .Default ? .String : hint)
		}
		name := hint == .Default ? vm.names.default_ : hint == .Number ? vm.names.number : vm.names.string_
		r := call(vm, exotic, v, from_cell(rawptr(uintptr(name)))) or_return
		if !is_object(r) { return r, true }
		return throw_type(vm, "Cannot convert object to primitive value")
	}
	return ordinary_to_primitive(vm, v, hint)
}

ordinary_to_primitive :: proc "contextless" (vm: ^VM, v: Value, hint: Hint) -> (ret: Value, ok: bool) {
	order := [2]Key{vm.names.valueOf, vm.names.toString}
	if hint == .String { order = {vm.names.toString, vm.names.valueOf} }
	for name in order {
		f := get_known(vm, v, name) or_return
		if is_callable(f) {
			r := call(vm, f, v) or_return
			if !is_object(r) { return r, true }
		}
	}
	return throw_type(vm, "Cannot convert object to primitive value")
}

to_key :: #force_inline proc "contextless" (vm: ^VM, v: Value) -> (ret: Key, ok: bool) {
	if is_int(v) && as_int(v) >= 0 { return key_from_index(u32(as_int(v))), true }
	if is_string(v) { return key_from_str(vm, as_string(v)), true }
	return to_key_slow(vm, v)
}

@(private = "file") to_key_slow :: #force_no_inline proc "contextless" (vm: ^VM, v: Value) -> (ret: Key, ok: bool) {
	if is_symbol(v) { return Key(u64(v)), true }
	if is_double(v) {
		f := as_double(v)
		if f >= 0 && f < f64(NO_INDEX) && f64(u32(f)) == f { return key_from_index(u32(f)), true }
	}
	p := to_primitive(vm, v, .String) or_return
	if is_symbol(p) { return Key(u64(p)), true }
	return key_from_str(vm, to_str(vm, p) or_return), true
}

strict_eq :: #force_inline proc "contextless" (vm: ^VM, a, b: Value) -> bool {
	if is_number(a) && is_number(b) { return as_num(a) == as_num(b) }
	if a == b { return true }
	if !is_cell(a) || !is_cell(b) { return false }
	return cells_equal(vm, a, b)
}

@(private = "file") cells_equal :: #force_inline proc "contextless" (vm: ^VM, a, b: Value) -> bool {
	k := cell_kind(a)
	if k != cell_kind(b) { return false }
	if k == .String { return str_eq(vm, as_string(a), as_string(b)) }
	if k == .BigInt { return big_cmp((^BigInt)(as_cell(a)), (^BigInt)(as_cell(b))) == 0 }
	return false
}

same_value :: proc "contextless" (vm: ^VM, a, b: Value) -> bool {
	if is_number(a) && is_number(b) {
		x, y := as_num(a), as_num(b)
		return transmute(u64)x == transmute(u64)y || (x != x && y != y)
	}
	return strict_eq(vm, a, b)
}

same_value_zero :: proc "contextless" (vm: ^VM, a, b: Value) -> bool {
	if is_number(a) && is_number(b) {
		x, y := as_num(a), as_num(b)
		return x == y || (x != x && y != y)
	}
	return strict_eq(vm, a, b)
}

loose_eq :: proc "contextless" (vm: ^VM, a, b: Value) -> (ret: bool, ok: bool) {
	a, b := a, b
	for {
		if is_number(a) && is_number(b) { return as_num(a) == as_num(b), true }
		if a == b { return true, true }
		if is_nullish(a) || is_nullish(b) { return is_nullish(a) && is_nullish(b), true }
		if is_cell(a) && is_cell(b) {
			if cell_kind(a) == cell_kind(b) { return cells_equal(vm, a, b), true }
			if is_object(a) && is_object(b) { return false, true }
		}
		if is_bool(a) { a = from_int(i32(a == TRUE)); continue }
		if is_bool(b) { b = from_int(i32(b == TRUE)); continue }
		if is_object(a) { a = to_primitive(vm, a) or_return; continue }
		if is_object(b) { b = to_primitive(vm, b) or_return; continue }
		if is_symbol(a) || is_symbol(b) { return false, true }
		if is_bigint(b) { a, b = b, a }
		if is_bigint(a) {
			if is_string(b) {
				n, valid := str_to_big(vm, as_string(b))
				return valid && big_cmp((^BigInt)(as_cell(a)), n) == 0, valid || vm.exception == EMPTY
			}
			order, unordered := big_cmp_f64((^BigInt)(as_cell(a)), as_num(b))
			return order == 0 && !unordered, true
		}
		if is_string(a) { a = from_f64(str_to_num(vm, as_string(a))) } else { b = from_f64(str_to_num(vm, as_string(b))) }
	}
}

str_to_big :: proc "contextless" (vm: ^VM, s: ^String) -> (ret: ^BigInt, ok: bool) {
	v := view_trim(str_view(vm, s), true, true)
	if v.len == 0 { return big_from_i64(vm, 0), true }
	if v.l1 == nil {
		if !units_are_latin1(v.u16s, v.len) { return nil, false }
		v = str_view(vm, str_from_view(vm, v))
	}
	return big_parse(vm, string(v.l1[:v.len]))
}

type_of :: proc "contextless" (vm: ^VM, v: Value) -> ^String {
	k: Key
	switch {
	case is_number(v): k = vm.names.number
	case is_bool(v): k = vm.names.boolean
	case v == UNDEFINED: k = vm.names.undefined
	case v == NULL: k = vm.names.object
	case:
		#partial switch cell_kind(v) {
		case .String: k = vm.names.string_
		case .Symbol: k = vm.names.symbol
		case .BigInt: k = vm.names.bigint
		case: k = .Callable in as_cell(v).flags ? vm.names.function : vm.names.object
		}
	}
	return (^String)(uintptr(k))
}

is_space :: #force_inline proc "contextless" (c: u16) -> bool {
	if c < 0x80 { return c == ' ' || (c >= 9 && c <= 13) }
	return is_space_wide(c)
}

@(private = "file") is_space_wide :: #force_inline proc "contextless" (c: u16) -> bool {
	switch c {
	case 0xa0, 0x1680, 0x2000 ..= 0x200a, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000, 0xfeff: return true
	}
	return false
}

@(private = "file") trim_units :: proc "contextless" (p: [^]$T, n: int, front, back: bool) -> (from, to: int) {
	W :: 8 / size_of(T)
	SPACES :: u64(0x2020_2020_2020_2020) when size_of(T) == 1 else u64(0x0020_0020_0020_0020)
	to = n
	if front {
		for from + W <= to && load(u64, p[from:]) == SPACES { from += W }
		for from < to && is_space(u16(p[from])) { from += 1 }
	}
	if back {
		for to - W >= from && load(u64, p[to - W:]) == SPACES { to -= W }
		for to > from && is_space(u16(p[to - 1])) { to -= 1 }
	}
	return
}

trim_bounds :: #force_inline proc "contextless" (v: Str_View, front, back: bool) -> (from, to: int) {
	if v.l1 != nil { return trim_units(v.l1, v.len, front, back) }
	return trim_units(v.u16s, v.len, front, back)
}

view_trim :: #force_inline proc "contextless" (v: Str_View, front, back: bool) -> Str_View {
	from, to := trim_bounds(v, front, back)
	return view_sub(v, from, to)
}
