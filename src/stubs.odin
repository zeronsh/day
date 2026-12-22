package day

@(private) todo :: proc "contextless" (what: string, loc := #caller_location) -> ! { panic_contextless(what, loc) }

disasm :: proc(vm: ^VM, code: ^Code) { todo("disasm") }
direct_eval :: proc "contextless" (vm: ^VM, base: [^]Value, scope: Value, source: Value) -> (Value, bool) { todo("direct_eval") }


