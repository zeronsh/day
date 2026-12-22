package day

Pos :: u32

Node_Tag :: enum u8 {
	None,
	E_Ident, E_Num, E_Str, E_BigInt, E_Regex, E_Template, E_Lit, E_Array, E_Object, E_Func, E_Class, E_Unary,
	E_Update, E_Binary, E_Logical, E_Assign, E_Cond, E_Call, E_New, E_Member, E_Index, E_Priv, E_PrivIn, E_Chain,
	E_Seq, E_Spread, E_Yield, E_Await, E_Meta, E_Import, E_Super, E_Paren, P_Array, P_Object, S_Expr, S_Var,
	S_Func, S_Class, S_Block, S_If, S_For, S_ForIn, S_ForOf, S_While, S_DoWhile, S_Return, S_Break, S_Continue,
	S_Throw, S_Try, S_Switch, S_Labeled, S_With, S_Empty, S_Debugger, S_Import, S_Export,
}
NODE_LEN_MAX :: (1 << 25) - 1
Node :: struct { pos: Pos, using bits: bit_field u32 { what: Node_Tag | 6, optional: bool | 1, len: u32 | 25 } }

Expr :: ^Node
Pattern :: ^Node
Stmt :: ^Node

tag :: #force_inline proc "contextless" (n: ^Node) -> Node_Tag { return n == nil ? .None : n.what }

as :: #force_inline proc "contextless" (n: ^Node, $T: typeid) -> (^T, bool) #optional_ok { return (^T)(n), n != nil && n.what == tag_of(T) }

pattern_expr :: #force_inline proc "contextless" (p: Pattern) -> (Expr, bool) #optional_ok { return p, p != nil && p.what != .P_Array && p.what != .P_Object }

node_end :: #force_inline proc "contextless" (n: ^Node) -> Pos { return n.len == NODE_LEN_MAX ? max(Pos) : n.pos + n.len }

set_end :: #force_inline proc "contextless" (n: ^Node, end: Pos) { n.len = min(end - n.pos, NODE_LEN_MAX) }

make_node :: #force_inline proc($T: typeid, pos, end: Pos) -> T {
	n: T
	n.pos, n.what = pos, tag_of(T)
	set_end(&n, end)
	return n
}

ident_name :: #force_no_inline proc "contextless" (x: ^E_Ident) -> string { return x.optional ? (^string)(x.text)^ : string(x.text[:x.len]) }

name_ident :: #force_inline proc(x: ^E_Ident, name: string, end: Pos) {
	set_end(x, end)
	x.text = raw_data(name)
	if int(x.len) != len(name) { name_apart(x, name) }
}

name_apart :: #force_no_inline proc(x: ^E_Ident, name: string) {
	x.optional = true
	x.text = ([^]u8)(new_clone(name))
}

member_name :: #force_inline proc "contextless" (x: ^E_Member) -> string { return string(x.text[:x.text_len]) }

E_Ident    :: struct { using node: Node, text: [^]u8, ref: Ref }
E_Num      :: struct { using node: Node, value: f64 }
E_Str      :: struct { using node: Node, value: string, escaped: bool }
E_BigInt   :: struct { using node: Node, digits: string }
E_Regex    :: struct { using node: Node, pattern, flags: string }
E_Template :: struct { using node: Node, tag: Expr , cooked: []Maybe(string), raw: []string, exprs: []Expr }
Lit_Kind   :: enum u8 { Undefined , Null, True, False, This }
E_Lit      :: struct { using node: Node, kind: Lit_Kind, tdz: bool }
E_Array    :: struct { using node: Node, elems: []Expr  }
Prop_Kind  :: enum u8 { Init, Shorthand, Method, Get, Set, Spread, Field, Accessor_Field, Static_Block }
Prop_Name  :: struct { name: string, using _: struct #raw_union { num: f64, expr: Expr }, pos: Pos, kind: enum u8 { Ident, String, Number, Computed, Private } }
Property   :: struct { using node: Node, kind: Prop_Kind, key: Prop_Name, value: Expr , is_static: bool, init: Expr  }
E_Object   :: struct { using node: Node, props: []Property }
E_Func     :: struct { using node: Node, fn: ^Func }
E_Class    :: struct { using node: Node, class: ^Class }
Unary_Op   :: enum u8 { Neg, Plus, Not, BitNot, Typeof, Void, Delete }
E_Unary    :: struct { using node: Node, op: Unary_Op, x: Expr }
E_Update   :: struct { using node: Node, inc, prefix: bool, x: Expr }
Binary_Op  :: enum u8 { Add, Sub, Mul, Div, Mod, Exp, BitAnd, BitOr, BitXor, Shl, Shr, UShr, Lt, Le, Gt, Ge, Eq, Ne, SEq, SNe, InstanceOf, In }
E_Binary   :: struct { using node: Node, op: Binary_Op, l, r: Expr }
Logical_Op :: enum u8 { And, Or, Nullish }
E_Logical  :: struct { using node: Node, op: Logical_Op, l, r: Expr }
Assign_Op  :: enum u8 { None, Binary, Logical }
E_Assign   :: struct { using node: Node, kind: Assign_Op, bin: Binary_Op, log: Logical_Op, target: Pattern, value: Expr }
E_Cond     :: struct { using node: Node, test, then, else_: Expr }
E_Call     :: struct { using node: Node, callee: Expr, args: []Expr }
E_New      :: struct { using node: Node, callee: Expr, args: []Expr }
E_Member   :: struct { using node: Node, obj: Expr, text: [^]u8, text_len: u32, name_pos: Pos }
E_Index    :: struct { using node: Node, obj, index: Expr }
E_Priv     :: struct { using node: Node, obj: Expr, name: string , ref: ^Private_Name }
E_PrivIn   :: struct { using node: Node, name: string, obj: Expr, ref: ^Private_Name }
E_Chain    :: struct { using node: Node, x: Expr }
E_Seq      :: struct { using node: Node, exprs: []Expr }
E_Spread   :: struct { using node: Node, x: Expr, comma: bool }
E_Yield    :: struct { using node: Node, x: Expr, delegate: bool }
E_Await    :: struct { using node: Node, x: Expr }
E_Meta     :: struct { using node: Node, kind: enum u8 { New_Target, Import_Meta } }
E_Import   :: struct { using node: Node, spec, options: Expr }
E_Super    :: struct { using node: Node, tdz: bool }
E_Paren    :: struct { using node: Node, x: Expr }

Pat_Elem :: struct { target: Pattern, init: Expr }
P_Array  :: struct { using node: Node, elems: []Maybe(Pat_Elem) , rest: Pattern }
Pat_Prop :: struct { key: Prop_Name, value: Pat_Elem }
P_Object :: struct { using node: Node, props: []Pat_Prop, rest: Pattern }

Var_Kind  :: enum u8 { Var, Let, Const, Using, Await_Using }
Declarator :: struct { target: Pattern, init: Expr, pos: Pos }
S_Expr    :: struct { using node: Node, x: Expr }
S_Var     :: struct { using node: Node, kind: Var_Kind, decls: []Declarator }
S_Func    :: struct { using node: Node, fn: ^Func, annexb_hoist: bool }
S_Class   :: struct { using node: Node, class: ^Class }
S_Block   :: struct { using node: Node, body: []Stmt, scope: ^Scope }
S_If      :: struct { using node: Node, test: Expr, then, else_: Stmt }
S_For     :: struct { using node: Node, init: Stmt , test, update: Expr, body: Stmt, scope: ^Scope }
S_ForIn   :: struct { using node: Node, kind: Maybe(Var_Kind) , target: Pattern, init: Expr , x: Expr, body: Stmt, scope: ^Scope }
S_ForOf   :: struct { using node: Node, kind: Maybe(Var_Kind), target: Pattern, x: Expr, body: Stmt, is_await: bool, scope: ^Scope }
S_While   :: struct { using node: Node, test: Expr, body: Stmt }
S_DoWhile :: struct { using node: Node, body: Stmt, test: Expr }
S_Return  :: struct { using node: Node, x: Expr }
S_Break   :: struct { using node: Node, label: string }
S_Continue :: struct { using node: Node, label: string }
S_Throw   :: struct { using node: Node, x: Expr }
S_Try     :: struct { using node: Node, block: ^S_Block, param: Pattern, param_scope: ^Scope, handler, finalizer: ^S_Block }
Case      :: struct { test: Expr , body: []Stmt }
S_Switch  :: struct { using node: Node, x: Expr, cases: []Case, scope: ^Scope }
S_Labeled :: struct { using node: Node, label: string, body: Stmt }
S_With    :: struct { using node: Node, obj: Expr, body: Stmt, scope: ^Scope }
S_Empty   :: struct { using node: Node }
S_Debugger :: struct { using node: Node }
Import_Spec :: struct { imported, local: string, pos: Pos, star: bool }
S_Import  :: struct { using node: Node, from: string, specs: []Import_Spec, attrs: [][2]string }
Export_Spec :: struct { local, exported: string, pos: Pos, star: bool }
S_Export  :: struct { using node: Node, decl: Stmt, default_expr: Expr, is_default: bool, from: string, has_from: bool, specs: []Export_Spec, attrs: [][2]string }

Decl_Kind :: enum u8 { Var, Param, Let, Const, Class, Function , Catch_Param, Fn_Name , Import }
Decl :: struct {
	name: string, kind: Decl_Kind, annexb: bool, pos: Pos, fn: ^Func, user: rawptr,
}
Scope_Kind :: enum u8 { Function_Params, Function_Body, Block, Script, Module, Eval, Class, With, Catch }
Scope :: struct {
	kind: Scope_Kind, has_direct_eval: bool, capacity: i32, parent: ^Scope, func: ^Func,
	decls: []Decl, index: [^]u64,
	user: rawptr,
}
Fn_Kind  :: enum u8 { Normal, Arrow, Method, Getter, Setter, Class_Ctor, Derived_Ctor, Field_Init, Static_Block, Script, Module, Eval }
Param    :: struct { target: Pattern, init: Expr }
Func :: struct {
	using node: Node, end: Pos, name: string, kind: Fn_Kind,
	is_async, is_generator, is_strict: bool,
	simple_params, has_dup_params, called: bool, uses_args, uses_this, uses_super, uses_new_target, has_direct_eval: bool,
	params: []Param, rest: Pattern, length: i32,
	body: []Stmt, expr_body: Expr,
	param_scope, body_scope: ^Scope,
	parent: ^Func, inner_count: i32, params_pos: Pos, user: rawptr,
	module: ^Module_Info,
	ast, ast_last: ^Ast_Block,
}
Class :: struct { using node: Node, end: Pos, name: string, name_scope: ^Scope, heritage: Expr, ctor: ^Func , members: []Property, field_init, static_init: ^Func }
Syntax_Error :: struct { pos: Pos, msg: string, is_reference: bool }

tag_of :: proc "contextless" ($T: typeid) -> Node_Tag {
	when T == E_Ident { return .E_Ident } else when T == E_Num { return .E_Num } else when T == E_Str { return .E_Str } else when T == E_BigInt { return .E_BigInt } else when T == E_Regex { return .E_Regex } else when T == E_Template { return .E_Template } else when T == E_Lit { return .E_Lit } else when T == E_Array { return .E_Array } else when T == E_Object { return .E_Object } else when T == E_Func { return .E_Func } else when T == E_Class { return .E_Class } else when T == E_Unary { return .E_Unary } else when T == E_Update { return .E_Update } else when T == E_Binary { return .E_Binary } else when T == E_Logical { return .E_Logical } else when T == E_Assign { return .E_Assign } else when T == E_Cond { return .E_Cond } else when T == E_Call { return .E_Call } else when T == E_New { return .E_New } else when T == E_Member { return .E_Member } else when T == E_Index { return .E_Index } else when T == E_Priv { return .E_Priv } else when T == E_PrivIn { return .E_PrivIn } else when T == E_Chain { return .E_Chain } else when T == E_Seq { return .E_Seq } else when T == E_Spread { return .E_Spread } else when T == E_Yield { return .E_Yield } else when T == E_Await { return .E_Await } else when T == E_Meta { return .E_Meta } else when T == E_Import { return .E_Import } else when T == E_Super { return .E_Super } else when T == E_Paren { return .E_Paren } else when T == P_Array { return .P_Array } else when T == P_Object { return .P_Object } else when T == S_Expr { return .S_Expr } else when T == S_Var { return .S_Var } else when T == S_Func { return .S_Func } else when T == S_Class { return .S_Class } else when T == S_Block { return .S_Block } else when T == S_If { return .S_If } else when T == S_For { return .S_For } else when T == S_ForIn { return .S_ForIn } else when T == S_ForOf { return .S_ForOf } else when T == S_While { return .S_While } else when T == S_DoWhile { return .S_DoWhile } else when T == S_Return { return .S_Return } else when T == S_Break { return .S_Break } else when T == S_Continue { return .S_Continue } else when T == S_Throw { return .S_Throw } else when T == S_Try { return .S_Try } else when T == S_Switch { return .S_Switch } else when T == S_Labeled { return .S_Labeled } else when T == S_With { return .S_With } else when T == S_Empty { return .S_Empty } else when T == S_Debugger { return .S_Debugger } else when T == S_Import { return .S_Import } else when T == S_Export { return .S_Export } else { return .None }
}
