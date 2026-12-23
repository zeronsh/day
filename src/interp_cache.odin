package day

import "base:intrinsics"

Found :: enum u8 { Uncacheable, Own, Proto, Accessor }
Location :: struct { found: Found, offset: int, slot: ^Value }

@(private = "file")
allows_named_lookup :: proc "contextless" (vm: ^VM, o: ^Object, key: Key) -> bool {
	if .Exotic not_in o.flags { return o.kind != .Array || key != vm.names.length }
	#partial switch o.kind {
	case .Function, .Native_Function, .Bound_Function:
		if key == vm.names.length || key == vm.names.name || key == vm.names.prototype { fn_materialize(vm, o) }
		return true
	case .String_Object: return key != vm.names.length
	case .Arguments: return true
	case .Typed_Array:
		if key_is_symbol(key) { return true }
		s := (^String)(uintptr(key))
		if s.len == 0 || !str_is_latin1(s) || str_flags(s) & (STR_ROPE | STR_SLICE) != 0 { return false }
		switch str_bytes(s)[0] {
		case '-', '0' ..= '9', 'I', 'N': return false
		}
		return true
	}
	return false
}

locate :: proc "contextless" (vm: ^VM, v: Value, key: Key) -> (loc: Location) {
	p: ^Object
	if is_cell(v) {
		#partial switch cell_kind(v) {
		case .String:
			if key == vm.names.length { return }
			p = vm.protos[.String]
		case .Symbol: p = vm.protos[.Symbol]
		case .BigInt: p = vm.protos[.BigInt]
		case:
			o := as_object(v)
			if !allows_named_lookup(vm, o, key) { return }
			slot, attrs, found := shape_find(vm, Shape_Id(o.shape), key)
			if found { return {.Accessor in attrs ? .Accessor : .Own, slot_offset(o, slot), slot_ptr(o, slot)} }
			p = shape_proto(vm, Shape_Id(o.shape))
		}
	} else if is_number(v) {
		p = vm.protos[.Number]
	} else if is_bool(v) {
		p = vm.protos[.Boolean]
	} else { return }
	for p != nil {
		if !allows_named_lookup(vm, p, key) { return }
		mark_proto_cached(vm, p)
		slot, attrs, found := shape_find(vm, Shape_Id(p.shape), key)
		if found { return {.Accessor in attrs ? .Accessor : .Proto, 0, slot_ptr(p, slot)} }
		p = shape_proto(vm, Shape_Id(p.shape))
	}
	return {.Proto, 0, &undefined_slot}
}

@(private = "file")
requicken :: #force_inline proc "contextless" (pc: [^]Ins, op: Op) { pc[-1] = pc[-1] &~ 0xff | Ins(op) }

cache_store :: #force_inline proc "contextless" (vm: ^VM, to: ^$T, entry: T) {
	at := uintptr(to) - uintptr(vm.interp.gets)
	vm.interp.cached |= 1 << (at >> CACHE_PAGE_SHIFT) | 1 << ((at + size_of(T) - 1) >> CACHE_PAGE_SHIFT)
	to^ = entry
}

mega_put :: proc "contextless" (vm: ^VM, table: [^]Mega_Entry, shape: u32, key: Key, where_: i64, epoch: u32) {
	tag := mega_tag(shape, key)
	cache_store(vm, mega_place(table, tag), Mega_Entry{tag = tag, where_ = where_, epoch = epoch})
}

mega_put_private :: proc "contextless" (vm: ^VM, table: [^]Mega_Entry, shape: u32, key: Key, where_: i64, epoch: u32) {
	tag := mega_tag(shape, key)
	cache_store(vm, mega_entry(table, tag), Mega_Entry{tag = tag, where_ = where_, epoch = epoch})
}

@(private = "file")
mega_place :: #force_inline proc "contextless" (table: [^]Mega_Entry, tag: u64) -> ^Mega_Entry {
	e := mega_entry(table, tag)
	return e.tag == 0 || tag <= e.tag ? e : mega_neighbor(table, tag)
}

@(private = "file")
cache_get :: proc "contextless" (vm: ^VM, pc: [^]Ins, v: Value, key: Key, loc: Location) {
	op := ins_op(pc[-1])
	epoch := cache_epoch(vm)
	ic := u64(pc[0])
	is_obj := is_object(v)
	if loc.found == .Own {
		shape := u64(as_cell(v).shape)
		word := Ins(shape | u64(u32(i32(loc.offset))) << 32)
		#partial switch op {
		case .GetProp, .GetLength:
			pc[0] = word
			requicken(pc, loc.offset > 0 ? .GetPropInline : .GetPropOOL)
			return
		case .GetPropInline, .GetPropOOL:
			pc[1] = word
			requicken(pc, .GetPropPoly)
			return
		}
	} else {
		tag := receiver_id(v)
		if !is_bool(v) && (op == .GetProp || op == .GetLength || ((op == .GetPropProto || op == .GetPropPrim) && u32(ic) == tag)) {
			pc[0] = Ins(u64(tag) | u64(epoch) << 32)
			pc[1] = Ins(uintptr(loc.slot))
			requicken(pc, is_obj ? .GetPropProto : .GetPropPrim)
			return
		}
	}
	requicken(pc, .GetPropMega)
	mega_fill_get(vm, v, key, loc)
}

@(private = "file")
mega_fill_get :: #force_inline proc "contextless" (vm: ^VM, v: Value, key: Key, loc: Location) {
	if loc.found == .Own {
		mega_put(vm, vm.interp.gets, as_cell(v).shape, key, i64(loc.offset), OWN_EPOCH)
	} else {
		mega_put(vm, vm.interp.gets, receiver_id(v), key, i64(uintptr(loc.slot)), cache_epoch(vm))
	}
}

@(private = "file")
accessor_word :: proc "contextless" (o: ^Object, loc: Location) -> Ins {
	if loc.offset != 0 { return Ins(u32(i32(loc.offset))) }
	return Ins(uintptr(loc.slot))
}

@(private = "file")
mega_put_getter :: proc "contextless" (vm: ^VM, shape: u32, key: Key, word: Ins) {
	tag := mega_tag(shape, key)
	cache_store(vm, mega_place(vm.interp.gets, tag), Mega_Entry{tag = tag, where_ = i64(word), getter = cache_epoch(vm)})
}

@(private = "file")
call_getter :: #force_inline proc "contextless" (vm: ^VM, slot: ^Value, receiver: Value) -> (Value, bool) {
	getter := (^Accessor)(uintptr(slot^)).get
	if !is_cell(getter) { return UNDEFINED, true }
	return call(vm, getter, receiver)
}

get_and_cache :: proc "contextless" (vm: ^VM, i: Ins, pc: [^]Ins, v: Value, key: Key) -> (Value, bool) {
	loc := locate(vm, v, key)
	switch loc.found {
	case .Own, .Proto:
		res := loc.slot^
		cache_get(vm, pc, v, key, loc)
		return res, true
	case .Accessor:
		op := ins_op(i)
		if is_object(v) {
			shape, word := as_cell(v).shape, accessor_word(as_object(v), loc)
			if op != .GetProp && op != .GetLength { mega_put_getter(vm, shape, key, word) }
			if op == .GetProp || op == .GetLength || op == .GetPropGetter {
				pc[0] = Ins(u64(shape) | u64(cache_epoch(vm)) << 32)
				pc[1] = word
				requicken(pc, .GetPropGetter)
			} else {
				requicken(pc, .GetPropMega)
			}
		}
		return call_getter(vm, loc.slot, v)
	case .Uncacheable:
		if key == vm.names.length && (is_string(v) || is_kind(v, .Array)) { requicken(pc, .GetPropMega) }
	}
	if is_nullish(v) { return throw_type(vm, "Cannot read properties of %s (reading '%s')", v == NULL ? "null" : "undefined", key) }
	return get(vm, v, key)
}

known_slot :: proc "contextless" (vm: ^VM, v: Value, key: Key) -> ^Value {
	if p := mega_find(vm, v, key); p != nil { return p }
	loc := locate(vm, v, key)
	if loc.found != .Own && loc.found != .Proto { return nil }
	mega_fill_get(vm, v, key, loc)
	return loc.slot
}

get_known :: proc "contextless" (vm: ^VM, v: Value, key: Key) -> (Value, bool) {
	if p := known_slot(vm, v, key); p != nil { return p^, true }
	return get(vm, v, key)
}

get_elem_generic :: proc "contextless" (vm: ^VM, base, x: Value) -> (res: Value, ok: bool) {
	if is_int(x) && as_int(x) >= 0 && is_object(base) { return get_index(vm, base, i64(as_int(x))) }
	if is_nullish(base) {
		if is_object(x) { return throw_type(vm, "Cannot read properties of %s", base == NULL ? "null" : "undefined") }
		return throw_type(vm, "Cannot read properties of %s (reading '%s')", base == NULL ? "null" : "undefined", key_for_message(vm, x))
	}
	key := to_key(vm, x) or_return
	if key_is_index(key) { return get(vm, base, key) }
	if Value(key) != x || !is_object(base) { if p := mega_find(vm, base, key); p != nil { return p^, true } }
	loc := locate(vm, base, key)
	switch loc.found {
	case .Own, .Proto:
		mega_fill_get(vm, base, key, loc)
		return loc.slot^, true
	case .Accessor:
		if is_object(base) { mega_put_getter(vm, as_cell(base).shape, key, accessor_word(as_object(base), loc)) }
		return call_getter(vm, loc.slot, base)
	case .Uncacheable:
	}
	return get(vm, base, key)
}

key_for_message :: proc "contextless" (vm: ^VM, x: Value) -> Key {
	key, _ := to_key(vm, x)
	return key
}

Store_Path :: enum u8 { Generic, Own, Add, Setter }

@(private = "file")
locate_store :: proc "contextless" (vm: ^VM, o: ^Object, key: Key, defines: bool) -> (path: Store_Path, slot: int, setter: Location, attrs: Prop_Attrs) {
	if !allows_named_lookup(vm, o, key) { return }
	s, own, found := shape_find(vm, Shape_Id(o.shape), key)
	if found {
		if .Accessor in own && !defines { return .Setter, s, {.Accessor, slot_offset(o, s), slot_ptr(o, s)}, own }
		if .Accessor in own || .Writable not_in own || (defines && own != ATTR_DEFAULT) { return }
		return .Own, s, {}, own
	}
	if o.flags & {.Non_Extensible, .Exotic} != {} { return }
	if !defines {
		for p := shape_proto(vm, Shape_Id(o.shape)); p != nil; p = shape_proto(vm, Shape_Id(p.shape)) {
			if !allows_named_lookup(vm, p, key) { return }
			mark_proto_cached(vm, p)
			at, inherited, hit := shape_find(vm, Shape_Id(p.shape), key)
			if hit {
				if .Accessor in inherited { return .Setter, at, {.Accessor, 0, slot_ptr(p, at)}, inherited }
				if .Writable not_in inherited { return }
				break
			}
		}
	}
	return .Add, 0, {}, ATTR_DEFAULT
}

store_named :: proc "contextless" (vm: ^VM, target: Value, key: Key, v: Value, strict, defines: bool, site: [^]Ins) -> bool {
	if is_object(target) {
		o := as_object(target)
		path, slot, setter, attrs := locate_store(vm, o, key, defines)
		switch path {
		case .Own:
			slot_ptr(o, slot)^ = v
			barrier(vm, o, v)
			offset := slot_offset(o, slot)
			if site != nil && set_site_is_fresh(site, o.shape) {
				site[0] = Ins(u64(o.shape) | u64(u32(i32(offset))) << 32)
				requicken(site, offset > 0 ? .SetPropInline : .SetPropOOL)
			} else {
				if site != nil { requicken(site, .SetPropPoly) }
				if attrs == ATTR_DEFAULT { mega_put(vm, vm.interp.sets, o.shape, key, i64(offset), OWN_EPOCH) }
			}
			return true
		case .Add:
			old := o.shape
			shared := !defines
			if defines && site != nil && !set_site_is_fresh(site, old) {
				inherited, _, _, _ := locate_store(vm, o, key, false)
				shared = inherited == .Add
			}
			put(vm, o, key, v)
			if site == nil && .Dictionary in obj_shape(vm, o).sflags { return true }
			next_shape, at, needs_storage := shape_add(vm, Shape_Id(old), key, ATTR_DEFAULT)
			if u32(next_shape) != o.shape || next_shape == 0 || needs_storage { return true }
			offset := slot_offset(o, at)
			if site == nil {
				mega_put(vm, vm.interp.sets, old, key, i64(u64(next_shape) << 32 | u64(u32(i32(offset)))), cache_epoch(vm))
			} else if set_site_is_fresh(site, old) {
				site[0] = Ins(u64(old) | u64(next_shape) << 32)
				site[1] = Ins(u64(u32(i32(offset))) | u64(cache_epoch(vm)) << 32)
				requicken(site, .SetPropAdd)
			} else {
				requicken(site, .SetPropPoly)
				if shared { mega_put(vm, vm.interp.sets, old, key, i64(u64(next_shape) << 32 | u64(u32(i32(offset)))), cache_epoch(vm)) }
			}
			return true
		case .Setter:
			if site == nil || .Exotic in o.flags { break }
			op := ins_op(site[-1])
			if op == .SetProp || op == .SetPropSetter {
				site[0] = Ins(u64(o.shape) | u64(cache_epoch(vm)) << 32)
				site[1] = accessor_word(o, setter)
				requicken(site, .SetPropSetter)
			}
		case .Generic:
		}
		if defines { return create_data(vm, o, key, v) }
	}
	if is_nullish(target) {
		throw_type(vm, "Cannot set properties of %s (setting '%s')", target == NULL ? "null" : "undefined", key)
		return false
	}
	return set(vm, target, key, v, strict)
}

@(private = "file")
set_site_is_fresh :: proc "contextless" (site: [^]Ins, shape: u32) -> bool {
	#partial switch ins_op(site[-1]) {
	case .SetProp, .DefField: return true
	case .SetPropAdd, .SetPropInline, .SetPropOOL: return u32(site[0]) == shape
	}
	return false
}

set_and_cache :: proc "contextless" (vm: ^VM, i: Ins, pc: [^]Ins, target: Value, key: Key, v: Value) -> bool {
	return store_named(vm, target, key, v, i & SET_STRICT != 0, i & SET_DEFINES != 0, pc)
}

set_elem_generic :: proc "contextless" (vm: ^VM, base, x, v: Value, strict: bool) -> (ok: bool) {
	if is_int(x) && as_int(x) >= 0 && is_object(base) {
		if strict { return set_index(vm, base, i64(as_int(x)), v) }
		return set(vm, base, key_from_index(u32(as_int(x))), v, false)
	}
	if is_nullish(base) {
		if is_object(x) {
			throw_type(vm, "Cannot set properties of %s", base == NULL ? "null" : "undefined")
		} else {
			throw_type(vm, "Cannot set properties of %s (setting '%s')", base == NULL ? "null" : "undefined", key_for_message(vm, x))
		}
		return false
	}
	key := to_key(vm, x) or_return
	if key_is_index(key) { return set(vm, base, key, v, strict) }
	if Value(key) != x && is_object(base) && mega_store(vm, as_object(base), key, v) { return true }
	return store_named(vm, base, key, v, strict, false, nil)
}

global_lexical :: proc "contextless" (vm: ^VM, key: Key) -> (box: ^Box, mutable: bool) {
	slot, attrs, found := shape_find(vm, Shape_Id(vm.interp.lexicals.shape), key)
	if !found { return nil, false }
	return (^Box)(uintptr(slot_ptr(vm.interp.lexicals, slot)^)), .Writable in attrs
}

global_lexical_declare :: proc "contextless" (vm: ^VM, key: Key, mutable: bool) {
	box := (^Box)(alloc(vm, size_of(Box), .Box))
	box.value = EMPTY
	put(vm, vm.interp.lexicals, key, from_cell(box), mutable ? ATTR_DEFAULT : {.Enumerable})
	if shadowed, _ := global_box(vm, key); shadowed != nil { global_box_detach(vm, key) }
}

GLOBAL_TYPEOF :: u8(4)
GLOBAL_PRESENT :: u8(8)
GLOBAL_STRICT :: u8(4)
GLOBAL_INITIALISE :: u8(8)

get_global :: proc "contextless" (vm: ^VM, i: Ins, pc: [^]Ins, key: Key) -> (Value, bool) {
	box, mutable := global_lexical(vm, key)
	if ins_x(i) & GLOBAL_PRESENT != 0 {
		if box != nil { return TRUE, true }
		present, ok := has_prop(vm, vm.global, key)
		return from_bool(present), ok
	}
	if box != nil {
		if box.value == EMPTY { return throw_reference(vm, "Cannot access '%s' before initialization", key) }
		if !mutable && !is_cell(box.value) {
			pc[0] = Ins(box.value)
			requicken(pc, .GetGlobalConst)
			return box.value, true
		}
	} else { box, _ = global_box(vm, key) }
	if box != nil {
		gc_tenure(vm, box)
		pc[0] = Ins(uintptr(box))
		requicken(pc, .GetGlobalBox)
		return box.value, true
	}
	present, ok := has_prop(vm, vm.global, key)
	if !ok { return EXC, false }
	if !present {
		if ins_x(i) & GLOBAL_TYPEOF != 0 { return UNDEFINED, true }
		return throw_reference(vm, "%s is not defined", key)
	}
	return get(vm, from_cell(vm.global), key)
}

set_global :: proc "contextless" (vm: ^VM, i: Ins, pc: [^]Ins, key: Key, v: Value) -> (ok: bool) {
	box, mutable := global_lexical(vm, key)
	if box != nil {
		if ins_x(i) & GLOBAL_INITIALISE == 0 {
			if box.value == EMPTY {
				throw_reference(vm, "Cannot access '%s' before initialization", key)
				return false
			}
			if !mutable {
				throw_type(vm, "Assignment to constant variable '%s'", key)
				return false
			}
		}
	} else {
		box, mutable = global_box(vm, key)
		if box == nil || !mutable {
			strict := ins_x(i) & GLOBAL_STRICT != 0
			if strict && !(has_prop(vm, vm.global, key) or_return) {
				throw_reference(vm, "%s is not defined", key)
				return false
			}
			return set(vm, from_cell(vm.global), key, v, strict)
		}
	}
	box.value = v
	barrier(vm, box, v)
	if mutable {
		gc_tenure(vm, box)
		pc[0] = Ins(uintptr(box))
		requicken(pc, .SetGlobalBox)
	}
	return true
}

code_drop_dead_caches :: proc "contextless" (vm: ^VM, code: ^Code) {
	code.closure_header = 0
	dead :: #force_inline proc "contextless" (vm: ^VM, id: u32) -> bool { return !shape_is_live(vm, Shape_Id(id)) || vm.proto_epoch >= EPOCH_RENEW }
	for at := 0; at < int(code.n_ins); {
		pc := code.ins[at + 1:]
		op := ins_op(pc[-1])
		at += 1 + op_words(op)
		ic := op_words(op) > 0 ? u64(pc[0]) : 0
		#partial switch op {
		case .NewObjectLit:
			template := (^Object_Template)(uintptr(code.k[ins_c(pc[-1])]))
			if dead(vm, u32(template.shape_id)) { template.shape_id, template.head = 0, 0 }
		case .GetPropInline, .GetPropOOL, .GetPropProto, .GetPropGetter: if dead(vm, u32(ic)) { requicken(pc, .GetProp) }
		case .GetPropPoly: if dead(vm, u32(ic)) || dead(vm, u32(pc[1])) { requicken(pc, .GetProp) }
		case .GetPropPrim: requicken(pc, .GetProp)
		case .GetPriv, .SetPriv, .InstanceOf: if dead(vm, u32(ic)) { pc[0], pc[1] = 0, 0 }
		case .SetPropInline, .SetPropOOL, .SetPropSetter: if dead(vm, u32(ic)) { drop_set(pc) }
		case .SetPropAdd: if dead(vm, u32(ic)) || dead(vm, u32(ic >> 32)) { drop_set(pc) }
		case .GetGlobalBox: if !cell_is_live(vm, rawptr(uintptr(ic))) { requicken(pc, .GetGlobal) }
		case .SetGlobalBox: if !cell_is_live(vm, rawptr(uintptr(ic))) { requicken(pc, .SetGlobal) }
		}
	}
	drop_set :: proc "contextless" (pc: [^]Ins) { requicken(pc, pc[-1] & SET_DEFINES != 0 ? .DefField : .SetProp) }
}

CACHE_PAGE_SHIFT :: 12
CACHE_BYTES :: int(offset_of(VM_Region, verdicts) - offset_of(VM_Region, gets)) + VERDICT_ENTRIES * size_of(Verdict_Entry)
#assert(CACHE_BYTES <= 64 << CACHE_PAGE_SHIFT)

@(private = "file")
span_clear :: proc "contextless" (from, to, page: uintptr) {
	at := (from + page - 1) &~ (page - 1)
	if at < to { pages_clear(at, uint(to - at)) }
}

caches_trim :: proc "contextless" (vm: ^VM) {
	if vm.interp.cached != 0 { return }
	region, page := vm_region(vm), page_size()
	from, to := uintptr(vm.interp.gets), (uintptr(vm.interp.gets) + uintptr(CACHE_BYTES)) &~ (page - 1)
	if vm.heap.mark_stack.n == 0 { from = uintptr(&region.marks) }
	when EMBED {
		if vm.embed.depth <= 1 && vm.base == nil {
			when STACK_STEPS {
				stack_trim(vm)
				span_clear(uintptr(vm.top), uintptr(raw_data(vm.stack)[len(vm.stack):]), page)
			} else { from = uintptr(vm.top) }
		}
	}
	span_clear(from, to, page)
}

interp_drop_caches :: proc "contextless" (vm: ^VM) {
	for vm.interp.cached != 0 {
		at := int(intrinsics.count_trailing_zeros(vm.interp.cached)) << CACHE_PAGE_SHIFT
		intrinsics.mem_zero(rawptr(uintptr(vm.interp.gets) + uintptr(at)), min(1 << CACHE_PAGE_SHIFT, CACHE_BYTES - at))
		vm.interp.cached &= vm.interp.cached - 1
	}
	vm.interp.empty_shapes = {}
	vm.interp.enum_cache = {}
	vm.interp.result_shapes = {}
	vm.interp.array_header = 0
	vm.builtins.sets.epoch = 0
	if vm.proto_epoch < EPOCH_RENEW { return }
	vm.proto_epoch = 1
	vm.interp.iter.epoch = 0
	vm.builtins.json_writer.array_epoch = 0
	vm.builtins.desc_epoch = 0
	vm.builtins.plain_epoch = 0
}
