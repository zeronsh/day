package day

@(private) todo :: proc "contextless" (what: string, loc := #caller_location) -> ! { panic_contextless(what, loc) }

compile :: proc(vm: ^VM, src: ^Source, fn: ^Func) -> (code: ^Code, err: Maybe(Syntax_Error)) { todo("compile") }
disasm :: proc(vm: ^VM, code: ^Code) { todo("disasm") }
code_pos :: proc "contextless" (code: ^Code, pc: int) -> Pos { todo("code_pos") }
direct_eval :: proc "contextless" (vm: ^VM, base: [^]Value, scope: Value, source: Value) -> (Value, bool) { todo("direct_eval") }

Re_Method :: enum u8 { Replace, Replace_All, Split }
string_match :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { todo("string_match") }
string_match_all :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { todo("string_match_all") }
string_search :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { todo("string_search") }
string_regexp_delegate :: proc "contextless" (vm: ^VM, m: Re_Method, this, pattern, arg2: Value) -> (res: Value, handled: bool, ok: bool) { todo("string_regexp_delegate") }
sb_substitution :: proc "contextless" (sb: ^Str_Builder, tpl, subject: Str_View, start, end: int) { todo("sb_substitution") }

json_parse_source :: proc "contextless" (vm: ^VM, text: ^String) -> (Value, bool) { todo("json_parse_source") }
