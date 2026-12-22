package main

import day "../../src"

when day.ASAN {
	@(export, link_name = "__asan_default_options")
	asan_default_options :: proc "c" () -> cstring { return "detect_stack_use_after_return=0:detect_leaks=0" }
}
