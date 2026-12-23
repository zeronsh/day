package day

is_accessor_desc :: #force_inline proc "contextless" (d: Prop_Desc) -> bool { return d.get != EMPTY || d.set != EMPTY }
data_desc :: #force_inline proc "contextless" (v: Value, attrs := ATTR_DEFAULT) -> Prop_Desc {
	return {mask = {.Writable, .Enumerable, .Configurable}, attrs = attrs, value = v}
}
object_or_null :: #force_inline proc "contextless" (o: ^Object) -> Value { return o == nil ? NULL : from_cell(o) }

is_array :: #force_inline proc "contextless" (vm: ^VM, v: Value) -> (yes: bool, ok: bool) {
	if !is_object(v) { return false, true }
	o := as_object(v)
	for o.kind == .Proxy {
		p := (^Proxy)(o)
		if p.handler == nil {
			throw_type(vm, "Cannot perform 'IsArray' on a proxy that has been revoked")
			return false, false
		}
		o = p.target
	}
	return o.kind == .Array, true
}

has_own :: proc "contextless" (vm: ^VM, o: ^Object, key: Key) -> (has: bool, ok: bool) {
	if o.kind == .Object && !key_is_index(key) {
		_, _, has = slot_find(vm, o, key)
		return has, true
	}
	p := get_own(vm, o, key) or_return
	return p.found, true
}

own_value :: #force_inline proc "contextless" (vm: ^VM, p: Own_Prop, receiver: Value) -> (Value, bool) {
	if .Accessor not_in p.attrs { return p.value, true }
	getter := (^Accessor)(uintptr(p.value)).get
	if !is_callable(getter) { return UNDEFINED, true }
	return call(vm, getter, receiver)
}

@(private="file")
read_desc_flag :: proc "contextless" (vm: ^VM, o: ^Object, key: Key, attr: Prop_Attr, d: ^Prop_Desc) -> bool {
	if has_prop(vm, o, key) or_return {
		desc_flag(d, attr, get_from(vm, o, key, from_cell(o)) or_return)
	}
	return true
}

@(private="file")
desc_flag :: #force_inline proc "contextless" (d: ^Prop_Desc, attr: Prop_Attr, v: Value) {
	d.mask += {attr}
	if to_bool(v) { d.attrs += {attr} }
}

@(private="file")
inherits_no_desc_names :: proc "contextless" (vm: ^VM, o: ^Object) -> bool {
	proto := obj_proto(vm, o)
	if proto != vm.protos[.Object] { return proto == nil }
	if vm.builtins.desc_epoch == vm.proto_epoch { return true }
	for key in ([?]Key{vm.names.value, vm.names.enumerable, vm.names.configurable, vm.names.writable, vm.names.get, vm.names.set}) {
		if _, _, found := shape_find(vm, Shape_Id(proto.shape), key); found { return false }
	}
	mark_proto_cached(vm, proto)
	vm.builtins.desc_epoch = cache_epoch(vm)
	return true
}

to_prop_desc :: proc "contextless" (vm: ^VM, v: Value) -> (d: Prop_Desc, ok: bool) {
	if !is_object(v) { throw_type(vm, "Property description must be an object: %s", v); return }
	o := as_object(v)
	d = {value = EMPTY, get = EMPTY, set = EMPTY}
	if entries, plain := plain_entries(vm, o); plain && inherits_no_desc_names(vm, o) {
		for e in entries {
			x := slot_ptr(o, int(e.slot))^
			switch e.key {
			case vm.names.value: d.value = x
			case vm.names.enumerable: desc_flag(&d, .Enumerable, x)
			case vm.names.configurable: desc_flag(&d, .Configurable, x)
			case vm.names.writable: desc_flag(&d, .Writable, x)
			case vm.names.get: d.get = x
			case vm.names.set: d.set = x
			}
		}
	} else {
		read_desc_flag(vm, o, vm.names.enumerable, .Enumerable, &d) or_return
		read_desc_flag(vm, o, vm.names.configurable, .Configurable, &d) or_return
		if has_prop(vm, o, vm.names.value) or_return { d.value = get_from(vm, o, vm.names.value, v) or_return }
		read_desc_flag(vm, o, vm.names.writable, .Writable, &d) or_return
		if has_prop(vm, o, vm.names.get) or_return { d.get = get_from(vm, o, vm.names.get, v) or_return }
		if d.get != EMPTY && d.get != UNDEFINED && !is_callable(d.get) { throw_type(vm, "Getter must be a function: %s", d.get); return }
		if has_prop(vm, o, vm.names.set) or_return { d.set = get_from(vm, o, vm.names.set, v) or_return }
	}
	if d.get != EMPTY && d.get != UNDEFINED && !is_callable(d.get) { throw_type(vm, "Getter must be a function: %s", d.get); return }
	if d.set != EMPTY && d.set != UNDEFINED && !is_callable(d.set) { throw_type(vm, "Setter must be a function: %s", d.set); return }
	if is_accessor_desc(d) && (d.value != EMPTY || .Writable in d.mask) {
		throw_type(vm, "Invalid property descriptor. Cannot both specify accessors and a value or writable attribute")
		return
	}
	return d, true
}

from_own_prop :: proc "contextless" (vm: ^VM, p: Own_Prop) -> Value {
	if !p.found { return UNDEFINED }
	o := new_object(vm, vm.protos[.Object], 4)
	if .Accessor in p.attrs {
		a := (^Accessor)(uintptr(p.value))
		slot_add(vm, o, vm.names.get, a.get == EMPTY ? UNDEFINED : a.get, ATTR_DEFAULT)
		slot_add(vm, o, vm.names.set, a.set == EMPTY ? UNDEFINED : a.set, ATTR_DEFAULT)
	} else {
		slot_add(vm, o, vm.names.value, p.value, ATTR_DEFAULT)
		slot_add(vm, o, vm.names.writable, from_bool(.Writable in p.attrs), ATTR_DEFAULT)
	}
	slot_add(vm, o, vm.names.enumerable, from_bool(.Enumerable in p.attrs), ATTR_DEFAULT)
	slot_add(vm, o, vm.names.configurable, from_bool(.Configurable in p.attrs), ATTR_DEFAULT)
	return from_cell(o)
}

object_call :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	v := arg(args, argc, 0)
	if is_nullish(v) { return from_cell(new_object(vm, vm.protos[.Object])), true }
	if is_object(v) { return v, true }
	o := to_object(vm, v) or_return
	return from_cell(o), true
}

object_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	if is_object(this) && as_object(this) != vm.ctors[.Object] {
		proto := proto_from_ctor(vm, this, .Object) or_return
		return from_cell(new_object(vm, proto)), true
	}
	return object_call(vm, UNDEFINED, args, argc)
}

object_get_prototype_of :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := to_object(vm, arg(args, argc, 0)) or_return
	p := get_prototype_of(vm, o) or_return
	return object_or_null(p), true
}

object_set_prototype_of :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o, p := arg(args, argc, 0), arg(args, argc, 1)
	if is_nullish(o) { return throw_type(vm, "Object.setPrototypeOf called on null or undefined") }
	if !is_object(p) && p != NULL { return throw_type(vm, "Object prototype may only be an Object or null: %s", p) }
	if !is_object(o) { return o, true }
	changed := set_prototype_of(vm, as_object(o), p == NULL ? nil : as_object(p)) or_return
	if !changed { return throw_type(vm, "Cannot set prototype of this object") }
	return o, true
}

object_create :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	p := arg(args, argc, 0)
	if !is_object(p) && p != NULL { return throw_type(vm, "Object prototype may only be an Object or null: %s", p) }
	o := new_object(vm, p == NULL ? nil : as_object(p))
	if props := arg(args, argc, 1); props != UNDEFINED { define_properties(vm, o, props) or_return }
	return from_cell(o), true
}

define_properties :: proc "contextless" (vm: ^VM, o: ^Object, props: Value) -> (ok: bool) {
	src := to_object(vm, props) or_return
	keys := own_keys(vm, src, .All) or_return
	n := int(elem_hdr(keys).len)
	pending := new_array(vm, 0)
	for i in 0 ..< n {
		key := to_key(vm, keys.bf[i]) or_return
		p := get_own(vm, src, key) or_return
		if !p.found || .Enumerable not_in p.attrs { continue }
		v := get_from(vm, src, key, from_cell(src)) or_return
		d := to_prop_desc(vm, v) or_return
		for item in ([?]Value{keys.bf[i], from_int(i32(transmute(u8)d.mask)), from_int(i32(transmute(u8)d.attrs)), d.value, d.get, d.set}) {
			array_append(vm, pending, item) or_return
		}
	}
	for i := 0; i < int(elem_hdr(pending).len); i += 6 {
		e := pending.bf[i:i + 6]
		key := to_key(vm, e[0]) or_return
		d := Prop_Desc{transmute(Prop_Attrs)u8(as_int(e[1])), transmute(Prop_Attrs)u8(as_int(e[2])), e[3], e[4], e[5]}
		define_own(vm, o, key, d, true) or_return
	}
	return true
}

object_define_property :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := arg(args, argc, 0)
	if !is_object(o) { return throw_type(vm, "Object.defineProperty called on non-object") }
	key := to_key(vm, arg(args, argc, 1)) or_return
	d := to_prop_desc(vm, arg(args, argc, 2)) or_return
	define_own(vm, as_object(o), key, d, true) or_return
	return o, true
}

object_define_properties :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := arg(args, argc, 0)
	if !is_object(o) { return throw_type(vm, "Object.defineProperties called on non-object") }
	define_properties(vm, as_object(o), arg(args, argc, 1)) or_return
	return o, true
}

object_get_own_property_descriptor :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := to_object(vm, arg(args, argc, 0)) or_return
	key := to_key(vm, arg(args, argc, 1)) or_return
	p := get_own(vm, o, key) or_return
	return from_own_prop(vm, p), true
}

object_get_own_property_descriptors :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := to_object(vm, arg(args, argc, 0)) or_return
	keys := own_keys(vm, o, .All) or_return
	out := new_object(vm, vm.protos[.Object])
	for i in 0 ..< int(elem_hdr(keys).len) {
		key := to_key(vm, keys.bf[i]) or_return
		p := get_own(vm, o, key) or_return
		if p.found { create_data(vm, out, key, from_own_prop(vm, p)) or_return }
	}
	return from_cell(out), true
}

object_get_own_property_names :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := to_object(vm, arg(args, argc, 0)) or_return
	keys := own_keys(vm, o, .Strings) or_return
	return from_cell(keys), true
}

object_get_own_property_symbols :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := to_object(vm, arg(args, argc, 0)) or_return
	keys := own_keys(vm, o, .Symbols) or_return
	return from_cell(keys), true
}

Enumerate_Mode :: enum u8 { Keys, Values, Entries }

plain_entries :: #force_inline proc "contextless" (vm: ^VM, o: ^Object) -> (entries: []Prop_Entry, plain: bool) {
	if o.kind != .Object || .Exotic in o.flags { return }
	if .Slow_Elements in o.flags && elem_hdr(o)^ != {} { return }
	object_ready(vm, o)
	s := obj_shape(vm, o)
	if s.count == 0 { return nil, true }
	entries = table_entries(s.table)[:s.count]
	for e in entries { if .Accessor in e.attrs { return } }
	return entries, true
}

enumerable_name :: #force_inline proc "contextless" (e: Prop_Entry) -> bool { return .Enumerable in e.attrs && e.key != 0 && !key_is_symbol(e.key) }

@(private="file")
enumerate_item :: #force_inline proc "contextless" (vm: ^VM, out: ^Object, key, v: Value, mode: Enumerate_Mode) -> bool {
	switch mode {
	case .Keys:    array_push(vm, out, key)
	case .Values:  array_push(vm, out, v)
	case .Entries: array_push(vm, out, from_cell(new_array_from(vm, {key, v})))
	}
	return heap_ok(vm)
}

@(private="file")
enumerate_plain :: proc "contextless" (vm: ^VM, o: ^Object, entries: []Prop_Entry, mode: Enumerate_Mode) -> (out: ^Object, ok: bool) {
	n := elem_hdr(o).len
	if mode == .Values && len(entries) == 0 && has_no_holes(o.bf[:n]) { return new_array_copy(vm, o.bf[:n]) }
	out = new_array(vm, 0, n + u32(len(entries)))
	for i in 0 ..< n {
		v := o.bf[i]
		if v == EMPTY { continue }
		key := i < 256 ? vm.atoms.small[i] : nil
		if key == nil && mode != .Values { key = int_to_str(vm, i32(i)) }
		enumerate_item(vm, out, from_cell(key), v, mode) or_return
	}
	if to := mode == .Entries ? nil : array_open(vm, out, len(entries)); to != nil {
		for e in entries {
			if !enumerable_name(e) { continue }
			to[0] = mode == .Keys ? from_cell(rawptr(uintptr(e.key))) : slot_ptr(o, int(e.slot))^
			to = to[1:]
		}
		array_close_at(vm, out, to)
		return out, true
	}
	for e in entries {
		if enumerable_name(e) { enumerate_item(vm, out, from_cell(rawptr(uintptr(e.key))), slot_ptr(o, int(e.slot))^, mode) or_return }
	}
	return out, true
}

enumerable_own :: proc "contextless" (vm: ^VM, o: ^Object, mode: Enumerate_Mode) -> (out: ^Object, ok: bool) {
	if entries, plain := plain_entries(vm, o); plain { return enumerate_plain(vm, o, entries, mode) }
	if o.kind == .Array && is_dense(o) && obj_shape(vm, o).count == 0 { return enumerate_plain(vm, o, nil, mode) }
	keys := own_keys(vm, o, .Strings) or_return
	n := elem_hdr(keys).len
	out = new_array(vm, 0, n)
	for i in 0 ..< int(n) {
		key := to_key(vm, keys.bf[i]) or_return
		p := get_own(vm, o, key) or_return
		if !p.found || .Enumerable not_in p.attrs { continue }
		if mode == .Keys { array_append(vm, out, keys.bf[i]) or_return; continue }
		v: Value
		if o.kind == .Proxy { v = get_from(vm, o, key, from_cell(o)) or_return } else { v = own_value(vm, p, from_cell(o)) or_return }
		if mode == .Entries { v = from_cell(new_array_from(vm, {keys.bf[i], v})) }
		array_append(vm, out, v) or_return
	}
	return out, true
}

object_keys :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := to_object(vm, arg(args, argc, 0)) or_return
	out := enumerable_own(vm, o, .Keys) or_return
	return from_cell(out), true
}

object_values :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := to_object(vm, arg(args, argc, 0)) or_return
	out := enumerable_own(vm, o, .Values) or_return
	return from_cell(out), true
}

object_entries :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := to_object(vm, arg(args, argc, 0)) or_return
	out := enumerable_own(vm, o, .Entries) or_return
	return from_cell(out), true
}

@(private="file")
sets_plainly :: proc "contextless" (vm: ^VM, o: ^Object, key: Key) -> (own: ^Value, plain: bool) {
	p, attrs, found := slot_find(vm, o, key)
	if found { return p, .Writable in attrs && .Accessor not_in attrs }
	for proto := obj_proto(vm, o); proto != nil; proto = obj_proto(vm, proto) {
		if proto.kind == .Object && .Exotic not_in proto.flags {
			_, inherited, present := slot_find(vm, proto, key)
			if !present { continue }
			return nil, .Writable in inherited && .Accessor not_in inherited
		}
		return nil, false
	}
	return nil, true
}

@(private="file")
inherits_only_plain :: proc "contextless" (vm: ^VM, o: ^Object) -> bool {
	s := obj_shape(vm, o)
	if s.count != 0 || .Unbuilt in s.sflags || s.proto != vm.protos[.Object] { return false }
	if vm.builtins.plain_epoch == vm.proto_epoch { return true }
	object_ready(vm, s.proto)
	table := obj_shape(vm, s.proto)
	for e in table_entries(table.table)[:table.count] {
		if e.key != 0 && e.key != vm.names.__proto__ && (.Accessor in e.attrs || .Writable not_in e.attrs) { return false }
	}
	mark_proto_cached(vm, s.proto)
	vm.builtins.plain_epoch = cache_epoch(vm)
	return true
}

@(private="file")
assign_plain :: proc "contextless" (vm: ^VM, to, from: ^Object) -> bool {
	entries := plain_entries(vm, from) or_return
	if to == from || to.kind != .Object || .Non_Extensible in to.flags || .Exotic in to.flags || elem_hdr(from).len != 0 { return false }
	fresh := inherits_only_plain(vm, to)
	for e in entries {
		if e.key == 0 || .Enumerable not_in e.attrs || key_is_private(e.key) { continue }
		if key_is_symbol(e.key) { return false }
		if fresh && e.key != vm.names.__proto__ { continue }
		_, plain := sets_plainly(vm, to, e.key)
		if !plain { return false }
	}
	if slots_adopt(vm, to, from, entries) { return true }
	for e in entries {
		if e.key == 0 || .Enumerable not_in e.attrs || key_is_symbol(e.key) { continue }
		v := slot_ptr(from, int(e.slot))^
		if p, _, found := slot_find(vm, to, e.key); found {
			p^ = v
			barrier(vm, to, v)
		} else {
			slot_add(vm, to, e.key, v, ATTR_DEFAULT)
		}
	}
	return true
}

object_assign :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	to := to_object(vm, arg(args, argc, 0)) or_return
	target := from_cell(to)
	for i in 1 ..< argc {
		if is_nullish(args[i]) { continue }
		from := to_object(vm, args[i]) or_return
		if assign_plain(vm, to, from) { continue }
		keys := own_keys(vm, from, .All) or_return
		for j in 0 ..< int(elem_hdr(keys).len) {
			key := to_key(vm, keys.bf[j]) or_return
			p := get_own(vm, from, key) or_return
			if !p.found || .Enumerable not_in p.attrs { continue }
			v: Value
			if from.kind == .Proxy { v = get_from(vm, from, key, from_cell(from)) or_return } else { v = own_value(vm, p, from_cell(from)) or_return }
			set(vm, target, key, v, true) or_return
			heap_ok(vm) or_return
		}
	}
	return target, true
}

set_integrity :: proc "contextless" (vm: ^VM, o: ^Object, frozen: bool) -> (done: bool, ok: bool) {
	if set_integrity_ordinary(vm, o, frozen) { return true, true }
	if set_integrity_ordinary(vm, o, frozen) { return true, true }
	prevented := prevent_extensions(vm, o) or_return
	if !prevented { return false, true }
	keys := own_keys(vm, o, .All) or_return
	for i in 0 ..< int(elem_hdr(keys).len) {
		key := to_key(vm, keys.bf[i]) or_return
		d := Prop_Desc{mask = {.Configurable}, value = EMPTY, get = EMPTY, set = EMPTY}
		if frozen {
			p := get_own(vm, o, key) or_return
			if !p.found { continue }
			if .Accessor not_in p.attrs { d.mask += {.Writable} }
		}
		define_own(vm, o, key, d, true) or_return
	}
	return true, true
}

test_integrity :: proc "contextless" (vm: ^VM, o: ^Object, frozen: bool) -> (yes: bool, ok: bool) {
	extensible := is_extensible(vm, o) or_return
	if extensible { return false, true }
	if o.kind != .Proxy && o.kind != .Typed_Array && o.kind != .Module_Namespace && o.kind != .Global && integrity_known(vm, o, frozen) { return true, true }
	keys := own_keys(vm, o, .All) or_return
	for i in 0 ..< int(elem_hdr(keys).len) {
		key := to_key(vm, keys.bf[i]) or_return
		p := get_own(vm, o, key) or_return
		if !p.found { continue }
		if .Configurable in p.attrs || (frozen && .Accessor not_in p.attrs && .Writable in p.attrs) { return false, true }
	}
	return true, true
}

object_freeze :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	v := arg(args, argc, 0)
	if !is_object(v) { return v, true }
	done := set_integrity(vm, as_object(v), true) or_return
	if !done { return throw_type(vm, "Cannot freeze") }
	return v, true
}

object_seal :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	v := arg(args, argc, 0)
	if !is_object(v) { return v, true }
	done := set_integrity(vm, as_object(v), false) or_return
	if !done { return throw_type(vm, "Cannot seal") }
	return v, true
}

object_prevent_extensions :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	v := arg(args, argc, 0)
	if !is_object(v) { return v, true }
	done := prevent_extensions(vm, as_object(v)) or_return
	if !done { return throw_type(vm, "Cannot prevent extensions") }
	return v, true
}

object_is_frozen :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	v := arg(args, argc, 0)
	if !is_object(v) { return TRUE, true }
	yes := test_integrity(vm, as_object(v), true) or_return
	return from_bool(yes), true
}

object_is_sealed :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	v := arg(args, argc, 0)
	if !is_object(v) { return TRUE, true }
	yes := test_integrity(vm, as_object(v), false) or_return
	return from_bool(yes), true
}

object_is_extensible :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	v := arg(args, argc, 0)
	if !is_object(v) { return FALSE, true }
	yes := is_extensible(vm, as_object(v)) or_return
	return from_bool(yes), true
}

object_is :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return from_bool(same_value(vm, arg(args, argc, 0), arg(args, argc, 1))), true
}

object_from_entries :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	iterable := arg(args, argc, 0)
	if is_nullish(iterable) { return throw_type(vm, "%s is not iterable", iterable) }
	out := new_object(vm, vm.protos[.Object])
	it := iter_open(vm, iterable) or_return
	for {
		entry, done := iter_next(vm, &it) or_return
		if done { return from_cell(out), true }
		if !add_entry(vm, out, entry) {
			iter_close(vm, &it, true)
			return EXC, false
		}
	}
}

@(private="file")
add_entry :: proc "contextless" (vm: ^VM, out: ^Object, entry: Value) -> (ok: bool) {
	if !is_object(entry) { throw_type(vm, "Iterator value %s is not an entry object", entry); return false }
	k := get_index(vm, entry, 0) or_return
	v := get_index(vm, entry, 1) or_return
	key := to_key(vm, k) or_return
	return create_data(vm, out, key, v)
}

object_group_by :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	items, fn := arg(args, argc, 0), arg(args, argc, 1)
	if is_nullish(items) { return throw_type(vm, "%s is not iterable", items) }
	if !is_callable(fn) { return throw_type(vm, "%s is not a function", fn) }
	out := new_object(vm, nil)
	it := iter_open(vm, items) or_return
	for k := i64(0); ; k += 1 {
		v, done := iter_next(vm, &it) or_return
		if done { return from_cell(out), true }
		key: Key
		group, called := call(vm, fn, UNDEFINED, v, from_i64(k))
		if called { key, called = to_key(vm, group) }
		if !called {
			iter_close(vm, &it, true)
			return EXC, false
		}
		p := get_own(vm, out, key) or_return
		if p.found {
			array_append(vm, as_object(p.value), v) or_return
		} else {
			create_data(vm, out, key, from_cell(new_array_from(vm, {v}))) or_return
		}
	}
}

object_has_own :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := to_object(vm, arg(args, argc, 0)) or_return
	key := to_key(vm, arg(args, argc, 1)) or_return
	has := has_own(vm, o, key) or_return
	return from_bool(has), true
}

object_proto_has_own_property :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	key := to_key(vm, arg(args, argc, 0)) or_return
	o := to_object(vm, this) or_return
	has := has_own(vm, o, key) or_return
	return from_bool(has), true
}

object_proto_is_prototype_of :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	v := arg(args, argc, 0)
	if !is_object(v) { return FALSE, true }
	o := to_object(vm, this) or_return
	p := as_object(v)
	for {
		p = get_prototype_of(vm, p) or_return
		if p == nil { return FALSE, true }
		if p == o { return TRUE, true }
	}
}

object_proto_property_is_enumerable :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	key := to_key(vm, arg(args, argc, 0)) or_return
	o := to_object(vm, this) or_return
	p := get_own(vm, o, key) or_return
	return from_bool(p.found && .Enumerable in p.attrs), true
}

object_proto_value_of :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	if is_object(this) { return this, true }
	o := to_object(vm, this) or_return
	return from_cell(o), true
}

object_proto_to_locale_string :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	fn := get(vm, this, vm.names.toString) or_return
	if !is_callable(fn) { return throw_type(vm, "%s is not a function", fn) }
	return call(vm, fn, this)
}

object_proto_to_string :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	if this == UNDEFINED { return from_cell(str_from_utf8(vm, "[object Undefined]")), true }
	if this == NULL { return from_cell(str_from_utf8(vm, "[object Null]")), true }
	o := to_object(vm, this) or_return
	builtin := "Object"
	array := is_array(vm, from_cell(o)) or_return
	if array {
		builtin = "Array"
	} else if .Callable in o.flags {
		builtin = "Function"
	} else {
		#partial switch o.kind {
		case .Arguments:     builtin = "Arguments"
		case .Error:         builtin = "Error"
		case .Boolean:       builtin = "Boolean"
		case .Number:        builtin = "Number"
		case .String_Object: builtin = "String"
		case .Date:          builtin = "Date"
		case .RegExp:        builtin = "RegExp"
		}
	}
	tag := get_known(vm, from_cell(o), vm.names.Symbol_toStringTag) or_return
	sb: Str_Builder
	sb_init(vm, &sb)
	sb_ascii(&sb, "[object ")
	if is_string(tag) { sb_str(&sb, as_string(tag)) } else { sb_ascii(&sb, builtin) }
	sb_unit(&sb, ']')
	s := sb_finish(&sb) or_return
	return from_cell(s), true
}

object_proto_get_proto :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := to_object(vm, this) or_return
	p := get_prototype_of(vm, o) or_return
	return object_or_null(p), true
}

object_proto_set_proto :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	if is_nullish(this) { return throw_type(vm, "Object.prototype.__proto__ called on null or undefined") }
	p := arg(args, argc, 0)
	if (!is_object(p) && p != NULL) || !is_object(this) { return UNDEFINED, true }
	changed := set_prototype_of(vm, as_object(this), p == NULL ? nil : as_object(p)) or_return
	if !changed { return throw_type(vm, "Cannot set prototype of this object") }
	return UNDEFINED, true
}

@(private="file")
define_accessor :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int, setter: bool) -> (res: Value, ok: bool) {
	o := to_object(vm, this) or_return
	fn := arg(args, argc, 1)
	if !is_callable(fn) { return throw_type(vm, "%s is not a function", fn) }
	d := Prop_Desc{mask = {.Enumerable, .Configurable}, attrs = {.Enumerable, .Configurable}, value = EMPTY, get = EMPTY, set = EMPTY}
	if setter { d.set = fn } else { d.get = fn }
	key := to_key(vm, arg(args, argc, 0)) or_return
	define_own(vm, o, key, d, true) or_return
	return UNDEFINED, true
}

object_proto_define_getter :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return define_accessor(vm, this, args, argc, false)
}

object_proto_define_setter :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return define_accessor(vm, this, args, argc, true)
}

@(private="file")
lookup_accessor :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int, setter: bool) -> (res: Value, ok: bool) {
	o := to_object(vm, this) or_return
	key := to_key(vm, arg(args, argc, 0)) or_return
	for o != nil {
		p := get_own(vm, o, key) or_return
		if p.found {
			if .Accessor not_in p.attrs { return UNDEFINED, true }
			a := (^Accessor)(uintptr(p.value))
			v := setter ? a.set : a.get
			return v == EMPTY ? UNDEFINED : v, true
		}
		o = get_prototype_of(vm, o) or_return
	}
	return UNDEFINED, true
}

object_proto_lookup_getter :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return lookup_accessor(vm, this, args, argc, false)
}

object_proto_lookup_setter :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return lookup_accessor(vm, this, args, argc, true)
}

@(rodata)
OBJECT_STATICS := [?]Fn_Spec{
	{"assign", 2, object_assign},
	{"create", 2, object_create},
	{"defineProperties", 2, object_define_properties},
	{"defineProperty", 3, object_define_property},
	{"entries", 1, object_entries},
	{"freeze", 1, object_freeze},
	{"fromEntries", 1, object_from_entries},
	{"getOwnPropertyDescriptor", 2, object_get_own_property_descriptor},
	{"getOwnPropertyDescriptors", 1, object_get_own_property_descriptors},
	{"getOwnPropertyNames", 1, object_get_own_property_names},
	{"getOwnPropertySymbols", 1, object_get_own_property_symbols},
	{"getPrototypeOf", 1, object_get_prototype_of},
	{"groupBy", 2, object_group_by},
	{"hasOwn", 2, object_has_own},
	{"is", 2, object_is},
	{"isExtensible", 1, object_is_extensible},
	{"isFrozen", 1, object_is_frozen},
	{"isSealed", 1, object_is_sealed},
	{"keys", 1, object_keys},
	{"preventExtensions", 1, object_prevent_extensions},
	{"seal", 1, object_seal},
	{"setPrototypeOf", 2, object_set_prototype_of},
	{"values", 1, object_values},
}

@(rodata)
OBJECT_METHODS := [?]Fn_Spec{
	{"hasOwnProperty", 1, object_proto_has_own_property},
	{"isPrototypeOf", 1, object_proto_is_prototype_of},
	{"propertyIsEnumerable", 1, object_proto_property_is_enumerable},
	{"toLocaleString", 0, object_proto_to_locale_string},
	{"valueOf", 0, object_proto_value_of},
	{"__defineGetter__", 2, object_proto_define_getter},
	{"__defineSetter__", 2, object_proto_define_setter},
	{"__lookupGetter__", 1, object_proto_lookup_getter},
	{"__lookupSetter__", 1, object_proto_lookup_setter},
}

@(private="file")
build_object_ctor :: proc "contextless" (vm: ^VM, o: ^Object) {
	ctor_open(vm, o, len(OBJECT_STATICS))
	def_fns(vm, o, OBJECT_STATICS[:])
}

build_object_proto :: proc "contextless" (vm: ^VM, o: ^Object) {
	proto_open(vm, o, len(OBJECT_METHODS) + 2)
	def_fns(vm, o, OBJECT_METHODS[:])
	vm.builtins.object_to_string = def_fn(vm, o, "toString", 0, object_proto_to_string)
	def_getter(vm, o, "__proto__", object_proto_get_proto, object_proto_set_proto)
}

init_object :: proc(vm: ^VM) { ctor_global(vm, .Object, "Object", 1, object_call, object_construct, build_object_ctor) }

object_to_string :: proc "contextless" (vm: ^VM) -> ^Object {
	object_ready(vm, vm.protos[.Object])
	return vm.builtins.object_to_string
}
