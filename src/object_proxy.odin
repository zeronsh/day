package day

proxy_trap :: proc "contextless" (vm: ^VM, p: ^Proxy, name: Key) -> (trap: Value, ok: bool) {
	marker: u8
	if uintptr(&marker) < vm.native_limit {
		throw_range(vm, "Maximum call stack size exceeded")
		return EXC, false
	}
	if p.handler == nil { return throw_type(vm, "Cannot perform '%s' on a proxy that has been revoked", name) }
	trap = get_from(vm, p.handler, name, from_cell(p.handler)) or_return
	if is_nullish(trap) { return UNDEFINED, true }
	if !is_callable(trap) { return throw_type(vm, "Proxy trap '%s' is not a function", name) }
	return trap, true
}

@(private = "file")
violated :: proc "contextless" (vm: ^VM, trap, key: Key) { throw_type(vm, "Proxy trap '%s' returned an invalid result for property '%s'", trap, key) }

@(private = "file")
violated_target :: proc "contextless" (vm: ^VM, trap: Key) { throw_type(vm, "Proxy trap '%s' returned a result inconsistent with its target", trap) }

@(private = "file")
from_desc :: proc "contextless" (vm: ^VM, d: Prop_Desc) -> Value {
	o := new_object(vm, vm.protos[.Object])
	if d.value != EMPTY { put(vm, o, vm.names.value, d.value) }
	if .Writable in d.mask { put(vm, o, vm.names.writable, from_bool(.Writable in d.attrs)) }
	if d.get != EMPTY { put(vm, o, vm.names.get, d.get) }
	if d.set != EMPTY { put(vm, o, vm.names.set, d.set) }
	if .Enumerable in d.mask { put(vm, o, vm.names.enumerable, from_bool(.Enumerable in d.attrs)) }
	if .Configurable in d.mask { put(vm, o, vm.names.configurable, from_bool(.Configurable in d.attrs)) }
	return from_cell(o)
}

proxy_get_own :: proc "contextless" (vm: ^VM, p: ^Proxy, key: Key) -> (r: Own_Prop, ok: bool) {
	name := vm.names.getOwnPropertyDescriptor
	target, handler := p.target, p.handler
	trap := proxy_trap(vm, p, name) or_return
	if trap == UNDEFINED { return get_own(vm, target, key) }
	res := call(vm, trap, from_cell(handler), from_cell(target), key_to_value(vm, key)) or_return
	if !is_object(res) && res != UNDEFINED {
		violated(vm, name, key)
		return
	}
	cur := get_own(vm, target, key) or_return
	if res == UNDEFINED {
		if !cur.found { return {}, true }
		if .Configurable not_in cur.attrs || !(is_extensible(vm, target) or_return) {
			violated(vm, name, key)
			return
		}
		return {}, true
	}
	extensible := is_extensible(vm, target) or_return
	d := to_prop_desc(vm, res) or_return
	attrs := d.attrs & d.mask
	value := d.value == EMPTY ? UNDEFINED : d.value
	if is_accessor_desc(d) {
		attrs = attrs - {.Writable} + {.Accessor}
		value = from_cell(new_accessor(vm, d.get, d.set))
		if d.get == EMPTY { d.get = UNDEFINED }
		if d.set == EMPTY { d.set = UNDEFINED }
		d.mask = {.Enumerable, .Configurable}
	} else {
		d.mask = ATTR_DEFAULT
		d.value = value
	}
	bad := !desc_compatible(vm, cur, extensible, d)
	if .Configurable not_in attrs {
		bad ||= !cur.found || .Configurable in cur.attrs
		if .Accessor not_in attrs && .Writable not_in attrs && cur.found && .Writable in cur.attrs { bad = true }
	}
	if bad {
		violated(vm, name, key)
		return
	}
	return {attrs, value, true}, true
}

proxy_define :: proc "contextless" (vm: ^VM, p: ^Proxy, key: Key, d: Prop_Desc) -> (done: bool, ok: bool) {
	name := vm.names.defineProperty
	target, handler := p.target, p.handler
	trap := proxy_trap(vm, p, name) or_return
	if trap == UNDEFINED { return define_own(vm, target, key, d, false) }
	res := call(vm, trap, from_cell(handler), from_cell(target), key_to_value(vm, key), from_desc(vm, d)) or_return
	if !to_bool(res) { return false, true }
	cur := get_own(vm, target, key) or_return
	extensible := is_extensible(vm, target) or_return
	locks := .Configurable in d.mask && .Configurable not_in d.attrs
	bad: bool
	if !cur.found {
		bad = !extensible || locks
	} else {
		bad = !desc_compatible(vm, cur, extensible, d) || (locks && .Configurable in cur.attrs)
		if cur.attrs & {.Accessor, .Configurable, .Writable} == {.Writable} && .Writable in d.mask && .Writable not_in d.attrs { bad = true }
	}
	if bad {
		violated(vm, name, key)
		return false, false
	}
	return true, true
}

proxy_has :: proc "contextless" (vm: ^VM, p: ^Proxy, key: Key) -> (has: bool, ok: bool) {
	name := vm.names.has
	target, handler := p.target, p.handler
	trap := proxy_trap(vm, p, name) or_return
	if trap == UNDEFINED { return has_prop(vm, target, key) }
	res := call(vm, trap, from_cell(handler), from_cell(target), key_to_value(vm, key)) or_return
	if to_bool(res) { return true, true }
	cur := get_own(vm, target, key) or_return
	if cur.found && (.Configurable not_in cur.attrs || !(is_extensible(vm, target) or_return)) {
		violated(vm, name, key)
		return false, false
	}
	return false, true
}

proxy_get :: proc "contextless" (vm: ^VM, p: ^Proxy, key: Key, receiver: Value) -> (res: Value, ok: bool) {
	name := vm.names.get
	target, handler := p.target, p.handler
	trap := proxy_trap(vm, p, name) or_return
	if trap == UNDEFINED { return get_from(vm, target, key, receiver) }
	res = call(vm, trap, from_cell(handler), from_cell(target), key_to_value(vm, key), receiver) or_return
	cur := get_own(vm, target, key) or_return
	if cur.found && .Configurable not_in cur.attrs {
		fixed := cur.attrs & {.Accessor, .Writable} == {} && !same_value(vm, res, cur.value)
		hidden := .Accessor in cur.attrs && as_accessor(cur.value).get == UNDEFINED && res != UNDEFINED
		if fixed || hidden {
			violated(vm, name, key)
			return EXC, false
		}
	}
	return res, true
}

proxy_set :: proc "contextless" (vm: ^VM, p: ^Proxy, key: Key, v: Value, receiver: Value) -> (done: bool, ok: bool) {
	name := vm.names.set
	target, handler := p.target, p.handler
	trap := proxy_trap(vm, p, name) or_return
	if trap == UNDEFINED { return set_on(vm, target, key, v, receiver) }
	res := call(vm, trap, from_cell(handler), from_cell(target), key_to_value(vm, key), v, receiver) or_return
	if !to_bool(res) { return false, true }
	cur := get_own(vm, target, key) or_return
	if cur.found && .Configurable not_in cur.attrs {
		fixed := cur.attrs & {.Accessor, .Writable} == {} && !same_value(vm, v, cur.value)
		hidden := .Accessor in cur.attrs && as_accessor(cur.value).set == UNDEFINED
		if fixed || hidden {
			violated(vm, name, key)
			return false, false
		}
	}
	return true, true
}

proxy_delete :: proc "contextless" (vm: ^VM, p: ^Proxy, key: Key) -> (deleted: bool, ok: bool) {
	name := vm.names.deleteProperty
	target, handler := p.target, p.handler
	trap := proxy_trap(vm, p, name) or_return
	if trap == UNDEFINED { return delete_prop(vm, target, key) }
	res := call(vm, trap, from_cell(handler), from_cell(target), key_to_value(vm, key)) or_return
	if !to_bool(res) { return false, true }
	cur := get_own(vm, target, key) or_return
	if cur.found && (.Configurable not_in cur.attrs || !(is_extensible(vm, target) or_return)) {
		violated(vm, name, key)
		return false, false
	}
	return true, true
}

proxy_get_prototype_of :: proc "contextless" (vm: ^VM, p: ^Proxy) -> (proto: ^Object, ok: bool) {
	name := vm.names.getPrototypeOf
	target, handler := p.target, p.handler
	trap := proxy_trap(vm, p, name) or_return
	if trap == UNDEFINED { return get_prototype_of(vm, target) }
	res := call(vm, trap, from_cell(handler), from_cell(target)) or_return
	if !is_object(res) && res != NULL {
		violated_target(vm, name)
		return
	}
	proto = is_object(res) ? as_object(res) : nil
	if is_extensible(vm, target) or_return { return proto, true }
	if proto != (get_prototype_of(vm, target) or_return) {
		violated_target(vm, name)
		return nil, false
	}
	return proto, true
}

proxy_set_prototype_of :: proc "contextless" (vm: ^VM, p: ^Proxy, proto: ^Object) -> (changed: bool, ok: bool) {
	name := vm.names.setPrototypeOf
	target, handler := p.target, p.handler
	trap := proxy_trap(vm, p, name) or_return
	if trap == UNDEFINED { return set_prototype_of(vm, target, proto) }
	res := call(vm, trap, from_cell(handler), from_cell(target), object_or_null(proto)) or_return
	if !to_bool(res) { return false, true }
	if is_extensible(vm, target) or_return { return true, true }
	if proto != (get_prototype_of(vm, target) or_return) {
		violated_target(vm, name)
		return false, false
	}
	return true, true
}

proxy_is_extensible :: proc "contextless" (vm: ^VM, p: ^Proxy) -> (yes: bool, ok: bool) {
	name := vm.names.isExtensible
	target, handler := p.target, p.handler
	trap := proxy_trap(vm, p, name) or_return
	if trap == UNDEFINED { return is_extensible(vm, target) }
	yes = to_bool(call(vm, trap, from_cell(handler), from_cell(target)) or_return)
	if yes != (is_extensible(vm, target) or_return) {
		violated_target(vm, name)
		return false, false
	}
	return yes, true
}

proxy_prevent_extensions :: proc "contextless" (vm: ^VM, p: ^Proxy) -> (done: bool, ok: bool) {
	name := vm.names.preventExtensions
	target, handler := p.target, p.handler
	trap := proxy_trap(vm, p, name) or_return
	if trap == UNDEFINED { return prevent_extensions(vm, target) }
	res := call(vm, trap, from_cell(handler), from_cell(target)) or_return
	if !to_bool(res) { return false, true }
	if is_extensible(vm, target) or_return {
		violated_target(vm, name)
		return false, false
	}
	return true, true
}

@(private = "file")
filter_keys :: proc "contextless" (vm: ^VM, keys: ^Object, filter: Keys_Filter) -> ^Object {
	if filter == .All { return keys }
	out := new_array(vm, 0)
	for i in 0 ..< int(elem_hdr(keys).len) { if is_symbol(keys.bf[i]) == (filter == .Symbols) { array_push(vm, out, keys.bf[i]) } }
	return out
}

proxy_own_keys :: proc "contextless" (vm: ^VM, p: ^Proxy, filter: Keys_Filter) -> (res: ^Object, ok: bool) {
	name := vm.names.ownKeys
	target, handler := p.target, p.handler
	trap := proxy_trap(vm, p, name) or_return
	if trap == UNDEFINED { return own_keys(vm, target, filter) }
	list := call(vm, trap, from_cell(handler), from_cell(target)) or_return
	if !is_object(list) {
		violated_target(vm, name)
		return nil, false
	}
	n := length_of(vm, as_object(list)) or_return
	keys := new_array(vm, 0)
	seen := new_object(vm, nil, 0)
	for i in 0 ..< n {
		v := get_index(vm, list, i) or_return
		if !is_string(v) && !is_symbol(v) {
			violated_target(vm, name)
			return nil, false
		}
		key := to_key(vm, v) or_return
		if (get_own(vm, seen, key) or_return).found {
			violated(vm, name, key)
			return nil, false
		}
		put(vm, seen, key, TRUE)
		array_push(vm, keys, key_to_value(vm, key))
	}
	extensible := is_extensible(vm, target) or_return
	target_keys := own_keys(vm, target, .All) or_return
	matched := i64(0)
	for i in 0 ..< int(elem_hdr(target_keys).len) {
		key := to_key(vm, target_keys.bf[i]) or_return
		cur := get_own(vm, target, key) or_return
		found := (get_own(vm, seen, key) or_return).found
		if found { matched += 1 }
		if !found && (!extensible || (cur.found && .Configurable not_in cur.attrs)) {
			violated(vm, name, key)
			return nil, false
		}
	}
	if !extensible && matched != n {
		violated_target(vm, name)
		return nil, false
	}
	return filter_keys(vm, keys, filter), true
}
