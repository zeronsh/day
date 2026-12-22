package day

import "base:intrinsics"
import "base:runtime"
import "core:sys/posix"

DAY_STATIC :: #config(DAY_STATIC, false)

when !DAY_STATIC {
	when ODIN_OS == .Darwin {
		foreign import platform_dl "system:System"
		foreign import platform_c "system:System"
		@(private = "file") RTLD_DEFAULT :: ~uintptr(1)
	} else {
		foreign import platform_dl "system:dl"
		foreign import platform_c "system:c"
		@(private = "file") RTLD_DEFAULT :: uintptr(0)
		@(private = "file") RTLD_LAZY :: i32(1)
	}
	@(default_calling_convention = "c")
	foreign platform_dl {
		dlsym :: proc(handle: rawptr, name: cstring) -> rawptr ---
		dlopen :: proc(path: cstring, mode: i32) -> rawptr ---
	}

	@(private = "file") lazy_find :: #force_no_inline proc "contextless" (name: cstring) -> rawptr {
		p := dlsym(rawptr(RTLD_DEFAULT), name)
		when ODIN_OS != .Darwin { if p == nil { if m := dlopen("libm.so.6", RTLD_LAZY); m != nil { p = dlsym(m, name) } } }
		if p == nil { panic_contextless("missing system symbol", {}) }
		return p
	}

	lazy_c :: #force_inline proc "contextless" ($name: cstring, $T: typeid) -> T {
		@(static) address: rawptr
		p := intrinsics.atomic_load_explicit(&address, .Relaxed)
		if p == nil {
			p = lazy_find(name)
			intrinsics.atomic_store_explicit(&address, p, .Relaxed)
		}
		return transmute(T)p
	}
	@(private = "file") F1 :: #type proc "c" (x: f64) -> f64
	@(private = "file") F2 :: #type proc "c" (x, y: f64) -> f64
	c_acos  :: proc "c" (x: f64) -> f64 { return lazy_c("acos", F1)(x) }
	c_acosh :: proc "c" (x: f64) -> f64 { return lazy_c("acosh", F1)(x) }
	c_asin  :: proc "c" (x: f64) -> f64 { return lazy_c("asin", F1)(x) }
	c_asinh :: proc "c" (x: f64) -> f64 { return lazy_c("asinh", F1)(x) }
	c_atan  :: proc "c" (x: f64) -> f64 { return lazy_c("atan", F1)(x) }
	c_atanh :: proc "c" (x: f64) -> f64 { return lazy_c("atanh", F1)(x) }
	c_atan2 :: proc "c" (y, x: f64) -> f64 { return lazy_c("atan2", F2)(y, x) }
	c_cbrt  :: proc "c" (x: f64) -> f64 { return lazy_c("cbrt", F1)(x) }
	c_cos   :: proc "c" (x: f64) -> f64 { return lazy_c("cos", F1)(x) }
	c_cosh  :: proc "c" (x: f64) -> f64 { return lazy_c("cosh", F1)(x) }
	c_exp   :: proc "c" (x: f64) -> f64 { return lazy_c("exp", F1)(x) }
	c_expm1 :: proc "c" (x: f64) -> f64 { return lazy_c("expm1", F1)(x) }
	c_hypot :: proc "c" (x, y: f64) -> f64 { return lazy_c("hypot", F2)(x, y) }
	c_log   :: proc "c" (x: f64) -> f64 { return lazy_c("log", F1)(x) }
	c_log1p :: proc "c" (x: f64) -> f64 { return lazy_c("log1p", F1)(x) }
	c_log10 :: proc "c" (x: f64) -> f64 { return lazy_c("log10", F1)(x) }
	c_log2  :: proc "c" (x: f64) -> f64 { return lazy_c("log2", F1)(x) }
	c_pow   :: proc "c" (x, y: f64) -> f64 { return lazy_c("pow", F2)(x, y) }
	c_fmod  :: proc "c" (x, y: f64) -> f64 { return lazy_c("fmod", F2)(x, y) }
	c_sin   :: proc "c" (x: f64) -> f64 { return lazy_c("sin", F1)(x) }
	c_sinh  :: proc "c" (x: f64) -> f64 { return lazy_c("sinh", F1)(x) }
	c_tan   :: proc "c" (x: f64) -> f64 { return lazy_c("tan", F1)(x) }
	c_tanh  :: proc "c" (x: f64) -> f64 { return lazy_c("tanh", F1)(x) }
	sys_getcwd      :: proc "contextless" (buf: [^]u8, n: uint) -> cstring { return lazy_c("getcwd", #type proc "c" (buf: [^]u8, n: uint) -> cstring)(buf, n) }
	sys_nanosleep   :: proc "contextless" (t: ^[2]i64) { lazy_c("nanosleep", #type proc "c" (t, left: ^[2]i64) -> i32)(t, nil) }
	sys_localtime_r :: proc "contextless" (at: ^i64, out: rawptr) -> rawptr { return lazy_c("localtime_r", #type proc "c" (at: ^i64, out: rawptr) -> rawptr)(at, out) }
	sys_tzset       :: proc "contextless" () { lazy_c("tzset", #type proc "c" ())() }
	@(private = "file") Attr_Set :: #type proc "c" (attr: rawptr, value: uint) -> i32
	sys_thread :: proc "contextless" (stack: uint, entry: Thread_Entry, data: rawptr) -> bool {
		attr: [16]u64
		thread: rawptr
		lazy_c("pthread_attr_init", #type proc "c" (attr: rawptr) -> i32)(&attr)
		lazy_c("pthread_attr_setstacksize", Attr_Set)(&attr, stack)
		lazy_c("pthread_attr_setdetachstate", Attr_Set)(&attr, ODIN_OS == .Darwin ? 2 : 1)
		return lazy_c("pthread_create", #type proc "c" (thread, attr: rawptr, entry: Thread_Entry, data: rawptr) -> i32)(&thread, &attr, entry, data) == 0
	}
	when ODIN_OS != .Darwin {
		@(private = "file") thread_stack_bounds :: #force_no_inline proc "contextless" () -> (low, high: uintptr) {
			attr: [16]u64
			size: uint
			lazy_c("pthread_getattr_np", #type proc "c" (thread, attr: rawptr) -> i32)(lazy_c("pthread_self", #type proc "c" () -> rawptr)(), &attr)
			lazy_c("pthread_attr_getstack", #type proc "c" (attr: rawptr, low: ^uintptr, size: ^uint) -> i32)(&attr, &low, &size)
			lazy_c("pthread_attr_destroy", #type proc "c" (attr: rawptr) -> i32)(&attr)
			return low, low + uintptr(size)
		}
	}
} else {
	foreign import platform_m "system:m"
	foreign import platform_c "system:c"
	@(default_calling_convention = "c")
	foreign platform_m {
		@(link_name = "acos")  c_acos  :: proc(x: f64) -> f64 ---
		@(link_name = "acosh") c_acosh :: proc(x: f64) -> f64 ---
		@(link_name = "asin")  c_asin  :: proc(x: f64) -> f64 ---
		@(link_name = "asinh") c_asinh :: proc(x: f64) -> f64 ---
		@(link_name = "atan")  c_atan  :: proc(x: f64) -> f64 ---
		@(link_name = "atanh") c_atanh :: proc(x: f64) -> f64 ---
		@(link_name = "atan2") c_atan2 :: proc(y, x: f64) -> f64 ---
		@(link_name = "cbrt")  c_cbrt  :: proc(x: f64) -> f64 ---
		@(link_name = "cos")   c_cos   :: proc(x: f64) -> f64 ---
		@(link_name = "cosh")  c_cosh  :: proc(x: f64) -> f64 ---
		@(link_name = "exp")   c_exp   :: proc(x: f64) -> f64 ---
		@(link_name = "expm1") c_expm1 :: proc(x: f64) -> f64 ---
		@(link_name = "hypot") c_hypot :: proc(x, y: f64) -> f64 ---
		@(link_name = "log")   c_log   :: proc(x: f64) -> f64 ---
		@(link_name = "log1p") c_log1p :: proc(x: f64) -> f64 ---
		@(link_name = "log10") c_log10 :: proc(x: f64) -> f64 ---
		@(link_name = "log2")  c_log2  :: proc(x: f64) -> f64 ---
		@(link_name = "pow")   c_pow   :: proc(x, y: f64) -> f64 ---
		@(link_name = "fmod")  c_fmod  :: proc(x, y: f64) -> f64 ---
		@(link_name = "sin")   c_sin   :: proc(x: f64) -> f64 ---
		@(link_name = "sinh")  c_sinh  :: proc(x: f64) -> f64 ---
		@(link_name = "tan")   c_tan   :: proc(x: f64) -> f64 ---
		@(link_name = "tanh")  c_tanh  :: proc(x: f64) -> f64 ---
	}
	@(private = "file", default_calling_convention = "c")
	foreign platform_c {
		getcwd      :: proc(buf: [^]u8, n: uint) -> cstring ---
		nanosleep   :: proc(t, left: ^[2]i64) -> i32 ---
		localtime_r :: proc(at: ^i64, out: rawptr) -> rawptr ---
		tzset       :: proc() ---
		pthread_attr_init :: proc(attr: rawptr) -> i32 ---
		pthread_attr_setstacksize :: proc(attr: rawptr, size: uint) -> i32 ---
		pthread_attr_setdetachstate :: proc(attr: rawptr, state: i32) -> i32 ---
		pthread_create :: proc(thread, attr: rawptr, entry: Thread_Entry, data: rawptr) -> i32 ---
		pthread_getattr_np :: proc(thread: posix.pthread_t, attr: ^posix.pthread_attr_t) -> i32 ---
	}
	sys_getcwd      :: proc "contextless" (buf: [^]u8, n: uint) -> cstring { return getcwd(buf, n) }
	sys_nanosleep   :: proc "contextless" (t: ^[2]i64) { nanosleep(t, nil) }
	sys_localtime_r :: proc "contextless" (at: ^i64, out: rawptr) -> rawptr { return localtime_r(at, out) }
	sys_tzset       :: proc "contextless" () { tzset() }
	sys_thread :: proc "contextless" (stack: uint, entry: Thread_Entry, data: rawptr) -> bool {
		attr: [16]u64
		thread: rawptr
		pthread_attr_init(&attr)
		pthread_attr_setstacksize(&attr, stack)
		pthread_attr_setdetachstate(&attr, 1)
		return pthread_create(&thread, &attr, entry, data) == 0
	}
	@(private = "file") thread_stack_bounds :: #force_no_inline proc "contextless" () -> (low, high: uintptr) {
		attr: posix.pthread_attr_t
		at: [^]u8
		size: uint
		pthread_getattr_np(posix.pthread_self(), &attr)
		posix.pthread_attr_getstack(&attr, &at, &size)
		posix.pthread_attr_destroy(&attr)
		return uintptr(at), uintptr(at) + uintptr(size)
	}
}

when ODIN_OS == .Darwin {
	@(private = "file", default_calling_convention = "c")
	foreign platform_c {
		pthread_get_stackaddr_np :: proc(thread: posix.pthread_t) -> uintptr ---
		pthread_get_stacksize_np :: proc(thread: posix.pthread_t) -> uint ---
	}
	native_stack_bounds :: proc "contextless" () -> (low, high: uintptr) {
		when EMBED { if stack_override[1] != 0 { return stack_override[0], stack_override[1] } }
		self := posix.pthread_self()
		high = pthread_get_stackaddr_np(self)
		return high - uintptr(pthread_get_stacksize_np(self)), high
	}
	@(private = "file") UL_COMPARE_AND_WAIT :: u32(1)
	@(private = "file") ULF_WAKE_ALL :: u32(0x100)
	@(private = "file") futex_wait :: proc "contextless" (at: ^u32, expected: u32, ns: i64) {
		lazy_c("__ulock_wait2", #type proc "c" (op: u32, at: ^u32, expected, ns, extra: u64) -> i32)(UL_COMPARE_AND_WAIT, at, u64(expected), u64(ns), 0)
	}
	@(private = "file") futex_wake :: proc "contextless" (at: ^u32, all: bool) {
		lazy_c("__ulock_wake", #type proc "c" (op: u32, at: ^u32, value: u64) -> i32)(all ? UL_COMPARE_AND_WAIT | ULF_WAKE_ALL : UL_COMPARE_AND_WAIT, at, 0)
	}
} else {
	@(private = "file", default_calling_convention = "c")
	foreign platform_c { getauxval :: proc(kind: uint) -> uintptr --- }
	@(private = "file") SYS_FUTEX :: uintptr(202) when ODIN_ARCH == .amd64 else uintptr(98)
	@(private = "file") SYS_GETPID :: uintptr(39) when ODIN_ARCH == .amd64 else uintptr(172)
	@(private = "file") SYS_GETTID :: uintptr(186) when ODIN_ARCH == .amd64 else uintptr(178)
	@(private = "file") SYS_PRLIMIT :: uintptr(302) when ODIN_ARCH == .amd64 else uintptr(261)
	@(private = "file") RLIMIT_STACK :: uintptr(3)
	@(private = "file") AT_EXECFN :: uint(31)
	@(private = "file") MAIN_STACK_MAX :: u64(64 << 20)

	@(private = "file") main_stack_bounds :: proc "contextless" () -> (low, high: uintptr, ok: bool) {
		probe: u8 = ---
		limit: [2]u64
		at, top := uintptr(&probe), getauxval(AT_EXECFN)
		if top == 0 || intrinsics.syscall(SYS_GETPID) != intrinsics.syscall(SYS_GETTID) { return }
		if intrinsics.syscall(SYS_PRLIMIT, 0, RLIMIT_STACK, 0, uintptr(&limit)) != 0 || limit[0] > MAIN_STACK_MAX { return }
		high = (top | 4095) + 1
		low = high - uintptr(limit[0])
		return low, high, low < at && at < high
	}

	@(private = "file", thread_local) thread_stack: [2]uintptr
	native_stack_bounds :: proc "contextless" () -> (low, high: uintptr) {
		when EMBED { if stack_override[1] != 0 { return stack_override[0], stack_override[1] } }
		if thread_stack[1] == 0 {
			ok: bool
			low, high, ok = main_stack_bounds()
			if !ok { low, high = thread_stack_bounds() }
			thread_stack = {low, high}
		}
		return thread_stack[0], thread_stack[1]
	}
	@(private = "file") FUTEX_WAIT_PRIVATE, FUTEX_WAKE_PRIVATE :: uintptr(128), uintptr(129)
	@(private = "file") futex_wait :: proc "contextless" (at: ^u32, expected: u32, ns: i64) {
		limit := [2]i64{ns / 1e9, ns % 1e9}
		intrinsics.syscall(SYS_FUTEX, uintptr(at), FUTEX_WAIT_PRIVATE, uintptr(expected), ns > 0 ? uintptr(&limit) : 0)
	}
	@(private = "file") futex_wake :: proc "contextless" (at: ^u32, all: bool) {
		intrinsics.syscall(SYS_FUTEX, uintptr(at), FUTEX_WAKE_PRIVATE, all ? uintptr(max(i32)) : 1)
	}
}

when EMBED { @(thread_local) stack_override: [2]uintptr }

Thread_Entry :: #type proc "c" (data: rawptr) -> rawptr

Lock :: distinct u32
Signal :: distinct u32

lock :: proc "contextless" (l: ^Lock) {
	if _, free := intrinsics.atomic_compare_exchange_strong(l, 0, 1); free { return }
	for intrinsics.atomic_exchange(l, 2) != 0 { futex_wait((^u32)(l), 2, 0) }
}
unlock :: proc "contextless" (l: ^Lock) { if intrinsics.atomic_exchange(l, 0) == 2 { futex_wake((^u32)(l), false) } }

@(deferred_in = unlock)
lock_scope :: proc "contextless" (l: ^Lock) { lock(l) }

signal_wait :: proc "contextless" (s: ^Signal, l: ^Lock, ns: i64 = 0) { signal_wait_since(s, intrinsics.atomic_load(s), l, ns) }
signal_wait_since :: proc "contextless" (s: ^Signal, seen: Signal, l: ^Lock, ns: i64) {
	unlock(l)
	futex_wait((^u32)(s), u32(seen), ns)
	lock(l)
}
signal_all :: proc "contextless" (s: ^Signal) {
	intrinsics.atomic_add(s, 1)
	futex_wake((^u32)(s), true)
}

@(private = "file", default_calling_convention = "c")
foreign platform_c {
	@(link_name = "open")  c_open  :: proc(path: cstring, flags: i32, #c_vararg args: ..any) -> i32 ---
	@(link_name = "close") c_close :: proc(fd: i32) -> i32 ---
	@(link_name = "read")  c_read  :: proc(fd: i32, buf: rawptr, n: uint) -> int ---
	@(link_name = "lseek") c_lseek :: proc(fd: i32, offset: i64, whence: i32) -> int ---
	@(link_name = "write") c_write :: proc(fd: i32, buf: rawptr, n: uint) -> int ---
	mmap   :: proc(addr: uintptr, len: uint, prot, flags, fd: i32, off: i64) -> uintptr ---
	munmap :: proc(addr: uintptr, len: uint) -> i32 ---
	@(link_name = "exit")  c_exit  :: proc(code: i32) -> ! ---
}

@(private = "file") PROT_READ_WRITE :: i32(3)
@(private = "file") MAP_PRIVATE_ANON_NORESERVE :: i32(0x1042) when ODIN_OS == .Darwin else i32(0x4022)
@(private = "file") MAP_FIXED :: i32(0x10)

pages_map :: proc "contextless" (n: uint, at: uintptr = 0) -> uintptr {
	p := mmap(at, n, PROT_READ_WRITE, MAP_PRIVATE_ANON_NORESERVE, -1, 0)
	return p == ~uintptr(0) ? 0 : p
}
pages_unmap :: proc "contextless" (at: uintptr, n: uint) { munmap(at, n) }
pages_clear :: proc "contextless" (at: uintptr, n: uint) -> bool { return mmap(at, n, PROT_READ_WRITE, MAP_PRIVATE_ANON_NORESERVE | MAP_FIXED, -1, 0) == at }

when ODIN_OS == .Linux {
	@(private = "file") SYS_MADVISE :: uintptr(28) when ODIN_ARCH == .amd64 else uintptr(233)
	@(private = "file") MADV_POPULATE_WRITE :: uintptr(23)
	pages_touch :: proc "contextless" (at: uintptr, n: uint) { intrinsics.syscall(SYS_MADVISE, at, uintptr(n), MADV_POPULATE_WRITE) }
} else {
	pages_touch :: #force_inline proc "contextless" (at: uintptr, n: uint) {}
}

CLEAR_BY_PAGES :: 16 << 20
memory_clear :: proc "contextless" (p: rawptr, n: int) {
	PAGE :: uintptr(16 << 10)
	at, end := uintptr(p), uintptr(p) + uintptr(n)
	from, to := (at + PAGE - 1) &~ (PAGE - 1), end &~ (PAGE - 1)
	if n < CLEAR_BY_PAGES || !pages_clear(from, uint(to - from)) {
		intrinsics.mem_zero(p, n)
		return
	}
	intrinsics.mem_zero(p, int(from - at))
	intrinsics.mem_zero(rawptr(to), int(end - to))
}

STDIN, STDOUT, STDERR :: 0, 1, 2
READ_CHUNK :: 32 << 10
@(private = "file") SEEK_SET, SEEK_END :: i32(0), i32(2)

sys_exit :: proc "contextless" (code: int) -> ! { c_exit(i32(code)) }

sys_read :: proc "contextless" (fd: int, buf: []u8) -> int { return c_read(i32(fd), raw_data(buf), uint(len(buf))) }

sys_write :: proc "contextless" (fd: int, parts: ..string) -> bool {
	for part in parts {
		rest := part
		for len(rest) > 0 {
			n := c_write(i32(fd), raw_data(rest), uint(len(rest)))
			if n <= 0 { return false }
			rest = rest[n:]
		}
	}
	return true
}

read_file :: proc(path: string, allocator := context.allocator) -> (text: string, ok: bool) {
	name := make([]u8, len(path) + 1)
	defer delete(name)
	copy(name, path)
	fd := c_open(cstring(raw_data(name)), 0)
	if fd < 0 { return }
	defer c_close(fd)
	size := c_lseek(fd, 0, SEEK_END)
	c_lseek(fd, 0, SEEK_SET)
	data, _ := runtime.mem_alloc_non_zeroed(size > 0 ? size + 1 : READ_CHUNK / 4, 1, allocator)
	used := 0
	for {
		n := sys_read(int(fd), data[used:])
		if n < 0 {
			delete(data, allocator)
			return
		}
		if n == 0 { return string(data[:used]), true }
		used += n
		if used == len(data) {
			grown := make([]u8, len(data) * 2, allocator)
			copy(grown, data)
			delete(data, allocator)
			data = grown
		}
	}
}

ARENA_CHUNK_MIN :: 8 << 10
ARENA_CHUNK_MAX :: 1 << 20
ARENA_MAP_MIN :: 128 << 10
ARENA_MAP_UNIT :: 16 << 10
ARENA_TOUCH :: 64 << 10
Arena_Chunk :: struct { prev: ^Arena_Chunk, size, used, touched: uintptr }
Arena_Mark :: struct { chunk: ^Arena_Chunk, at: uintptr }
Arena :: struct { chunk, spare: ^Arena_Chunk, at, end: uintptr, backing: runtime.Allocator, vm: ^VM, floor: ^uintptr }

arena_of :: proc(a: runtime.Allocator) -> ^Arena { return a.procedure == arena_proc ? (^Arena)(a.data) : nil }

@(private = "file") arena_account :: proc(a: ^Arena, bytes: int) {
	if a.vm == nil { return }
	gc_external(a.vm, bytes)
	h := &a.vm.heap
	h.passing += bytes
	if bytes < 0 { h.young = max(h.young + bytes, 0) }
	if h.passing < h.passing_counted {
		h.major_at -= (h.passing_counted - h.passing) * 2
		h.passing_counted = h.passing
	}
	if bytes < 0 || !a.vm.heap.refused && heap_claim(a.vm, 0) { return }
	if a.floor != nil { a.floor^ = max(uintptr) }
}

arena_allocator :: proc(a: ^Arena) -> runtime.Allocator {
	if a.backing.procedure == nil { a.backing = context.allocator }
	return {arena_proc, a}
}

@(private = "file") arena_release :: proc(a: ^Arena, c: ^Arena_Chunk) {
	arena_account(a, -int(c.size))
	if c.size >= ARENA_MAP_MIN { pages_unmap(uintptr(c), uint(c.size)) } else { free(c, a.backing) }
}

ARENAS_KEPT :: 2
GENS_KEPT :: 2
GEN_KEPT_BYTES :: 8 << 10
Compile_Cache :: struct { chunks: [ARENAS_KEPT]^Arena_Chunk, gens: [GENS_KEPT]^Gen, stacks: Parser_Stacks, active: int }

arena_destroy :: proc(a: ^Arena) {
	if a.spare != nil { arena_release(a, a.spare); a.spare = nil }
	if a.vm != nil && a.chunk != nil && a.backing == a.vm.ctx.allocator {
		first := a.chunk
		first.used = a.at
		for first.prev != nil { first = first.prev }
		for &kept in a.vm.compiler.chunks {
			if kept != nil || first.size != ARENA_CHUNK_MIN { continue }
			for a.chunk != first {
				prev := a.chunk.prev
				arena_release(a, a.chunk)
				a.chunk = prev
			}
			arena_account(a, -int(first.size))
			from := uintptr(first) + size_of(Arena_Chunk)
			runtime.mem_zero(rawptr(from), int(first.used - from))
			asan_poison(from, ARENA_CHUNK_MIN - size_of(Arena_Chunk))
			kept = first
			a^ = {}
			return
		}
	}
	for c := a.chunk; c != nil; {
		prev := c.prev
		arena_release(a, c)
		c = prev
	}
	a^ = {}
}

arena_mark :: proc(a: ^Arena) -> Arena_Mark {
	if a.chunk == nil { arena_take(a, 0, 1) }
	return {a.chunk, a.at}
}

arena_rewind :: proc(a: ^Arena, m: Arena_Mark) {
	used := a.at
	for a.chunk != m.chunk {
		c := a.chunk
		a.chunk = c.prev
		if a.spare == nil && c.size >= ARENA_MAP_MIN && c.size <= ARENA_CHUNK_MAX {
			from := uintptr(c) + size_of(Arena_Chunk)
			runtime.mem_zero(rawptr(from), int(used - from))
			a.spare = c
		} else { arena_release(a, c) }
		used = a.chunk.used
	}
	runtime.mem_zero(rawptr(m.at), int(used - m.at))
	a.at, a.end = m.at, uintptr(a.chunk) + a.chunk.touched
}

@(private = "file") arena_extend :: #force_no_inline proc(a: ^Arena, end: uintptr) -> bool {
	c := a.chunk
	if c == nil || end > uintptr(c) + c.size { return false }
	n := min((end - a.end + ARENA_TOUCH - 1) &~ (ARENA_TOUCH - 1), uintptr(c) + c.size - a.end)
	pages_touch(a.end, uint(n))
	a.end += n
	c.touched += n
	return true
}

arena_take :: #force_inline proc(a: ^Arena, size, align: int) -> [^]u8 {
	at := (a.at + uintptr(align - 1)) &~ uintptr(align - 1)
	if at + uintptr(size) > a.end || a.chunk == nil { return arena_take_slow(a, size, align) }
	a.at = at + uintptr(size)
	return ([^]u8)(at)
}

@(private = "file") arena_take_slow :: #force_no_inline proc(a: ^Arena, size, align: int) -> [^]u8 {
	at := (a.at + uintptr(align - 1)) &~ uintptr(align - 1)
	if (at + uintptr(size) > a.end || a.chunk == nil) && !arena_extend(a, at + uintptr(size)) {
		want := a.chunk == nil ? ARENA_CHUNK_MIN : min(int(a.chunk.size) * 2, ARENA_CHUNK_MAX)
		want = max(want, size + align + size_of(Arena_Chunk))
		c: ^Arena_Chunk
		if a.spare != nil && uintptr(want) <= a.spare.size {
			c, a.spare = a.spare, nil
			c.prev = a.chunk
			if a.chunk != nil { a.chunk.used = a.at }
			a.chunk, a.at, a.end = c, uintptr(c) + size_of(Arena_Chunk), uintptr(c) + c.touched
			return arena_take(a, size, align)
		}
		if a.chunk == nil && a.vm != nil && want == ARENA_CHUNK_MIN && a.backing == a.vm.ctx.allocator {
			for &kept in a.vm.compiler.chunks { if kept != nil { c, kept = kept, nil; break } }
			if c != nil { asan_unpoison(uintptr(c), ARENA_CHUNK_MIN) }
		}
		if c != nil {} else if want >= ARENA_MAP_MIN {
			want = (want + ARENA_MAP_UNIT - 1) &~ (ARENA_MAP_UNIT - 1)
			c = (^Arena_Chunk)(pages_map(uint(want)))
		} else {
			bytes, _ := runtime.mem_alloc_bytes(want, 16, a.backing)
			c = (^Arena_Chunk)(raw_data(bytes))
		}
		if c == nil { return nil }
		touched := uintptr(want)
		if want >= ARENA_MAP_MIN {
			touched = min(touched, (uintptr(size + align) + size_of(Arena_Chunk) + ARENA_TOUCH - 1) &~ (ARENA_TOUCH - 1))
			pages_touch(uintptr(c), uint(touched))
		}
		c^ = {a.chunk, uintptr(want), 0, touched}
		if a.chunk != nil { a.chunk.used = a.at }
		a.chunk = c
		arena_account(a, want)
		a.end = uintptr(c) + touched
		at = (uintptr(c) + size_of(Arena_Chunk) + uintptr(align - 1)) &~ uintptr(align - 1)
	}
	a.at = at + uintptr(size)
	return ([^]u8)(at)
}

arena_grow :: proc(a: ^Arena, old: rawptr, old_size, size, align: int) -> rawptr {
	if old == nil { return arena_take(a, size, align) }
	if size <= old_size { return old }
	if uintptr(old) + uintptr(old_size) == a.at && (uintptr(old) + uintptr(size) <= a.end || arena_extend(a, uintptr(old) + uintptr(size))) {
		a.at = uintptr(old) + uintptr(size)
		return old
	}
	p := arena_take(a, size, align)
	if p != nil { copy_bytes(p, ([^]u8)(old), old_size) }
	return p
}

@(private = "file") arena_proc :: proc(data: rawptr, mode: runtime.Allocator_Mode, size, align: int, old: rawptr, old_size: int, loc := #caller_location) -> ([]byte, runtime.Allocator_Error) {
	a := (^Arena)(data)
	#partial switch mode {
	case .Alloc, .Alloc_Non_Zeroed, .Resize, .Resize_Non_Zeroed:
		p := arena_grow(a, old, old_size, size, align)
		if p == nil { return nil, .Out_Of_Memory }
		return ([^]byte)(p)[:size], nil
	case .Free: return nil, nil
	case .Free_All:
		arena_destroy(a)
		return nil, nil
	case .Query_Features:
		(^runtime.Allocator_Mode_Set)(old)^ = {.Alloc, .Alloc_Non_Zeroed, .Resize, .Resize_Non_Zeroed, .Free, .Free_All, .Query_Features}
		return nil, nil
	}
	return nil, .Mode_Not_Implemented
}
