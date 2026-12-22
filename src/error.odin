package day

import "base:runtime"

STACK_TRACE_LIMIT :: 10
MESSAGE_BYTES :: 1024
MESSAGE_STRING_UNITS :: 200

Trace_Frame :: struct { code: ^Code, at: u32 }
Trace :: struct { using cell: Cell, n: int, text: ^String }
Error_Object :: struct { using obj: Object, trace: ^Trace }

@(private = "file") trace_frames :: #force_inline proc "contextless" (t: ^Trace) -> [^]Trace_Frame { return ([^]Trace_Frame)(uintptr(t) + size_of(Trace)) }

Msg_Arg :: union { string, ^String, Key, Value, ^Object, int, i32, i64, u8, u16, u32, u64, f64 }

@(private = "file") Message :: struct { n: int, buf: [MESSAGE_BYTES]u8 }

@(private = "file") msg_ascii :: proc "contextless" (m: ^Message, s: string) {
	n := min(len(s), len(m.buf) - m.n)
	for n > 0 && n < len(s) && s[n] & 0xc0 == 0x80 { n -= 1 }
	if n == 0 { return }
	copy_bytes(&m.buf[m.n], raw_data(s), n)
	m.n += n
}

@(private = "file") msg_view :: proc "contextless" (m: ^Message, v: Str_View) {
	n := min(v.len, MESSAGE_STRING_UNITS)
	if n < v.len && view_at(v, n - 1) & 0xfc00 == 0xd800 { n -= 1 }
	part := view_sub(v, 0, n)
	bytes := view_utf8_len(part)
	if bytes > len(m.buf) - m.n { return }
	view_utf8_fill(part, ([^]u8)(&m.buf)[m.n:])
	m.n += bytes
	if n < v.len { msg_ascii(m, "...") }
}

@(private = "file") msg_i64 :: proc "contextless" (m: ^Message, i: i64) {
	digits: [20]u8
	at := len(digits)
	u := i < 0 ? -u64(i) : u64(i)
	for {
		at -= 1
		digits[at] = u8('0' + u % 10)
		u /= 10
		if u == 0 { break }
	}
	if i < 0 { msg_ascii(m, "-") }
	msg_ascii(m, string(digits[at:]))
}

@(private = "file") msg_f64 :: proc "contextless" (m: ^Message, f: f64) {
	if f != f { msg_ascii(m, "NaN"); return }
	if abs(f) == F64_INF { msg_ascii(m, f < 0 ? "-Infinity" : "Infinity"); return }
	if f == 0 { msg_ascii(m, "0"); return }
	digits: [40]u8
	n := f64_write(&digits[0], f)
	msg_ascii(m, string(digits[:n]))
}

@(private = "file") msg_str :: proc "contextless" (vm: ^VM, m: ^Message, s: ^String) {
	if s != nil { msg_view(m, str_view(vm, s)) }
}

quiet_get :: proc "contextless" (vm: ^VM, o: ^Object, key: Key) -> Value {
	o := o
	for depth := 0; o != nil && o.kind != .Proxy && o.kind != .Module_Namespace && depth < 1000; depth += 1 {
		p, ok := get_own(vm, o, key)
		if !ok { vm.exception = EMPTY; return EMPTY }
		if p.found { return .Accessor in p.attrs ? EMPTY : p.value }
		o = obj_proto(vm, o)
	}
	return EMPTY
}

function_display_name :: proc "contextless" (vm: ^VM, f: ^Object) -> ^String {
	v := quiet_get(vm, f, vm.names.name)
	return is_string(v) && as_string(v).len > 0 ? as_string(v) : nil
}

@(private = "file") msg_object :: proc "contextless" (vm: ^VM, m: ^Message, o: ^Object) {
	if .Callable in o.flags && o.kind != .Proxy {
		is_class := o.kind == .Function && .Class_Ctor in (^Function)(o).code.cflags
		msg_ascii(m, is_class ? "class " : "function ")
		name := function_display_name(vm, o)
		if name != nil { msg_str(vm, m, name) } else { msg_ascii(m, "(anonymous)") }
		return
	}
	#partial switch o.kind {
	case .Array: msg_ascii(m, "[object Array]"); return
	case .Proxy: msg_ascii(m, "#<Proxy>"); return
	}
	c := quiet_get(vm, o, vm.names.constructor)
	name := is_callable(c) ? function_display_name(vm, as_object(c)) : nil
	msg_ascii(m, "#<")
	if name != nil { msg_str(vm, m, name) } else { msg_ascii(m, "Object") }
	msg_ascii(m, ">")
}

@(private = "file") msg_symbol :: proc "contextless" (vm: ^VM, m: ^Message, s: ^Symbol) {
	msg_ascii(m, "Symbol(")
	if is_string(s.desc) { msg_str(vm, m, as_string(s.desc)) }
	msg_ascii(m, ")")
}

@(private = "file") msg_value :: proc "contextless" (vm: ^VM, m: ^Message, v: Value) {
	switch {
	case v == UNDEFINED: msg_ascii(m, "undefined")
	case v == NULL: msg_ascii(m, "null")
	case v == TRUE: msg_ascii(m, "true")
	case v == FALSE: msg_ascii(m, "false")
	case is_int(v): msg_i64(m, i64(as_int(v)))
	case is_number(v): msg_f64(m, as_double(v))
	case !is_cell(v): msg_ascii(m, "(empty)")
	case is_string(v):
		msg_ascii(m, "\"")
		msg_str(vm, m, as_string(v))
		msg_ascii(m, "\"")
	case is_symbol(v): msg_symbol(vm, m, (^Symbol)(as_cell(v)))
	case is_bigint(v):
		b := (^BigInt)(as_cell(v))
		if b.n > 8 { msg_ascii(m, "a BigInt"); return }
		msg_str(vm, m, big_to_str(vm, b))
	case is_object(v): msg_object(vm, m, as_object(v))
	case: msg_ascii(m, "(internal)")
	}
}

@(private = "file") msg_key :: proc "contextless" (vm: ^VM, m: ^Message, k: Key) {
	switch {
	case key_is_index(k): msg_i64(m, i64(key_index(k)))
	case key_is_symbol(k): msg_symbol(vm, m, (^Symbol)(uintptr(k)))
	case: msg_str(vm, m, (^String)(uintptr(k)))
	}
}

@(private = "file") msg_format :: proc "contextless" (vm: ^VM, m: ^Message, format: string, args: []Msg_Arg) {
	next_arg := 0
	start := 0
	for i := 0; i < len(format); i += 1 {
		if format[i] != '%' || i + 1 >= len(format) { continue }
		msg_ascii(m, format[start:i])
		i += 1
		start = i + 1
		if format[i] == '%' { msg_ascii(m, "%"); continue }
		if next_arg >= len(args) { continue }
		a := args[next_arg]
		next_arg += 1
		switch x in a {
		case string: msg_ascii(m, x)
		case ^String: msg_str(vm, m, x)
		case Key: msg_key(vm, m, x)
		case Value: msg_value(vm, m, x)
		case ^Object: msg_object(vm, m, x)
		case int: msg_i64(m, i64(x))
		case i32: msg_i64(m, i64(x))
		case i64: msg_i64(m, x)
		case u8: msg_i64(m, i64(x))
		case u16: msg_i64(m, i64(x))
		case u32: msg_i64(m, i64(x))
		case u64: msg_i64(m, i64(x))
		case f64: msg_f64(m, x)
		case: msg_ascii(m, "?")
		}
	}
	if start < len(format) { msg_ascii(m, format[start:]) }
}

format_string :: proc "contextless" (vm: ^VM, format: string, args: ..Msg_Arg) -> ^String {
	m: Message = ---
	m.n = 0
	msg_format(vm, &m, format, args)
	return str_from_utf8(vm, string(m.buf[:m.n]))
}

@(private = "file") throw_error :: #force_no_inline proc "contextless" (vm: ^VM, p: Proto, format: string, args: []Msg_Arg) -> (Value, bool) {
	m: Message = ---
	m.n = 0
	msg_format(vm, &m, format, args)
	s := str_from_utf8(vm, string(m.buf[:m.n]))
	return throw_value(vm, from_cell(new_error(vm, vm.protos[p], from_cell(s))))
}

throw_value :: #force_inline proc "contextless" (vm: ^VM, v: Value) -> (Value, bool) {
	vm.exception = v
	return EXC, false
}
throw_type :: proc "contextless" (vm: ^VM, fmt: string, args: ..Msg_Arg) -> (Value, bool) { return throw_error(vm, .Type_Error, fmt, args) }
throw_range :: proc "contextless" (vm: ^VM, fmt: string, args: ..Msg_Arg) -> (Value, bool) { return throw_error(vm, .Range_Error, fmt, args) }
throw_syntax :: proc "contextless" (vm: ^VM, fmt: string, args: ..Msg_Arg) -> (Value, bool) { return throw_error(vm, .Syntax_Error, fmt, args) }
throw_reference :: proc "contextless" (vm: ^VM, fmt: string, args: ..Msg_Arg) -> (Value, bool) { return throw_error(vm, .Reference_Error, fmt, args) }

new_error_object :: proc "contextless" (vm: ^VM, proto: ^Object) -> ^Object {
	return new_object_kind(vm, .Error, size_of(Error_Object), proto)
}

new_error :: proc "contextless" (vm: ^VM, proto: ^Object, message: Value) -> ^Object {
	o := new_error_object(vm, proto)
	if message != UNDEFINED && message != EMPTY { put(vm, o, vm.names.message, message, ATTR_HIDDEN) }
	error_capture_stack(vm, o, nil)
	return o
}

@(private = "file") trace_capture :: proc "contextless" (vm: ^VM, skip_until: ^Object) -> ^Trace {
	frames: [STACK_TRACE_LIMIT]Trace_Frame
	n := 0
	skipping := skip_until != nil && skip_until.kind == .Function
	r, pc := vm.base, vm.pc
	for r != nil && n < len(frames) {
		code := frame_code(r)
		if !skipping {
			frames[n] = {code, u32((uintptr(pc) - uintptr(code.ins)) / size_of(Ins)) - 1}
			n += 1
		} else if from_cell(skip_until) == r[F_CALLEE] { skipping = false }
		up := caller_frame(vm, r)
		r, pc = up.base, up.pc
	}
	if n == 0 { return nil }
	t := (^Trace)(alloc(vm, size_of(Trace) + n * size_of(Trace_Frame), .Internal))
	t.n = n
	for i in 0 ..< n { trace_frames(t)[i] = frames[i] }
	return t
}

error_capture_stack :: proc "contextless" (vm: ^VM, o: ^Object, skip_until: ^Object) {
	t := trace_capture(vm, skip_until)
	if o.kind == .Error {
		(^Error_Object)(o).trace = t
		if t != nil { barrier(vm, o, from_cell(t)) }
		return
	}
	s := error_stack_string(vm, o, t)
	d := Prop_Desc{mask = ATTR_DEFAULT, attrs = ATTR_HIDDEN, value = from_cell(s), get = EMPTY, set = EMPTY}
	if _, ok := define_own(vm, o, vm.names.stack, d, false); !ok { vm.exception = EMPTY }
}

@(private = "file") count_bytes :: proc "contextless" (text: string, mask, value: u8) -> (n: int) {
	rest := text
	for len(rest) > 0 {
		size := min(len(rest), 240)
		hits := u8(0)
		for i in 0 ..< size { hits += u8(rest[i] & mask == value) }
		n += int(hits)
		rest = rest[size:]
	}
	return
}

@(private = "file") source_lines :: proc "contextless" (source: ^Source) -> []u32 {
	if source.lines != nil { return source.lines }
	n := 1 + count_bytes(source.text, 0xff, '\n')
	starts := ([^]u32)(runtime.heap_alloc(n * size_of(u32), false))
	starts[0] = 0
	at := 1
	for i in 0 ..< len(source.text) {
		if source.text[i] != '\n' { continue }
		starts[at] = u32(i + 1)
		at += 1
	}
	source.lines = starts[:n]
	return source.lines
}

source_line_col :: proc "contextless" (source: ^Source, pos: Pos) -> (line, col: int) {
	end := min(int(pos), len(source.text))
	lines := source_lines(source)
	low, high := 0, len(lines)
	for high - low > 1 {
		mid := (low + high) / 2
		if int(lines[mid]) <= end { low = mid } else { high = mid }
	}
	start := int(lines[low])
	return low + 1, 1 + end - start - count_bytes(source.text[start:end], 0xc0, 0x80)
}

@(private = "file") error_trace :: proc "contextless" (vm: ^VM, e: ^Error_Object) -> ^Trace {
	if e.trace == nil || e.trace.text != nil { return e.trace }
	sb: Str_Builder
	sb_init(vm, &sb)
	trace_write(vm, &sb, e.trace)
	text, ok := sb_finish(&sb)
	if !ok {
		vm.exception = EMPTY
		return e.trace
	}
	t := (^Trace)(alloc(vm, size_of(Trace), .Internal))
	t.text = text
	e.trace = t
	barrier(vm, e, from_cell(t))
	return t
}

@(private = "file") trace_write :: proc "contextless" (vm: ^VM, sb: ^Str_Builder, t: ^Trace) {
	if t == nil { return }
	if t.text != nil {
		sb_str(sb, t.text)
		return
	}
	for f in trace_frames(t)[:t.n] {
		sb_ascii(sb, "\n    at ")
		named := f.code.name != nil && f.code.name.len > 0
		if named {
			sb_str(sb, f.code.name)
			sb_ascii(sb, " (")
		}
		if f.code.source != nil {
			line, col := source_line_col(f.code.source, code_pos(f.code, int(f.at)))
			sb_str(sb, format_string(vm, "%s:%d:%d", f.code.source.name, line, col))
		} else { sb_ascii(sb, "<anonymous>") }
		if named { sb_ascii(sb, ")") }
	}
}

error_stack_string :: proc "contextless" (vm: ^VM, o: ^Object, t: ^Trace) -> ^String {
	sb: Str_Builder
	sb_init(vm, &sb)
	name, message := quiet_get(vm, o, vm.names.name), quiet_get(vm, o, vm.names.message)
	if is_string(name) { sb_str(&sb, as_string(name)) } else { sb_ascii(&sb, "Error") }
	if is_string(message) && as_string(message).len > 0 {
		if !is_string(name) || as_string(name).len > 0 { sb_ascii(&sb, ": ") }
		sb_str(&sb, as_string(message))
	}
	trace_write(vm, &sb, t)
	s, ok := sb_finish(&sb)
	if !ok {
		vm.exception = EMPTY
		return empty_string(vm)
	}
	return s
}

error_frames_string :: proc "contextless" (vm: ^VM, o: ^Object) -> ^String {
	if o.kind != .Error || (^Error_Object)(o).trace == nil { return empty_string(vm) }
	text := error_trace(vm, (^Error_Object)(o)).text
	return text != nil ? text : empty_string(vm)
}

error_stack_get :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	if !is_object(this) { return throw_type(vm, "Error.prototype.stack getter called on non-object %s", this) }
	if !is_kind(this, .Error) { return UNDEFINED, true }
	return from_cell(error_stack_string(vm, as_object(this), error_trace(vm, (^Error_Object)(as_object(this))))), true
}

error_stack_set :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	if !is_object(this) { return throw_type(vm, "Error.prototype.stack setter called on non-object %s", this) }
	v := arg(args, argc, 0)
	if !is_string(v) { return throw_type(vm, "Error.prototype.stack must be set to a string") }
	o := as_object(this)
	if o == vm.protos[.Error] { return throw_type(vm, "Cannot assign to Error.prototype.stack") }
	own := get_own(vm, o, vm.names.stack) or_return
	if own.found { set(vm, this, vm.names.stack, v) or_return } else { create_data(vm, o, vm.names.stack, v) or_return }
	return UNDEFINED, true
}
