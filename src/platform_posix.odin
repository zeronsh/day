#+build !windows
package day

import "base:intrinsics"
import "core:c/libc"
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
		if p == nil { memory_lost("missing system symbol") }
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
	c_fma   :: proc "c" (x, y, z: f64) -> f64 { return lazy_c("fma", #type proc "c" (x, y, z: f64) -> f64)(x, y, z) }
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
		@(link_name = "fma")   c_fma   :: proc(x, y, z: f64) -> f64 ---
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
	futex_wait :: proc "contextless" (at: ^u32, expected: u32, ns: i64) {
		lazy_c("__ulock_wait2", #type proc "c" (op: u32, at: ^u32, expected, ns, extra: u64) -> i32)(UL_COMPARE_AND_WAIT, at, u64(expected), u64(ns), 0)
	}
	futex_wake :: proc "contextless" (at: ^u32, all: bool) {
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
			if low == 0 || high == low { return 0, 0 }
			thread_stack = {low, high}
		}
		return thread_stack[0], thread_stack[1]
	}
	@(private = "file") FUTEX_WAIT_PRIVATE, FUTEX_WAKE_PRIVATE :: uintptr(128), uintptr(129)
	futex_wait :: proc "contextless" (at: ^u32, expected: u32, ns: i64) {
		limit := [2]i64{ns / 1e9, ns % 1e9}
		intrinsics.syscall(SYS_FUTEX, uintptr(at), FUTEX_WAIT_PRIVATE, uintptr(expected), ns > 0 ? uintptr(&limit) : 0)
	}
	futex_wake :: proc "contextless" (at: ^u32, all: bool) {
		intrinsics.syscall(SYS_FUTEX, uintptr(at), FUTEX_WAKE_PRIVATE, all ? uintptr(max(i32)) : 1)
	}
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
	clock_gettime :: proc(clock: i32, out: ^[2]i64) -> i32 ---
}
@(default_calling_convention = "c")
foreign platform_c {
	_setjmp :: proc(buf: rawptr) -> i32 ---
	_longjmp :: proc(buf: rawptr, value: i32) -> ! ---
}

@(private = "file") PROT_READ_WRITE :: i32(3)
@(private = "file") MAP_PRIVATE_ANON_NORESERVE :: i32(0x1042) when ODIN_OS == .Darwin else i32(0x4022)
@(private = "file") MAP_FIXED :: i32(0x10)

pages_map :: proc "contextless" (n: uint, at: uintptr = 0) -> uintptr {
	p := mmap(at, n, PROT_READ_WRITE, MAP_PRIVATE_ANON_NORESERVE, -1, 0)
	return p == ~uintptr(0) ? 0 : p
}
pages_reserve :: #force_inline proc "contextless" (n: uint) -> uintptr { return pages_map(n) }
pages_commit :: #force_inline proc "contextless" (at: uintptr, n: uint) -> bool { return true }
pages_claim :: proc "contextless" (at: uintptr, n: uint) -> bool {
	p := pages_map(n, at)
	if p == at { return true }
	if p != 0 { pages_unmap(p, n) }
	return false
}
pages_unclaim :: #force_inline proc "contextless" (at: uintptr, n: uint) { pages_unmap(at, n) }
pages_unmap :: proc "contextless" (at: uintptr, n: uint) { munmap(at, n) }
when ODIN_OS == .Linux && ODIN_ARCH != .amd64 {
	@(private = "file") AT_PAGESZ :: uint(6)
	page_size :: #force_inline proc "contextless" () -> uintptr { return getauxval(AT_PAGESZ) }
	@(private = "file") MADV_NOHUGEPAGE :: uintptr(15)
	pages_keep_small :: proc "contextless" (at: uintptr, n: uint) {
		if page_size() > 4 << 10 { intrinsics.syscall(SYS_MADVISE, at, uintptr(n), MADV_NOHUGEPAGE) }
	}
} else {
	page_size :: #force_inline proc "contextless" () -> uintptr { return ODIN_ARCH == .amd64 ? 4 << 10 : 16 << 10 }
	pages_keep_small :: #force_inline proc "contextless" (at: uintptr, n: uint) {}
}
pages_retire :: proc "contextless" (at: uintptr, n: uint) { pages_renew(at, n) }
pages_renew :: proc "contextless" (at: uintptr, n: uint) -> bool { return mmap(at, n, PROT_READ_WRITE, MAP_PRIVATE_ANON_NORESERVE | MAP_FIXED, -1, 0) == at }

when ODIN_OS == .Linux {
	@(private = "file") SYS_MADVISE :: uintptr(28) when ODIN_ARCH == .amd64 else uintptr(233)
	@(private = "file") MADV_POPULATE_WRITE :: uintptr(23)
	pages_touch :: proc "contextless" (at: uintptr, n: uint) { intrinsics.syscall(SYS_MADVISE, at, uintptr(n), MADV_POPULATE_WRITE) }
} else {
	pages_touch :: #force_inline proc "contextless" (at: uintptr, n: uint) {}
}

sys_exit :: proc "contextless" (code: int) -> ! { c_exit(i32(code)) }

sys_read :: proc "contextless" (fd: int, buf: []u8) -> int { return c_read(i32(fd), raw_data(buf), uint(len(buf))) }

sys_write_some :: proc "contextless" (fd: int, text: string) -> int { return c_write(i32(fd), raw_data(text), uint(len(text))) }

@(private = "file") SEEK_SET, SEEK_END :: i32(0), i32(2)

sys_open :: proc "contextless" (path: cstring) -> (fd, size: int, ok: bool) {
	fd = int(c_open(path, 0))
	if fd < 0 { return }
	size = c_lseek(i32(fd), 0, SEEK_END)
	c_lseek(i32(fd), 0, SEEK_SET)
	return fd, size, true
}
sys_close :: proc "contextless" (fd: int) { c_close(i32(fd)) }

sys_wall_ms :: #force_inline proc "contextless" () -> i64 {
	ts: [2]i64 = ---
	clock_gettime(0, &ts)
	return ts[0] * 1000 + ts[1] / 1_000_000
}

sys_zone :: proc "contextless" (sec: i64) -> (offset: i32, name: string) {
	at := sec
	tm: libc.tm = ---
	if sys_localtime_r(&at, &tm) == nil { return 0, "" }
	return i32(tm.tm_gmtoff), string(cstring(tm.tm_zone))
}

Registers :: [64]u64
when ODIN_ARCH == .amd64 {
	@(private = "file") read_rbp :: asm() -> (r: u64) [ #preserve %rbp ] {
		mov r, %rbp
	}
}
registers_save :: #force_inline proc "contextless" (at: ^Registers) {
	_setjmp(at)
	when ODIN_ARCH == .amd64 { at[len(at) - 1] = read_rbp() }
}

Thread :: distinct rawptr
when EMBED {
	foreign import platform_embed "system:c"
	@(private = "file", default_calling_convention = "c")
	foreign platform_embed {
		pthread_attr_destroy :: proc(attr: rawptr) -> i32 ---
		pthread_sigmask :: proc(how: i32, set, old: rawptr) -> i32 ---
		pthread_atfork :: proc(begins, ends, made: Fork_Step) -> i32 ---
	}
	when !DAY_STATIC {
		@(private = "file", default_calling_convention = "c")
		foreign platform_embed {
			pthread_create :: proc(thread, attr: rawptr, entry: Thread_Entry, data: rawptr) -> i32 ---
			pthread_attr_init :: proc(attr: rawptr) -> i32 ---
			pthread_attr_setstacksize :: proc(attr: rawptr, size: uint) -> i32 ---
		}
	}
	@(private = "file") SIG_BLOCK :: i32(1) when ODIN_OS == .Darwin else i32(0)
	@(private = "file") SIG_SETMASK :: i32(3) when ODIN_OS == .Darwin else i32(2)

	sys_thread_open :: proc "contextless" (stack: uint, entry: Thread_Entry, data: rawptr) -> (t: Thread, ok: bool) {
		attr: [16]u64
		all, old: [16]u64
		for &word in all { word = ~u64(0) }
		pthread_attr_init(&attr)
		pthread_attr_setstacksize(&attr, stack)
		pthread_sigmask(SIG_BLOCK, &all, &old)
		ok = pthread_create(&t, &attr, entry, data) == 0
		pthread_sigmask(SIG_SETMASK, &old, nil)
		pthread_attr_destroy(&attr)
		return
	}
	sys_thread_join :: proc "contextless" (t: Thread) { posix.pthread_join(transmute(posix.pthread_t)t, nil) }
	sys_yield :: proc "contextless" () { posix.sched_yield() }
	sys_forks :: proc "contextless" (begins, ends, made: Fork_Step) -> bool { return pthread_atfork(begins, ends, made) == 0 }
	sys_process :: proc "contextless" () -> i32 { return i32(posix.getpid()) }
}
