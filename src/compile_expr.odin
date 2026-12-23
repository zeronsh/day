package day

undefined_ident :: proc(e: Expr) -> bool {
	#partial switch tag(e) {
	case .E_Ident: x := (^E_Ident)(e); return x.ref == 0 && ident_name(x) == "undefined"
	case .E_Unary: x := (^E_Unary)(e); if x.op == .Void { _, ok := const_number(x.x); return ok }
	case .E_Lit: x := (^E_Lit)(e); return x.kind == .Undefined
	case .E_Paren: x := (^E_Paren)(e); return undefined_ident(x.x)
	}
	return false
}

const_value :: proc(g: ^Gen, e: Expr) -> (v: Value, ok: bool) {
	if undefined_ident(e) { return UNDEFINED, true }
	#partial switch tag(e) {
	case .E_Ident:
		x := (^E_Ident)(e)
		literal := known_literal(x)
		if literal == nil { return EMPTY, false }
		return const_value(g, literal)
	case .E_Num: x := (^E_Num)(e); return from_f64(x.value), true
	case .E_Str: x := (^E_Str)(e); return string_value(g, x.value), true
	case .E_Paren: x := (^E_Paren)(e); return const_value(g, x.x)
	case .E_Lit:
		x := (^E_Lit)(e)
		#partial switch x.kind {
		case .Null: return NULL, true
		case .True: return TRUE, true
		case .False: return FALSE, true
		}
		return EMPTY, false
	case .E_Template:
		x := (^E_Template)(e)
		if x.tag == nil && len(x.exprs) == 0 { return string_value(g, x.cooked[0].? or_else ""), true }
		return EMPTY, false
	}
	n := const_number(e) or_return
	return from_f64(n), true
}

const_imm :: proc(e: Expr) -> (i: int, ok: bool) {
	n := const_number(e) or_return
	i = n >= -32768 && n <= 32767 ? int(n) : 0
	return i, f64(i) == n && !(i == 0 && transmute(u64)n != 0)
}

const_k :: proc(g: ^Gen, e: Expr) -> (i: int, ok: bool) {
	n := const_number(e) or_return
	i = konst(g, from_f64(n))
	return i, i < 65536
}

FEW_USES :: 16

uses_from :: proc(b: ^Binding, from: Pos) -> []Pos {
	uses := list_of(b.uses)
	if len(uses) <= FEW_USES { return uses }
	if !b.sorted {
		b.sorted = true
		for i in 1 ..< len(uses) {
			use, j := uses[i], i
			for ; j > 0 && uses[j - 1] &~ USE_WRITES > use &~ USE_WRITES; j -= 1 { uses[j] = uses[j - 1] }
			uses[j] = use
		}
	}
	lo, hi := 0, len(uses)
	for lo < hi {
		mid := (lo + hi) / 2
		if uses[mid] &~ USE_WRITES < from { lo = mid + 1 } else { hi = mid }
	}
	return uses[lo:]
}

used_in :: proc(b: ^Binding, from, to: Pos, writes: bool) -> bool {
	for p in uses_from(b, from) {
		at := p &~ USE_WRITES
		if at >= from && at < to && (!writes || p != at) { return true }
		if at >= to && b.sorted { return false }
	}
	return false
}

written_in :: proc(b: ^Binding, from, to: Pos) -> bool { return b.reassigned && used_in(b, from, to, true) }
mentioned_in :: proc(b: ^Binding, from, to: Pos) -> bool { return used_in(b, from, to, false) }

span :: proc(e: Expr) -> (Pos, Pos) {
	return e.pos, node_end(e)
}

arguments_count :: proc(g: ^Gen, e: Expr) -> int {
	x, ok := as(e, E_Member)
	if !ok || !g.fn.args_counted || !is_arguments(x.obj) || member_name(x) != "length" { return NO_REG }
	return (^E_Ident)(x.obj).ref == ref_to(g.fn.args_b) ? g.fn.args_b.reg : NO_REG
}

ident_reg :: proc(g: ^Gen, e: Expr) -> int {
	if g.fn.args_counted { if r := arguments_count(g, e); r != NO_REG { return r } }
	#partial switch tag(e) {
	case .E_Ident: x := (^E_Ident)(e); if x.ref != 0 && !ref_dynamic(x.ref) { g.pos = x.pos; return binding_reg(g, ref_binding(x.ref), ref_tdz(x.ref)) }
	case .E_Paren: x := (^E_Paren)(e); return ident_reg(g, x.x)
	case .E_Lit: x := (^E_Lit)(e); if x.kind == .This { return binding_reg(g, this_binding(g.r, g.fn), x.tdz) }
	}
	return NO_REG
}

ident_binding :: proc(e: Expr) -> ^Binding {
	#partial switch tag(e) {
	case .E_Ident: x := (^E_Ident)(e); return x.ref == 0 ? nil : ref_binding(x.ref)
	case .E_Paren: x := (^E_Paren)(e); return ident_binding(x.x)
	}
	return nil
}

expr_any :: proc(g: ^Gen, e: Expr) -> int {
	if r := ident_reg(g, e); r != NO_REG { return r }
	t := temp(g)
	expr_to(g, e, t)
	return t
}

expr_into :: proc(g: ^Gen, e: Expr, dst: int) -> int {
	if r := ident_reg(g, e); r != NO_REG { return r }
	t := scratch(g, dst)
	expr_to(g, e, t)
	return t
}

expr_stable :: proc(g: ^Gen, e: Expr, dst: int, later: ..Expr) -> int {
	if b := ident_binding(e); b != nil {
		for l in later {
			if l == nil { continue }
			from, to := span(l)
			if written_in(b, from, to) {
				t := scratch(g, dst)
				expr_to(g, e, t)
				return t
			}
		}
	}
	return expr_into(g, e, dst)
}

expr_tested :: proc(g: ^Gen, e: Expr) -> int {
	g.tested = rawptr(strip_parens(e))
	return expr_last(g, e)
}

expr_last :: proc(g: ^Gen, e: Expr, dst := NO_REG) -> int {
	s := strip_parens(e)
	target: Expr
	#partial switch tag(s) {
	case .E_Update: if x := (^E_Update)(s); x.prefix { target = x.x }
	case .E_Assign: if x := (^E_Assign)(s); x.kind != .Logical { target, _ = pattern_expr(x.target) }
	}
	if target != nil {
		if b, _, ok := simple_local(g, target); ok {
			expr_void(g, s)
			return b.reg
		}
	}
	return dst == NO_REG ? expr_any(g, e) : expr_into(g, e, dst)
}

expr_void :: proc(g: ^Gen, e: Expr) {
	if !within_stack(g) { return }
	mark := g.next
	defer g.next = mark
	#partial switch tag(e) {
	case .E_Num, .E_Str, .E_BigInt, .E_Lit, .E_Func:
		if l, ok := as(e, E_Lit); ok && l.tdz { expr_any(g, e) }
		return
	case .E_Paren: x := (^E_Paren)(e); expr_void(g, x.x); return
	case .E_Update: x := (^E_Update)(e); gen_update(g, x, NO_REG); return
	case .E_Assign: x := (^E_Assign)(e); gen_assign(g, x, NO_REG); return
	case .E_Seq: x := (^E_Seq)(e); for s in x.exprs { expr_void(g, s) }; return
	case .E_Logical:
		x := (^E_Logical)(e)
		done := new_label(g)
		if x.op == .Nullish {
			r := expr_any(g, x.l)
			jump_a(g, .JNotNullish, r, done)
		} else { cond_jump(g, x.l, x.op == .Or, done) }
		expr_void(g, x.r)
		bind(g, done)
		return
	case .E_Cond:
		x := (^E_Cond)(e)
		other, done := new_label(g), new_label(g)
		cond_jump(g, x.test, false, other)
		expr_void(g, x.then)
		jump(g, done)
		bind(g, other)
		expr_void(g, x.else_)
		bind(g, done)
		return
	case .E_Unary:
		x := (^E_Unary)(e)
		if x.op == .Not || x.op == .Void { expr_void(g, x.x); return }
	}
	if ident_reg(g, e) != NO_REG { return }
	g.tested = rawptr(e)
	expr_to(g, e, temp(g))
}

is_anonymous_fn :: proc(e: Expr) -> bool {
	#partial switch tag(e) {
	case .E_Paren: x := (^E_Paren)(e); return is_anonymous_fn(x.x)
	case .E_Func: x := (^E_Func)(e); return x.fn.name == ""
	case .E_Class:
		x := (^E_Class)(e)
		if x.class.name != "" { return false }
		return true
	}
	return false
}

expr_named :: proc(g: ^Gen, e: Expr, name: string, dst: int) {
	#partial switch tag(e) {
	case .E_Paren: x := (^E_Paren)(e); if is_anonymous_fn(x.x) { expr_named(g, x.x, name, dst); return }
	case .E_Func: x := (^E_Func)(e); g.pos = x.pos; gen_closure(g, x.fn, name, dst); return
	case .E_Class: x := (^E_Class)(e); if x.class.name == "" { gen_class(g, x.class, dst, name); return }
	}
	expr_to(g, e, dst)
}

expr_to :: proc(g: ^Gen, e: Expr, dst: int) {
	if !within_stack(g) { return }
	mark := g.next
	defer g.next = mark
	from, _ := span(e)
	g.pos = from
	if v, ok := const_value(g, e); ok { load_const(g, dst, v); return }
	#partial switch tag(e) {
	case .E_Ident: x := (^E_Ident)(e); load_ref(g, x, dst, false)
	case .E_Num, .E_Str:
	case .E_BigInt:
		x := (^E_BigInt)(e)
		b, ok := big_parse(g.vm, x.digits)
		if !ok { fail(g, "Invalid BigInt literal"); return }
		append_one(&g.k, root(g, from_cell(b)))
		emit_bc(g, .LoadK, dst, len(g.k) - 1)
	case .E_Regex:
		x := (^E_Regex)(e)
		flags, _ := re_parse_flags(x.flags)
		append_one(&g.k, root(g, from_cell(regexp_literal(g.vm, str_from_utf8(g.vm, x.pattern), flags))))
		emit_bc(g, .NewRegExp, dst, len(g.k) - 1)
	case .E_Template: x := (^E_Template)(e); gen_template(g, x, dst)
	case .E_Lit: x := (^E_Lit)(e); load_binding(g, this_binding(g.r, g.fn), x.tdz, dst)
	case .E_Array: x := (^E_Array)(e); gen_array(g, x, dst)
	case .E_Object: x := (^E_Object)(e); gen_object(g, x, dst)
	case .E_Func: x := (^E_Func)(e); gen_closure(g, x.fn, "", dst)
	case .E_Class: x := (^E_Class)(e); gen_class(g, x.class, dst, "")
	case .E_Unary: x := (^E_Unary)(e); gen_unary(g, x, dst)
	case .E_Update: x := (^E_Update)(e); gen_update(g, x, dst)
	case .E_Binary: x := (^E_Binary)(e); gen_binary(g, x, dst)
	case .E_Logical: x := (^E_Logical)(e); gen_logical(g, x, dst)
	case .E_Assign: x := (^E_Assign)(e); gen_assign(g, x, dst)
	case .E_Cond:
		x := (^E_Cond)(e)
		if t := const_truth(g, x.test); t != .Unknown {
			expr_void(g, x.test)
			expr_to(g, t == .True ? x.then : x.else_, dst)
			return
		}
		if same_binding(x.test, x.then) {
			either := E_Logical{node = x.node, op = .Or, l = x.then, r = x.else_}
			gen_logical(g, &either, dst)
			return
		}
		other, done := new_label(g), new_label(g)
		cond_jump(g, x.test, false, other)
		expr_to(g, x.then, dst)
		jump(g, done)
		bind(g, other)
		expr_to(g, x.else_, dst)
		bind(g, done)
	case .E_Call: x := (^E_Call)(e); gen_call(g, x, dst)
	case .E_New: x := (^E_New)(e); gen_new(g, x, dst)
	case .E_Member, .E_Index, .E_Priv: gen_get(g, e, dst)
	case .E_PrivIn:
		x := (^E_PrivIn)(e)
		o := expr_into(g, x.obj, dst)
		key := temp(g)
		load_binding(g, x.ref.key, false, key)
		g.pos = x.pos
		emit(g, .InPriv, dst, key, o)
	case .E_Chain: x := (^E_Chain)(e); gen_chain(g, x, dst)
	case .E_Seq:
		x := (^E_Seq)(e)
		for s, i in x.exprs { if i == len(x.exprs) - 1 { expr_to(g, s, dst) } else { expr_void(g, s) } }
	case .E_Spread: x := (^E_Spread)(e); expr_to(g, x.x, dst)
	case .E_Yield: x := (^E_Yield)(e); gen_yield(g, x, dst)
	case .E_Await:
		x := (^E_Await)(e)
		v := expr_into(g, x.x, dst)
		g.pos = x.pos
		emit(g, .Await, dst, v)
	case .E_Meta:
		x := (^E_Meta)(e)
		if x.kind == .Import_Meta { emit(g, .ImportMeta, dst); return }
		if g.fn.in_field_init { load_prim(g, dst, UNDEFINED); return }
		load_binding(g, pseudo_binding(g.r, g.fn, .New_Target), false, dst)
	case .E_Import:
		x := (^E_Import)(e)
		spec, options := temp(g), temp(g)
		expr_to(g, x.spec, spec)
		if x.options != nil { expr_to(g, x.options, options) } else { load_prim(g, options, UNDEFINED) }
		g.pos = x.pos
		emit(g, .ImportCall, dst, spec, options)
	case .E_Super: fail(g, "'super' keyword unexpected here")
	case .E_Paren: x := (^E_Paren)(e); expr_to(g, x.x, dst)
	}
}

load_ref :: proc(g: ^Gen, x: ^E_Ident, dst: int, in_typeof: bool) {
	ref := x.ref
	if ref == 0 { emit_bc(g, .GetGlobal, dst, name_k(g, ident_name(x)), in_typeof ? int(GLOBAL_TYPEOF) : 0); return }
	done := new_label(g)
	for o in ref_scopes(ref) {
		mark := g.next
		next := new_label(g)
		obj := scope_object(g, o)
		k := short_name_k(g, ident_name(x))
		jump_ab(g, .JNoDyn, obj, k, next, o.kind == .Eval_Vars ? 1 : 0)
		emit(g, .GetDyn, dst, obj, k, g.strict ? 1 : 0)
		jump(g, done)
		bind(g, next)
		g.next = mark
	}
	if ref_binding(ref) == nil || ref_binding(ref).global { emit_bc(g, .GetGlobal, dst, name_k(g, ident_name(x)), in_typeof ? int(GLOBAL_TYPEOF) : 0) } else { load_binding(g, ref_binding(ref), ref_tdz(ref), dst) }
	bind(g, done)
}

scope_object :: proc(g: ^Gen, o: ^Binding) -> int {
	if r := binding_reg(g, o, false); r != NO_REG { return r }
	t := temp(g)
	load_binding(g, o, false, t)
	return t
}

resolve_dyn :: proc(g: ^Gen, x: ^E_Ident) -> int {
	if x.ref == 0 || !ref_dynamic(x.ref) { return NO_REG }
	found := temp(g)
	done := new_label(g)
	for o in ref_scopes(x.ref) {
		next := new_label(g)
		load_binding(g, o, false, found)
		jump_ab(g, .JNoDyn, found, short_name_k(g, ident_name(x)), next, o.kind == .Eval_Vars ? 1 : 0)
		jump(g, done)
		bind(g, next)
	}
	load_prim(g, found, UNDEFINED)
	bind(g, done)
	return found
}

store_ident :: proc(g: ^Gen, x: ^E_Ident, dyn, src: int) {
	b := x.ref == 0 ? nil : ref_binding(x.ref)
	tdz := x.ref != 0 && ref_tdz(x.ref)
	if dyn == NO_REG { store_binding(g, b, tdz, src, ident_name(x)); return }
	static, done := new_label(g), new_label(g)
	jump_is(g, true, dyn, UNDEFINED, static)
	emit(g, .SetDyn, dyn, src, short_name_k(g, ident_name(x)), g.strict ? 1 : 0)
	jump(g, done)
	bind(g, static)
	store_binding(g, b, tdz, src, ident_name(x))
	bind(g, done)
}

store_target :: proc(g: ^Gen, target: Expr, src: int) {
	mark := g.next
	defer g.next = mark
	t := strip_parens(target)
	if id, ok := as(t, E_Ident); ok { store_ident(g, id, resolve_dyn(g, id), src); return }
	place := gen_place(g, t, nil)
	place_set(g, &place, src)
}

Place_Kind :: enum u8 { Ident, Named, Element, Element_Imm, Super, Private, Invalid }
Place :: struct { kind: Place_Kind, obj, key: int, name: string, ident: ^E_Ident, priv: ^Private_Name, dyn: int, converts_key, fixed_base: bool, pos: Pos }

index_name :: proc(g: ^Gen, e: Expr) -> (name: string, ok: bool) {
	s := as(strip_parens(e), E_Str) or_return
	return s.value, !key_is_index(key_of(g, s.value))
}

index_imm :: proc(e: Expr) -> (i: int, ok: bool) {
	n := const_number(e) or_return
	if n < 0 || n > 65535 || transmute(u64)n == 1 << 63 { return 0, false }
	return int(n), f64(int(n)) == n
}

gen_place :: proc(g: ^Gen, e: Expr, value: Expr) -> (p: Place) {
	p.dyn, p.obj, p.key = NO_REG, NO_REG, NO_REG
	#partial switch tag(e) {
	case .E_Ident:
		x := (^E_Ident)(e)
		p.kind, p.ident, p.name, p.pos = .Ident, x, ident_name(x), x.pos
		p.dyn = resolve_dyn(g, x)
	case .E_Member:
		x := (^E_Member)(e)
		p.pos, p.name = x.name_pos, member_name(x)
		if s, is_super := as(x.obj, E_Super); is_super {
			p.kind, p.obj, p.key = .Super, super_receiver(g, s), temp(g)
			load_string(g, p.key, member_name(x))
			if value == nil || !runs_nothing(value) { fix_super_base(g, &p) }
			return
		}
		p.kind, p.obj = .Named, expr_stable(g, x.obj, NO_REG, value)
	case .E_Index:
		x := (^E_Index)(e)
		p.pos = x.pos
		if s, is_super := as(x.obj, E_Super); is_super {
			p.kind, p.obj = .Super, super_receiver(g, s)
			p.key = expr_stable(g, x.index, NO_REG, value)
			if value == nil || !runs_nothing(value) { fix_super_base(g, &p) }
			return
		}
		p.obj = expr_stable(g, x.obj, NO_REG, x.index, value)
		if name, ok := index_name(g, x.index); ok { p.kind, p.name = .Named, name; return }
		if i, ok := index_imm(x.index); ok { p.kind, p.key = .Element_Imm, i; return }
		p.kind, p.key = .Element, expr_stable(g, x.index, NO_REG, value)
	case .E_Priv:
		x := (^E_Priv)(e)
		p.pos, p.kind, p.priv = x.pos, .Private, x.ref
		p.obj = expr_stable(g, x.obj, NO_REG, value)
	case:
		p.kind = .Invalid
		p.pos, _ = span(e)
		expr_void(g, e)
		throw_error(g, .Reference, "Invalid left-hand side in assignment")
	}
	return
}

super_receiver :: proc(g: ^Gen, s: ^E_Super) -> int {
	b := this_binding(g.r, g.fn)
	if r := binding_reg(g, b, s.tdz); r != NO_REG { return r }
	t := temp(g)
	load_binding(g, b, s.tdz, t)
	return t
}

get_named :: proc(g: ^Gen, dst, obj: int, name: string) {
	k := name_k(g, name)
	if k >= 65536 || key_is_index(key_of(g, name)) {
		mark := g.next
		t := temp(g)
		load_string(g, t, name)
		emit(g, .GetElem, dst, obj, t)
		g.next = mark
		return
	}
	emit(g, name == "length" ? .GetLength : .GetProp, dst, obj, k)
}

set_named :: proc(g: ^Gen, obj: int, name: string, src: int) {
	k := name_k(g, name)
	if k >= 65536 || key_is_index(key_of(g, name)) {
		mark := g.next
		t := temp(g)
		load_string(g, t, name)
		emit(g, .SetElem, obj, t, src, g.strict ? 1 : 0)
		g.next = mark
		return
	}
	emit(g, .SetProp, obj, src, k, g.strict ? 1 : 0)
}

settle_key :: proc(g: ^Gen, p: ^Place) {
	p.converts_key = p.kind == .Element
	if p.kind == .Super { fix_super_base(g, p) }
}

fix_super_base :: proc(g: ^Gen, p: ^Place) {
	if p.fixed_base { return }
	p.fixed_base = true
	if !is_temp(g, p.key) || p.key != g.next - 1 {
		key := temp(g)
		mov(g, key, p.key)
		p.key = key
	}
	emit(g, .GetSuper, temp(g), 0, 0, SUPER_TAKE_BASE)
}

runs_nothing :: proc(e: Expr) -> bool {
	if id, ok := as(strip_parens(e), E_Ident); ok { return id.ref != 0 && !ref_dynamic(id.ref) && !ref_binding(id.ref).global }
	return is_inert(e)
}

read_modify_reg :: proc(g: ^Gen, p: ^Place, dst: int) -> int {
	if p.converts_key { return alloc_regs(g, 2) }
	return dst != NO_REG ? scratch(g, dst) : temp(g)
}

place_get :: proc(g: ^Gen, p: ^Place, dst: int) {
	g.pos = p.pos
	switch p.kind {
	case .Ident:
		if p.dyn == NO_REG { load_ref(g, p.ident, dst, false); return }
		static, done := new_label(g), new_label(g)
		jump_is(g, true, p.dyn, UNDEFINED, static)
		emit(g, .GetDyn, dst, p.dyn, short_name_k(g, p.name), g.strict ? 1 : 0)
		jump(g, done)
		bind(g, static)
		b := ref_binding(p.ident.ref)
		if b == nil || b.global { emit_bc(g, .GetGlobal, dst, name_k(g, p.name)) } else { load_binding(g, b, ref_tdz(p.ident.ref), dst) }
		bind(g, done)
	case .Named: get_named(g, dst, p.obj, p.name)
	case .Element: emit(g, .GetElem, dst, p.obj, p.key, p.converts_key ? ELEM_KEEPS_KEY : 0)
	case .Element_Imm: emit(g, .GetElemI, dst, p.obj, p.key)
	case .Super: emit(g, .GetSuper, dst, p.key, p.obj, p.fixed_base ? SUPER_FIXED_BASE : 0)
	case .Private: get_private(g, dst, p.obj, p.priv)
	case .Invalid:
	}
}

place_set :: proc(g: ^Gen, p: ^Place, src: int) {
	g.pos = p.pos
	x := g.strict ? 1 : 0
	switch p.kind {
	case .Ident: store_ident(g, p.ident, p.dyn, src)
	case .Named: set_named(g, p.obj, p.name, src)
	case .Element: emit(g, .SetElem, p.obj, p.key, src, p.converts_key ? x | ELEM_KEPT_KEY : x)
	case .Element_Imm: emit(g, .SetElemI, p.obj, p.key, src, x)
	case .Super: emit(g, .SetSuper, p.key, src, p.obj, p.fixed_base ? x | SUPER_FIXED_BASE : x)
	case .Private: set_private(g, p.obj, p.priv, src)
	case .Invalid:
	}
}

private_key :: proc(g: ^Gen, p: ^Private_Name) -> int {
	if r := binding_reg(g, p.key, false); r != NO_REG { return r }
	t := temp(g)
	load_binding(g, p.key, false, t)
	return t
}

get_private :: proc(g: ^Gen, dst, obj: int, p: ^Private_Name) {
	mark := g.next
	defer g.next = mark
	key := private_key(g, p)
	if p.kind == .Field { emit(g, .GetPriv, dst, obj, key); return }
	t := temp(g)
	emit(g, .GetPriv, t, obj, key)
	if p.method != nil { load_binding(g, p.method, false, dst); return }
	if p.getter == nil { throw_error(g, .Type, "Private accessor was defined without a getter"); return }
	f := alloc_regs(g, FRAME_SLOTS)
	load_binding(g, p.getter, false, f)
	mov(g, f + THIS_SLOT, obj)
	emit(g, .CallThis, dst, f, 0)
}

set_private :: proc(g: ^Gen, obj: int, p: ^Private_Name, src: int) {
	mark := g.next
	defer g.next = mark
	key := private_key(g, p)
	if p.kind == .Field { emit(g, .SetPriv, obj, key, src); return }
	emit(g, .GetPriv, temp(g), obj, key)
	if p.setter == nil { throw_error(g, .Type, p.method != nil ? "Private method is not writable" : "Private accessor was defined without a setter"); return }
	f := alloc_regs(g, FRAME_SLOTS + 1)
	load_binding(g, p.setter, false, f)
	mov(g, f + THIS_SLOT, obj)
	mov(g, f + FRAME_SLOTS, src)
	emit(g, .CallThis, f, f, 1)
}

gen_get :: proc(g: ^Gen, e: Expr, dst: int) {
	#partial switch tag(e) {
	case .E_Member:
		x := (^E_Member)(e)
		if s, ok := as(x.obj, E_Super); ok { gen_super_get(g, s, member_name(x), nil, dst, x.name_pos); return }
		if k, ok := namespace_member(g, x); ok { emit_bc(g, .GetMod, dst, k); return }
		if r := arguments_count(g, e); r != NO_REG { mov(g, dst, r); return }
		o := expr_into(g, x.obj, dst)
		if x.optional { jump_a(g, .JNullish, o, g.chain) }
		g.pos = x.name_pos
		get_named(g, dst, o, member_name(x))
	case .E_Index:
		x := (^E_Index)(e)
		if s, ok := as(x.obj, E_Super); ok { gen_super_get(g, s, "", x.index, dst, x.pos); return }
		o := expr_stable(g, x.obj, dst, x.index)
		if x.optional { jump_a(g, .JNullish, o, g.chain) }
		if name, ok := index_name(g, x.index); ok { g.pos = x.pos; get_named(g, dst, o, name); return }
		if i, ok := index_imm(x.index); ok { g.pos = x.pos; emit(g, .GetElemI, dst, o, i); return }
		key := o == dst ? expr_last(g, x.index) : expr_last(g, x.index, dst)
		g.pos = x.pos
		emit(g, .GetElem, dst, o, key)
	case .E_Priv:
		x := (^E_Priv)(e)
		o := expr_into(g, x.obj, dst)
		if x.optional { jump_a(g, .JNullish, o, g.chain) }
		g.pos = x.pos
		get_private(g, dst, o, x.ref)
	}
}

gen_super_get :: proc(g: ^Gen, s: ^E_Super, name: string, index: Expr, dst: int, pos: Pos) {
	mark := g.next
	defer g.next = mark
	recv := super_receiver(g, s)
	key: int
	if index != nil { key = expr_any(g, index) } else { key = temp(g); load_string(g, key, name) }
	g.pos = pos
	emit(g, .GetSuper, dst, key, recv)
}

gen_chain :: proc(g: ^Gen, x: ^E_Chain, dst: int) {
	saved := g.chain
	nullish, done := new_label(g), new_label(g)
	g.chain = nullish
	expr_to(g, x.x, dst)
	g.chain = saved
	jump(g, done)
	bind(g, nullish)
	load_prim(g, dst, UNDEFINED)
	bind(g, done)
}

BINARY_RR := [Binary_Op]Op{
	.Add = .Add, .Sub = .Sub, .Mul = .Mul, .Div = .Div, .Mod = .Mod, .Exp = .Exp, .BitAnd = .BitAnd, .BitOr = .BitOr, .BitXor = .BitXor,
	.Shl = .Shl, .Shr = .Shr, .UShr = .UShr, .Lt = .Lt, .Le = .Le, .Gt = .Gt, .Ge = .Ge, .Eq = .Eq, .Ne = .Ne, .SEq = .SEq, .SNe = .SNe,
	.InstanceOf = .InstanceOf, .In = .In,
}
BINARY_RI := #partial [Binary_Op]Op{
	.Add = .AddI, .Sub = .SubI, .Mul = .MulI, .Mod = .ModI, .BitAnd = .BitAndI, .BitOr = .BitOrI, .BitXor = .BitXorI, .Shl = .ShlI, .Shr = .ShrI, .UShr = .UShrI,
}
BINARY_RK := #partial [Binary_Op]Op{ .Add = .AddK, .Sub = .SubK, .Mul = .MulK, .Div = .DivK, .Mod = .ModK, .BitAnd = .BitAndK }
BINARY_KR := #partial [Binary_Op]Op{ .Sub = .KSub, .Div = .KDiv }

const_operand :: proc(g: ^Gen, op: Binary_Op, r: Expr) -> (form: Op, c: int, ok: bool) {
	if BINARY_RI[op] != .Nop { if i, small := const_imm(r); small { return BINARY_RI[op], i, true } }
	if BINARY_RK[op] == .Nop { return }
	if op == .Div {
		if divisor, known := const_number(r); known {
			bits := transmute(u64)divisor
			exponent := bits >> 52 & 0x7ff
			if bits << 12 == 0 && exponent > 0 && exponent < 0x7fe {
				k := konst(g, box_double(1 / divisor))
				return .ScaleK, k, k < 65536
			}
		}
	}
	if k, fits := const_k(g, r); fits { return BINARY_RK[op], k, true }
	if op == .Add {
		if s, is_str := as(strip_parens(r), E_Str); is_str {
			k := konst(g, string_value(g, s.value))
			return .AddK, k, k < 65536
		}
	}
	return
}

binary_with :: proc(g: ^Gen, op: Binary_Op, l: int, r: Expr, dst: int, pos: Pos) {
	if form, c, ok := const_operand(g, op, r); ok {
		g.pos = pos
		emit(g, form, dst, l, c)
		return
	}
	rr := l == dst ? expr_last(g, r) : expr_last(g, r, dst)
	g.pos = pos
	emit(g, BINARY_RR[op], dst, l, rr)
}

JOIN_PARTS :: 16

gen_joined :: proc(g: ^Gen, spine: []^E_Binary, dst: int) -> bool {
	known_string :: proc(g: ^Gen, e: Expr) -> bool {
		if t, ok := as(strip_parens(e), E_Template); ok { return t.tag == nil }
		v, ok := const_value(g, e)
		return ok && is_string(v)
	}
	adds := 0
	for adds < len(spine) && spine[adds].op == .Add { adds += 1 }
	if adds < 2 { return false }
	at := adds - 1
	leads := known_string(g, spine[at].l)
	if !leads { for at >= 0 && !known_string(g, spine[at].r) { at -= 1 } }
	if at < 1 { return false }
	base := g.next
	first := temp(g)
	if leads { expr_to(g, spine[at].l, first) } else { part(g, spine[at].l, first, spine[at].pos) }
	n, x := 1, leads ? 0 : 1
	#reverse for b in spine[:at + 1] {
		if n == JOIN_PARTS {
			emit(g, .Concat, first, first, n, x)
			n, x = 1, 1
			g.next = first + 1
		}
		part(g, b.r, temp(g), b.pos)
		n += 1
	}
	emit(g, .Concat, dst, first, n, x)
	g.next = base
	return true

	part :: proc(g: ^Gen, e: Expr, t: int, pos: Pos) {
		if v, ok := const_value(g, e); ok && is_string(v) { load_const(g, t, v); return }
		value := t
		if ident_binding(e) != nil { value = expr_any(g, e) } else { expr_to(g, e, t) }
		g.pos = pos
		emit(g, .ToStr, t, value, 0, 1)
		g.next = t + 1
	}
}

gen_binary :: proc(g: ^Gen, x: ^E_Binary, dst: int) {
	spine: [dynamic]^E_Binary
	cur := x
	for {
		append_one(&spine, cur)
		next, ok := as(cur.l, E_Binary)
		if !ok { break }
		if _, folded := const_number(next); folded { break }
		cur = next
	}
	if x.op == .Add && gen_joined(g, spine[:], dst) { return }
	base := g.next
	acc, inner := NO_REG, NO_REG
	#reverse for b, i in spine {
		if i != 0 && inner == NO_REG { inner = scratch(g, dst) }
		d := i == 0 ? dst : inner
		if acc == NO_REG {
			if commutes(b.op) {
				if form, c, ok := const_operand(g, b.op, b.l); ok {
					r := expr_into(g, b.r, d)
					g.pos = b.pos
					emit(g, form, d, r, c)
					acc = d
					continue
				}
			} else if BINARY_KR[b.op] != .Nop {
				if k, ok := const_k(g, b.l); ok {
					r := expr_into(g, b.r, d)
					g.pos = b.pos
					emit(g, BINARY_KR[b.op], d, r, k)
					acc = d
					continue
				}
			}
			acc = is_const_expr(b.r) ? expr_last(g, b.l, dst) : expr_stable(g, b.l, dst, b.r)
		}
		binary_with(g, b.op, acc, b.r, d, b.pos)
		acc = d
	}
	g.next = base
}

commutes :: proc(op: Binary_Op) -> bool {
	#partial switch op {
	case .Mul, .BitAnd, .BitOr, .BitXor: return true
	}
	return false
}

gen_unary :: proc(g: ^Gen, x: ^E_Unary, dst: int) {
	op: Op
	switch x.op {
	case .Typeof:
		if id, ok := as(strip_parens(x.x), E_Ident); ok && ident_reg_silent(g, id) == NO_REG {
			t := scratch(g, dst)
			load_ref(g, id, t, true)
			emit(g, .Typeof, dst, t)
			return
		}
		op = .Typeof
	case .Void: expr_void(g, x.x); load_prim(g, dst, UNDEFINED); return
	case .Delete: gen_delete(g, x.x, dst); return
	case .Not:
		if is_branchy(x.x) {
			t := scratch(g, dst)
			no, done := new_label(g), new_label(g)
			cond_jump(g, x.x, true, no)
			load_prim(g, t, TRUE)
			jump(g, done)
			bind(g, no)
			load_prim(g, t, FALSE)
			bind(g, done)
			mov(g, dst, t)
			return
		}
		op = .Not
		g.tested = rawptr(strip_parens(x.x))
	case .Neg: op = .Neg
	case .Plus: op = .Plus
	case .BitNot: op = .BitNot
	}
	r := expr_into(g, x.x, dst)
	g.pos = x.pos
	emit(g, op, dst, r)
}

ident_reg_silent :: proc(g: ^Gen, id: ^E_Ident) -> int {
	if id.ref == 0 || ref_dynamic(id.ref) || ref_tdz(id.ref) { return NO_REG }
	return binding_reg(g, ref_binding(id.ref), false)
}

is_branchy :: proc(e: Expr) -> bool {
	#partial switch tag(e) {
	case .E_Logical: return true
	case .E_Paren: x := (^E_Paren)(e); return is_branchy(x.x)
	}
	return false
}

gen_delete :: proc(g: ^Gen, e: Expr, dst: int) {
	strict := g.strict ? 1 : 0
	#partial switch node := strip_parens(e); tag(node) {
	case .E_Ident:
		x := (^E_Ident)(node)
		done := new_label(g)
		if x.ref != 0 {
			for o in ref_scopes(x.ref) {
				mark := g.next
				next := new_label(g)
				obj := scope_object(g, o)
				k := short_name_k(g, ident_name(x))
				jump_ab(g, .JNoDyn, obj, k, next, o.kind == .Eval_Vars ? 1 : 0)
				emit(g, .DelProp, dst, obj, k, strict)
				jump(g, done)
				bind(g, next)
				g.next = mark
			}
		}
		if x.ref == 0 || ref_binding(x.ref) == nil || ref_binding(x.ref).global { emit_bc(g, .DelGlobal, dst, name_k(g, ident_name(x))) } else { load_prim(g, dst, FALSE) }
		bind(g, done)
	case .E_Member:
		x := (^E_Member)(node)
		if s, ok := as(x.obj, E_Super); ok { super_receiver(g, s); throw_error(g, .Reference, "Unsupported reference to 'super'"); return }
		o := expr_into(g, x.obj, dst)
		if x.optional { jump_a(g, .JNullish, o, g.chain) }
		g.pos = x.name_pos
		k := name_k(g, member_name(x))
		if k >= 65536 || key_is_index(key_of(g, member_name(x))) { t := temp(g); load_string(g, t, member_name(x)); emit(g, .DelElem, dst, o, t, strict); return }
		emit(g, .DelProp, dst, o, k, strict)
	case .E_Index:
		x := (^E_Index)(node)
		if s, ok := as(x.obj, E_Super); ok { super_receiver(g, s); expr_void(g, x.index); throw_error(g, .Reference, "Unsupported reference to 'super'"); return }
		o := expr_stable(g, x.obj, dst, x.index)
		if x.optional { jump_a(g, .JNullish, o, g.chain) }
		key := expr_any(g, x.index)
		g.pos = x.pos
		emit(g, .DelElem, dst, o, key, strict)
	case .E_Chain:
		x := (^E_Chain)(node)
		saved := g.chain
		nullish, done := new_label(g), new_label(g)
		g.chain = nullish
		gen_delete(g, x.x, dst)
		g.chain = saved
		jump(g, done)
		bind(g, nullish)
		load_prim(g, dst, TRUE)
		bind(g, done)
	case:
		expr_void(g, e)
		load_prim(g, dst, TRUE)
	}
}

DECISION_NODES :: 32

@(private = "file")
comparisons :: proc(e: Expr, budget: ^int) -> (n: int, decided: bool) {
	budget^ -= 1
	if budget^ < 0 { return }
	#partial switch tag(e) {
	case .E_Paren: x := (^E_Paren)(e); return comparisons(x.x, budget)
	case .E_Unary: x := (^E_Unary)(e); return 0, x.op == .Not
	case .E_Binary: x := (^E_Binary)(e); return x.op >= .Lt && x.op <= .SNe ? 1 : 0, x.op >= .Lt
	case .E_Logical:
		x := (^E_Logical)(e)
		if x.op == .Nullish { return }
		l, r: int
		l, decided = comparisons(x.l, budget)
		if !decided { return }
		r, decided = comparisons(x.r, budget)
		return l + r, decided
	}
	return
}

gen_logical :: proc(g: ^Gen, x: ^E_Logical, dst: int) {
	t := scratch(g, dst)
	done := new_label(g)
	if x.op != .Nullish {
		budget := DECISION_NODES
		if n, decided := comparisons(x.l, &budget); decided && n >= 1 {
			load_prim(g, t, x.op == .Or ? TRUE : FALSE)
			cond_jump(g, x.l, x.op == .Or, done)
			expr_to(g, x.r, t)
			bind(g, done)
			mov(g, dst, t)
			return
		}
	}
	expr_to(g, x.l, t)
	op: Op = x.op == .And ? .JFalse : x.op == .Or ? .JTrue : .JNotNullish
	jump_a(g, op, t, done)
	expr_to(g, x.r, t)
	bind(g, done)
	mov(g, dst, t)
}

same_binding :: proc(a, b: Expr) -> bool {
	x := as(strip_parens(a), E_Ident) or_return
	y := as(strip_parens(b), E_Ident) or_return
	if x.ref == 0 || y.ref == 0 || ref_dynamic(x.ref) || ref_dynamic(y.ref) { return false }
	found := ref_binding(x.ref)
	return found != nil && found == ref_binding(y.ref) && !found.global
}

simple_local :: proc(g: ^Gen, e: Expr) -> (b: ^Binding, tdz, ok: bool) {
	id := as(strip_parens(e), E_Ident) or_return
	if id.ref == 0 || ref_dynamic(id.ref) || ref_binding(id.ref) == nil { return }
	b = ref_binding(id.ref)
	if b.global || b.boxed || b.env.fn != g.fn || b.kind == .Const || b.kind == .Fn_Name || b.kind == .Import || in_module_slot(b) { return nil, false, false }
	return b, ref_tdz(id.ref), true
}

gen_update :: proc(g: ^Gen, x: ^E_Update, dst: int) {
	op: Op = x.inc ? .Inc : .Dec
	step := x.inc ? 1 : 255
	mark := g.next
	defer g.next = mark
	g.pos = x.pos
	if b, tdz, ok := simple_local(g, x.x); ok {
		if tdz { emit(g, .CheckTDZ, b.reg, 0, tdz_name(g, b.name)) }
		if dst != NO_REG && !x.prefix {
			emit(g, .PostStep, dst, b.reg, dst == b.reg ? temp(g) : b.reg, step)
			return
		}
		emit(g, op, b.reg, b.reg)
		if dst != NO_REG { mov(g, dst, b.reg) }
		return
	}
	p := gen_place(g, strip_parens(x.x), nil)
	if p.kind == .Invalid { return }
	settle_key(g, &p)
	t := read_modify_reg(g, &p, NO_REG)
	place_get(g, &p, t)
	g.pos = x.pos
	if dst != NO_REG && !x.prefix {
		old := scratch(g, dst)
		emit(g, .PostStep, old, t, t, step)
		place_set(g, &p, t)
		mov(g, dst, old)
		return
	}
	emit(g, op, t, t)
	place_set(g, &p, t)
	if dst != NO_REG { mov(g, dst, t) }
}

writes_late :: proc(e: Expr) -> bool {
	#partial switch tag(e) {
	case .E_Num, .E_Str, .E_Lit, .E_Ident, .E_Member, .E_Index, .E_Priv, .E_Call, .E_New, .E_Func, .E_Update, .E_Binary, .E_Await, .E_BigInt, .E_Regex, .E_PrivIn: return true
	case .E_Unary: x := (^E_Unary)(e); return x.op != .Delete
	case .E_Paren: x := (^E_Paren)(e); return writes_late(x.x)
	case .E_Cond: x := (^E_Cond)(e); return writes_late(x.then) && writes_late(x.else_)
	}
	return false
}

expr_into_local :: proc(g: ^Gen, e: Expr, name: string, b: ^Binding) {
	if writes_late(e) { expr_named(g, e, name, b.reg); return }
	from, to := span(e)
	if g.protected == 0 && !mentioned_in(b, from, to) {
		saved := g.fresh
		g.fresh = b.reg
		expr_named(g, e, name, b.reg)
		g.fresh = saved
		return
	}
	t := temp(g)
	expr_named(g, e, name, t)
	mov(g, b.reg, t)
}

is_inert :: proc(e: Expr) -> bool {
	#partial switch tag(e) {
	case .E_Num, .E_Str, .E_BigInt, .E_Regex, .E_Lit, .E_Ident, .E_Func: return true
	case .E_Paren: x := (^E_Paren)(e); return is_inert(x.x)
	}
	return false
}

gen_assign :: proc(g: ^Gen, x: ^E_Assign, dst: int) {
	mark := g.next
	defer g.next = mark
	target, simple := pattern_expr(x.target)
	if !simple {
		if dst == NO_REG && gen_literal_pattern(g, x.target, x.value, .Assign) { return }
		v := dst != NO_REG ? expr_stable_value(g, x.value, dst) : pattern_source(g, x.target, x.value)
		gen_pattern(g, x.target, v, .Assign)
		if dst != NO_REG { mov(g, dst, v) }
		return
	}
	t := strip_parens(target)
	id, is_ident := as(t, E_Ident)
	name := ""
	if is_ident { if _, wrapped := as(target, E_Paren); !wrapped { name = ident_name(id) } }
	switch x.kind {
	case .None:
		if b, tdz, ok := simple_local(g, t); ok && !tdz {
			expr_into_local(g, x.value, name, b)
			if dst != NO_REG { mov(g, dst, b.reg) }
			return
		}
		p := gen_place(g, t, x.value)
		if p.kind == .Invalid { return }
		present := NO_REG
		if g.strict && p.kind == .Ident && id.ref == 0 && !is_inert(x.value) {
			present = temp(g)
			emit_bc(g, .GetGlobal, present, name_k(g, ident_name(id)), int(GLOBAL_PRESENT))
		}
		v: int
		if is_anonymous_fn(x.value) {
			v = dst != NO_REG ? scratch(g, dst) : temp(g)
			expr_named(g, x.value, name, v)
		} else { v = dst != NO_REG ? expr_into(g, x.value, dst) : expr_any(g, x.value) }
		if present != NO_REG {
			known := new_label(g)
			jump_a(g, .JTrue, present, known)
			throw_error(g, .Reference, concat_strings(ident_name(id), " is not defined"))
			bind(g, known)
		}
		place_set(g, &p, v)
		if dst != NO_REG { mov(g, dst, v) }
	case .Binary:
		if b, tdz, ok := simple_local(g, t); ok {
			if tdz { emit(g, .CheckTDZ, b.reg, 0, tdz_name(g, b.name)) }
			from, to := span(x.value)
			l := b.reg
			if written_in(b, from, to) { l = temp(g); mov(g, l, b.reg) }
			binary_with(g, x.bin, l, x.value, b.reg, x.pos)
			if dst != NO_REG { mov(g, dst, b.reg) }
			return
		}
		p := gen_place(g, t, x.value)
		if p.kind == .Invalid { return }
		settle_key(g, &p)
		v := read_modify_reg(g, &p, dst)
		place_get(g, &p, v)
		binary_with(g, x.bin, v, x.value, v, x.pos)
		place_set(g, &p, v)
		if dst != NO_REG { mov(g, dst, v) }
	case .Logical:
		p := gen_place(g, t, x.value)
		if p.kind == .Invalid { return }
		settle_key(g, &p)
		v := read_modify_reg(g, &p, dst)
		done := new_label(g)
		place_get(g, &p, v)
		jump_a(g, x.log == .And ? .JFalse : x.log == .Or ? .JTrue : .JNotNullish, v, done)
		expr_named(g, x.value, name, v)
		place_set(g, &p, v)
		bind(g, done)
		if dst != NO_REG { mov(g, dst, v) }
	}
}

expr_stable_value :: proc(g: ^Gen, e: Expr, dst: int) -> int {
	t := scratch(g, dst)
	expr_to(g, e, t)
	return t
}

Truth :: enum u8 { Unknown, False, True }
const_truth :: proc(g: ^Gen, e: Expr) -> Truth {
	if undefined_ident(e) { return .False }
	#partial switch tag(e) {
	case .E_Lit:
		x := (^E_Lit)(e)
		#partial switch x.kind {
		case .Null, .False: return .False
		case .True: return .True
		}
	case .E_Str: x := (^E_Str)(e); return x.value == "" ? .False : .True
	case .E_Ident: x := (^E_Ident)(e); if literal := known_literal(x); literal != nil { return const_truth(g, literal) }
	case .E_Paren: x := (^E_Paren)(e); return const_truth(g, x.x)
	case .E_Unary:
		x := (^E_Unary)(e)
		if x.op == .Not {
			t := const_truth(g, x.x)
			return t == .Unknown ? .Unknown : t == .True ? .False : .True
		}
	}
	if n, ok := const_number(e); ok { return n == 0 || n != n ? .False : .True }
	return .Unknown
}

JUMP_RR := #partial [Binary_Op][2]Op{
	.Lt = {.JNLt, .JLt}, .Le = {.JNLe, .JLe}, .Gt = {.JNGt, .JGt}, .Ge = {.JNGe, .JGe},
	.Eq = {.JNe, .JEq}, .Ne = {.JEq, .JNe}, .SEq = {.JSNe, .JSEq}, .SNe = {.JSEq, .JSNe},
}
JUMP_RI := #partial [Binary_Op][2]Op{
	.Lt = {.JNLtI, .JLtI}, .Le = {.JNLeI, .JLeI}, .Gt = {.JNGtI, .JGtI}, .Ge = {.JNGeI, .JGeI}, .SEq = {.JSNeI, .JSEqI}, .SNe = {.JSEqI, .JSNeI},
}
JUMP_RK := #partial [Binary_Op][2]Op{
	.Lt = {.JNLtK, .JLtK}, .Le = {.JNLeK, .JLeK}, .Gt = {.JNGtK, .JGtK}, .Ge = {.JNGeK, .JGeK}, .SEq = {.JSNeK, .JSEqK}, .SNe = {.JSEqK, .JSNeK},
}
FLIPPED := #partial [Binary_Op]Binary_Op{ .Lt = .Gt, .Le = .Ge, .Gt = .Lt, .Ge = .Le, .Eq = .Eq, .Ne = .Ne, .SEq = .SEq, .SNe = .SNe }

typeof_code :: proc(s: string) -> (Type_Code, bool) {
	switch s {
	case "undefined": return .Undefined, true
	case "object": return .Object, true
	case "boolean": return .Boolean, true
	case "number": return .Number, true
	case "string": return .String, true
	case "symbol": return .Symbol, true
	case "bigint": return .BigInt, true
	case "function": return .Function, true
	}
	return .Undefined, false
}

is_const_expr :: proc(e: Expr) -> bool {
	if undefined_ident(e) { return true }
	#partial switch tag(e) {
	case .E_Num, .E_Str: return true
	case .E_Lit: x := (^E_Lit)(e); return x.kind != .This
	case .E_Ident: x := (^E_Ident)(e); return known_literal(x) != nil
	case .E_Paren: x := (^E_Paren)(e); return is_const_expr(x.x)
	}
	_, ok := const_number(e)
	return ok
}

gen_compare :: proc(g: ^Gen, x: ^E_Binary, want: bool, target: Label) {
	op, l, r := x.op, x.l, x.r
	if is_const_expr(l) && !is_const_expr(r) { op, l, r = FLIPPED[op], r, l }
	w := want ? 1 : 0
	equality := op == .Eq || op == .Ne || op == .SEq || op == .SNe
	if equality {
		if u, ok := as(strip_parens(l), E_Unary); ok && u.op == .Typeof {
			if s, is_str := as(strip_parens(r), E_Str); is_str {
				if code, known := typeof_code(s.value); known {
					same := (op == .Eq || op == .SEq) == want
					v: int
					if id, is_id := as(strip_parens(u.x), E_Ident); is_id && ident_reg_silent(g, id) == NO_REG {
						v = temp(g)
						load_ref(g, id, v, true)
					} else { v = expr_any(g, u.x) }
					g.pos = x.pos
					jump_ab(g, same ? .JTypeof : .JNTypeof, v, int(code), target)
					return
				}
			}
		}
		if v, ok := const_value(g, r); ok {
			positive := (op == .Eq || op == .SEq) == want
			loose := op == .Eq || op == .Ne
			if loose && is_nullish(v) {
				jump_a(g, positive ? .JNullish : .JNotNullish, expr_tested(g, l), target)
				return
			}
			if !loose && is_tag(v) {
				jump_is(g, positive, is_nullish(v) ? expr_tested(g, l) : expr_last(g, l), v, target)
				return
			}
			if !loose && !is_number(v) {
				k := konst(g, v)
				if k < 65536 {
					a := expr_last(g, l)
					g.pos = x.pos
					jump_ab(g, JUMP_RK[op][w], a, k, target)
					return
				}
			}
		}
	}
	if JUMP_RI[op][0] != .Nop {
		if i, ok := const_imm(r); ok {
			a := expr_last(g, l)
			g.pos = x.pos
			jump_ab(g, JUMP_RI[op][w], a, i, target)
			return
		}
		if k, ok := const_k(g, r); ok {
			a := expr_last(g, l)
			g.pos = x.pos
			jump_ab(g, JUMP_RK[op][w], a, k, target)
			return
		}
	}
	a := expr_stable(g, l, NO_REG, r)
	b := expr_last(g, r)
	g.pos = x.pos
	jump_ab(g, JUMP_RR[op][w], a, b, target)
}

cond_jump :: proc(g: ^Gen, e: Expr, want: bool, target: Label) {
	if !within_stack(g) { return }
	mark := g.next
	defer g.next = mark
	if t := const_truth(g, e); t != .Unknown {
		if (t == .True) == want { jump(g, target) }
		return
	}
	#partial switch tag(e) {
	case .E_Paren: x := (^E_Paren)(e); cond_jump(g, x.x, want, target); return
	case .E_Unary: x := (^E_Unary)(e); if x.op == .Not { cond_jump(g, x.x, !want, target); return }
	case .E_Seq:
		x := (^E_Seq)(e)
		for s, i in x.exprs { if i == len(x.exprs) - 1 { cond_jump(g, s, want, target) } else { expr_void(g, s) } }
		return
	case .E_Logical:
		x := (^E_Logical)(e)
		if x.op == .Nullish { break }
		if (x.op == .Or) == want {
			cond_jump(g, x.l, want, target)
			cond_jump(g, x.r, want, target)
		} else {
			skip := new_label(g)
			cond_jump(g, x.l, !want, skip)
			cond_jump(g, x.r, want, target)
			bind(g, skip)
		}
		return
	case .E_Binary:
		x := (^E_Binary)(e)
		if x.op >= .Lt && x.op <= .SNe { gen_compare(g, x, want, target); return }
	case .E_Chain:
		x := (^E_Chain)(e)
		saved := g.chain
		skip := new_label(g)
		g.chain = want ? skip : target
		t := temp(g)
		expr_to(g, x.x, t)
		g.chain = saved
		jump_a(g, want ? .JTrue : .JFalse, t, target)
		bind(g, skip)
		return
	}
	r := expr_tested(g, e)
	jump_a(g, want ? .JTrue : .JFalse, r, target)
}

gen_template :: proc(g: ^Gen, x: ^E_Template, dst: int) {
	if x.tag != nil {
		call := make_node(E_Call, x.pos, node_end(x))
		call.callee = x.tag
		gen_call_with(g, &call, dst, x)
		return
	}
	n := 0
	first := g.next
	for i in 0 ..< len(x.cooked) {
		if s := x.cooked[i].? or_else ""; s != "" { load_string(g, temp(g), s); n += 1 }
		if i < len(x.exprs) {
			t := temp(g)
			value := t
			if ident_binding(x.exprs[i]) != nil { value = expr_any(g, x.exprs[i]) } else { expr_to(g, x.exprs[i], t) }
			emit(g, .ToStr, t, value)
			g.next = t + 1
			n += 1
		}
	}
	g.pos = x.pos
	if n == 1 && len(x.exprs) == 0 { mov(g, dst, first) } else { emit(g, .Concat, dst, first, n) }
}

gen_template_object :: proc(g: ^Gen, x: ^E_Template, dst: int) {
	site := (^Template_Site)(alloc(g.vm, size_of(Template_Site), .Internal))
	site.aux = u8(Constant.Template_Site)
	k := len(g.k)
	append_one(&g.k, root(g, from_cell(site)))
	site.n, site.first = u32(len(x.raw)), u32(k + 1)
	for raw, i in x.raw {
		v, ok := x.cooked[i].?
		append(&g.k, ok ? root(g, string_value(g, v)) : UNDEFINED, root(g, string_value(g, raw)))
	}
	emit_bc(g, .TemplateObj, dst, k)
}

is_plain_literal :: proc(e: Expr) -> bool {
	if e == nil { return true }
	if undefined_ident(e) { return true }
	#partial switch tag(e) {
	case .E_Num, .E_Str: return true
	case .E_Lit: x := (^E_Lit)(e); return x.kind != .This
	case .E_Ident: x := (^E_Ident)(e); return known_literal(x) != nil
	}
	_, ok := const_number(e)
	return ok
}

ARRAY_CHUNK :: 32
gen_array :: proc(g: ^Gen, x: ^E_Array, dst: int) {
	n := len(x.elems)
	plain := n >= 4
	for e in x.elems { if !is_plain_literal(e) { plain = false; break } }
	if plain && len(g.k) + n < 65000 {
		k := len(g.k)
		for e in x.elems {
			v := EMPTY
			if e != nil { v, _ = const_value(g, e) }
			append_one(&g.k, root(g, v))
		}
		emit(g, .NewArrayK, dst, k, n)
		return
	}
	out := NO_REG
	if n > ARRAY_CHUNK { out = scratch(g, dst) } else { for e in x.elems { if _, ok := as(e, E_Spread); ok { out = scratch(g, dst); break } } }
	created := false
	i := 0
	for i < n || !created {
		mark := g.next
		if i < n {
			if s, ok := as(x.elems[i], E_Spread); ok {
				if !created { emit(g, .NewArray, out, 0, 0); created = true }
				v := expr_any(g, s.x)
				g.pos = s.pos
				emit(g, .ArraySpread, out, v)
				g.next = mark
				i += 1
				continue
			}
		}
		first := g.next
		count := 0
		for i < n && count < ARRAY_CHUNK {
			if _, ok := as(x.elems[i], E_Spread); ok { break }
			t := temp(g)
			if x.elems[i] == nil { load_prim(g, t, EMPTY) } else { expr_to(g, x.elems[i], t) }
			i += 1
			count += 1
		}
		if created { emit(g, .ArrayPush, out, first, count) } else { emit(g, .NewArray, out == NO_REG ? dst : out, first, count) }
		created = true
		g.next = mark
	}
	if out != NO_REG { mov(g, dst, out) }
}

static_key :: proc(g: ^Gen, k: ^Prop_Name) -> (name: string, ok: bool) {
	switch k.kind {
	case .Ident, .String: return k.name, true
	case .Number: return number_name(g, k.num), true
	case .Computed:
		if s, is_str := as(k.expr, E_Str); is_str { return s.value, true }
	case .Private:
	}
	return "", false
}

number_name :: proc(g: ^Gen, n: f64) -> string { return str_to_utf8(g.vm, num_to_str(g.vm, n)) }

TEMPLATE_LIMIT :: 62
needs_home :: proc(f: ^Func) -> bool { return f.uses_super || f.has_direct_eval }

template_run :: proc(g: ^Gen, props: []Property) -> int {
	n := 0
	seen: map[Key]bool
	for &p in props {
		if n == TEMPLATE_LIMIT { break }
		#partial switch p.kind {
		case .Init, .Shorthand:
		case .Method: if needs_home(as(p.value, E_Func).fn) { return n }
		case: return n
		}
		if p.key.kind == .Computed { break }
		name := static_key(g, &p.key) or_break
		if p.kind == .Init && name == "__proto__" { break }
		k := key_of(g, name)
		if key_is_index(k) || seen[k] { break }
		seen[k] = true
		n += 1
	}
	return n
}

gen_object :: proc(g: ^Gen, x: ^E_Object, dst: int) {
	run := len(g.k) < 65000 ? template_run(g, x.props) : 0
	complete := run == len(x.props)
	out := complete ? dst : scratch(g, dst)
	mark := g.next
	if run > 0 {
		t := (^Object_Template)(alloc(g.vm, size_of(Object_Template) + run * size_of(Key), .Internal))
		t.aux, t.n = u8(Constant.Object_Template), u32(run)
		t.keys = ([^]Key)(uintptr(t) + size_of(Object_Template))
		tv := root(g, from_cell(t))
		first := alloc_regs(g, run)
		append_one(&g.k, tv)
		template := len(g.k) - 1
		for i in 0 ..< run {
			p := &x.props[i]
			name, _ := static_key(g, &p.key)
			t.keys[i] = key_of(g, name)
			barrier_cell(g.vm, t)
			saved := g.next
			g.next = first + i + 1
			expr_named(g, p.value, name, first + i)
			g.next = saved
		}
		g.pos = x.pos
		emit(g, .NewObjectLit, out, first, template)
	} else { emit(g, .NewObject, out, min(len(x.props), 32)) }
	g.next = mark
	for i in run ..< len(x.props) {
		gen_property(g, &x.props[i], out)
		g.next = mark
	}
	mov(g, dst, out)
}

gen_key :: proc(g: ^Gen, k: ^Prop_Name) -> (key: int, name: string, static: bool) {
	name, static = static_key(g, k)
	key = temp(g)
	if static { load_string(g, key, name) } else {
		expr_to(g, k.expr, key)
		emit(g, .ToKey, key, key)
	}
	return
}

gen_property :: proc(g: ^Gen, p: ^Property, obj: int) {
	g.pos = p.pos
	switch p.kind {
	case .Spread:
		e := p.value
		if s, ok := as(e, E_Spread); ok { e = s.x }
		emit(g, .CopyProps, obj, expr_any(g, e))
	case .Init, .Shorthand:
		name, static := static_key(g, &p.key)
		if static && name == "__proto__" && p.kind == .Init && p.key.kind != .Computed {
			emit(g, .SetProto, obj, expr_any(g, p.value))
			return
		}
		if static && !key_is_index(key_of(g, name)) {
			v: int
			if is_anonymous_fn(p.value) { v = temp(g); expr_named(g, p.value, name, v) } else { v = expr_any(g, p.value) }
			k := name_k(g, name)
			if k < 65536 { emit(g, .DefField, obj, v, k); return }
		}
		key, _, _ := gen_key(g, &p.key)
		v := temp(g)
		gen_named_by_key(g, p.value, key, name, static, v)
		emit(g, .DefElem, obj, key, v)
	case .Method, .Get, .Set:
		key, name, static := gen_key(g, &p.key)
		f := temp(g)
		gen_closure(g, as(p.value, E_Func).fn, static ? name : "", f)
		emit(g, .DefMethod, obj, key, f, 1 | (p.kind == .Get ? 2 : p.kind == .Set ? 4 : 0))
	case .Field, .Accessor_Field, .Static_Block:
	}
}

gen_named_by_key :: proc(g: ^Gen, e: Expr, key: int, name: string, static: bool, dst: int) {
	if static || !is_anonymous_fn(e) { expr_named(g, e, name, dst); return }
	inner := e
	for { if p, ok := as(inner, E_Paren); ok { inner = p.x } else { break } }
	if c, ok := as(inner, E_Class); ok { gen_class(g, c.class, dst, "", key); return }
	expr_to(g, e, dst)
	emit(g, .SetFnName, dst, key)
}
