package day

import "base:intrinsics"
import "base:runtime"
import "core:strings"

Parse_Goal :: enum u8 { Script, Module, Eval, Function_Body }
Parse_Options :: struct {
	goal: Parse_Goal,
	strict, allow_new_target, allow_super_prop, allow_super_call, in_class_field, allow_await: bool,
	private_names: []string,
	params_end: Pos,
}

NO_POS :: max(Pos)
@(private) INDEXED_SCOPE_SIZE :: 8

@(private) Fn_Use :: enum u8 { Args, This, Super, New_Target, Direct_Eval }

@(private) Fn_State :: struct {
	func: ^Func,
	outer: ^Fn_State,
	var_scope: ^Scope,
	uses: bit_set[Fn_Use; u8],
	is_async, is_gen, no_await, no_arguments, can_return: bool,
	allow_new_target, allow_super_prop, allow_super_call: bool,
	loops, breakables, label_base: int,
	yield_pos, await_pos: Pos,
}

@(private) Parse_Label :: struct { name: string, target: Pos, is_loop: bool }
@(private) Hoisted_Var :: struct { name: string, pos: Pos }
@(private) Hoist_Candidate :: struct { name: string, stmt: ^S_Func, scope: ^Scope }
@(private) Private_Ref :: struct { name: string, pos: Pos }
@(private) Block_State :: struct { scope: ^Scope, vars, funcs: int }

@(private) Bump :: struct { backing: runtime.Allocator, at, end: uintptr, chunk: uint, block: ^Ast_Block }

AST_BLOCK :: 64 << 10
AST_BLOCK_ALIGN :: 16 << 10
AST_SPLIT_MIN :: #config(DAY_AST_SPLIT, 128 << 10)
AST_LEVELS :: 8
Ast_Block :: struct { next: ^Ast_Block, live: int }
@(private) Ast_Level :: struct { bump: Bump, pool: Decl_Pool }

Parser_Stacks :: struct {
	exprs: [dynamic]Expr,
	stmts: [dynamic]Stmt,
	props: [dynamic]Property,
	params: [dynamic]Param,
	declarators: [dynamic]Declarator,
	scope_log: [dynamic]^Scope,
	labels: [dynamic]Parse_Label,
	hoisted_vars: [dynamic]Hoisted_Var,
	hoist_candidates: [dynamic]Hoist_Candidate,
	private_refs: [dynamic]Private_Ref,
}

PARSER_KEPT_BYTES :: 8 << 10

Parser :: struct {
	text: string,
	pos: int,
	prev_end: Pos,
	tok: Token,
	module, strict, checked: bool,
	buf: [dynamic]u8,
	fn: ^Fn_State,
	scope: ^Scope,
	cover_error: Pos,
	stack_floor: uintptr,
	err: Maybe(Syntax_Error),
	bump: ^Bump,
	id_sets: [2]Re_Set,
	using stacks: Parser_Stacks,
	class_depth: int,
	dynamic_params_end: Pos,
	outer_private: []string,
	exported: map[string]Pos,
	local_exports: [dynamic]Private_Ref,
	decl_pool: Decl_Pool,
	levels: []Ast_Level,
	level: int,
}

@(private) bump_alloc :: #force_inline proc(b: ^Bump, size, align: int) -> rawptr {
	at := (b.at + uintptr(align - 1)) &~ uintptr(align - 1)
	if at + uintptr(size) > b.end { return bump_refill(b, size, align) }
	b.at = at + uintptr(size)
	return rawptr(at)
}

@(private) bump_refill :: #force_no_inline proc(b: ^Bump, size, align: int) -> rawptr {
	want := uint(size + align)
	if b.chunk == AST_BLOCK_CHUNK { return bump_block(b, size, align) }
	if want > b.chunk / 4 {
		p, _ := runtime.mem_alloc_bytes(size, align, b.backing)
		return raw_data(p)
	}
	chunk, _ := runtime.mem_alloc_bytes(int(b.chunk), 64, b.backing)
	b.at = uintptr(raw_data(chunk))
	b.end = b.at + uintptr(b.chunk)
	b.chunk = min(b.chunk * 2, 1 << 20)
	return bump_alloc(b, size, align)
}

@(private) AST_BLOCK_CHUNK :: ~uint(0)

@(private) bump_block :: proc(b: ^Bump, size, align: int) -> rawptr {
	if size > AST_BLOCK / 8 {
		p, _ := runtime.mem_alloc_bytes(size, align, b.backing)
		return raw_data(p)
	}
	bytes, _ := runtime.mem_alloc_bytes(AST_BLOCK, AST_BLOCK_ALIGN, b.backing)
	block := (^Ast_Block)(raw_data(bytes))
	block.live = 1
	if b.block != nil { b.block.next = block }
	b.block = block
	b.at, b.end = uintptr(block) + size_of(Ast_Block), uintptr(block) + AST_BLOCK
	return bump_alloc(b, size, align)
}

@(private) ast_enter :: proc(p: ^Parser, fn: ^Func) {
	if p.level + 1 >= len(p.levels) { return }
	p.levels[p.level] = {p.bump^, p.decl_pool}
	p.level += 1
	p.bump^, p.decl_pool = p.levels[p.level].bump, {}
	if p.bump.block == nil { bump_block(p.bump, 0, 1) } else { p.bump.block.live += 1 }
	fn.ast = p.bump.block
}

@(private) ast_leave :: proc(p: ^Parser, fn: ^Func) {
	if fn.ast == nil { return }
	fn.ast_last = p.bump.block
	p.levels[p.level].bump = p.bump^
	p.level -= 1
	p.bump^, p.decl_pool = p.levels[p.level].bump, p.levels[p.level].pool
	p.tok.str, p.tok.raw = p_keep(p, p.tok.str), p_keep(p, p.tok.raw)
}

@(private) p_keep :: proc(p: ^Parser, s: string) -> string {
	if s == "" || uintptr(raw_data(s)) - uintptr(raw_data(p.text)) < uintptr(len(p.text)) { return s }
	return strings.clone(s)
}

ast_release :: proc "contextless" (fn: ^Func) {
	if fn.ast == nil { return }
	block, last := fn.ast, false
	for !last {
		next := block.next
		last = block == fn.ast_last
		block.live -= 1
		if block.live == 0 {
			when ODIN_DEBUG {
				bytes := ([^]u8)(block)
				for i in 0 ..< AST_BLOCK { bytes[i] = 0xdb }
			} else { pages_clear(uintptr(block), AST_BLOCK) }
		}
		block = next
	}
	fn.ast = nil
}

@(private) bump_proc :: proc(data: rawptr, mode: runtime.Allocator_Mode, size, align: int, old: rawptr, old_size: int, loc := #caller_location) -> ([]byte, runtime.Allocator_Error) {
	b := (^Bump)(data)
	#partial switch mode {
	case .Alloc, .Alloc_Non_Zeroed:
		return ([^]byte)(bump_alloc(b, size, align))[:size], nil
	case .Resize, .Resize_Non_Zeroed:
		if size <= old_size { return ([^]byte)(old)[:size], nil }
		if uintptr(old) + uintptr(old_size) == b.at && uintptr(old) + uintptr(size) <= b.end {
			b.at = uintptr(old) + uintptr(size)
			return ([^]byte)(old)[:size], nil
		}
		grown := ([^]byte)(bump_alloc(b, size, align))[:size]
		copy(grown, ([^]byte)(old)[:old_size])
		return grown, nil
	case .Query_Features:
		(^runtime.Allocator_Mode_Set)(old)^ = {.Alloc, .Alloc_Non_Zeroed, .Resize, .Resize_Non_Zeroed, .Query_Features}
		return nil, nil
	}
	return nil, .Mode_Not_Implemented
}

@(private) mk :: #force_inline proc(p: ^Parser, $T: typeid, pos: Pos) -> ^T {
	n := (^T)(bump_alloc(p.bump, size_of(T), align_of(T)))
	n.pos = pos
	when T == Func || T == Class { n.end = p.prev_end } else {
		n.what = tag_of(T)
		set_end(n, p.prev_end)
	}
	return n
}

@(private) take :: proc(p: ^Parser, stack: ^[dynamic]$T, mark: int) -> []T {
	n := len(stack) - mark
	if n == 0 { return nil }
	out := ([^]T)(bump_alloc(p.bump, n * size_of(T), align_of(T)))[:n]
	copy(out, stack[mark:])
	resize(stack, mark)
	return out
}

p_fail :: #force_no_inline proc(p: ^Parser, pos: Pos, msg: string) -> bool {
	if p.err == nil { p.err = Syntax_Error{pos = pos, msg = msg} }
	return false
}

@(private) p_unexpected :: proc(p: ^Parser) -> bool {
	if p.err != nil { return false }
	t := &p.tok
	#partial switch t.kind {
	case .EOF: return p_fail(p, t.pos, "Unexpected end of input")
	case .Str: return p_fail(p, t.pos, "Unexpected string")
	case .Num, .BigInt: return p_fail(p, t.pos, "Unexpected number")
	case .Template: return p_fail(p, t.pos, "Unexpected template string")
	}
	return p_fail(p, t.pos, strings.concatenate({"Unexpected token '", p.text[t.pos:t.end], "'"}))
}

@(private) p_expect :: #force_inline proc(p: ^Parser, k: Tok) -> bool {
	if p.tok.kind != k { return p_unexpected(p) }
	lex_next(p)
	return true
}

@(private) p_eat :: #force_inline proc(p: ^Parser, k: Tok) -> bool {
	if p.tok.kind != k { return false }
	lex_next(p)
	return true
}

@(private) p_is_word :: #force_inline proc(p: ^Parser, k: Tok) -> bool { return p.tok.kind == k && !p.tok.escaped }

@(private) p_semi :: proc(p: ^Parser) -> bool {
	#partial switch p.tok.kind {
	case .Semi: lex_next(p); return true
	case .RBrace, .EOF: return true
	}
	return p.tok.nl || p_unexpected(p)
}

@(private) Lex_Mark :: struct { pos: int, prev_end: Pos, tok: Token }
@(private) p_mark :: #force_inline proc(p: ^Parser) -> Lex_Mark { return {p.pos, p.prev_end, p.tok} }
@(private) p_reset :: #force_inline proc(p: ^Parser, m: Lex_Mark) { p.pos, p.prev_end, p.tok = m.pos, m.prev_end, m.tok }

@(private) p_check_depth :: #force_inline proc(p: ^Parser) -> bool {
	probe: u8
	return uintptr(&probe) > p.stack_floor || p_fail(p, p.tok.pos, TOO_DEEP)
}

@(private) p_check_octal :: #force_inline proc(p: ^Parser) -> bool {
	return !(p.tok.octal && p.strict) || p_fail(p, p.tok.pos, "Octal literals and octal escape sequences are not allowed in strict mode")
}

scope_find :: proc "contextless" (s: ^Scope, name: string) -> int {
	if s.index != nil { return scope_lookup(s, name) }
	#reverse for &d, i in s.decls {
		if len(d.name) == len(name) && (raw_data(d.name) == raw_data(name) || d.name == name) { return i }
	}
	return -1
}

@(private = "file") scope_slot :: proc "contextless" (s: ^Scope, name: string) -> (slot: ^u64, hash: u32) {
	hash = hash_bytes(raw_data(name), len(name))
	mask := u32(s.capacity) * 2 - 1
	for at := hash & mask;; at = (at + 1) & mask {
		e := &s.index[at]
		if e^ == 0 || u32(e^ >> 32) == hash && s.decls[u32(e^) - 1].name == name { return e, hash }
	}
}

@(private = "file") scope_lookup :: proc "contextless" (s: ^Scope, name: string) -> int {
	slot, _ := scope_slot(s, name)
	return int(u32(slot^)) - 1
}

@(private = "file") scope_enter :: proc "contextless" (s: ^Scope, name: string, i: int) {
	slot, hash := scope_slot(s, name)
	slot^ = u64(hash) << 32 | u64(i + 1)
}

Decl_Pool :: [32]^Decl

scope_grow :: #force_no_inline proc(s: ^Scope, pool: ^Decl_Pool) {
	old := raw_data(s.decls)
	class := intrinsics.count_trailing_zeros(max(s.capacity, 1))
	s.capacity = max(s.capacity * 2, 2)
	grown: [^]Decl
	if pool != nil && pool[class + 1] != nil {
		grown = pool[class + 1]
		pool[class + 1] = (^Decl)(grown[0].user)
	} else { grown = raw_data(make([]Decl, s.capacity)) }
	copy(grown[:len(s.decls)], s.decls)
	s.decls = grown[:len(s.decls)]
	if pool != nil && old != nil {
		old[0].user = pool[class]
		pool[class] = old
	}
	if s.capacity <= INDEXED_SCOPE_SIZE { return }
	s.index = raw_data(make([]u64, s.capacity * 2))
	for &d, i in s.decls { scope_enter(s, d.name, i) }
}

scope_add :: proc(s: ^Scope, name: string, kind: Decl_Kind, pos: Pos, fn: ^Func = nil, pool: ^Decl_Pool = nil) -> int {
	i := len(s.decls)
	if i == int(s.capacity) { scope_grow(s, pool) }
	s.decls = raw_data(s.decls)[:i + 1]
	s.decls[i] = Decl{name = name, kind = kind, pos = pos, fn = fn}
	if s.index != nil { scope_enter(s, name, i) }
	return i
}

@(private) p_new_scope :: proc(p: ^Parser, kind: Scope_Kind, func: ^Func, parent: ^Scope) -> ^Scope {
	s := (^Scope)(bump_alloc(p.bump, size_of(Scope), align_of(Scope)))
	s.kind = kind
	s.parent = parent
	s.func = func
	append_one(&p.scope_log, s)
	return s
}

@(private) p_open_block :: proc(p: ^Parser, kind: Scope_Kind) -> Block_State {
	p.scope = p_new_scope(p, kind, p.fn.func, p.scope)
	return {p.scope, len(p.hoisted_vars), len(p.hoist_candidates)}
}

@(private) p_close_block :: proc(p: ^Parser, b: Block_State, vars_may_shadow := false) -> bool {
	s := b.scope
	p.scope = s.parent
	if len(s.decls) == 0 || vars_may_shadow { return true }
	for v in p.hoisted_vars[b.vars:] {
		if scope_find(s, v.name) >= 0 { return p_redeclared(p, v.name, v.pos) }
	}
	kept := b.funcs
	for c in p.hoist_candidates[b.funcs:] {
		if c.scope != s && scope_find(s, c.name) >= 0 { continue }
		p.hoist_candidates[kept] = c
		kept += 1
	}
	resize(&p.hoist_candidates, kept)
	return true
}

@(private) p_redeclared :: proc(p: ^Parser, name: string, pos: Pos) -> bool {
	return p_fail(p, pos, strings.concatenate({"Identifier '", name, "' has already been declared"}))
}

@(private) p_shadowed_by_params :: proc(p: ^Parser, name: string) -> bool {
	s := p.scope
	if s.parent == nil || s.parent.func != s.func { return false }
	if s.parent.kind == .Catch { return scope_find(s.parent, name) >= 0 }
	return s == p.fn.var_scope && s.parent.kind == .Function_Params && scope_find(s.parent, name) >= 0
}

@(private) p_declare :: proc(p: ^Parser, name: string, kind: Decl_Kind, pos: Pos) -> bool {
	if kind == .Var {
		vs := p.fn.var_scope
		i := scope_find(vs, name)
		if i < 0 {
			scope_add(vs, name, .Var, pos, pool = &p.decl_pool)
		} else {
			#partial switch vs.decls[i].kind {
			case .Var, .Param:
			case .Function: if vs.kind == .Module { return p_redeclared(p, name, pos) }
			case: return p_redeclared(p, name, pos)
			}
		}
		if p.scope != vs { append_one(&p.hoisted_vars, Hoisted_Var{name, pos}) }
		return true
	}
	if scope_find(p.scope, name) >= 0 || p_shadowed_by_params(p, name) { return p_redeclared(p, name, pos) }
	scope_add(p.scope, name, kind, pos, pool = &p.decl_pool)
	return true
}

@(private) p_declare_function :: proc(p: ^Parser, stmt: ^S_Func, pos: Pos) -> bool {
	fn := stmt.fn
	name := fn.name
	s := p.scope
	i := scope_find(s, name)
	if s == p.fn.var_scope && s.kind != .Module {
		if i < 0 { scope_add(s, name, .Function, pos, fn, pool = &p.decl_pool); return true }
		d := &s.decls[i]
		#partial switch d.kind {
		case .Param:
		case .Var, .Function: d.kind = .Function
		case: return p_redeclared(p, name, pos)
		}
		d.fn = fn
		return true
	}
	plain := !p.strict && !fn.is_async && !fn.is_generator
	if i >= 0 {
		d := &s.decls[i]
		if !plain || d.kind != .Function || d.fn.is_async || d.fn.is_generator { return p_redeclared(p, name, pos) }
		d.fn = fn
	} else {
		if p_shadowed_by_params(p, name) { return p_redeclared(p, name, pos) }
		scope_add(s, name, .Function, pos, fn, pool = &p.decl_pool)
	}
	if plain && s != p.fn.var_scope { append_one(&p.hoist_candidates, Hoist_Candidate{name, stmt, s}) }
	return true
}

@(private) p_hoist_block_functions :: proc(p: ^Parser, from: int) {
	vs := p.fn.var_scope
	for c in p.hoist_candidates[from:] {
		if vs.parent != nil && vs.kind == .Function_Body && vs.parent.kind == .Function_Params && vs.parent.func == vs.func && scope_find(vs.parent, c.name) >= 0 { continue }
		i := scope_find(vs, c.name)
		if i >= 0 {
			c.stmt.annexb_hoist = vs.decls[i].kind == .Var || vs.decls[i].kind == .Function
			continue
		}
		c.stmt.annexb_hoist = true
		i = scope_add(vs, c.name, .Var, c.stmt.pos, pool = &p.decl_pool)
		vs.decls[i].annexb = true
	}
	resize(&p.hoist_candidates, from)
}

@(private) p_note_direct_eval :: proc(p: ^Parser) {
	p.fn.uses += {.Direct_Eval}
	for s := p.scope; s != nil && !s.has_direct_eval; s = s.parent { s.has_direct_eval = true }
}

@(private) p_binding_word_error :: proc(p: ^Parser, t: ^Token) -> string {
	#partial switch t.kind {
	case .Eval, .Arguments: if p.strict { return "Unexpected eval or arguments in strict mode" }
	}
	return p_word_error(p, t)
}

@(private) p_word_error :: proc(p: ^Parser, t: ^Token) -> string {
	if t.kind == .Ident { return "" }
	if t.kind < FIRST_IDENT { return t.kind == .Escaped_Keyword ? "Keyword must not contain escaped characters" : "Unexpected token" }
	if t.kind >= FIRST_STRICT_WORD {
		if p.strict { return "Unexpected strict mode reserved word" }
		if t.kind == .Yield && p.fn.is_gen { return "Unexpected identifier 'yield'" }
		return ""
	}
	if t.kind == .Await && (p.module || p.fn.is_async || p.fn.no_await) { return "Unexpected reserved word 'await'" }
	return ""
}

@(private) p_binding_name :: proc(p: ^Parser) -> (name: string, pos: Pos, ok: bool) {
	if p.tok.kind < .Escaped_Keyword { return "", 0, p_unexpected(p) }
	if e := p_binding_word_error(p, &p.tok); e != "" { return "", 0, p_fail(p, p.tok.pos, e) }
	name, pos = p.tok.str, p.tok.pos
	if p.tok.kind == .Await { p.fn.await_pos = pos + 1 }
	lex_next(p)
	return name, pos, true
}

@(private) p_check_strict_name :: proc(p: ^Parser, name: string, pos: Pos) -> bool {
	k := keyword_of(name)
	if k == .Eval || k == .Arguments { return p_fail(p, pos, "Unexpected eval or arguments in strict mode") }
	return k < FIRST_STRICT_WORD || p_fail(p, pos, "Unexpected strict mode reserved word")
}

@(private) p_binding :: proc(p: ^Parser, kind: Decl_Kind) -> (out: Pattern, ok: bool) {
	p_check_depth(p) or_return
	pos := p.tok.pos
	#partial switch p.tok.kind {
	case .LBracket:
		lex_next(p)
		arr := mk(p, P_Array, pos)
		elems := make([dynamic]Maybe(Pat_Elem), 0, 4)
		for p.tok.kind != .RBracket {
			if p_eat(p, .Comma) { append_one(&elems, nil); continue }
			if p_eat(p, .Ellipsis) {
				arr.rest = p_binding(p, kind) or_return
				break
			}
			append_one(&elems, p_binding_elem(p, kind) or_return)
			if p.tok.kind != .RBracket { p_expect(p, .Comma) or_return }
		}
		p_expect(p, .RBracket) or_return
		arr.elems = elems[:]
		set_end(arr, p.prev_end)
		return arr, true
	case .LBrace:
		lex_next(p)
		obj := mk(p, P_Object, pos)
		props := make([dynamic]Pat_Prop, 0, 4)
		for p.tok.kind != .RBrace {
			if p_eat(p, .Ellipsis) {
				name, name_pos := p_binding_name(p) or_return
				obj.rest = p_declared_ident(p, name, name_pos, kind) or_return
				break
			}
			prop: Pat_Prop
			word := p.tok
			prop.key = p_prop_name(p, false) or_return
			if p_eat(p, .Colon) {
				prop.value = p_binding_elem(p, kind) or_return
			} else {
				if prop.key.kind != .Ident { return nil, p_unexpected(p) }
				if e := p_binding_word_error(p, &word); e != "" { return nil, p_fail(p, word.pos, e) }
				if word.kind == .Await { p.fn.await_pos = word.pos + 1 }
				prop.value.target = p_declared_ident(p, word.str, word.pos, kind) or_return
				if p_eat(p, .Assign) { prop.value.init = p_value(p) or_return }
			}
			append_one(&props, prop)
			if p.tok.kind != .RBrace { p_expect(p, .Comma) or_return }
		}
		p_expect(p, .RBrace) or_return
		obj.props = props[:]
		set_end(obj, p.prev_end)
		return obj, true
	}
	name, name_pos := p_binding_name(p) or_return
	return p_declared_ident(p, name, name_pos, kind)
}

@(private) p_binding_elem :: proc(p: ^Parser, kind: Decl_Kind) -> (e: Pat_Elem, ok: bool) {
	e.target = p_binding(p, kind) or_return
	if p_eat(p, .Assign) { e.init = p_value(p) or_return }
	return e, true
}

@(private) p_declared_ident :: proc(p: ^Parser, name: string, pos: Pos, kind: Decl_Kind) -> (out: Pattern, ok: bool) {
	id := mk(p, E_Ident, pos)
	name_ident(id, name, pos + Pos(len(name)))
	p_declare_target(p, name, pos, kind) or_return
	return Expr(id), true
}

@(private) p_declare_target :: proc(p: ^Parser, name: string, pos: Pos, kind: Decl_Kind) -> bool {
	#partial switch kind {
	case .Param:
		if scope_find(p.scope, name) >= 0 { p.scope.func.has_dup_params = true }
		scope_add(p.scope, name, .Param, pos, pool = &p.decl_pool)
		return true
	case .Let, .Const:
		if name == "let" { return p_fail(p, pos, "let is disallowed as a lexically bound name") }
	}
	return p_declare(p, name, kind, pos)
}

@(private) p_enter :: proc(p: ^Parser, st: ^Fn_State, func: ^Func) {
	st.func = func
	st.outer = p.fn
	st.label_base = len(p.labels)
	if p.fn != nil {
		func.parent = p.fn.func
		p.fn.func.inner_count += 1
	}
	p.fn = st
}

@(private) p_leave :: proc(p: ^Parser, st: ^Fn_State) {
	f := st.func
	f.uses_args |= .Args in st.uses
	f.uses_this |= .This in st.uses
	f.uses_super |= .Super in st.uses
	f.uses_new_target |= .New_Target in st.uses
	f.has_direct_eval |= .Direct_Eval in st.uses
	f.end = p.prev_end
	p.fn = st.outer
	if f.kind == .Arrow { p.fn.uses += st.uses }
}

@(private) p_params :: proc(p: ^Parser, fn: ^Func) -> bool {
	p_expect(p, .LParen) or_return
	fn.simple_params = true
	mark := len(p.params)
	seen_default := false
	for p.tok.kind != .RParen {
		if p_eat(p, .Ellipsis) {
			fn.simple_params = false
			fn.rest = p_binding(p, .Param) or_return
			break
		}
		e := p_binding_elem(p, .Param) or_return
		if e.init != nil { seen_default = true }
		if !seen_default { fn.length += 1 }
		if _, plain := pattern_expr(e.target); !plain || e.init != nil { fn.simple_params = false }
		append_one(&p.params, Param{e.target, e.init})
		if p.tok.kind != .RParen { p_expect(p, .Comma) or_return }
	}
	fn.params = take(p, &p.params, mark)
	return true
}

@(private) p_function :: proc(p: ^Parser, kind: Fn_Kind, pos: Pos, name: string, name_pos: Pos, is_async, is_gen: bool) -> (fn: ^Func, ok: bool) {
	fn = mk(p, Func, pos)
	fn.kind = kind
	fn.name = name
	fn.is_async = is_async
	fn.is_generator = is_gen
	method := kind != .Normal
	st := Fn_State{
		is_async = is_async, is_gen = is_gen, can_return = true,
		allow_new_target = true, allow_super_prop = method, allow_super_call = kind == .Derived_Ctor,
	}
	outer_scope, outer_strict := p.scope, p.strict
	p_enter(p, (^Fn_State)(uintptr(&st)), fn)
	ast_enter(p, fn)
	p.scope = p_new_scope(p, .Function_Params, fn, outer_scope)
	fn.param_scope = p.scope
	open := p.tok.pos
	fn.params_pos = open
	p_params(p, fn) or_return
	if st.yield_pos > open { return nil, p_fail(p, st.yield_pos, "Yield expression not allowed in formal parameter") }
	if is_async && st.await_pos > open { return nil, p_fail(p, st.await_pos, "Illegal await-expression in formal parameters") }
	if p.tok.kind != .RParen { return nil, p_unexpected(p) }
	if p.dynamic_params_end != 0 && st.outer.outer == nil && p.tok.pos != p.dynamic_params_end { return nil, p_unexpected(p) }
	count := len(fn.params)
	if kind == .Getter && (count != 0 || fn.rest != nil) { return nil, p_fail(p, open, "Getter must not have any formal parameters") }
	if kind == .Setter && (count != 1 || fn.rest != nil) { return nil, p_fail(p, open, "Setter must have exactly one formal parameter") }
	lex_next(p)
	if p.tok.kind != .LBrace { return nil, p_unexpected(p) }
	lex_next(p)
	p_function_body(p, &st, name, name_pos) or_return
	if p.tok.kind != .RBrace { return nil, p_unexpected(p) }
	p.scope, p.strict = outer_scope, outer_strict
	lex_next(p)
	ast_leave(p, fn)
	p_leave(p, &st)
	return fn, true
}

@(private) p_function_body :: proc(p: ^Parser, st: ^Fn_State, name: string, name_pos: Pos) -> bool {
	fn := st.func
	if fn.simple_params {
		fn.param_scope.kind = .Function_Body
		fn.body_scope = fn.param_scope
	} else {
		fn.body_scope = p_new_scope(p, .Function_Body, fn, fn.param_scope)
	}
	p.scope = fn.body_scope
	st.var_scope = fn.body_scope
	vars, funcs := len(p.hoisted_vars), len(p.hoist_candidates)
	was_strict := p.strict
	fn.body = p_body(p, .RBrace) or_return
	fn.is_strict = p.strict
	if p.strict && !was_strict {
		if name != "" { p_check_strict_name(p, name, name_pos) or_return }
		for &d in fn.param_scope.decls {
			if d.kind == .Param { p_check_strict_name(p, d.name, d.pos) or_return }
		}
	}
	p_check_dup_params(p, fn) or_return
	p_hoist_block_functions(p, funcs)
	resize(&p.hoisted_vars, vars)
	return true
}

@(private) p_check_dup_params :: proc(p: ^Parser, fn: ^Func) -> bool {
	if !fn.has_dup_params || (fn.kind == .Normal && fn.simple_params && !fn.is_strict) { return true }
	return p_fail(p, fn.pos, "Duplicate parameter name not allowed in this context")
}

@(private) p_body :: proc(p: ^Parser, end: Tok) -> (body: []Stmt, ok: bool) {
	mark := len(p.stmts)
	octal := NO_POS
	for p.tok.kind == .Str {
		if p.tok.octal { octal = min(octal, p.tok.pos) }
		s := p_statement(p, .List) or_return
		append_one(&p.stmts, s)
		x := as(s, S_Expr) or_break
		str := as(x.x, E_Str) or_break
		if str.value != "use strict" || str.escaped { continue }
		if !p.fn.func.simple_params { return nil, p_fail(p, str.pos, "Illegal 'use strict' directive in function with non-simple parameter list") }
		p.strict = true
		if octal != NO_POS { return nil, p_fail(p, octal, "Octal escape sequences are not allowed in strict mode") }
	}
	for p.tok.kind != end {
		s := p_statement(p, .List) or_return
		append_one(&p.stmts, s)
	}
	return take(p, &p.stmts, mark), true
}

Function_Form :: struct { kind: Fn_Kind, name: string, is_async, is_generator, strict, module, named_expression, checked: bool, pos, params_pos, end: Pos }

parse :: proc(src: ^Source, opts: Parse_Options, form: ^Function_Form = nil) -> (fn: ^Func, err: Maybe(Syntax_Error)) {
	b := new(Bump)
	b.backing = context.allocator
	b.chunk = 2 << 10
	context.allocator = {bump_proc, b}
	probe: u8
	p := new(Parser, b.backing)
	p^ = Parser{
		text = src.text,
		bump = b,
		cover_error = NO_POS,
		module = opts.goal == .Module,
		strict = opts.strict || opts.goal == .Module,
		outer_private = opts.private_names,
		stack_floor = uintptr(&probe) - (uintptr(&probe) - native_stack_floor()) / 2,
	}
	if form != nil {
		p.text = src.text[:form.end]
		p.module, p.strict, p.checked = form.module, form.strict, true
	} else if len(p.text) >= AST_SPLIT_MIN {
		p.levels = make([]Ast_Level, AST_LEVELS)
		for &l in p.levels { l.bump = {backing = b.backing, chunk = AST_BLOCK_CHUNK} }
	}
	arena := arena_of(b.backing)
	vm := arena == nil ? nil : arena.vm
	if vm != nil { p.stacks, vm.compiler.stacks, vm.compiler.parsing, vm.compiler.scratch = vm.compiler.stacks, {}, &p.stacks, true }
	stacks_ready(&p.stacks, vm == nil ? runtime.heap_allocator() : vm.ctx.allocator)
	defer {
		if vm == nil || !stacks_keep(&p.stacks, &vm.compiler.stacks) { stacks_free(&p.stacks) }
		if vm != nil { vm.compiler.parsing = nil }
	}
	if arena != nil { arena.floor = &p.stack_floor }
	defer if arena != nil { arena.floor = nil }
	if !(form != nil ? p_function_again(p, form, &fn) : p_program(p, opts, &fn)) || p.err != nil {
		if p.err == nil { p_unexpected(p) }
		return nil, p.err
	}
	return fn, nil
}

@(private = "file")
stacks_ready :: proc(s: ^Parser_Stacks, heap: runtime.Allocator) {
	s.exprs.allocator = heap
	s.stmts.allocator = heap
	s.props.allocator = heap
	s.params.allocator = heap
	s.declarators.allocator = heap
	s.scope_log.allocator = heap
	s.labels.allocator = heap
	s.hoisted_vars.allocator = heap
	s.hoist_candidates.allocator = heap
	s.private_refs.allocator = heap
}

@(private = "file")
stacks_keep :: proc(s, kept: ^Parser_Stacks) -> bool {
	size := 0
	size += cap(s.exprs) * size_of(s.exprs[0])
	size += cap(s.stmts) * size_of(s.stmts[0])
	size += cap(s.props) * size_of(s.props[0])
	size += cap(s.params) * size_of(s.params[0])
	size += cap(s.declarators) * size_of(s.declarators[0])
	size += cap(s.scope_log) * size_of(s.scope_log[0])
	size += cap(s.labels) * size_of(s.labels[0])
	size += cap(s.hoisted_vars) * size_of(s.hoisted_vars[0])
	size += cap(s.hoist_candidates) * size_of(s.hoist_candidates[0])
	size += cap(s.private_refs) * size_of(s.private_refs[0])
	if size > PARSER_KEPT_BYTES || cap(kept.exprs) != 0 { return false }
	clear(&s.exprs)
	clear(&s.stmts)
	clear(&s.props)
	clear(&s.params)
	clear(&s.declarators)
	clear(&s.scope_log)
	clear(&s.labels)
	clear(&s.hoisted_vars)
	clear(&s.hoist_candidates)
	clear(&s.private_refs)
	kept^ = s^
	return true
}

stacks_free :: proc(s: ^Parser_Stacks) {
	delete(s.exprs)
	delete(s.stmts)
	delete(s.props)
	delete(s.params)
	delete(s.declarators)
	delete(s.scope_log)
	delete(s.labels)
	delete(s.hoisted_vars)
	delete(s.hoist_candidates)
	delete(s.private_refs)
}

@(private) p_program :: proc(p: ^Parser, opts: Parse_Options, out: ^^Func) -> bool {
	fn := mk(p, Func, 0)
	scope_kind: Scope_Kind
	switch opts.goal {
	case .Script, .Function_Body: fn.kind, scope_kind = .Script, .Script
	case .Module: fn.kind, scope_kind = .Module, .Module
	case .Eval: fn.kind, scope_kind = .Eval, .Eval
	}
	fn.simple_params = true
	st := Fn_State{
		is_async = p.module || opts.allow_await, no_arguments = opts.in_class_field, allow_new_target = opts.allow_new_target,
		allow_super_prop = opts.allow_super_prop, allow_super_call = opts.allow_super_call,
	}
	p_enter(p, (^Fn_State)(uintptr(&st)), fn)
	scope := p_new_scope(p, scope_kind, fn, nil)
	fn.param_scope, fn.body_scope, st.var_scope, p.scope = scope, scope, scope, scope
	if opts.goal != .Function_Body && strings.has_prefix(p.text, "#!") { p.pos = skip_line(p.text, 2) }
	lex_next(p)
	if opts.goal == .Function_Body {
		fn.body = p_dynamic_function(p, opts.params_end) or_return
	} else {
		fn.body = p_body(p, .EOF) or_return
	}
	if p.module {
		for e in p.local_exports {
			if scope_find(scope, e.name) < 0 {
				return p_fail(p, e.pos, strings.concatenate({"Export '", e.name, "' is not defined in module"}))
			}
		}
	}
	p_hoist_block_functions(p, 0)
	fn.is_strict = p.strict
	fn.is_async = st.is_async && st.await_pos != 0
	p_leave(p, &st)
	fn.end = Pos(len(p.text))
	out^ = fn
	return true
}

@(private) p_function_again :: proc(p: ^Parser, form: ^Function_Form, out: ^^Func) -> bool {
	outer := mk(p, Func, form.pos)
	st := Fn_State{allow_new_target = true, allow_super_prop = true, allow_super_call = true}
	p_enter(p, (^Fn_State)(uintptr(&st)), outer)
	scope := p_new_scope(p, .Script, outer, nil)
	outer.param_scope, outer.body_scope, st.var_scope, p.scope = scope, scope, scope, scope
	p.pos = int(form.params_pos)
	lex_next(p)
	if form.kind == .Arrow {
		x := p_primary(p, true, false) or_return
		out^ = as(x, E_Func).fn
		return true
	}
	fn := p_function(p, form.kind, form.pos, form.name, form.pos, form.is_async, form.is_generator) or_return
	if form.named_expression && scope_find(fn.param_scope, form.name) < 0 { scope_add(fn.param_scope, form.name, .Fn_Name, form.pos) }
	out^ = fn
	return true
}

@(private) p_dynamic_function :: proc(p: ^Parser, params_end: Pos) -> (body: []Stmt, ok: bool) {
	pos := p.tok.pos
	is_async := p_is_word(p, .Async)
	if is_async { lex_next(p) }
	p_expect(p, .Function) or_return
	is_gen := p_eat(p, .Mul)
	name := p.tok.str
	name_pos := p.tok.pos
	p_expect(p, .Ident) or_return
	p.dynamic_params_end = params_end
	fn := p_function(p, .Normal, pos, name, name_pos, is_async, is_gen) or_return
	if p.tok.kind != .EOF { return nil, p_unexpected(p) }
	value := mk(p, E_Func, pos)
	value.fn = fn
	stmt := mk(p, S_Expr, pos)
	stmt.x = value
	body = make([]Stmt, 1)
	body[0] = stmt
	return body, true
}
