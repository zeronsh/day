package main

import "base:intrinsics"
import day "../../src"

foreign import system "system:c"

COVERAGE :: #config(DAY_COVERAGE, false)

when COVERAGE {
	SHARED_BYTES :: 0x200000
	MAX_EDGES :: (SHARED_BYTES - 4) * 8
	O_RDWR :: i32(2)
	PROT_READ_WRITE :: i32(3)
	MAP_SHARED :: i32(1)

	@(private = "file", default_calling_convention = "c")
	foreign system {
		getenv   :: proc(name: cstring) -> cstring ---
		shm_open :: proc(name: cstring, flags: i32, mode: u32) -> i32 ---
		mmap     :: proc(at: rawptr, n: uint, prot, flags, fd: i32, offset: i64) -> rawptr ---
	}

	@(private = "file") shared: [^]u8

	@(private = "file")
	foreign {
		@(link_name = "__start___sancov_guards") guards_start: u32
		@(link_name = "__stop___sancov_guards")  guards_stop:  u32
	}

	@(export, link_name = "__sanitizer_cov_trace_pc_guard_init")
	coverage_module :: proc "c" (start, stop: [^]u32) {}

	coverage_arm :: proc() {
		if shared == nil { return }
		start := ([^]u32)(&guards_start)
		n := (uintptr(&guards_stop) - uintptr(&guards_start)) / size_of(u32)
		for i in 0 ..< n { start[i] = u32(i) + 1 }
	}

	coverage_init :: proc() {
		n := (uintptr(&guards_stop) - uintptr(&guards_start)) / size_of(u32)
		name := getenv("SHM_ID")
		if name == nil { return }
		fd := shm_open(name, O_RDWR, 0o600)
		if fd < 0 { _exit(4) }
		at := mmap(nil, SHARED_BYTES, PROT_READ_WRITE, MAP_SHARED, fd, 0)
		if at == rawptr(~uintptr(0)) { _exit(4) }
		shared = ([^]u8)(at)
		if n >= MAX_EDGES { _exit(4) }
		(^u32)(shared)^ = u32(n)
	}

	@(export, link_name = "__sanitizer_cov_trace_pc_guard", no_sanitize_address)
	coverage_edge :: proc "c" (guard: ^u32) {
		edge := guard^
		if edge == 0 { return }
		intrinsics.atomic_or_explicit(&shared[4 + edge >> 3], 1 << (edge & 7), .Relaxed)
		guard^ = 0
	}
}

when day.ASAN {
	@(private = "file", default_calling_convention = "c")
	foreign system {
		getrlimit :: proc(resource: i32, limit: ^[2]u64) -> i32 ---
		setrlimit :: proc(resource: i32, limit: ^[2]u64) -> i32 ---
	}
	RLIMIT_STACK :: 3

	@(export, link_name = "__asan_default_options", no_sanitize_address)
	asan_default_options :: proc "c" () -> cstring {
		return "detect_stack_use_after_return=0:detect_leaks=0:abort_on_error=1:handle_sigill=1:allocator_may_return_null=1"
	}

	grow_stack :: proc() {
		limit: [2]u64
		if getrlimit(RLIMIT_STACK, &limit) != 0 || limit[0] > 16 << 20 { return }
		limit[0] = min(limit[0] * 4, limit[1])
		setrlimit(RLIMIT_STACK, &limit)
	}
}
