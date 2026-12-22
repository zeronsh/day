package day

Namespace :: struct { using obj: Object, names, boxes: ^Object, has_indices: bool }
Namespace_Entry :: struct { text: ^String, key: Key, box: ^Box }

namespace_create :: proc "contextless" (vm: ^VM, entries: []Namespace_Entry) -> ^Object {
	ns := (^Namespace)(new_object_kind(vm, .Module_Namespace, size_of(Namespace), nil))
	ns.names, ns.boxes = new_array(vm, 0), new_array(vm, 0)
	barrier(vm, ns, from_cell(ns.names))
	for e in entries {
		array_push(vm, ns.names, from_cell(e.text))
		array_push(vm, ns.boxes, from_cell(e.box))
		if key_is_index(e.key) { ns.has_indices = true } else { put(vm, ns, e.key, from_cell(e.box), {.Writable, .Enumerable}) }
	}
	put(vm, ns, vm.names.Symbol_toStringTag, from_cell(str_from_utf8(vm, "Module")), {})
	ns.flags += {.Exotic, .Slow_Elements, .Non_Extensible}
	return ns
}

namespace_find :: proc "contextless" (vm: ^VM, o: ^Object, key: Key) -> ^Box {
	ns := (^Namespace)(o)
	if key_is_index(key) {
		if !ns.has_indices { return nil }
		for i in 0 ..< int(elem_hdr(ns.names).len) {
			if key_from_str(vm, as_string(ns.names.bf[i])) == key { return (^Box)(as_cell(ns.boxes.bf[i])) }
		}
		return nil
	}
	if key_is_symbol(key) { return nil }
	slot, _, found := shape_find(vm, Shape_Id(o.shape), key)
	return found ? (^Box)(as_cell(slot_ptr(o, slot)^)) : nil
}

@(private = "file") namespace_read :: proc "contextless" (vm: ^VM, box: ^Box, key: Key) -> (Value, bool) {
	if box.value == EMPTY { return throw_reference(vm, "Cannot access '%s' before initialization", key) }
	return box.value, true
}

@(private = "file") namespace_symbol :: proc "contextless" (vm: ^VM, o: ^Object, key: Key) -> (v: Value, found: bool) {
	if key != vm.names.Symbol_toStringTag { return UNDEFINED, false }
	slot, _, _ := shape_find(vm, Shape_Id(o.shape), key)
	return slot_ptr(o, slot)^, true
}

namespace_get :: proc "contextless" (vm: ^VM, o: ^Object, key: Key) -> (Value, bool) {
	if box := namespace_find(vm, o, key); box != nil { return namespace_read(vm, box, key) }
	v, _ := namespace_symbol(vm, o, key)
	return v, true
}

namespace_has :: proc "contextless" (vm: ^VM, o: ^Object, key: Key) -> bool {
	return key == vm.names.Symbol_toStringTag || namespace_find(vm, o, key) != nil
}

namespace_get_own :: proc "contextless" (vm: ^VM, o: ^Object, key: Key) -> (p: Own_Prop, ok: bool) {
	if box := namespace_find(vm, o, key); box != nil {
		v := namespace_read(vm, box, key) or_return
		return {{.Writable, .Enumerable}, v, true}, true
	}
	v, found := namespace_symbol(vm, o, key)
	return {{}, v, found}, true
}

namespace_define_own :: proc "contextless" (vm: ^VM, o: ^Object, key: Key, d: Prop_Desc) -> (done: bool, ok: bool) {
	p := namespace_get_own(vm, o, key) or_return
	if !p.found || d.get != EMPTY || d.set != EMPTY { return false, true }
	if d.mask & ATTR_DEFAULT & (d.attrs ~ p.attrs) != {} { return false, true }
	return d.value == EMPTY || same_value(vm, d.value, p.value), true
}

namespace_delete :: proc "contextless" (vm: ^VM, o: ^Object, key: Key) -> bool { return !namespace_has(vm, o, key) }

namespace_own_keys :: proc "contextless" (vm: ^VM, o: ^Object, filter: Keys_Filter) -> ^Object {
	names := (^Namespace)(o).names
	keys := filter == .Symbols ? new_array(vm, 0) : new_array_from(vm, names.bf[:elem_hdr(names).len])
	if filter != .Strings { array_push(vm, keys, from_cell(rawptr(uintptr(vm.names.Symbol_toStringTag)))) }
	return keys
}
