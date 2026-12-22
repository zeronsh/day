package main

import "core:sys/posix"
import day "../../src"

when day.ASAN {
	@(export, link_name = "__asan_default_options")
	asan_default_options :: proc "c" () -> cstring { return "detect_stack_use_after_return=0:detect_leaks=0" }

	when ODIN_OS == .Linux {
		@(init, private = "file")
		stack_for_unoptimised_frames :: proc "contextless" () {
			limit: posix.rlimit
			if posix.getrlimit(.STACK, &limit) != .OK { return }
			if limit.rlim_cur > 16 << 20 { return }
			limit.rlim_cur = min(limit.rlim_cur * 4, limit.rlim_max)
			posix.setrlimit(.STACK, &limit)
		}
	}
}
