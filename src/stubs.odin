package day

@(private) todo :: proc "contextless" (what: string, loc := #caller_location) -> ! { panic_contextless(what, loc) }



disasm :: proc(vm: ^VM, code: ^Code) { todo("disasm") }
