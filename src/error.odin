package day

import "base:runtime"
import "core:strings"

STACK_TRACE_LIMIT :: 10
STACK_TRACE_MAX :: 200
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

@(private = "file") msg_callee :: proc "contextless" (m: ^Message, text: string, pos: int) -> bool {
	is_name :: #force_inline proc "contextless" (c: u8) -> bool { return c >= 0x80 || c == '_' || c == '$' || c - '0' < 10 || (c | 0x20) - 'a' < 26 }
	skip :: proc "contextless" (text: string, at: int, name: bool) -> int {
		at := at
		for at < len(text) && (name ? is_name(text[at]) : text[at] <= ' ') { at += 1 }
		return at
	}
	back :: proc "contextless" (text: string, at: int, name: bool) -> int {
		at := at
		for at > 0 && (name ? is_name(text[at - 1]) : text[at - 1] <= ' ') { at -= 1 }
		return at
	}
	opening :: proc "contextless" (text: string, at: int) -> int {
		depth := 0
		for i := at - 1; i >= 0; i -= 1 {
			switch text[i] {
			case ')': depth += 1
			case '(':
				depth -= 1
				if depth == 0 { return i }
			case '"', '\'', '`', '/': return at
			}
		}
		return at
	}
	start := skip(text, pos, false)
	end := skip(text, start, true)
	if text[start:end] == "new" {
		start = skip(text, end, false)
		end = skip(text, start, true)
	}
	for start < len(text) && text[start] == '(' {
		start = skip(text, start + 1, false)
		end = skip(text, start, true)
	}
	comma := skip(text, end, false)
	indirect := text[start:end] == "0" && comma < len(text) && text[comma] == ','
	if indirect {
		msg_ascii(m, "(0 , ")
		start = skip(text, comma + 1, false)
		end = skip(text, start, true)
	}
	if start == end { return false }
	for {
		at := skip(text, end, false)
		if at < len(text) && text[at] == '?' { at += 1 }
		if at >= len(text) || text[at] != '.' { break }
		at = skip(text, at + 1, false)
		next := skip(text, at, true)
		if next == at { break }
		end = next
	}
	for {
		at := back(text, start, false)
		if at == 0 || text[at - 1] != '.' || at > 1 && text[at - 2] == '.' { break }
		at -= 1
		dot := at
		if at > 0 && text[at - 1] == '?' { at -= 1 }
		at = back(text, at, false)
		if at > 0 && text[at - 1] == ')' { at = back(text, opening(text, at), false) }
		start = back(text, at, true)
		if start != at { continue }
		start = dot
		msg_ascii(m, "(intermediate value)")
		break
	}
	for start < end {
		if text[start] == '(' {
			msg_ascii(m, "(...)")
			depth := 0
			for {
				if text[start] == '(' { depth += 1 } else if text[start] == ')' { depth -= 1 }
				start += 1
				if depth == 0 || start == end { break }
			}
		}
		next := start
		for next < end && text[next] > ' ' && text[next] != '(' { next += 1 }
		msg_ascii(m, text[start:next])
		start = skip(text, next, false)
	}
	if indirect { msg_ascii(m, ")") }
	return true
}

throw_callee :: proc "contextless" (vm: ^VM, i: Ins, callee: Value, format: string) -> (Value, bool) {
	m: Message = ---
	m.n = 0
	if ins_x(i) & NAMED_CALLEE != 0 {
		code := frame_code(vm.base)
		at := (uintptr(vm.pc) - uintptr(code.ins)) / size_of(Ins) - 1
		pos := int(code_pos(code, int(at)))
		if pos < len(code.source.text) && msg_callee(&m, code.source.text, pos) { return throw_type(vm, format, transmute(string)runtime.Raw_String{raw_data(m.buf[:]), m.n}) }
	}
	return throw_type(vm, format, callee)
}

throw_unwritable :: proc "contextless" (vm: ^VM, target: Value, key: Key) -> (Value, bool) {
	o := is_object(target) ? as_object(target) : proto_of_primitive(vm, target)
	fixed := is_string(target) && (key == vm.names.length || key_is_index(key))
	for depth := 0; o != nil && !fixed && depth < 1000; depth += 1 {
		if o.kind == .Proxy {
			p := (^Proxy)(o)
			if p.handler != nil && quiet_get(vm, p.handler, vm.names.set) != EMPTY { return throw_type(vm, "'set' on proxy: trap returned falsish for property '%s'", key) }
			o = p.target
			continue
		}
		cur, ok := get_own(vm, o, key)
		if !ok { vm.exception = EMPTY; break }
		if cur.found {
			if .Accessor in cur.attrs { return throw_type(vm, "Cannot set property %s of %s which has only a getter", key, o) }
			fixed = true
			break
		}
		o = obj_proto(vm, o)
	}
	switch {
	case !is_object(target) && !fixed: return throw_type(vm, "Cannot create property '%s' on %s '%s'", key, type_of(vm, target), is_string(target) ? Msg_Arg(as_string(target)) : Msg_Arg(target))
	case !fixed: return throw_type(vm, "Cannot add property %s, object is not extensible", key)
	case is_string(target): return throw_type(vm, "Cannot assign to read only property '%s' of string '%s'", key, as_string(target))
	}
	return throw_type(vm, "Cannot assign to read only property '%s' of %s '%s'", key, type_of(vm, target), target)
}

throw_value :: #force_inline proc "contextless" (vm: ^VM, v: Value) -> (Value, bool) {
	vm.exception = v
	return EXC, false
}
throw_type :: #force_no_inline proc "contextless" (vm: ^VM, fmt: string, args: ..Msg_Arg) -> (Value, bool) { return throw_error(vm, .Type_Error, fmt, args) }
throw_range :: #force_no_inline proc "contextless" (vm: ^VM, fmt: string, args: ..Msg_Arg) -> (Value, bool) { return throw_error(vm, .Range_Error, fmt, args) }
throw_syntax :: #force_no_inline proc "contextless" (vm: ^VM, fmt: string, args: ..Msg_Arg) -> (Value, bool) { return throw_error(vm, .Syntax_Error, fmt, args) }
throw_reference :: #force_no_inline proc "contextless" (vm: ^VM, fmt: string, args: ..Msg_Arg) -> (Value, bool) { return throw_error(vm, .Reference_Error, fmt, args) }
throw_eval :: proc "contextless" (vm: ^VM, fmt: string, args: ..Msg_Arg) -> (Value, bool) { return throw_error(vm, .Eval_Error, fmt, args) }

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
	frames: [STACK_TRACE_MAX]Trace_Frame = ---
	n, limit := 0, 0
	if v := quiet_get(vm, vm.ctors[.Error], vm.names.stackTraceLimit); is_number(v) { limit = int(clamp(as_num(v), 0, STACK_TRACE_MAX)) }
	skipping := skip_until != nil && skip_until.kind == .Function
	r, pc := vm.base, vm.pc
	for r != nil && n < limit {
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
	(^Error_Object)(o).trace = t
	if t != nil { barrier(vm, o, from_cell(t)) }
}

@(private = "file") define_stack :: proc "contextless" (vm: ^VM, o: ^Object, v: Value, throw: bool) -> (ok: bool) {
	d := Prop_Desc{mask = ATTR_DEFAULT, attrs = ATTR_HIDDEN, value = v, get = EMPTY, set = EMPTY}
	_, ok = define_own(vm, o, vm.names.stack, d, throw)
	return
}

PREPARE_STACK_SOURCE :: `(function (Error, prepare, error, raw) {
"use strict";
class CallSite {
	#at;
	constructor(at) { this.#at = at; }
	getThis() {}
	getTypeName() { return null; }
	getFunction() {}
	getFunctionName() { return raw[this.#at]; }
	getMethodName() { return null; }
	getFileName() { return raw[this.#at + 1]; }
	getLineNumber() { return raw[this.#at + 2]; }
	getColumnNumber() { return raw[this.#at + 3]; }
	getEvalOrigin() {}
	getScriptNameOrSourceURL() { return this.getFileName(); }
	getPromiseIndex() { return null; }
	isToplevel() { return true; }
	isEval() { return false; }
	isNative() { return false; }
	isConstructor() { return false; }
	isAsync() { return false; }
	isPromiseAll() { return false; }
	toString() {
		const name = this.getFunctionName(), place = this.getFileName() + ":" + this.getLineNumber() + ":" + this.getColumnNumber();
		return name ? name + " (" + place + ")" : place;
	}
}
const sites = [];
for (let i = 0; i < raw.length; i += 4) sites[i / 4] = new CallSite(i);
return prepare.call(Error, error, sites);
})`

@(private = "file") prepare_stack :: proc "contextless" (vm: ^VM, o: ^Object, t: ^Trace, throw := false) -> (v: Value, ok: bool) {
	ctor := from_cell(vm.ctors[.Error])
	if t != nil && t.text != nil || vm.builtins.preparing_stack { return EMPTY, true }
	prepare := quiet_get(vm, vm.ctors[.Error], vm.names.prepareStackTrace)
	if !is_callable(prepare) { return EMPTY, true }
	vm.builtins.preparing_stack = true
	defer vm.builtins.preparing_stack = false
	if vm.builtins.prepare_stack == nil {
		context = vm.ctx
		code := compile_source(vm, "Error.prepareStackTrace", strings.clone(PREPARE_STACK_SOURCE), {goal = .Eval}, true) or_return
		fn := call(vm, from_cell(new_closure(vm, code)), UNDEFINED) or_return
		vm.builtins.prepare_stack = as_object(fn)
	}
	raw := new_array(vm, 0)
	for f in (t == nil ? nil : trace_frames(t)[:t.n]) {
		line, col := 0, 0
		file := NULL
		if f.code.source != nil {
			line, col = source_line_col(f.code.source, code_pos(f.code, int(f.at)))
			file = from_cell(str_from_utf8(vm, f.code.source.name))
		}
		array_push(vm, raw, f.code.name != nil && f.code.name.len > 0 ? from_cell(f.code.name) : NULL)
		array_push(vm, raw, file)
		array_push(vm, raw, from_int(i32(line)))
		array_push(vm, raw, from_int(i32(col)))
	}
	v = call(vm, from_cell(vm.builtins.prepare_stack), UNDEFINED, ctor, prepare, from_cell(o), from_cell(raw)) or_return
	define_stack(vm, o, v, throw) or_return
	return v, true
}

error_capture_stack_trace :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	v := arg(args, argc, 0)
	if !is_object(v) { return throw_type(vm, "Invalid object passed to captureStackTrace") }
	o := as_object(v)
	skip := is_callable(arg(args, argc, 1)) ? as_object(args[1]) : vm.callee
	own := get_own(vm, o, vm.names.stack) or_return
	if o.kind == .Error && !own.found {
		error_capture_stack(vm, o, skip)
		return UNDEFINED, true
	}
	t := trace_capture(vm, skip)
	prepared := prepare_stack(vm, o, t, true) or_return
	if prepared == EMPTY { define_stack(vm, o, from_cell(error_stack_string(vm, o, t)), true) or_return }
	return UNDEFINED, true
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
	if source.image != nil && source.text == "" {
		source.lines = image_lines(source)
		return source.lines
	}
	n := 1 + count_bytes(source.text, 0xff, '\n')
	starts := ([^]u32)(runtime.heap_alloc(n * size_of(u32), false))
	if starts == nil { return nil }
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
	end := source.text != "" ? min(int(pos), len(source.text)) : int(pos)
	lines := source_lines(source)
	if len(lines) == 0 && source.text == "" { return }
	if lines == nil {
		start := end
		for start > 0 && source.text[start - 1] != '\n' { start -= 1 }
		return line_of(source.text, pos), 1 + end - start - count_bytes(source.text[start:end], 0xc0, 0x80)
	}
	low, high := 0, len(lines)
	for high - low > 1 {
		mid := (low + high) / 2
		if int(lines[mid]) <= end { low = mid } else { high = mid }
	}
	start := int(lines[low])
	return low + 1, 1 + end - start - (source.text != "" ? count_bytes(source.text[start:end], 0xc0, 0x80) : 0)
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
		if named || QUICKJS {
			if named { sb_str(sb, f.code.name) } else { sb_ascii(sb, "<anonymous>") }
			sb_ascii(sb, " (")
		}
		if f.code.source != nil {
			line, col := source_line_col(f.code.source, code_pos(f.code, int(f.at)))
			sb_str(sb, format_string(vm, "%s:%d:%d", f.code.source.name, line, col))
		} else { sb_ascii(sb, "<anonymous>") }
		if named || QUICKJS { sb_ascii(sb, ")") }
	}
}

error_stack_string :: proc "contextless" (vm: ^VM, o: ^Object, t: ^Trace) -> ^String {
	sb: Str_Builder
	sb_init(vm, &sb)
	when !QUICKJS {
		name, message := quiet_get(vm, o, vm.names.name), quiet_get(vm, o, vm.names.message)
		if is_string(name) { sb_str(&sb, as_string(name)) } else { sb_ascii(&sb, "Error") }
		if is_string(message) && as_string(message).len > 0 {
			if !is_string(name) || as_string(name).len > 0 { sb_ascii(&sb, ": ") }
			sb_str(&sb, as_string(message))
		}
	}
	trace_write(vm, &sb, t)
	when QUICKJS { sb_ascii(&sb, "\n") }
	s, ok := sb_finish(&sb)
	when QUICKJS { if ok && s.len > 0 { return str_slice(vm, s, 1, int(s.len)) } }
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

error_stack_get :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	if !is_object(this) { return throw_type(vm, "Error.prototype.stack getter called on non-object %s", this) }
	if !is_kind(this, .Error) { return UNDEFINED, true }
	prepared := prepare_stack(vm, as_object(this), (^Error_Object)(as_object(this)).trace) or_return
	if prepared != EMPTY { return prepared, true }
	return from_cell(error_stack_string(vm, as_object(this), error_trace(vm, (^Error_Object)(as_object(this))))), true
}

error_stack_set :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	if !is_object(this) { return throw_type(vm, "Error.prototype.stack setter called on non-object %s", this) }
	v := arg(args, argc, 0)
	o := as_object(this)
	if o == vm.protos[.Error] { return throw_type(vm, "Cannot assign to Error.prototype.stack") }
	own := get_own(vm, o, vm.names.stack) or_return
	if own.found { set(vm, this, vm.names.stack, v) or_return } else { create_data(vm, o, vm.names.stack, v) or_return }
	return UNDEFINED, true
}
