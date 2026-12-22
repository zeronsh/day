package day

import "base:intrinsics"
import "core:c/libc"

when ODIN_OS == .Darwin { foreign import libc_time "system:System" } else { foreign import libc_time "system:c" }

@(default_calling_convention="c", private="file")
foreign libc_time {
	clock_gettime :: proc(clock: i32, out: ^libc.timespec) -> i32 ---
}

MS_PER_DAY :: i64(86_400_000)
DATE_MAX   :: f64(8.64e15)

Date_Field :: enum u8 { Full_Year, Month, Date, Hours, Minutes, Seconds, Ms, Day }

@(private="file") DAY_BIAS  :: 719_468 + 146_097 * 700
@(private="file") YEAR_BIAS :: 400 * 700

ms_split :: #force_inline proc "contextless" (t: i64) -> (day: i32, ms: i32) {
	SHIFT :: 100_000_002
	u := u64(t + SHIFT * MS_PER_DAY)
	q := u / u64(MS_PER_DAY)
	return i32(q) - SHIFT, i32(u32(u) - u32(q) * u32(MS_PER_DAY))
}

civil_from_days :: #force_inline proc "contextless" (day: i32) -> (year, month, date: i32) {
	n1 := 4 * u32(day + DAY_BIAS) + 3
	century := n1 / 146_097
	n2 := n1 % 146_097 | 3
	p := u64(n2) * 2_939_745
	z := u32(p >> 32)
	day_of_year := u32(p) / 2_939_745 / 4
	n3 := 2141 * day_of_year + 197_913
	wrap := i32(day_of_year >= 306)
	return i32(100 * century + z) - YEAR_BIAS + wrap, i32(n3 >> 16) - 12 * wrap, i32((n3 & 0xffff) / 2141) + 1
}

days_from_civil :: #force_inline proc "contextless" (year, month: i32) -> i32 {
	early := i32(month <= 2)
	y := u32(year - early + YEAR_BIAS)
	c := y / 100
	m := u32(month + 12 * early)
	return i32(1461 * y / 4 - c + c / 4 + (979 * m - 2919) / 32) - DAY_BIAS
}

week_day :: #force_inline proc "contextless" (day: i32) -> i32 { return i32(u32(day + 4 + 7 * 100_000_000) % 7) }

ms_field :: #force_inline proc "contextless" (t: i64, $F: Date_Field) -> i32 {
	day, ms := ms_split(t)
	when F == .Full_Year {
		y, _, _ := civil_from_days(day)
		return y
	} else when F == .Month {
		_, m, _ := civil_from_days(day)
		return m - 1
	} else when F == .Date {
		_, _, d := civil_from_days(day)
		return d
	} else when F == .Day {
		return week_day(day)
	} else when F == .Hours {
		return i32(u32(ms) / 3_600_000)
	} else when F == .Minutes {
		return i32(u32(ms) / 60_000 % 60)
	} else when F == .Seconds {
		return i32(u32(ms) / 1000 % 60)
	} else {
		return i32(u32(ms) % 1000)
	}
}

@(private="file")
trunc_or_nan :: #force_inline proc "contextless" (f: f64) -> f64 { return abs(f) < TWO_62 ? f64(i64(f)) : f }

make_time :: #force_inline proc "contextless" (h, m, s, ms: f64) -> f64 {
	return trunc_or_nan(h) * 3_600_000 + trunc_or_nan(m) * 60_000 + trunc_or_nan(s) * 1000 + trunc_or_nan(ms)
}

make_day :: proc "contextless" (year, month, date: f64) -> f64 {
	y, m, d := trunc_or_nan(year), trunc_or_nan(month), trunc_or_nan(date)
	if !(abs(y) < 1e7 && abs(m) < 1e8 && d - d == 0) { return F64_NAN }
	months := i64(y) * 12 + i64(m)
	yi := i32((months + 12 * 100_000_000) / 12 - 100_000_000)
	if yi <= -YEAR_BIAS || yi > 300_000 { return F64_NAN }
	return f64(days_from_civil(yi, i32(months - i64(yi) * 12) + 1)) + d - 1
}

make_date :: #force_inline proc "contextless" (day, ms: f64) -> f64 { return day * f64(MS_PER_DAY) + ms }

time_clip :: #force_inline proc "contextless" (t: f64) -> f64 { return abs(t) <= DATE_MAX ? f64(i64(t)) : F64_NAN }

date_now :: proc "contextless" () -> f64 {
	ts: libc.timespec = ---
	clock_gettime(0, &ts)
	return f64(i64(ts.tv_sec) * 1000 + i64(ts.tv_nsec) / 1_000_000)
}

ZONE_PAGE :: 29
Zone_Entry :: struct { split: i64, before, after: i32 }
ZONE_NAMES :: 16
Zone_Cache :: struct {
	ready:   bool,
	n_names: u8,
	names:   [ZONE_NAMES]string,
	entries: [1024]Zone_Entry,
	name_of: [1024][2]u8,
}

@(private="file")
os_zone :: proc "contextless" (sec: i64) -> (offset: i32, name: string) {
	at := libc.time_t(sec)
	tm: libc.tm = ---
	if sys_localtime_r((^i64)(&at), &tm) == nil { return 0, "" }
	return i32(tm.tm_gmtoff), string(cstring(tm.tm_zone))
}

@(private="file")
zone_name_id :: proc "contextless" (zone: ^Zone_Cache, name: string) -> u8 {
	for i in 0 ..< zone.n_names { if zone.names[i] == name { return i } }
	if zone.n_names == ZONE_NAMES { return ZONE_NAMES }
	zone.names[zone.n_names] = name
	zone.n_names += 1
	return zone.n_names - 1
}

@(private="file")
zone_name :: proc "contextless" (vm: ^VM, t: i64) -> string {
	zone_offset(vm, t)
	zone := &vm.builtins.zone
	at := t >> ZONE_PAGE & 1023
	id := zone.name_of[at][t < zone.entries[at].split ? 0 : 1]
	if id < ZONE_NAMES { return zone.names[id] }
	_, name := os_zone(floor_1000(t))
	return name
}

@(private="file")
floor_1000 :: #force_inline proc "contextless" (t: i64) -> i64 { return t / 1000 - i64(t % 1000 < 0) }

zone_offset :: #force_inline proc "contextless" (vm: ^VM, t: i64) -> i64 {
	page := t >> ZONE_PAGE
	e := &vm.builtins.zone.entries[page & 1023]
	if e.split >> ZONE_PAGE != page { return zone_offset_miss(vm, t) }
	return i64(t < e.split ? e.before : e.after)
}

@(private="file")
zone_offset_miss :: #force_no_inline proc "contextless" (vm: ^VM, t: i64) -> i64 {
	zone := &vm.builtins.zone
	if !zone.ready {
		sys_tzset()
		zone.ready = true
	}
	page := t >> ZONE_PAGE
	start := page << ZONE_PAGE
	lo, hi := floor_1000(start), floor_1000(start + (1 << ZONE_PAGE) - 1)
	a, before := os_zone(lo)
	b, after := os_zone(hi)
	split := start
	if a != b || before != after {
		for hi - lo > 1 {
			mid := (lo + hi) >> 1
			if o, name := os_zone(mid); o == a && name == before { lo = mid } else { hi = mid }
		}
		split = hi * 1000
	}
	zone.entries[page & 1023] = {split, a * 1000, b * 1000}
	zone.name_of[page & 1023] = {zone_name_id(zone, before), zone_name_id(zone, after)}
	return i64(t < split ? a : b) * 1000
}

zone_init :: proc "contextless" (vm: ^VM) { vm.builtins.zone.entries[0].split = -1 }

utc_from_local :: proc "contextless" (vm: ^VM, local: f64) -> f64 {
	if !(abs(local) <= DATE_MAX + f64(MS_PER_DAY)) { return F64_NAN }
	t := i64(local)
	a, b := zone_offset(vm, t - MS_PER_DAY), zone_offset(vm, t + MS_PER_DAY)
	if a != b && zone_offset(vm, t - a) != a && zone_offset(vm, t - b) == b { a = b }
	return f64(t - a)
}

DATE_TEXT_MAX :: 96

@(private="file")
put_char :: #force_inline proc "contextless" (p: [^]u8, c: u8) -> [^]u8 {
	p[0] = c
	return p[1:]
}
@(private="file")
put_text :: #force_inline proc "contextless" (p: [^]u8, s: string) -> [^]u8 { return p[copy(p[:len(s)], s):] }
@(private="file")
put_2 :: #force_inline proc "contextless" (p: [^]u8, v: i32) -> [^]u8 {
	tens := u32(v) * 103 >> 10
	store(p, u16(0x3030 + tens + (u32(v) - tens * 10) << 8))
	return p[2:]
}
@(private="file")
put_small :: proc "contextless" (p: [^]u8, v: i32) -> [^]u8 { return v < 10 ? put_char(p, '0' + u8(v)) : put_2(p, v) }
@(private="file")
put_4 :: #force_inline proc "contextless" (p: [^]u8, v: i32) -> [^]u8 { return put_2(put_2(p, v / 100), v % 100) }
@(private="file")
put_year :: #force_inline proc "contextless" (p: [^]u8, year: i32) -> [^]u8 {
	p := p
	if year < 0 { p = put_char(p, '-') }
	y := abs(year)
	if y >= 10_000 { p = put_small(p, y / 10_000) }
	return put_4(p, y % 10_000)
}
@(private="file")
put_clock :: #force_inline proc "contextless" (p: [^]u8, ms: i32) -> [^]u8 {
	s := i32(u32(ms) / 1000)
	store(p, u64(0x3030_3a30_303a_3030))
	put_2(p, s / 3600)
	put_2(p[3:], s / 60 % 60)
	return put_2(p[6:], s % 60)
}

@(private="file", rodata) day_names := "SunMonTueWedThuFriSat"
@(private="file", rodata) month_names := "JanFebMarAprMayJunJulAugSepOctNovDec"

@(private="file")
put_name :: #force_inline proc "contextless" (p: [^]u8, names: string, i: i32) -> [^]u8 {
	store(p, load([3]u8, raw_data(names)[i * 3:]))
	return p[3:]
}

date_text_iso :: proc "contextless" (out: [^]u8, t: i64) -> int {
	day, ms := ms_split(t)
	y, m, d := civil_from_days(day)
	p := out
	if y < 0 || y > 9999 {
		p = put_char(p, y < 0 ? '-' : '+')
		y = abs(y)
		p = put_2(p, y / 10_000)
		y %= 10_000
	}
	p = put_char(put_4(p, y), '-')
	p = put_char(put_2(p, m), '-')
	p = put_char(put_2(p, d), 'T')
	p = put_char(put_clock(p, ms), '.')
	frac := ms % 1000
	p = put_char(p, '0' + u8(frac / 100))
	p = put_char(put_2(p, frac % 100), 'Z')
	return intrinsics.ptr_sub(p, out)
}

date_text_utc :: proc "contextless" (out: [^]u8, t: i64) -> int {
	day, ms := ms_split(t)
	y, m, d := civil_from_days(day)
	p := put_text(put_name(out, day_names, week_day(day)), ", ")
	p = put_char(put_2(p, d), ' ')
	p = put_char(put_name(p, month_names, m - 1), ' ')
	p = put_char(put_year(p, y), ' ')
	p = put_text(put_clock(p, ms), " GMT")
	return intrinsics.ptr_sub(p, out)
}

Date_Parts :: enum u8 { Both, Date, Time }

date_text_local :: proc "contextless" (vm: ^VM, out: [^]u8, t: i64, parts: Date_Parts) -> int {
	offset := zone_offset(vm, t)
	day, ms := ms_split(t + offset)
	p := out
	if parts != .Time {
		y, m, d := civil_from_days(day)
		p = put_char(put_name(p, day_names, week_day(day)), ' ')
		p = put_char(put_name(p, month_names, m - 1), ' ')
		p = put_char(put_2(p, d), ' ')
		p = put_year(p, y)
		if parts == .Date { return intrinsics.ptr_sub(p, out) }
		p = put_char(p, ' ')
	}
	p = put_text(put_clock(p, ms), " GMT")
	p = put_char(p, offset < 0 ? '-' : '+')
	minutes := i32(abs(offset) / 60_000)
	p = put_2(put_2(p, minutes / 60), minutes % 60)
	name := zone_name(vm, t)
	if name != "" && len(name) <= 32 { p = put_char(put_text(put_text(p, " ("), name), ')') }
	return intrinsics.ptr_sub(p, out)
}

date_text_locale :: proc "contextless" (vm: ^VM, out: [^]u8, t: i64, parts: Date_Parts) -> int {
	day, ms := ms_split(t + zone_offset(vm, t))
	p := out
	if parts != .Time {
		y, m, d := civil_from_days(day)
		p = put_char(put_small(p, m), '/')
		p = put_char(put_small(p, d), '/')
		p = p[u64_write(p, u64(y > 0 ? y : 1 - y)):]
		if parts == .Date { return intrinsics.ptr_sub(p, out) }
		p = put_text(p, ", ")
	}
	hour := ms / 3_600_000
	p = put_char(put_small(p, (hour + 11) % 12 + 1), ':')
	p = put_char(put_2(p, ms / 60_000 % 60), ':')
	p = put_text(put_2(p, ms / 1000 % 60), hour < 12 ? " AM" : " PM")
	return intrinsics.ptr_sub(p, out)
}

@(private="file")
digit :: #force_inline proc "contextless" (c: u8) -> bool { return c - '0' < 10 }
@(private="file")
letter :: #force_inline proc "contextless" (c: u8) -> bool { return (c | 0x20) - 'a' < 26 }
@(private="file")
peek :: #force_inline proc "contextless" (s: []u8, i: int) -> u8 { return i < len(s) ? s[i] : 0 }
@(private="file")
two_digits :: #force_inline proc "contextless" (s: []u8, i: int) -> i32 {
	if i + 2 > len(s) { return -1 }
	a, b := u32(s[i]) - '0', u32(s[i + 1]) - '0'
	return a < 10 && b < 10 ? i32(a * 10 + b) : -1
}

@(private="file") Iso_Result :: enum u8 { Done, Invalid, Legacy }
@(private="file") Date_Prefix :: struct { parts: [3]i32, n, end: int }

@(private="file")
iso_word :: #force_inline proc "contextless" (p: [^]u8, shape, limit: u64) -> (pairs: u64, ok: bool) {
	x := load(u64, p) ~ shape
	return x * 10 + x >> 8, ((x + limit) | x) & 0x8080_8080_8080_8080 == 0
}

@(private="file")
parse_iso :: proc "contextless" (vm: ^VM, s: []u8, prefix: ^Date_Prefix) -> (t: f64, res: Iso_Result) {
	if len(s) >= 16 {
		a, a_ok := iso_word(raw_data(s), 0x2d30_302d_3030_3030, 0x7f76_767f_7676_7676)
		b, b_ok := iso_word(raw_data(s)[8:], 0x3030_3a30_3054_3030, 0x7676_7f76_767f_7676)
		if a_ok && b_ok {
			month, date := i32(a >> 40 & 0xff), i32(b & 0xff)
			hour, minute := i32(b >> 24 & 0xff), i32(b >> 48 & 0xff)
			if u32(month - 1) >= 12 || u32(date - 1) >= 31 { return 0, .Legacy }
			return parse_iso_clock(vm, s, days_from_civil(i32(a & 0xff) * 100 + i32(a >> 16 & 0xff), month) + date - 1, hour, minute, 16)
		}
	}
	at := 0
	negative := false
	year: i32
	if c := peek(s, 0); c == '+' || c == '-' {
		negative = c == '-'
		year = two_digits(s, 1)
		if year < 0 { return 0, .Legacy }
		at = 3
	}
	hi, lo := two_digits(s, at), two_digits(s, at + 2)
	if hi < 0 || lo < 0 || digit(peek(s, at + 4)) { return 0, .Legacy }
	at += 4
	year = year * 10_000 + hi * 100 + lo
	if negative {
		if year == 0 { return 0, .Invalid }
		year = -year
	}
	if at == 7 { prefix^ = {{year, 1, 1}, 1, at} }
	month, date := i32(1), i32(1)
	if peek(s, at) == '-' {
		month = two_digits(s, at + 1)
		if month < 1 || month > 12 || digit(peek(s, at + 3)) { return 0, .Legacy }
		at += 3
		if peek(s, at) == '-' {
			date = two_digits(s, at + 1)
			if date < 1 || date > 31 || digit(peek(s, at + 3)) { return 0, .Legacy }
			at += 3
			prefix^ = {{year, month, date}, 3, at}
		}
	}
	if year < -272_000 || year > 276_000 { return 0, .Invalid }
	day := days_from_civil(year, month) + date - 1
	if at == len(s) { return make_date(f64(day), 0), .Done }
	if s[at] | 0x20 != 't' { return 0, .Legacy }
	hour, minute := two_digits(s, at + 1), two_digits(s, at + 4)
	if hour < 0 || minute < 0 || peek(s, at + 3) != ':' { return 0, .Invalid }
	return parse_iso_clock(vm, s, day, hour, minute, at + 6)
}

@(private="file")
parse_iso_clock :: #force_inline proc "contextless" (vm: ^VM, s: []u8, day, hour, minute: i32, end: int) -> (t: f64, res: Iso_Result) {
	if hour > 24 || minute > 59 { return 0, .Invalid }
	at := end
	second, frac: i32
	if peek(s, at) == ':' {
		second = two_digits(s, at + 1)
		if second < 0 || second > 59 { return 0, .Invalid }
		at += 3
		if peek(s, at) == '.' {
			if !digit(peek(s, at + 1)) { return 0, .Invalid }
			frac, at = parse_fraction(s, at + 1)
		}
	}
	if hour == 24 && minute | second | frac != 0 { return 0, .Invalid }
	t = f64(i64(day) * MS_PER_DAY + i64(hour * 3_600_000 + minute * 60_000 + second * 1000 + frac))
	if at == len(s) { return utc_from_local(vm, t), .Done }
	c := s[at]
	if c | 0x20 == 'z' { return t, at + 1 == len(s) ? .Done : .Invalid }
	if c != '+' && c != '-' { return 0, .Invalid }
	zone_hour := two_digits(s, at + 1)
	at += 3
	if peek(s, at) == ':' { at += 1 }
	zone_minute := two_digits(s, at)
	if zone_hour < 0 || zone_hour > 23 || zone_minute < 0 || zone_minute > 59 || at + 2 != len(s) { return 0, .Invalid }
	offset := f64((zone_hour * 60 + zone_minute) * 60_000)
	return c == '-' ? t + offset : t - offset, .Done
}

@(private="file")
parse_fraction :: #force_inline proc "contextless" (s: []u8, start: int) -> (ms: i32, end: int) {
	weight := i32(100)
	i := start
	for ; i < len(s) && digit(s[i]); i += 1 {
		ms += i32(s[i] - '0') * weight
		weight /= 10
	}
	return ms, i
}

@(private="file") Word :: enum u8 { Other, Month, Noon, Zone }

@(private="file")
word_key :: #force_inline proc "contextless" (a, b, c: u8) -> u32 { return (u32(a) | u32(b) << 8 | u32(c) << 16) | 0x202020 }

@(private="file")
Known_Word :: struct { key: u32, kind: Word, value: i8 }

@(private="file")
WORD_HASH :: 0x5b6e6e3

@(rodata, private="file")
known_words := [64]Known_Word{
	{0x727061, .Month, 4}, {}, {0x747365, .Zone, -5}, {},
	{}, {}, {}, {},
	{}, {}, {0x6e756a, .Month, 6}, {0x766f6e, .Month, 11},
	{}, {0x74736d, .Zone, -7}, {}, {0x206d70, .Noon, 12},
	{}, {0x746463, .Zone, -5}, {0x747370, .Zone, -8}, {},
	{0x746465, .Zone, -4}, {}, {0x207475, .Zone, 0}, {0x6c756a, .Month, 7},
	{}, {}, {}, {},
	{0x20207a, .Zone, 0}, {}, {}, {0x74646d, .Zone, -6},
	{}, {}, {}, {0x72616d, .Month, 3},
	{0x746470, .Zone, -7}, {}, {}, {},
	{}, {0x677561, .Month, 8}, {}, {0x636564, .Month, 12},
	{}, {}, {}, {0x706573, .Month, 9},
	{}, {0x637475, .Zone, 0}, {0x746d67, .Zone, 0}, {},
	{0x626566, .Month, 2}, {0x74636f, .Month, 10}, {}, {0x79616d, .Month, 5},
	{0x6e616a, .Month, 1}, {0x206d61, .Noon, 0}, {}, {},
	{}, {}, {}, {0x747363, .Zone, -6},
}

@(private="file")
classify_word :: proc "contextless" (w: []u8) -> (kind: Word, value: i32) {
	key := word_key(w[0], peek(w, 1), peek(w, 2))
	known := known_words[key * WORD_HASH >> 26]
	if known.key != key || (len(w) > 3 && known.kind != .Month) { return }
	return known.kind, i32(known.value)
}

@(private="file")
parse_number :: #force_inline proc "contextless" (s: []u8, start: int) -> (n: i32, end: int) {
	i := start
	for ; i < len(s) && digit(s[i]); i += 1 { n = min(n * 10 + i32(s[i] - '0'), 100_000_000) }
	return n, i
}

@(private="file")
skip_parens :: proc "contextless" (s: []u8, start: int) -> int {
	depth := 0
	for i in start ..< len(s) {
		if s[i] == '(' { depth += 1 } else if s[i] == ')' {
			depth -= 1
			if depth == 0 { return i + 1 }
		}
	}
	return len(s)
}

@(private="file")
parse_legacy :: proc "contextless" (vm: ^VM, s: []u8, prefix: Date_Prefix) -> f64 {
	parts, n_parts := prefix.parts, prefix.n
	clock: [4]i32
	n_clock := 0
	month := i32(0)
	noon := i32(-1)
	zoned, seen_number, zone_wants_minute := false, n_parts != 0, false
	zone_sign, zone_hour, zone_minute := i32(1), i32(0), i32(0)

	i := prefix.end
	if n_parts == 1 && peek(s, i) == '-' { i += 1 }
	for i < len(s) {
		c := s[i]
		switch {
		case digit(c):
			n: i32
			n, i = parse_number(s, i)
			seen_number = true
			next := peek(s, i)
			sexagesimal := n < 60 && (n_clock == 1 || n_clock == 2)
			switch {
			case next == ':':
				if n_clock == 4 { return F64_NAN }
				clock[n_clock] = n
				n_clock += 1
				i += 1
			case next == '.' && sexagesimal:
				if !digit(peek(s, i + 1)) { return F64_NAN }
				clock[n_clock] = n
				clock[3], i = parse_fraction(s, i + 1)
				n_clock = 4
			case zone_wants_minute && n < 60:
				zone_minute = n
				zone_wants_minute = false
			case sexagesimal || (n_clock == 3 && n < 1000):
				clock[n_clock] = n
				n_clock = 4
				if !(i == len(s) || next == ' ' || next | 0x20 == 'z' || next == '+' || next == '-') { return F64_NAN }
			case:
				if n_parts == 3 { return F64_NAN }
				parts[n_parts] = n
				n_parts += 1
				if next == '.' || next == '-' { i += 1 }
			}
		case letter(c):
			start := i
			for i < len(s) && letter(s[i]) { i += 1 }
			kind, value := classify_word(s[start:i])
			switch {
			case kind == .Noon && n_clock != 0:
				noon = value
			case kind == .Month:
				month = value
				if peek(s, i) == '-' { i += 1 }
			case kind == .Zone && seen_number:
				zoned = true
				zone_sign, zone_hour, zone_minute = value < 0 ? -1 : 1, abs(value), 0
			case:
				if seen_number || digit(peek(s, i)) { return F64_NAN }
			}
		case (c == '+' || c == '-') && ((zoned && zone_hour | zone_minute == 0) || n_clock != 0):
			start := i + 1
			n: i32
			n, i = parse_number(s, start)
			zoned, seen_number = true, true
			zone_sign = c == '-' ? -1 : 1
			zone_hour, zone_minute = n, 0
			if peek(s, i) == ':' {
				i += 1
				zone_wants_minute = true
			} else if i - start == 3 || i - start == 4 {
				zone_hour, zone_minute = n / 100, n % 100
			} else if i - start != 1 && i - start != 2 {
				return F64_NAN
			}
		case (c == '+' || c == '-' || c == ')') && seen_number:
			return F64_NAN
		case c == '(':
			i = skip_parens(s, i)
		case:
			i += 1
		}
	}

	is_day :: #force_inline proc "contextless" (n: i32) -> bool { return n >= 1 && n <= 31 }
	if n_parts == 0 { return F64_NAN }
	for ; n_parts < 3; n_parts += 1 { parts[n_parts] = 1 }
	year, date: i32
	day_first := is_day(parts[0])
	switch {
	case month != 0 && day_first: date, year = parts[0], parts[1]
	case month != 0:              year, date = parts[0], parts[1]
	case day_first:               month, date, year = parts[0], parts[1], parts[2]
	case:                         year, month, date = parts[0], parts[1], parts[2]
	}
	if year >= 0 && year < 100 { year += year < 50 ? 2000 : 1900 }
	if month < 1 || month > 12 || !is_day(date) || year > 276_000 { return F64_NAN }
	if noon >= 0 {
		if clock[0] > 12 { return F64_NAN }
		clock[0] = clock[0] % 12 + noon
	}
	if clock[0] > 24 || clock[1] > 59 || clock[2] > 59 { return F64_NAN }
	if clock[0] == 24 && clock[1] | clock[2] | clock[3] != 0 { return F64_NAN }
	t := make_date(f64(days_from_civil(year, month) + date - 1), f64(((clock[0] * 60 + clock[1]) * 60 + clock[2]) * 1000 + clock[3]))
	if !zoned { return utc_from_local(vm, t) }
	return t - f64(zone_sign) * (f64(zone_hour) * 3_600_000 + f64(zone_minute) * 60_000)
}

parse_date_text :: proc "contextless" (vm: ^VM, s: []u8) -> f64 {
	prefix: Date_Prefix
	t, res := parse_iso(vm, s, &prefix)
	switch res {
	case .Invalid: return F64_NAN
	case .Legacy:  t = parse_legacy(vm, s, prefix)
	case .Done:
	}
	return time_clip(t)
}

@(private="file")
is_printable :: #force_inline proc "contextless" (s: []u8) -> bool {
	outside := false
	for c in s { outside |= c - ' ' > 0x7f - ' ' }
	return !outside
}

parse_date :: proc "contextless" (vm: ^VM, str: ^String) -> f64 {
	v := str_view(vm, str)
	if v.l1 != nil {
		prefix: Date_Prefix
		t, res := parse_iso(vm, v.l1[:v.len], &prefix)
		if res == .Invalid { return F64_NAN }
		if res == .Done { return time_clip(t) }
	}
	if v.l1 != nil && is_printable(v.l1[:v.len]) { return parse_date_text(vm, v.l1[:v.len]) }
	small: [32]u64 = ---
	buf := v.len <= size_of(small) ? raw_data(small[:]) : limb_scratch(v.len / 8 + 1)
	defer if v.len > size_of(small) { limb_release(buf) }
	text := ([^]u8)(buf)[:v.len]
	for i in 0 ..< v.len {
		c := view_at(v, i)
		text[i] = is_space(c) ? ' ' : c > 0x7f ? 0x7f : u8(c)
	}
	return parse_date_text(vm, text)
}
