package quickjs

import day "../../src"

Dom_Exception :: struct { ctor: ^day.Native_Function, proto: ^Object, name, message: Key }

@(private = "file") CONSTANTS := [?]string{"INDEX_SIZE_ERR", "DOMSTRING_SIZE_ERR", "HIERARCHY_REQUEST_ERR", "WRONG_DOCUMENT_ERR", "INVALID_CHARACTER_ERR", "NO_DATA_ALLOWED_ERR", "NO_MODIFICATION_ALLOWED_ERR", "NOT_FOUND_ERR", "NOT_SUPPORTED_ERR", "INUSE_ATTRIBUTE_ERR", "INVALID_STATE_ERR", "SYNTAX_ERR", "INVALID_MODIFICATION_ERR", "NAMESPACE_ERR", "INVALID_ACCESS_ERR", "VALIDATION_ERR", "TYPE_MISMATCH_ERR", "SECURITY_ERR", "NETWORK_ERR", "ABORT_ERR", "URL_MISMATCH_ERR", "QUOTA_EXCEEDED_ERR", "TIMEOUT_ERR", "INVALID_NODE_TYPE_ERR", "DATA_CLONE_ERR"}
@(private = "file") NAMES := [?]string{"IndexSizeError", "", "HierarchyRequestError", "WrongDocumentError", "InvalidCharacterError", "", "NoModificationAllowedError", "NotFoundError", "NotSupportedError", "InUseAttributeError", "InvalidStateError", "SyntaxError", "InvalidModificationError", "NamespaceError", "InvalidAccessError", "", "TypeMismatchError", "SecurityError", "NetworkError", "AbortError", "URLMismatchError", "QuotaExceededError", "TimeoutError", "InvalidNodeTypeError", "DataCloneError"}

@(private = "file")
hidden_key :: proc "contextless" (rt: ^Runtime) -> Key {
	s := day.new_symbol(rt.vm, day.UNDEFINED)
	s.aux = day.PRIVATE_SYMBOL
	retain_cell(rt, uintptr(s))
	return Key(uintptr(s))
}

@(private = "file")
build_ctor :: proc "contextless" (vm: ^VM, o: ^Object) {
	day.ctor_open(vm, o, len(CONSTANTS) + 1)
	day.put(vm, o, vm.names.prototype, day.from_cell(runtime_of(vm).dom.proto), {})
	constants(vm, o)
}

@(private = "file")
build_proto :: proc "contextless" (vm: ^VM, o: ^Object) {
	day.build_open(vm, o, len(CONSTANTS) + 5)
	day.def_getter(vm, o, "name", exception_name)
	day.def_getter(vm, o, "message", exception_message)
	day.def_getter(vm, o, "code", exception_code)
	for name in ([?]Key{vm.names.name, vm.names.message, day.atom(vm, "code")}) { day.define_own(vm, o, name, {mask = {.Enumerable}, attrs = {.Enumerable}, value = day.EMPTY, get = day.EMPTY, set = day.EMPTY}, false) }
	day.put(vm, o, vm.names.constructor, day.from_cell(runtime_of(vm).dom.ctor), day.ATTR_HIDDEN)
	constants(vm, o)
	day.def_tag(vm, o, "DOMException")
}

@(private = "file")
constants :: proc "contextless" (vm: ^VM, o: ^Object) { for name, i in CONSTANTS { day.put(vm, o, day.atom(vm, name), day.from_int(i32(i + 1)), {.Enumerable}) } }

dom_init :: proc "contextless" (rt: ^Runtime) {
	vm := rt.vm
	d := &rt.dom
	d.name, d.message = hidden_key(rt), hidden_key(rt)
	d.proto = day.object_lazy(vm, vm.protos[.Error], build_proto)
	retain_cell(rt, uintptr(d.proto))
	d.ctor = day.native_lazy(vm, (^day.String)(uintptr(day.atom(vm, "DOMException"))), 0, exception_call, exception_new, vm.protos[.Function], build_ctor)
	retain_cell(rt, uintptr(d.ctor))
	day.put(vm, vm.global, day.atom(vm, "DOMException"), day.from_cell(d.ctor), day.ATTR_HIDDEN)
	day.def_fn(vm, vm.global, "btoa", 1, btoa)
	day.def_fn(vm, vm.global, "atob", 1, atob)
}

exception_call :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return day.throw_type(vm, "Class constructor DOMException cannot be invoked without 'new'") }

exception_new :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	d := &runtime_of(vm).dom
	message, name := day.str_empty(vm), (^day.String)(uintptr(day.atom(vm, "Error")))
	if argc > 0 && args[0] != day.UNDEFINED { message = day.to_str(vm, args[0]) or_return }
	if argc > 1 && args[1] != day.UNDEFINED { name = day.to_str(vm, args[1]) or_return }
	proto := d.proto
	if this != day.from_cell(d.ctor) {
		p := day.get(vm, this, vm.names.prototype) or_return
		if day.is_object(p) { proto = day.as_object(p) }
	}
	return day.from_cell(exception_make(vm, proto, message, name) or_return), true
}

exception_make :: proc "contextless" (vm: ^VM, proto: ^Object, message, name: ^day.String) -> (o: ^Object, ok: bool) {
	d := &runtime_of(vm).dom
	o = day.new_object(vm, proto)
	day.put(vm, o, d.name, day.from_cell(name), day.ATTR_HIDDEN)
	day.put(vm, o, d.message, day.from_cell(message), day.ATTR_HIDDEN)
	args := [2]Value{day.from_cell(o), day.from_cell(d.ctor)}
	day.error_capture_stack_trace(vm, day.UNDEFINED, raw_data(args[:]), 2) or_return
	return o, true
}

@(private = "file")
hidden_get :: proc "contextless" (vm: ^VM, this: Value, key: Key) -> (Value, bool) {
	if day.is_object(this) { if p, ok := day.get_own(vm, day.as_object(this), key); ok && p.found { return p.value, true } }
	return day.throw_type(vm, "DOMException object expected")
}

exception_name :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return hidden_get(vm, this, runtime_of(vm).dom.name) }
exception_message :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return hidden_get(vm, this, runtime_of(vm).dom.message) }

exception_code :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	name := day.as_string(hidden_get(vm, this, runtime_of(vm).dom.name) or_return)
	for n, i in NAMES { if n != "" && day.str_eq_ascii(vm, name, n) { return day.from_int(i32(i + 1)), true } }
	return day.from_int(0), true
}

@(private = "file")
invalid_character :: proc "contextless" (vm: ^VM, text: string) -> (Value, bool) {
	d := &runtime_of(vm).dom
	e, ok := exception_make(vm, d.proto, day.str_from_latin1(vm, transmute([]u8)text), (^day.String)(uintptr(day.atom(vm, "InvalidCharacterError"))))
	if ok { vm.exception = day.from_cell(e) }
	return day.EXC, false
}

btoa :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	text := day.to_str(vm, day.arg(args, argc, 0)) or_return
	v := day.str_view(vm, text)
	if v.len == 0 { return day.from_cell(day.str_empty(vm)), true }
	if v.l1 == nil {
		if !day.units_are_latin1(v.u16s, v.len) { return invalid_character(vm, "String contains an invalid character") }
		v = day.str_view(vm, day.str_from_utf16(vm, v.u16s[:v.len]))
	}
	n := day.base64_length(v.len, true)
	day.str_fits(vm, n) or_return
	s, to := day.str_new_latin1(vm, n)
	day.base64_encode(to, v.l1[:v.len], false, true)
	return day.from_cell(s), true
}

atob :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	text := day.to_str(vm, day.arg(args, argc, 0)) or_return
	from := day.ascii_view(vm, text)
	day.heap_require(vm, len(from)) or_return
	bytes, made := day.make_or_throw(vm, u8, len(from) / 4 * 3 + 3)
	if !made { return day.EXC, false }
	context = vm.ctx
	defer delete(bytes)
	_, n, valid := day.base64_decode(from, bytes, max(int), false, .Loose)
	if !valid { return invalid_character(vm, "The string to be decoded is not correctly encoded") }
	return day.from_cell(n == 0 ? day.str_empty(vm) : day.str_from_latin1(vm, bytes[:n])), true
}
