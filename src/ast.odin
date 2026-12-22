package day

// AST contract between parser.odin and compiler.odin. Nodes are arena allocated (context.allocator
// during parsing) and freed wholesale after compilation. Strings are WTF-8 slices.
Pos :: u32 // byte offset into source

Node :: struct { pos, end: Pos }

Expr :: union {
	^E_Ident, ^E_Num, ^E_Str, ^E_BigInt, ^E_Regex, ^E_Template, ^E_Lit, ^E_Array, ^E_Object, ^E_Func, ^E_Class,
	^E_Unary, ^E_Update, ^E_Binary, ^E_Logical, ^E_Assign, ^E_Cond, ^E_Call, ^E_New, ^E_Member, ^E_Index, ^E_Priv,
	^E_PrivIn, ^E_Chain, ^E_Seq, ^E_Spread, ^E_Yield, ^E_Await, ^E_Meta, ^E_Import, ^E_Super, ^E_Paren,
}
E_Ident    :: struct { using node: Node, name: string }
E_Num      :: struct { using node: Node, value: f64 }
E_Str      :: struct { using node: Node, value: string, escaped: bool }
E_BigInt   :: struct { using node: Node, digits: string } // normalised: decimal or 0x/0o/0b, no '_' or 'n'
E_Regex    :: struct { using node: Node, pattern, flags: string }
E_Template :: struct { using node: Node, tag: Expr /* nil if untagged */, cooked: []Maybe(string), raw: []string, exprs: []Expr }
Lit_Kind   :: enum u8 { Undefined /* only synthesised */, Null, True, False, This }
E_Lit      :: struct { using node: Node, kind: Lit_Kind }
E_Array    :: struct { using node: Node, elems: []Expr /* nil = hole; may be E_Spread */ }
Prop_Kind  :: enum u8 { Init, Shorthand, Method, Get, Set, Spread, Field, Accessor_Field, Static_Block }
Prop_Name  :: struct { pos: Pos, kind: enum u8 { Ident, String, Number, Computed, Private }, name: string, num: f64, expr: Expr }
Property   :: struct { using node: Node, kind: Prop_Kind, key: Prop_Name, value: Expr /* E_Func for methods; nil field init */, is_static: bool, init: Expr /* cover grammar {a=1}; only valid as pattern */ }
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
E_Call     :: struct { using node: Node, callee: Expr, args: []Expr, optional: bool } // optional: callee?.()
E_New      :: struct { using node: Node, callee: Expr, args: []Expr }
E_Member   :: struct { using node: Node, obj: Expr, name: string, optional: bool, name_pos: Pos }
E_Index    :: struct { using node: Node, obj, index: Expr, optional: bool }
E_Priv     :: struct { using node: Node, obj: Expr, name: string /* without # */, optional: bool }
E_PrivIn   :: struct { using node: Node, name: string, obj: Expr }
E_Chain    :: struct { using node: Node, x: Expr } // delimits an optional chain: short-circuit target
E_Seq      :: struct { using node: Node, exprs: []Expr }
E_Spread   :: struct { using node: Node, x: Expr }
E_Yield    :: struct { using node: Node, x: Expr, delegate: bool }
E_Await    :: struct { using node: Node, x: Expr }
E_Meta     :: struct { using node: Node, kind: enum u8 { New_Target, Import_Meta } }
E_Import   :: struct { using node: Node, spec, options: Expr }
E_Super    :: struct { using node: Node } // only as callee, or obj of Member/Index
E_Paren    :: struct { using node: Node, x: Expr } // kept: matters for name inference, delete, assignment targets

// Binding or assignment target. In declarations every leaf is E_Ident.
Pattern :: union { Expr /* Ident | Member | Index | Priv (possibly Paren) */, ^P_Array, ^P_Object }
Pat_Elem :: struct { target: Pattern, init: Expr }
P_Array  :: struct { using node: Node, elems: []Maybe(Pat_Elem) /* nil = elision */, rest: Pattern }
Pat_Prop :: struct { key: Prop_Name, value: Pat_Elem }
P_Object :: struct { using node: Node, props: []Pat_Prop, rest: Pattern }

Stmt :: union {
	^S_Expr, ^S_Var, ^S_Func, ^S_Class, ^S_Block, ^S_If, ^S_For, ^S_ForIn, ^S_ForOf, ^S_While, ^S_DoWhile,
	^S_Return, ^S_Break, ^S_Continue, ^S_Throw, ^S_Try, ^S_Switch, ^S_Labeled, ^S_With, ^S_Empty, ^S_Debugger,
	^S_Import, ^S_Export,
}
Var_Kind  :: enum u8 { Var, Let, Const, Using, Await_Using }
Declarator :: struct { target: Pattern, init: Expr, pos: Pos }
S_Expr    :: struct { using node: Node, x: Expr }
S_Var     :: struct { using node: Node, kind: Var_Kind, decls: []Declarator }
S_Func    :: struct { using node: Node, fn: ^Func }
S_Class   :: struct { using node: Node, class: ^Class }
S_Block   :: struct { using node: Node, body: []Stmt, scope: ^Scope }
S_If      :: struct { using node: Node, test: Expr, then, else_: Stmt }
S_For     :: struct { using node: Node, init: Stmt /* S_Var | S_Expr | nil */, test, update: Expr, body: Stmt, scope: ^Scope }
S_ForIn   :: struct { using node: Node, kind: Maybe(Var_Kind) /* nil = assignment target */, target: Pattern, init: Expr /* annexB */, x: Expr, body: Stmt, scope: ^Scope }
S_ForOf   :: struct { using node: Node, kind: Maybe(Var_Kind), target: Pattern, x: Expr, body: Stmt, is_await: bool, scope: ^Scope }
S_While   :: struct { using node: Node, test: Expr, body: Stmt }
S_DoWhile :: struct { using node: Node, body: Stmt, test: Expr }
S_Return  :: struct { using node: Node, x: Expr }
S_Break   :: struct { using node: Node, label: string }
S_Continue :: struct { using node: Node, label: string }
S_Throw   :: struct { using node: Node, x: Expr }
S_Try     :: struct { using node: Node, block: ^S_Block, param: Pattern, param_scope: ^Scope, handler, finalizer: ^S_Block }
Case      :: struct { test: Expr /* nil = default */, body: []Stmt }
S_Switch  :: struct { using node: Node, x: Expr, cases: []Case, scope: ^Scope }
S_Labeled :: struct { using node: Node, label: string, body: Stmt }
S_With    :: struct { using node: Node, obj: Expr, body: Stmt }
S_Empty   :: struct { using node: Node }
S_Debugger :: struct { using node: Node }
Import_Spec :: struct { imported /* "*" = namespace, "default" */, local: string, pos: Pos }
S_Import  :: struct { using node: Node, from: string, specs: []Import_Spec, attrs: [][2]string }
Export_Spec :: struct { local, exported: string, pos: Pos } // re-export: local names the source binding; "*" = all
S_Export  :: struct { using node: Node, decl: Stmt, default_expr: Expr, from: string, has_from: bool, specs: []Export_Spec, attrs: [][2]string }

// Scopes are created and populated by the parser (declarations only). The resolver in
// compiler.odin links references, decides captures and assigns registers.
Decl_Kind :: enum u8 { Var, Param, Let, Const, Class, Function /* hoisted */, Catch_Param, Fn_Name /* named fn expr */, Import }
Decl :: struct {
	name: string, kind: Decl_Kind, pos: Pos, fn: ^Func /* Function kind */,
	// resolver-owned
	captured, reassigned, used_before_init: bool, reg: int, user: rawptr,
}
Scope_Kind :: enum u8 { Function_Params, Function_Body, Block, Script, Module, Eval, Class, With, Catch }
Scope :: struct {
	kind: Scope_Kind, parent: ^Scope, func: ^Func,
	decls: [dynamic]Decl, index: map[string]int, // vars are hoisted into the Function_Body/Script scope
	has_direct_eval: bool, // sloppy or strict direct eval inside (propagated to ancestors)
	user: rawptr,
}
Fn_Kind  :: enum u8 { Normal, Arrow, Method, Getter, Setter, Class_Ctor, Derived_Ctor, Field_Init, Static_Block, Script, Module, Eval }
Param    :: struct { target: Pattern, init: Expr }
Func :: struct {
	using node: Node, name: string, kind: Fn_Kind,
	is_async, is_generator, is_strict: bool,
	simple_params: bool, uses_args, uses_this, uses_super, uses_new_target, has_direct_eval: bool, // arrows propagate to the enclosing non-arrow
	params: []Param, rest: Pattern, length: int,
	body: []Stmt, expr_body: Expr, // expression arrows
	param_scope, body_scope: ^Scope, // identical when simple_params
	parent: ^Func, inner_count: int, user: rawptr,
}
Class :: struct { using node: Node, name: string, name_scope: ^Scope, heritage: Expr, ctor: ^Func /* nil = default */, members: []Property }
Syntax_Error :: struct { pos: Pos, msg: string, is_reference: bool }
