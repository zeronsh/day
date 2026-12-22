package day

@(private="file")
this_date :: #force_inline proc "contextless" (vm: ^VM, this: Value) -> (d: ^Wrapper, ok: bool) {
	if is_kind(this, .Date) { return (^Wrapper)(uintptr(this)), true }
	throw_type(vm, "this is not a Date object")
	return
}

Date_Guards :: struct { to_primitive, value_of: Slot_Guard, instance: u32 }

date_as_number :: #force_inline proc "contextless" (vm: ^VM, o: ^Object) -> Value {
	g := &vm.builtins.date
	if o.kind != .Date || o.shape != g.instance || !guard_holds(&g.to_primitive) || !guard_holds(&g.value_of) { return EMPTY }
	return (^Wrapper)(o).value
}

@(private="file")
date_ms :: #force_inline proc "contextless" (v: Value) -> i64 { return is_int(v) ? i64(as_int(v)) : i64(as_double(v)) }

@(private="file")
local_ms :: #force_inline proc "contextless" (vm: ^VM, v: Value) -> i64 {
	t := date_ms(v)
	return t + zone_offset(vm, t)
}

@(private="file")
date_store :: #force_inline proc "contextless" (d: ^Wrapper, t: f64) -> Value {
	d.value = from_f64(time_clip(t))
	return d.value
}

@(private="file")
getter :: proc "contextless" ($F: Date_Field, $UTC: bool) -> Native_Fn {
	return proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
		d := this_date(vm, this) or_return
		if d.value == NAN_VALUE { return NAN_VALUE, true }
		return from_int(ms_field(UTC ? date_ms(d.value) : local_ms(vm, d.value), F)), true
	}
}

@(private="file")
setter :: proc "contextless" ($F: Date_Field, $COUNT: int, $UTC: bool) -> Native_Fn {
	return proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
		return date_set(vm, this, args, argc, F, COUNT, UTC)
	}
}

@(private="file")
date_set :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int, first: Date_Field, count: int, utc: bool) -> (res: Value, ok: bool) {
	d := this_date(vm, this) or_return
	before := d.value
	given: [4]f64
	n := clamp(argc, 1, count)
	for i in 0 ..< n { given[i] = to_number(vm, arg(args, argc, i)) or_return }
	t: i64
	if before != NAN_VALUE {
		t = utc ? date_ms(before) : local_ms(vm, before)
	} else if first != .Full_Year {
		return NAN_VALUE, true
	}
	day, ms := ms_split(t)
	whole, rest := f64(day), f64(ms)
	pick :: #force_inline proc "contextless" (given: ^[4]f64, n, slot: int, old: i32) -> f64 { return slot >= 0 && slot < n ? given[slot & 3] : f64(old) }
	if first <= .Date {
		y, m, date := civil_from_days(day)
		at := int(first)
		whole = make_day(pick(&given, n, 0 - at, y), pick(&given, n, 1 - at, m - 1), pick(&given, n, 2 - at, date))
	} else {
		s := i32(u32(ms) / 1000)
		at := int(first) - int(Date_Field.Hours)
		rest = make_time(pick(&given, n, 0 - at, s / 3600), pick(&given, n, 1 - at, s / 60 % 60), pick(&given, n, 2 - at, s % 60), pick(&given, n, 3 - at, ms % 1000))
	}
	total := make_date(whole, rest)
	return date_store(d, utc ? total : utc_from_local(vm, total)), true
}

date_get_time :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	d := this_date(vm, this) or_return
	return d.value, true
}

date_set_time :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	d := this_date(vm, this) or_return
	t := to_number(vm, arg(args, argc, 0)) or_return
	return date_store(d, t), true
}

date_get_timezone_offset :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	d := this_date(vm, this) or_return
	if d.value == NAN_VALUE { return NAN_VALUE, true }
	return from_f64(f64(0 - zone_offset(vm, date_ms(d.value))) / 60_000), true
}

date_get_year :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	d := this_date(vm, this) or_return
	if d.value == NAN_VALUE { return NAN_VALUE, true }
	return from_int(ms_field(local_ms(vm, d.value), .Full_Year) - 1900), true
}

@(private="file")
widen_year :: #force_inline proc "contextless" (year: f64) -> f64 { return year > -1 && year < 100 ? f64_trunc(year) + 1900 : year }

date_set_year :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	d := this_date(vm, this) or_return
	before := d.value
	year := to_number(vm, arg(args, argc, 0)) or_return
	day, ms := ms_split(before == NAN_VALUE ? 0 : local_ms(vm, before))
	_, m, date := civil_from_days(day)
	whole := make_day(widen_year(year), f64(m - 1), f64(date))
	return date_store(d, utc_from_local(vm, make_date(whole, f64(ms)))), true
}

@(private="file")
date_from_parts :: proc "contextless" (vm: ^VM, args: [^]Value, argc: int) -> (t: f64, ok: bool) {
	p := [7]f64{F64_NAN, 0, 1, 0, 0, 0, 0}
	for i in 0 ..< min(argc, 7) { p[i] = to_number(vm, args[i]) or_return }
	return make_date(make_day(widen_year(p[0]), p[1], p[2]), make_time(p[3], p[4], p[5], p[6])), true
}

@(private="file")
date_from_value :: proc "contextless" (vm: ^VM, v: Value) -> (t: f64, ok: bool) {
	if is_number(v) { return as_num(v), true }
	if is_kind(v, .Date) { return as_num((^Wrapper)(uintptr(v)).value), true }
	p := to_primitive(vm, v) or_return
	if is_string(p) { return parse_date(vm, as_string(p)) }
	return to_number(vm, p)
}

date_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	t: f64
	switch argc {
	case 0: t = date_now()
	case 1: t = date_from_value(vm, args[0]) or_return
	case:   t = utc_from_local(vm, date_from_parts(vm, args, argc) or_return)
	}
	proto := proto_from_ctor(vm, this, .Date) or_return
	d := cast(^Wrapper)new_object_kind(vm, .Date, size_of(Wrapper), proto)
	date_store(d, t)
	return from_cell(d), true
}

date_call :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	text: [DATE_TEXT_MAX]u8 = ---
	n := date_text_local(vm, raw_data(text[:]), i64(date_now()), .Both)
	return from_cell(str_from_latin1(vm, text[:n])), true
}

date_now_fn :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return from_f64(date_now()), true }

date_parse_fn :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	s := to_str(vm, arg(args, argc, 0)) or_return
	return from_f64(parse_date(vm, s) or_return), true
}

date_utc_fn :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	t := date_from_parts(vm, args, argc) or_return
	return from_f64(time_clip(t)), true
}

@(private="file") Date_Style :: enum u8 { Local, Locale, UTC, ISO }

@(private="file")
formatter :: proc "contextless" ($S: Date_Style, $P: Date_Parts) -> Native_Fn {
	return proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return date_format(vm, this, S, P) }
}

@(private="file")
date_format :: proc "contextless" (vm: ^VM, this: Value, style: Date_Style, parts: Date_Parts) -> (res: Value, ok: bool) {
	d := this_date(vm, this) or_return
	if d.value == NAN_VALUE {
		if style == .ISO { return throw_range(vm, "Invalid time value") }
		return from_cell(str_from_utf8(vm, "Invalid Date")), true
	}
	t := date_ms(d.value)
	text: [DATE_TEXT_MAX]u8 = ---
	p := raw_data(text[:])
	n: int
	switch style {
	case .Local:  n = date_text_local(vm, p, t, parts)
	case .Locale: n = date_text_locale(vm, p, t, parts)
	case .UTC:    n = date_text_utc(p, t)
	case .ISO:    n = date_text_iso(p, t)
	}
	return from_cell(str_from_latin1(vm, text[:n])), true
}

date_to_json :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := from_cell(to_object(vm, this) or_return)
	tv := to_primitive(vm, o, .Number) or_return
	if is_number(tv) && as_num(tv) - as_num(tv) != 0 { return NULL, true }
	f := get(vm, o, vm.names.toISOString) or_return
	if !is_callable(f) { return throw_type(vm, "toISOString is not a function") }
	return call(vm, f, o)
}

date_to_primitive :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	if !is_object(this) { return throw_type(vm, "Date.prototype[Symbol.toPrimitive] called on non-object") }
	hint := arg(args, argc, 0)
	if is_string(hint) {
		key := key_from_str(vm, as_string(hint))
		if key == vm.names.string_ || key == vm.names.default_ { return ordinary_to_primitive(vm, this, .String) }
		if key == vm.names.number { return ordinary_to_primitive(vm, this, .Number) }
	}
	return throw_type(vm, "Invalid hint: %s", hint)
}

@(private="file")
build_date_ctor :: proc "contextless" (vm: ^VM, o: ^Object) {
	ctor_open(vm, o, 3)
	def_fns(vm, o, {{"now", 0, date_now_fn}, {"parse", 1, date_parse_fn}, {"UTC", 7, date_utc_fn}})
}

@(private="file")
build_date_proto :: proc "contextless" (vm: ^VM, o: ^Object) {
	methods := [?]Fn_Spec{
		{"toString", 0, formatter(.Local, .Both)}, {"toDateString", 0, formatter(.Local, .Date)}, {"toTimeString", 0, formatter(.Local, .Time)},
		{"toISOString", 0, formatter(.ISO, .Both)}, {"toLocaleString", 0, formatter(.Locale, .Both)},
		{"toLocaleDateString", 0, formatter(.Locale, .Date)}, {"toLocaleTimeString", 0, formatter(.Locale, .Time)},
		{"getTime", 0, date_get_time}, {"valueOf", 0, date_get_time}, {"setTime", 1, date_set_time},
		{"getTimezoneOffset", 0, date_get_timezone_offset},
		{"getFullYear", 0, getter(.Full_Year, false)}, {"getUTCFullYear", 0, getter(.Full_Year, true)},
		{"getMonth", 0, getter(.Month, false)}, {"getUTCMonth", 0, getter(.Month, true)},
		{"getDate", 0, getter(.Date, false)}, {"getUTCDate", 0, getter(.Date, true)},
		{"getDay", 0, getter(.Day, false)}, {"getUTCDay", 0, getter(.Day, true)},
		{"getHours", 0, getter(.Hours, false)}, {"getUTCHours", 0, getter(.Hours, true)},
		{"getMinutes", 0, getter(.Minutes, false)}, {"getUTCMinutes", 0, getter(.Minutes, true)},
		{"getSeconds", 0, getter(.Seconds, false)}, {"getUTCSeconds", 0, getter(.Seconds, true)},
		{"getMilliseconds", 0, getter(.Ms, false)}, {"getUTCMilliseconds", 0, getter(.Ms, true)},
		{"setFullYear", 3, setter(.Full_Year, 3, false)}, {"setUTCFullYear", 3, setter(.Full_Year, 3, true)},
		{"setMonth", 2, setter(.Month, 2, false)}, {"setUTCMonth", 2, setter(.Month, 2, true)},
		{"setDate", 1, setter(.Date, 1, false)}, {"setUTCDate", 1, setter(.Date, 1, true)},
		{"setHours", 4, setter(.Hours, 4, false)}, {"setUTCHours", 4, setter(.Hours, 4, true)},
		{"setMinutes", 3, setter(.Minutes, 3, false)}, {"setUTCMinutes", 3, setter(.Minutes, 3, true)},
		{"setSeconds", 2, setter(.Seconds, 2, false)}, {"setUTCSeconds", 2, setter(.Seconds, 2, true)},
		{"setMilliseconds", 1, setter(.Ms, 1, false)}, {"setUTCMilliseconds", 1, setter(.Ms, 1, true)},
		{"toJSON", 1, date_to_json}, {"getYear", 0, date_get_year}, {"setYear", 1, date_set_year},
	}
	proto_open(vm, o, len(methods) + 3)
	def_fns(vm, o, methods[:])
	to_utc := def_fn(vm, o, "toUTCString", 0, formatter(.UTC, .Both))
	def_value(vm, o, "toGMTString", from_cell(to_utc))
	key, display := builtin_key(vm, "@@toPrimitive")
	put(vm, o, key, from_cell(native_alloc(vm, display, 1, date_to_primitive)), {.Configurable})
	vm.builtins.date = {slot_guard(vm, o, key), slot_guard(vm, o, vm.names.valueOf), u32(shape_id(vm, shape_root(vm, o, .Date, 0)))}
}

init_date :: proc(vm: ^VM) {
	zone_init(vm)
	object_lazy(vm, vm.protos[.Object], build_date_proto, .Date)
	ctor_global(vm, .Date, "Date", 7, date_call, date_construct, build_date_ctor)
}
