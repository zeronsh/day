package day

enter_hidden :: proc(g: ^Gen, b: ^Binding) {
	if b == nil || !b.touched { return }
	b.reg = temp(g)
	if b.boxed || b.early { load_prim(g, b.reg, UNDEFINED) }
	if b.boxed { emit(g, .NewBox, b.reg, b.reg) }
}

set_hidden :: proc(g: ^Gen, b: ^Binding, src: int) {
	if b == nil || !b.touched { return }
	if b.boxed { emit(g, .SetBox, b.reg, src) } else { mov(g, b.reg, src) }
}

class_bindings :: proc(ci: ^Class_Info) -> []^Binding {
	out: [dynamic]^Binding
	append(&out, ci.brand, ci.static_brand, ci.init_b)
	for &m in ci.class.members {
		if b, ok := ci.computed[&m]; ok { append_one(&out, b) }
		if m.key.kind != .Private || m.kind == .Static_Block { continue }
		p := ci.env.privates[m.key.name]
		if m.kind == .Set && p.getter != nil { append_one(&out, p.setter); continue }
		append(&out, p.method, p.getter)
		if p.getter == nil { append_one(&out, p.setter) }
		if is_field(&m) { append_one(&out, p.key) }
	}
	return out[:]
}

class_name_text :: proc(name: string) -> string { return name[0] == '#' ? name : concat_strings("#", name) }

concat_strings :: proc(a, b: string, allocator := context.allocator) -> string {
	out := make([]u8, len(a) + len(b), allocator)
	copy(out, a)
	copy(out[len(a):], b)
	return string(out)
}

gen_class :: proc(g: ^Gen, c: ^Class, dst: int, name: string, name_reg := NO_REG) {
	ci := (^Class_Info)(g.r.notes[c])
	mark, top := g.next, g.local_top
	defer { g.next, g.local_top = mark, top }
	pair := alloc_regs(g, 2)
	ctor, proto := pair, pair + 1
	bindings := class_bindings(ci)
	for b in bindings { enter_hidden(g, b) }
	if b := ci.name_b; b != nil && b.touched {
		b.reg = temp(g)
		if ci.name_late || b.boxed {
			load_prim(g, b.reg, EMPTY)
			if b.boxed { emit(g, .NewBox, b.reg, b.reg) }
		}
	}
	for b in ([]^Binding{ci.brand, ci.static_brand}) { new_private_name(g, b, "brand") }
	for &m in c.members {
		if m.key.kind == .Private && is_field(&m) { new_private_name(g, ci.env.privates[m.key.name].key, class_name_text(m.key.name)) }
	}
	inner_mark := g.next
	heritage := temp(g)
	was_strict := g.strict
	g.strict = true
	if c.heritage != nil { expr_to(g, c.heritage, heritage) } else { load_prim(g, heritage, EMPTY) }
	label := c.name != "" ? c.name : name
	if name_reg != NO_REG { mov(g, ctor, name_reg) }
	ci.ctor.func.name = label
	index := gen_inner(g, ci.ctor, label)
	if index >= 65536 { fail(g, "Function has too many inner functions") }
	g.pos = c.pos
	emit(g, .NewClass, ctor, heritage, index, name_reg != NO_REG ? 1 : 0)
	g.inner[index].pos, g.inner[index].end = c.pos, c.end
	g.next = inner_mark
	if !ci.name_late { init_class_name(g, ci.name_b, ctor) }
	for &m in c.members {
		gen_member(g, ci, &m, m.is_static ? ctor : proto)
		g.next = inner_mark
	}
	if ci.name_late && ci.name_b != nil && ci.name_b.touched {
		if ci.name_b.boxed { emit(g, .SetBox, ci.name_b.reg, ctor) } else { mov(g, ci.name_b.reg, ctor) }
	}
	if ci.field_fn != nil {
		t := temp(g)
		emit_bc(g, .Closure, t, gen_inner(g, ci.field_fn, "<instance_members_initializer>"))
		emit(g, .SetHome, t, proto)
		set_hidden(g, ci.init_b, t)
		g.next = inner_mark
	}
	if ci.static_fn != nil {
		f := alloc_regs(g, FRAME_SLOTS)
		emit_bc(g, .Closure, f, gen_inner(g, ci.static_fn, "<static_initializer>"))
		emit(g, .SetHome, f, ctor)
		mov(g, f + THIS_SLOT, ctor)
		emit(g, .CallThis, f, f, 0)
	}
	g.strict = was_strict
	mov(g, dst, ctor)
}

init_class_name :: proc(g: ^Gen, b: ^Binding, ctor: int) {
	if b == nil || !b.touched { return }
	if b.boxed { emit(g, .SetBox, b.reg, ctor) } else { mov(g, b.reg, ctor) }
}

new_private_name :: proc(g: ^Gen, b: ^Binding, name: string) {
	if b == nil || !b.touched { return }
	t := b.boxed ? temp(g) : b.reg
	emit_bc(g, .NewPrivName, t, name_k(g, name))
	if b.boxed { emit(g, .SetBox, b.reg, t) }
}

gen_member :: proc(g: ^Gen, ci: ^Class_Info, m: ^Property, home: int) {
	g.pos = m.pos
	#partial switch m.kind {
	case .Field, .Accessor_Field:
		if b, ok := ci.computed[m]; ok {
			t := temp(g)
			expr_to(g, m.key.expr, t)
			emit(g, .ToKey, t, t)
			set_hidden(g, b, t)
		}
	case .Method, .Get, .Set:
		func := as(m.value, E_Func).fn
		if m.key.kind == .Private {
			p := ci.env.privates[m.key.name]
			b := m.kind == .Get ? p.getter : m.kind == .Set ? p.setter : p.method
			t := temp(g)
			prefix := m.kind == .Get ? "get " : m.kind == .Set ? "set " : ""
			gen_closure(g, func, concat_strings(prefix, class_name_text(m.key.name)), t)
			emit(g, .SetHome, t, home)
			set_hidden(g, b, t)
			return
		}
		key, name, static := gen_key(g, &m.key)
		f := temp(g)
		gen_closure(g, func, static ? name : "", f)
		emit(g, .DefMethod, home, key, f, m.kind == .Get ? 2 : m.kind == .Set ? 4 : 0)
	}
}

DEFINE_FIELD :: 6

gen_brand :: proc(g: ^Gen, brand: ^Binding, this: int) {
	if brand == nil { return }
	mark := g.next
	key, v := temp(g), temp(g)
	load_binding(g, brand, false, key)
	load_prim(g, v, UNDEFINED)
	emit(g, .DefPriv, this, key, v, 0)
	g.next = mark
}

gen_field :: proc(g: ^Gen, ci: ^Class_Info, m: ^Property, this: int) {
	mark := g.next
	defer g.next = mark
	g.pos = m.pos
	value :: proc(g: ^Gen, m: ^Property, name: string, key: int, static: bool) -> int {
		if m.value == nil { t := temp(g); load_prim(g, t, UNDEFINED); return t }
		if !is_anonymous_fn(m.value) { return expr_any(g, m.value) }
		t := temp(g)
		gen_named_by_key(g, m.value, key, name, static, t)
		return t
	}
	if m.key.kind == .Private {
		p := ci.env.privates[m.key.name]
		v := value(g, m, class_name_text(m.key.name), NO_REG, true)
		key := private_key(g, p)
		g.pos = m.pos
		emit(g, .DefPriv, this, key, v, DEFINE_FIELD)
		return
	}
	if b, ok := ci.computed[m]; ok {
		key := temp(g)
		load_binding(g, b, false, key)
		v := value(g, m, "", key, false)
		g.pos = m.pos
		emit(g, .DefElem, this, key, v)
		return
	}
	name, _ := static_key(g, &m.key)
	v := value(g, m, name, NO_REG, true)
	g.pos = m.pos
	k := name_k(g, name)
	if !key_is_index(key_of(g, name)) && k < 65536 { emit(g, .DefField, this, v, k); return }
	key := temp(g)
	load_string(g, key, name)
	emit(g, .DefElem, this, key, v)
}

initializer_this :: proc(g: ^Gen) -> int {
	b := this_binding(g.r, g.fn)
	if r := binding_reg(g, b, false); r != NO_REG { return r }
	t := temp(g)
	load_binding(g, b, false, t)
	return t
}

gen_field_inits :: proc(g: ^Gen, ci: ^Class_Info) {
	mark, was := g.next, g.fn.in_field_init
	g.fn.in_field_init = true
	this := initializer_this(g)
	gen_brand(g, ci.brand, this)
	for &m in ci.class.members { if !m.is_static && is_field(&m) { gen_field(g, ci, &m, this) } }
	g.fn.in_field_init = was
	g.next = mark
}

gen_static_inits :: proc(g: ^Gen, ci: ^Class_Info) {
	g.fn.in_field_init = true
	gen_brand(g, ci.static_brand, 0)
	for &m in ci.class.members {
		if m.kind == .Static_Block {
			body := as(m.value, E_Func).fn
			env := (^Env)(body.body_scope.user)
			mark, top := g.next, g.local_top
			enter_scope(g, env)
			gen_list(g, env, body.body)
			g.next, g.local_top = mark, top
		} else if m.is_static && is_field(&m) { gen_field(g, ci, &m, 0) }
	}
}
