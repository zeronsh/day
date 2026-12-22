package parser_test

import "core:mem/virtual"
import "core:strings"
import "core:testing"
import day "../../src"

Parsed :: struct { arena: virtual.Arena, fn: ^day.Func, err: Maybe(day.Syntax_Error) }

parse :: proc(r: ^Parsed, text: string, opts: day.Parse_Options = {}) -> ^day.Func {
	context.allocator = virtual.arena_allocator(&r.arena)
	src := day.Source{name = "test", text = text}
	r.fn, r.err = day.parse(&src, opts)
	return r.fn
}

accepts :: proc(t: ^testing.T, text: string, opts: day.Parse_Options = {}, loc := #caller_location) {
	r: Parsed
	defer virtual.arena_destroy(&r.arena)
	parse(&r, text, opts)
	testing.expectf(t, r.err == nil, "rejected %q: %v", text, r.err, loc = loc)
}

rejects :: proc(t: ^testing.T, text: string, opts: day.Parse_Options = {}, loc := #caller_location) {
	r: Parsed
	defer virtual.arena_destroy(&r.arena)
	parse(&r, text, opts)
	testing.expectf(t, r.err != nil, "accepted %q", text, loc = loc)
}

decl :: proc(s: ^day.Scope, name: string) -> ^day.Decl {
	i := day.scope_find(s, name)
	return i < 0 ? nil : &s.decls[i]
}

expr :: proc(s: day.Stmt) -> day.Expr { return day.as(s, day.S_Expr).x }
func :: proc(e: day.Expr) -> ^day.Func { return day.as(e, day.E_Func).fn }

@(test) arrow_parameters_adopt_inner_scopes :: proc(t: ^testing.T) {
	r: Parsed
	defer virtual.arena_destroy(&r.arena)
	fn := parse(&r, "((a, b = () => { this; eval('') }, {c, d: [e] = []}, ...f) => a)")
	arrow := func(day.as(expr(fn.body[0]), day.E_Paren).x)
	inner := func(arrow.params[1].init)
	testing.expect_value(t, len(arrow.params), 3)
	testing.expect_value(t, arrow.length, 1)
	testing.expect(t, !arrow.simple_params && arrow.rest != nil)
	testing.expect(t, inner.parent == arrow && arrow.parent == fn)
	testing.expect(t, inner.param_scope.parent == arrow.param_scope)
	testing.expect(t, arrow.param_scope.parent == fn.body_scope)
	testing.expect(t, arrow.body_scope != arrow.param_scope && arrow.body_scope.parent == arrow.param_scope)
	testing.expect_value(t, fn.inner_count, 1)
	testing.expect_value(t, arrow.inner_count, 1)
	testing.expect(t, arrow.uses_this && fn.uses_this && arrow.has_direct_eval && fn.has_direct_eval)
	testing.expect(t, arrow.param_scope.has_direct_eval && fn.body_scope.has_direct_eval)
	for name in ([]string{"a", "b", "c", "e", "f"}) { testing.expect(t, decl(arrow.param_scope, name).kind == .Param) }
	testing.expect(t, decl(arrow.param_scope, "d") == nil)
}

@(test) uses_stop_at_ordinary_functions :: proc(t: ^testing.T) {
	r: Parsed
	defer virtual.arena_destroy(&r.arena)
	fn := parse(&r, "function f() { (() => { arguments; new.target })() } function g() {}")
	f := day.as(fn.body[0], day.S_Func).fn
	testing.expect(t, f.uses_args && f.uses_new_target && !f.uses_this && !fn.uses_args)
	testing.expect(t, decl(fn.body_scope, "f").fn == f && decl(fn.body_scope, "g").kind == .Function)
	testing.expect_value(t, r.fn.inner_count, 2)
}

@(test) annexb_hoisting :: proc(t: ^testing.T) {
	r: Parsed
	defer virtual.arena_destroy(&r.arena)
	fn := parse(&r, "{ function a() {} } { function b() {} } let b; { let c; { function c() {} } } function p(q) { { function q() {} } }")
	block :: proc(s: day.Stmt) -> ^day.S_Block { return day.as(s, day.S_Block) }
	testing.expect(t, day.as(block(fn.body[0]).body[0], day.S_Func).annexb_hoist)
	testing.expect(t, decl(fn.body_scope, "a").annexb && decl(fn.body_scope, "a").kind == .Var)
	testing.expect(t, !day.as(block(fn.body[1]).body[0], day.S_Func).annexb_hoist)
	testing.expect(t, decl(fn.body_scope, "c") == nil)
	p := day.as(fn.body[4], day.S_Func).fn
	testing.expect(t, !day.as(block(p.body[0]).body[0], day.S_Func).annexb_hoist && decl(p.body_scope, "q").kind == .Param)
}

@(test) vars_hoist_through_blocks :: proc(t: ^testing.T) {
	r: Parsed
	defer virtual.arena_destroy(&r.arena)
	fn := parse(&r, "{ for (var i of []) { var {x, ...y} = i } } try {} catch (e) { var e }")
	for name in ([]string{"i", "x", "y", "e"}) { testing.expect(t, decl(fn.body_scope, name).kind == .Var) }
	accepts(t, "{ var a } { let a }")
	rejects(t, "{ var a; let a }")
	rejects(t, "{ { var a } let a }")
	rejects(t, "let a; { var a }")
	rejects(t, "for (let a of []) { var a }")
	rejects(t, "try {} catch ([e]) { var e }")
	rejects(t, "function f(a = 0) { let a }")
}

@(test) calls_as_targets :: proc(t: ^testing.T) {
	accepts(t, "f() = 1; f()++; for (f() of []) ;")
	rejects(t, "'use strict'; f() = 1")
	rejects(t, "[f()] = []")
	rejects(t, "({a: f()} = {})")
	rejects(t, "[...f()] = []")
}

@(test) scopes_past_the_index_threshold :: proc(t: ^testing.T) {
	r: Parsed
	defer virtual.arena_destroy(&r.arena)
	fn := parse(&r, "let a,b,c,d,e,f,g,h,i,j,k,l; var m")
	for d, i in fn.body_scope.decls { testing.expect_value(t, day.scope_find(fn.body_scope, d.name), i) }
	testing.expect_value(t, day.scope_find(fn.body_scope, "z"), -1)
	rejects(t, "let a,b,c,d,e,f,g,h,i,j,k,a")
	r2: Parsed
	defer virtual.arena_destroy(&r2.arena)
	dup := day.as(parse(&r2, "function f(a, b, a) {}").body[0], day.S_Func).fn
	testing.expect_value(t, day.scope_find(dup.param_scope, "a"), 2)
}

@(test) class_initializers :: proc(t: ^testing.T) {
	r: Parsed
	defer virtual.arena_destroy(&r.arena)
	fn := parse(&r, "class A extends B { #x = () => this; y = 1; static z = () => 2; static { var v } constructor() { super() } get #g() {} static async *m() {} }")
	c := day.as(fn.body[0], day.S_Class).class
	testing.expect_value(t, len(c.members), 6)
	testing.expect(t, c.ctor.kind == .Derived_Ctor && c.ctor.uses_this)
	testing.expect(t, c.field_init.uses_this && !c.static_init.uses_this)
	testing.expect(t, func(c.members[0].value).parent == c.field_init && func(c.members[2].value).parent == c.static_init)
	testing.expect(t, c.field_init.body_scope.parent == c.name_scope && decl(c.name_scope, "A").kind == .Const)
	testing.expect(t, decl(fn.body_scope, "A").kind == .Class)
	block := func(c.members[3].value)
	testing.expect(t, block.kind == .Static_Block && decl(block.body_scope, "v") != nil && decl(fn.body_scope, "v") == nil)
	testing.expect_value(t, fn.inner_count, 6)
}

@(test) function_names :: proc(t: ^testing.T) {
	r: Parsed
	defer virtual.arena_destroy(&r.arena)
	fn := parse(&r, "(function f() {}); (function g(g) {}); (function h() { var h })")
	kind :: proc(s: day.Stmt, name: string) -> day.Decl_Kind { return decl(func(day.as(expr(s), day.E_Paren).x).param_scope, name).kind }
	testing.expect_value(t, kind(fn.body[0], "f"), day.Decl_Kind.Fn_Name)
	testing.expect_value(t, kind(fn.body[1], "g"), day.Decl_Kind.Param)
	testing.expect_value(t, kind(fn.body[2], "h"), day.Decl_Kind.Var)
}

@(test) literals :: proc(t: ^testing.T) {
	number :: proc(t: ^testing.T, text: string, want: f64, loc := #caller_location) {
		r: Parsed
		defer virtual.arena_destroy(&r.arena)
		testing.expect_value(t, day.as(expr(parse(&r, text).body[0]), day.E_Num).value, want, loc = loc)
	}
	number(t, "0x1fffffffffffff8", 0x1fffffffffffff8)
	number(t, "0x20000000000001", 9007199254740992)
	number(t, "0x20000000000003", 9007199254740996)
	number(t, "0x80000000000004000000001", 0h45a0_0000_0000_0001)
	number(t, "0x80000000000004000000000", 0h45a0_0000_0000_0000)
	number(t, "1_000.5e-1_0", 1000.5e-10)
	number(t, "0.1", 0.1)
	number(t, "123456789012345678901234567890", 123456789012345678901234567890.0)
	number(t, "5e-324", 5e-324)
	number(t, "017", 15)
	number(t, "019.5", 19.5)
	number(t, ".5", .5)

	str :: proc(t: ^testing.T, text, want: string, loc := #caller_location) {
		r: Parsed
		defer virtual.arena_destroy(&r.arena)
		testing.expect_value(t, day.as(expr(parse(&r, text).body[0]), day.E_Str).value, want, loc = loc)
	}
	str(t, `'\x41\u{1F600}\ud83d\ude00\101\0'`, "A😀😀A\x00")
	str(t, `'\ud83d'`, "\xed\xa0\xbd")
	str(t, "'a\\\r\nb\\\u2028c'", "abc")

	r: Parsed
	defer virtual.arena_destroy(&r.arena)
	fn := parse(&r, "tag`a\r\n\\u{${1}\\n`; ({0x10n: 1, 0b11n: 2})")
	tpl := day.as(expr(fn.body[0]), day.E_Template)
	testing.expect(t, tpl.cooked[0] == nil && tpl.raw[0] == "a\n\\u{" && tpl.cooked[1] == "\n" && tpl.raw[1] == "\\n")
	testing.expect_value(t, day.as(day.as(expr(fn.body[1]), day.E_Paren).x, day.E_Object).props[0].key.name, "16")
}

@(test) module_exports :: proc(t: ^testing.T) {
	r: Parsed
	defer virtual.arena_destroy(&r.arena)
	fn := parse(&r, "import d, * as ns from 'm' with {type: 'json'}; export const {a, b: [c]} = d; export default class {} export * from 'x'; await 0", {goal = .Module})
	testing.expect(t, fn.is_async && fn.is_strict)
	testing.expect_value(t, day.as(fn.body[0], day.S_Import).attrs[0][1], "json")
	testing.expect_value(t, len(day.as(fn.body[1], day.S_Export).specs), 2)
	testing.expect(t, decl(fn.body_scope, "*default*").kind == .Class && day.as(fn.body[2], day.S_Export).is_default)
	accepts(t, "function await() {}")
	rejects(t, "export {x}", {goal = .Module})
}

@(test) dynamic_function_boundaries :: proc(t: ^testing.T) {
	build :: proc(params, body: string) -> (text: string, opts: day.Parse_Options) {
		head := "function anonymous("
		text = strings.concatenate({head, params, "\n) {\n", body, "\n}"}, context.temp_allocator)
		return text, {goal = .Function_Body, params_end = day.Pos(len(head) + len(params) + 1)}
	}
	accepts(t, build("a, b = function(c) {}", "return a //"))
	accepts(t, build("a //", ""))
	rejects(t, build("a = 1 /*", "*/ ) {"))
	rejects(t, build("a) { }, function(", ""))
	rejects(t, build("", "}, function() {"))
	rejects(t, build("", "super()"))
}

@(test) eval_context :: proc(t: ^testing.T) {
	accepts(t, "new.target; super.x; this.#p", {goal = .Eval, allow_new_target = true, allow_super_prop = true, private_names = {"p"}})
	rejects(t, "this.#q", {goal = .Eval, private_names = {"p"}})
	rejects(t, "arguments", {goal = .Eval, in_class_field = true})
	rejects(t, "super()", {goal = .Eval, allow_super_prop = true})
}

@(test) deep_nesting_fails_cleanly :: proc(t: ^testing.T) {
	for unit in ([]string{"(", "[", "{", "a=>", "!", "new ", "a?b:", "if(1)", "x:{", "`${", "class A extends ", "f(", "{a:", "function f(){", "-(", "await ", "[...", "a=", "a**", "for(;;)", "({[", "let[", "({a:"}) {
		rejects(t, strings.repeat(unit, 200_000, context.temp_allocator))
		free_all(context.temp_allocator)
	}
}

@(test) damaged_input_never_crashes :: proc(t: ^testing.T) {
	sample := #load("sample.js", string)
	seed := u64(0x9e3779b97f4a7c15)
	next :: proc(s: ^u64) -> int { s^ ~= s^ << 13; s^ ~= s^ >> 7; s^ ~= s^ << 17; return int(s^ >> 1) }
	accepts(t, sample)
	bytes := make([]u8, len(sample))
	defer delete(bytes)
	for round in 0 ..< 20_000 {
		copy(bytes, sample)
		n := len(bytes)
		for _ in 0 ..= next(&seed) % 3 {
			at := next(&seed) % n
			switch next(&seed) % 4 {
			case 0: n = at + 1
			case 1: bytes[at] = u8(next(&seed))
			case 2: bytes[at] = sample[next(&seed) % len(sample)]
			case 3:
				from, count := next(&seed) % n, next(&seed) % 40
				copy(bytes[at:n], sample[from:min(from + count, n)])
			}
		}
		r: Parsed
		parse(&r, string(bytes[:n]), {goal = round % 2 == 0 ? .Script : .Module})
		virtual.arena_destroy(&r.arena)
	}
}
