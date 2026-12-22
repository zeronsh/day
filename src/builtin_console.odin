package day

import "core:strings"
import "core:time"

INSPECT_MAX_DEPTH :: 3
INSPECT_MAX_ITEMS :: 100
INSPECT_LINE_WIDTH :: 76

Inspector :: struct { vm: ^VM, stack: [dynamic]^Object }

@(private="file")
build_console :: proc "contextless" (vm: ^VM, o: ^Object) {
	build_open(vm, o, 6)
	for name in ([?]string{"log", "info", "debug"}) { def_fn(vm, o, name, 0, console_method(STDOUT, true)) }
	for name in ([?]string{"error", "warn", "trace"}) { def_fn(vm, o, name, 0, console_method(STDERR, true)) }
}

@(private="file")
build_performance :: proc "contextless" (vm: ^VM, o: ^Object) {
	build_open(vm, o, 1)
	def_fn(vm, o, "now", 0, performance_now)
}

init_console :: proc(vm: ^VM) {
	when !QUICKJS {
		global_lazy(vm, "console", build_console)
		def_fn(vm, vm.global, "print", 0, console_method(STDOUT, false))
	}
	def_fn(vm, vm.global, "queueMicrotask", 1, queue_microtask)
	global_lazy(vm, "performance", build_performance)
}

performance_now :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	context = vm.ctx
	return from_f64(time.duration_milliseconds(time.tick_since(vm.builtins.start))), true
}

@(private="file")
console_method :: proc "contextless" ($FD: int, $FORMATTED: bool) -> Native_Fn {
	return proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
		context = vm.ctx
		sb: strings.Builder
		defer strings.builder_destroy(&sb)
		used := 0
		if FORMATTED && argc > 1 && is_string(args[0]) {
			ok: bool
			if used, ok = write_formatted(vm, &sb, args[:argc]); !ok { return EXC, false }
		}
		for v, i in args[used:argc] {
			if used + i > 0 && !write_text(vm, &sb, " ") { return EXC, false }
			if !write_shown(vm, &sb, v, is_string(v)) { return EXC, false }
		}
		if !write_text(vm, &sb, "\n") { return EXC, false }
		when EMBED { if host_console_write(vm, FD, string(sb.buf[:])) { return UNDEFINED, true } }
		sys_write(FD, string(sb.buf[:]))
		return UNDEFINED, true
	}
}

@(private="file")
write_text :: proc(vm: ^VM, sb: ^strings.Builder, text: string) -> bool {
	if !try_reserve(vm, &sb.buf, len(sb.buf) + len(text)) {
		memory_throw(vm)
		return false
	}
	strings.write_string(sb, text)
	return true
}

@(private="file")
write_shown :: proc(vm: ^VM, sb: ^strings.Builder, v: Value, plain: bool) -> (ok: bool) {
	if plain {
		view := str_view(vm, as_string(v))
		n, size := len(sb.buf), view_utf8_len(view)
		if !try_reserve(vm, &sb.buf, n + size) {
			memory_throw(vm)
			return false
		}
		resize(&sb.buf, n + size)
		view_utf8_fill(view, raw_data(sb.buf[n:]))
		return true
	}
	Job :: struct { vm: ^VM, v: Value, sb: strings.Builder }
	arena := Arena{vm = vm}
	defer arena_destroy(&arena)
	job := Job{vm = vm, v = v}
	{
		context.allocator = arena_allocator(&arena)
		if !attempt(vm, proc(data: rawptr) {
			job := (^Job)(data)
			job.sb = strings.builder_make()
			inspect_to(job.vm, &job.sb, job.v)
		}, &job) {
			arena_destroy(&arena)
			memory_throw(vm)
			return false
		}
	}
	return write_text(vm, sb, strings.to_string(job.sb))
}

@(private="file")
write_formatted :: proc(vm: ^VM, sb: ^strings.Builder, args: []Value) -> (used: int, ok: bool) {
	format := source_text(vm, as_string(args[0])) or_return
	defer delete(format)
	used = 1
	start := 0
	for i := 0; i + 1 < len(format); i += 1 {
		if format[i] != '%' { continue }
		spec := format[i + 1]
		if spec != '%' && (used == len(args) || !strings.contains_rune("sdifjoOc", rune(spec))) { continue }
		write_text(vm, sb, format[start:i]) or_return
		start = i + 2
		i += 1
		if spec == '%' {
			write_text(vm, sb, "%") or_return
			continue
		}
		write_specified(vm, sb, spec, args[used:]) or_return
		used += 1
	}
	return used, write_text(vm, sb, format[start:])
}

@(private="file")
write_specified :: proc(vm: ^VM, sb: ^strings.Builder, spec: u8, args: []Value) -> (ok: bool) {
	v := args[0]
	number := from_f64(F64_NAN)
	switch spec {
	case 'c': return true
	case 'o', 'O': return write_shown(vm, sb, v, false)
	case 'j': v = json_stringify(vm, UNDEFINED, raw_data(args), 1) or_return
	case 's':
		if is_object(v) {
			method := get(vm, v, atom(vm, "toString")) or_return
			if is_kind(method, .Function) { v = from_cell(to_str(vm, v) or_return) }
		}
	case 'd': v = is_bigint(v) ? v : is_object(v) || is_symbol(v) ? number : from_f64(to_number(vm, v) or_return)
	case 'i': v = is_bigint(v) ? v : is_object(v) || is_symbol(v) ? number : global_parse_int(vm, UNDEFINED, raw_data(args), 1) or_return
	case 'f': v = is_symbol(v) ? number : global_parse_float(vm, UNDEFINED, raw_data(args), 1) or_return
	}
	return write_shown(vm, sb, v, is_string(v))
}

@(private="file")
write_all :: proc(sb: ^strings.Builder, parts: ..string) { for p in parts { strings.write_string(sb, p) } }

@(private="file")
write_counted :: proc(sb: ^strings.Builder, name: string, n: int) {
	write_all(sb, name, "(")
	strings.write_int(sb, n)
	strings.write_string(sb, ") ")
}

@(private="file")
count_text :: proc(before: string, n: int, after: string) -> string {
	sb := strings.builder_make()
	strings.write_string(&sb, before)
	strings.write_int(&sb, n)
	strings.write_string(&sb, after)
	return strings.to_string(sb)
}

inspect :: proc(vm: ^VM, v: Value) -> (text: string, ok: bool) #optional_ok {
	saved := vm.exception
	sb: strings.Builder
	if write_shown(vm, &sb, v, false) { return strings.to_string(sb), true }
	vm.exception = saved
	strings.builder_destroy(&sb)
	return "", false
}

inspect_to :: proc(vm: ^VM, sb: ^strings.Builder, v: Value) {
	saved := vm.exception
	it := Inspector{vm = vm}
	defer delete(it.stack)
	inspect_value(&it, sb, v, 0)
	vm.exception = saved
}

@(private="file")
write_js_string :: proc(vm: ^VM, sb: ^strings.Builder, s: ^String) {
	text := str_to_utf8(vm, s)
	defer delete(text)
	strings.write_string(sb, text)
}

@(private="file")
write_quoted :: proc(vm: ^VM, sb: ^strings.Builder, s: ^String) {
	text := str_to_utf8(vm, s)
	defer delete(text)
	quote := u8('\'')
	if strings.contains_rune(text, '\'') { quote = strings.contains_rune(text, '"') ? '`' : '"' }
	strings.write_byte(sb, quote)
	for i in 0 ..< len(text) {
		c := text[i]
		switch {
		case c == '\n': strings.write_string(sb, "\\n")
		case c == '\t': strings.write_string(sb, "\\t")
		case c == '\r': strings.write_string(sb, "\\r")
		case c == '\\' || c == quote:
			strings.write_byte(sb, '\\')
			strings.write_byte(sb, c)
		case c < 0x20:
			strings.write_string(sb, c < 16 ? "\\x0" : "\\x1")
			strings.write_byte(sb, c & 15 < 10 ? '0' + c & 15 : 'a' + c & 15 - 10)
		case: strings.write_byte(sb, c)
		}
	}
	strings.write_byte(sb, quote)
}

@(private="file")
own_data :: proc(vm: ^VM, o: ^Object, key: Key) -> Value {
	o := o
	for o.kind == .Proxy {
		o = (^Proxy)(o).target
		if o == nil { return EMPTY }
	}
	p, ok := get_own(vm, o, key)
	if !ok || !p.found || .Accessor in p.attrs { return EMPTY }
	return p.value
}

@(private="file")
inherited_data :: proc(vm: ^VM, o: ^Object, key: Key) -> Value {
	for p := o; p != nil && p.kind != .Proxy; p = obj_proto(vm, p) {
		if v := own_data(vm, p, key); v != EMPTY { return v }
	}
	return EMPTY
}

@(private="file")
constructor_name :: proc(vm: ^VM, o: ^Object) -> string {
	p := obj_proto(vm, o)
	if p == nil { return strings.clone("[Object: null prototype]") }
	c := inherited_data(vm, p, vm.names.constructor)
	if !is_callable(c) { return strings.clone("Object") }
	n := own_data(vm, as_object(c), vm.names.name)
	if !is_string(n) || as_string(n).len == 0 { return strings.clone("Object") }
	return str_to_utf8(vm, as_string(n))
}

@(private="file")
is_identifier :: proc(s: string) -> bool {
	if len(s) == 0 || (s[0] >= '0' && s[0] <= '9') { return false }
	for i in 0 ..< len(s) {
		switch s[i] {
		case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '_', '$':
		case: return false
		}
	}
	return true
}

inspect_value :: proc(it: ^Inspector, sb: ^strings.Builder, v: Value, depth: int) {
	vm := it.vm
	switch {
	case v == UNDEFINED: strings.write_string(sb, "undefined")
	case v == NULL:      strings.write_string(sb, "null")
	case v == TRUE:      strings.write_string(sb, "true")
	case v == FALSE:     strings.write_string(sb, "false")
	case v == EMPTY:     strings.write_string(sb, "<empty>")
	case is_number(v):
		if !is_int(v) && transmute(u64)as_double(v) == 1 << 63 { strings.write_string(sb, "-0") } else { write_js_string(vm, sb, num_to_str(vm, as_num(v))) }
	case is_string(v): write_quoted(vm, sb, as_string(v))
	case is_symbol(v): inspect_symbol(vm, sb, v)
	case is_bigint(v):
		write_js_string(vm, sb, big_to_str(vm, (^BigInt)(uintptr(v))))
		strings.write_byte(sb, 'n')
	case is_object(v): inspect_object(it, sb, as_object(v), depth)
	case: strings.write_string(sb, "<internal>")
	}
}

@(private="file")
inspect_symbol :: proc(vm: ^VM, sb: ^strings.Builder, v: Value) {
	strings.write_string(sb, "Symbol(")
	desc := (^Symbol)(uintptr(v)).desc
	if is_string(desc) { write_js_string(vm, sb, as_string(desc)) }
	strings.write_byte(sb, ')')
}

@(private="file")
inspect_error_header :: proc(vm: ^VM, sb: ^strings.Builder, o: ^Object) {
	stack := own_data(vm, o, vm.names.stack)
	if stack == EMPTY { stack = from_cell(error_frames_string(vm, o)) }
	name, message := inherited_data(vm, o, vm.names.name), inherited_data(vm, o, vm.names.message)
	if is_string(name) { write_js_string(vm, sb, as_string(name)) } else { strings.write_string(sb, "Error") }
	if is_string(message) && as_string(message).len > 0 {
		strings.write_string(sb, ": ")
		write_js_string(vm, sb, as_string(message))
	}
	if is_string(stack) && as_string(stack).len > 0 {
		text := str_to_utf8(vm, as_string(stack))
		defer delete(text)
		strings.write_byte(sb, '\n')
		strings.write_string(sb, strings.trim(text, "\r\n"))
	}
}

@(private="file")
inspect_object :: proc(it: ^Inspector, sb: ^strings.Builder, o: ^Object, depth: int) {
	vm := it.vm
	for seen in it.stack { if seen == o { strings.write_string(sb, "[Circular]"); return } }
	if o.kind == .Proxy { strings.write_string(sb, "[Proxy]"); return }
	name := constructor_name(vm, o)
	defer delete(name)
	if depth > INSPECT_MAX_DEPTH && o.kind != .Error && .Callable not_in o.flags {
		write_all(sb, "[", name, "]")
		return
	}
	append_one(&it.stack, o)
	defer pop(&it.stack)

	parts: [dynamic]string
	defer { for p in parts { delete(p) }; delete(parts) }
	open, close := "{", "}"
	prefix := strings.builder_make()
	defer strings.builder_destroy(&prefix)
	skip_indices := false

	#partial switch o.kind {
	case .Array:
		open, close = "[", "]"
		skip_indices = true
		n := int(elem_hdr(o).len)
		if name != "Array" { write_counted(&prefix, name, int(n)) }
		holes := 0
		shown := 0
		flush_holes :: proc(parts: ^[dynamic]string, holes: ^int) {
			if holes^ > 0 { append_one(parts, count_text("<", holes^, holes^ > 1 ? " empty items>" : " empty item>")); holes^ = 0 }
		}
		for i in 0 ..< n {
			if shown >= INSPECT_MAX_ITEMS { break }
			p, ok := get_own(vm, o, key_from_index(u32(i)))
			if !ok || !p.found { holes += 1; if holes > 1 << 16 { holes += n - i - 1; break }; continue }
			flush_holes(&parts, &holes)
			append_one(&parts, inspect_property(it, p, depth))
			shown += 1
		}
		flush_holes(&parts, &holes)
		if shown >= INSPECT_MAX_ITEMS && n > shown { append_one(&parts, count_text("... ", n - shown, " more items")) }
	case .Function, .Native_Function, .Bound_Function:
		fname := own_data(vm, o, vm.names.name)
		is_class := .Class_Ctor in o.flags
		function_name := "[Function"
		if o.kind == .Function {
			flags := (^Function)(o).code.cflags & {.Generator, .Async}
			if flags == {.Generator, .Async} { function_name = "[AsyncGeneratorFunction" } else if .Async in flags { function_name = "[AsyncFunction" } else if .Generator in flags { function_name = "[GeneratorFunction" }
		}
		strings.write_string(&prefix, is_class ? "[class " : function_name)
		if is_string(fname) && as_string(fname).len > 0 {
			if !is_class { strings.write_string(&prefix, ": ") }
			write_js_string(vm, &prefix, as_string(fname))
		} else {
			strings.write_string(&prefix, is_class ? "(anonymous)" : " (anonymous)")
		}
		strings.write_string(&prefix, "] ")
	case .Error:
		inspect_error_header(vm, &prefix, o)
		strings.write_byte(&prefix, ' ')
	case .Boolean, .Number, .String_Object, .Symbol_Object, .BigInt_Object:
		write_all(&prefix, "[", name, ": ")
		inspect_value(it, &prefix, (^Wrapper)(o).value, depth + 1)
		strings.write_string(&prefix, "] ")
		skip_indices = true
	case .Date, .RegExp:
		s, ok := to_str(vm, from_cell(o))
		if ok { write_js_string(vm, &prefix, s); strings.write_byte(&prefix, ' ') } else { write_all(&prefix, name, " ") }
	case .Map, .Set:
		inspect_collection(it, &prefix, &parts, o, name, depth)
	case .Typed_Array:
		open, close = "[", "]"
		skip_indices = true
		n, ok := length_of(vm, o)
		if ok {
			write_counted(&prefix, name, int(n))
			for i in 0 ..< min(n, INSPECT_MAX_ITEMS) {
				x, got := get_index(vm, from_cell(o), i)
				if !got { break }
				append_one(&parts, inspect_nested(it, x, depth))
			}
			if n > INSPECT_MAX_ITEMS { append_one(&parts, count_text("... ", int(n) - INSPECT_MAX_ITEMS, " more items")) }
		}
	case .Arguments:
		strings.write_string(&prefix, "[Arguments] ")
	case .Generator:       strings.write_string(&prefix, "Object [Generator] ")
	case .Async_Generator: strings.write_string(&prefix, "Object [AsyncGenerator] ")
	case .Promise:
		write_all(&prefix, name, " ")
		p := (^Promise)(o)
		if p.state == .Pending {
			append_one(&parts, strings.clone("<pending>"))
		} else {
			value := inspect_nested(it, p.value, depth)
			append_one(&parts, p.state == .Rejected ? strings.concatenate({"<rejected> ", value}) : strings.clone(value))
			delete(value)
		}
	case:
		if name != "Object" { write_all(&prefix, name, " ") }
	}

	tag := inherited_data(vm, o, vm.names.Symbol_toStringTag)
	if is_string(tag) && o.kind != .Typed_Array {
		text := str_to_utf8(vm, as_string(tag))
		if text != name { write_all(&prefix, "[", text, "] ") }
		delete(text)
	}

	keys, ok := own_keys(vm, o, .All)
	if ok {
		count := int(elem_hdr(keys).len)
		shown := 0
		for i in 0 ..< count {
			kv := keys.bf[i]
			key, key_ok := to_key(vm, kv)
			if !key_ok || (key_is_index(key) && skip_indices) { continue }
			p, own_ok := get_own(vm, o, key)
			if !own_ok || !p.found || .Enumerable not_in p.attrs { continue }
			if shown >= INSPECT_MAX_ITEMS { append_one(&parts, strings.clone("...")); break }
			shown += 1
			b := strings.builder_make()
			if is_symbol(kv) {
				strings.write_byte(&b, '[')
				inspect_symbol(vm, &b, kv)
				strings.write_byte(&b, ']')
			} else {
				text := str_to_utf8(vm, as_string(kv))
				if is_identifier(text) || key_is_index(key) { strings.write_string(&b, text) } else { write_quoted(vm, &b, as_string(kv)) }
				delete(text)
			}
			strings.write_string(&b, ": ")
			value := inspect_property(it, p, depth)
			strings.write_string(&b, value)
			delete(value)
			append_one(&parts, strings.to_string(b))
		}
	}

	head := strings.to_string(prefix)
	if len(parts) == 0 {
		#partial switch o.kind {
		case .Function, .Native_Function, .Bound_Function, .Error, .Boolean, .Number, .String_Object, .Symbol_Object, .BigInt_Object, .Date, .RegExp:
			strings.write_string(sb, head[:max(0, len(head) - 1)])
			return
		}
		strings.write_string(sb, head)
		strings.write_string(sb, open)
		strings.write_string(sb, close)
		return
	}
	strings.write_string(sb, head)
	write_parts(sb, parts[:], open, close, depth)
}

@(private="file")
write_parts :: proc(sb: ^strings.Builder, parts: []string, open, close: string, depth: int) {
	total := len(parts) * 2 + len(open) + len(close)
	multiline := false
	for p in parts {
		total += len(p)
		if strings.contains_rune(p, '\n') { multiline = true }
	}
	strings.write_string(sb, open)
	if !multiline && total <= INSPECT_LINE_WIDTH {
		strings.write_byte(sb, ' ')
		for p, i in parts {
			if i > 0 { strings.write_string(sb, ", ") }
			strings.write_string(sb, p)
		}
		strings.write_byte(sb, ' ')
	} else {
		indent :: proc(sb: ^strings.Builder, n: int) { strings.write_byte(sb, '\n'); for _ in 0 ..< n { strings.write_string(sb, "  ") } }
		column := INSPECT_LINE_WIDTH
		for p, i in parts {
			short := open == "[" && !multiline && len(p) <= 16
			if !short || column + len(p) + 2 > INSPECT_LINE_WIDTH { indent(sb, depth + 1); column = 0 } else { strings.write_byte(sb, ' ') }
			strings.write_string(sb, p)
			if i + 1 < len(parts) { strings.write_byte(sb, ',') }
			column += len(p) + 2
		}
		indent(sb, depth)
	}
	strings.write_string(sb, close)
}

@(private="file")
inspect_nested :: proc(it: ^Inspector, v: Value, depth: int) -> string {
	b := strings.builder_make()
	inspect_value(it, &b, v, depth + 1)
	return strings.to_string(b)
}

@(private="file")
inspect_property :: proc(it: ^Inspector, p: Own_Prop, depth: int) -> string {
	if .Accessor in p.attrs {
		a := (^Accessor)(uintptr(p.value))
		getter, setter := is_callable(a.get), is_callable(a.set)
		return strings.clone(getter && setter ? "[Getter/Setter]" : getter ? "[Getter]" : "[Setter]")
	}
	return inspect_nested(it, p.value, depth)
}

@(private="file")
inspect_collection :: proc(it: ^Inspector, prefix: ^strings.Builder, parts: ^[dynamic]string, o: ^Object, name: string, depth: int) {
	vm := it.vm
	is_map := o.kind == .Map
	proto := vm.protos[is_map ? .Map : .Set]
	size, size_ok := get_from(vm, proto, vm.names.size, from_cell(o))
	if !size_ok { return }
	inspected := inspect_nested(it, size, depth)
	write_all(prefix, name, "(", inspected, ") ")
	delete(inspected)
	entries, entries_ok := get(vm, from_cell(proto), vm.names.Symbol_iterator)
	if !entries_ok { return }
	iterator, iterator_ok := call(vm, entries, from_cell(o))
	if !iterator_ok { return }
	next, next_ok := get(vm, iterator, vm.names.next)
	if !next_ok { return }
	for shown := 0; ; shown += 1 {
		result, ok := call(vm, next, iterator)
		if !ok || !is_object(result) { return }
		done, _ := get(vm, result, vm.names.done)
		if to_bool(done) { return }
		if shown >= INSPECT_MAX_ITEMS { append_one(parts, strings.clone("...")); return }
		value, _ := get(vm, result, vm.names.value)
		if is_map {
			k, _ := get_index(vm, value, 0)
			v, _ := get_index(vm, value, 1)
			ks, vs := inspect_nested(it, k, depth), inspect_nested(it, v, depth)
			append_one(parts, strings.concatenate({ks, " => ", vs}))
			delete(ks)
			delete(vs)
		} else {
			append_one(parts, inspect_nested(it, value, depth))
		}
	}
}
