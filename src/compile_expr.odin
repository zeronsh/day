package day

expr_to :: proc(g: ^Gen, e: Expr, dst: int) { todo("expr_to") }
expr_any :: proc(g: ^Gen, e: Expr) -> int { todo("expr_any") }
expr_void :: proc(g: ^Gen, e: Expr) { todo("expr_void") }
expr_named :: proc(g: ^Gen, e: Expr, name: string, dst: int) { todo("expr_named") }
cond_jump :: proc(g: ^Gen, e: Expr, want: bool, target: Label) { todo("cond_jump") }
get_named :: proc(g: ^Gen, dst, obj: int, name: string) { todo("get_named") }
set_named :: proc(g: ^Gen, obj: int, name: string, src: int) { todo("set_named") }
store_target :: proc(g: ^Gen, target: Expr, src: int) { todo("store_target") }
gen_default_derived :: proc(g: ^Gen, rest: int) { todo("gen_default_derived") }
