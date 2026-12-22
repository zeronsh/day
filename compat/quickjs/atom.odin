package quickjs

import day "../../src"

ATOM_NULL :: JSAtom(0)
ATOM_INDEX :: JSAtom(1 << 31)
ATOMS_MAX :: 512

foreign import helpers "system:c"
foreign helpers {
	day_quickjs_atom :: proc "c" (index: i32) -> cstring ---
	day_quickjs_unback :: proc "c" (from: rawptr, size: uint) ---
}

atoms_fill :: proc(rt: ^Runtime) {
	vm := rt.vm
	brands := 0
	for i in 1 ..< ATOMS_MAX {
		name := day_quickjs_atom(i32(i))
		if name == nil { break }
		text := string(name)
		key: Key
		if text == "<brand>" { brands += 1 }
		if text == "<brand>" && brands == 2 {
			key = Key(uintptr(day.new_symbol(vm, day.from_cell(day.str_from_utf8(vm, text)))))
		} else if len(text) > 7 && text[:7] == "Symbol." {
			v, _ := day.get(vm, day.get(vm, day.from_cell(vm.global), vm.names.Symbol) or_else day.UNDEFINED, day.atom(vm, text[7:]))
			key = day.is_symbol(v) ? Key(v) : Key(uintptr(day.new_symbol(vm, day.from_cell(day.str_from_utf8(vm, text)))))
		} else { key = day.atom(vm, text) }
		rt.atoms[i] = key
		if day.key_is_index(key) || key in rt.atoms_known { continue }
		rt.atoms_known[key] = JSAtom(i)
		rt.counts[granule_of(rt, uintptr(key))] = COUNT_FIXED
	}
}

atom_own :: proc "contextless" (rt: ^Runtime, key: Key) -> JSAtom {
	if day.key_is_index(key) {
		i := day.key_index(key)
		if i < ATOM_INDEX { return i | ATOM_INDEX }
		g := granule_of(rt, uintptr(day.index_to_str(rt.vm, i)))
		retain_granule(rt, g)
		return g
	}
	g := granule_of(rt, uintptr(key))
	if rt.counts[g] == COUNT_FIXED {
		context = rt.vm.ctx
		return rt.atoms_known[key]
	}
	retain_granule(rt, g)
	return g
}

atom_key :: proc "contextless" (rt: ^Runtime, a: JSAtom) -> Key {
	if a & ATOM_INDEX != 0 { return day.key_from_index(a &~ ATOM_INDEX) }
	if a < ATOMS_MAX { return rt.atoms[a] }
	c := cell_at(rt, a)
	return c.kind == .String ? day.key_from_str(rt.vm, (^day.String)(c)) : Key(uintptr(c))
}

atom_value :: proc "contextless" (rt: ^Runtime, a: JSAtom) -> Value { return a == ATOM_NULL ? day.UNDEFINED : day.key_to_value(rt.vm, atom_key(rt, a)) }

is_heap_atom :: #force_inline proc "contextless" (a: JSAtom) -> bool { return a >= ATOMS_MAX && a & ATOM_INDEX == 0 }

@(export, link_name = "JS_NewAtomLen")
new_atom_len :: proc "c" (ctx: ^Context, text: [^]u8, n: uint) -> JSAtom {
	enter(ctx.rt); defer leave(ctx.rt)
	return atom_own(ctx.rt, day.atom(ctx.vm, string(text[:n])))
}

@(export, link_name = "JS_NewAtom")
new_atom :: proc "c" (ctx: ^Context, text: cstring) -> JSAtom { return new_atom_len(ctx, ([^]u8)(text), uint(len(text))) }

@(export, link_name = "JS_NewAtomUInt32")
new_atom_uint32 :: proc "c" (ctx: ^Context, n: u32) -> JSAtom {
	enter(ctx.rt); defer leave(ctx.rt)
	return atom_own(ctx.rt, day.key_from_i64(ctx.vm, i64(n)))
}

@(export, link_name = "JS_DupAtomRT")
dup_atom_rt :: proc "c" (rt: ^Runtime, a: JSAtom) -> JSAtom {
	if is_heap_atom(a) { retain_granule(rt, a) }
	return a
}
@(export, link_name = "JS_DupAtom") dup_atom :: proc "c" (ctx: ^Context, a: JSAtom) -> JSAtom { return dup_atom_rt(ctx.rt, a) }
@(export, link_name = "JS_FreeAtomRT") free_atom_rt :: proc "c" (rt: ^Runtime, a: JSAtom) { if is_heap_atom(a) { release_granule(rt, a) } }
@(export, link_name = "JS_FreeAtom") free_atom :: proc "c" (ctx: ^Context, a: JSAtom) { free_atom_rt(ctx.rt, a) }

@(export, link_name = "JS_AtomToValue")
atom_to_value :: proc "c" (ctx: ^Context, a: JSAtom) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	return own(ctx, atom_value(ctx.rt, a))
}

atom_text :: proc "contextless" (ctx: ^Context, a: JSAtom) -> ^day.String {
	v := atom_value(ctx.rt, a)
	if day.is_symbol(v) { v = (^day.Symbol)(day.as_cell(v)).desc }
	return day.is_string(v) ? day.as_string(v) : day.str_empty(ctx.vm)
}

@(export, link_name = "JS_AtomToString")
atom_to_string :: proc "c" (ctx: ^Context, a: JSAtom) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	return own(ctx, day.from_cell(atom_text(ctx, a)))
}

@(export, link_name = "JS_AtomToCStringLen")
atom_to_cstring :: proc "c" (ctx: ^Context, size: ^uint, a: JSAtom) -> cstring {
	enter(ctx.rt); defer leave(ctx.rt)
	return text_new(ctx, atom_text(ctx, a), size)
}

@(export, link_name = "JS_ValueToAtom")
value_to_atom :: proc "c" (ctx: ^Context, v: JSValue) -> JSAtom {
	enter(ctx.rt); defer leave(ctx.rt)
	key, ok := day.to_key(ctx.vm, from_js(ctx.vm, v))
	return ok ? atom_own(ctx.rt, key) : ATOM_NULL
}

@(export, link_name = "JS_ToPropertyKey")
to_property_key :: proc "c" (ctx: ^Context, v: JSValue) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	key, ok := day.to_key(ctx.vm, from_js(ctx.vm, v))
	return ok ? own(ctx, day.key_to_value(ctx.vm, key)) : JS_EXCEPTION
}
