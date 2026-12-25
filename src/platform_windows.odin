package day

import "base:intrinsics"
import "base:runtime"

foreign import platform_kernel "system:Kernel32.lib"
foreign import platform_sync "system:Synchronization.lib"
foreign import platform_crt "system:libucrt.lib"

@(default_calling_convention = "c")
foreign platform_crt {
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
	@(link_name = "_hypot") c_hypot :: proc(x, y: f64) -> f64 ---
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
	@(link_name = "__intrinsic_setjmp") c_setjmp :: proc(buf, frame: rawptr) -> i32 ---
	@(link_name = "longjmp") _longjmp :: proc(buf: rawptr, value: i32) -> ! ---
}
_setjmp :: #force_inline proc "contextless" (buf: rawptr) -> i32 { return c_setjmp(buf, nil) }

@(private = "file") System_Time :: struct { year, month, week_day, day, hour, minute, second, ms: u16 }
@(private = "file") Time_Zone :: struct {
	bias:          i32,
	standard_name: [32]u16,
	standard_date: System_Time,
	standard_bias: i32,
	daylight_name: [32]u16,
	daylight_date: System_Time,
	daylight_bias: i32,
	key:           [128]u16,
	fixed:         b8,
}

@(private = "file", default_calling_convention = "system")
foreign platform_kernel {
	VirtualAlloc :: proc(at: uintptr, n: uint, kind, protect: u32) -> uintptr ---
	VirtualFree :: proc(at: uintptr, n: uint, kind: u32) -> b32 ---
	GetCurrentThreadStackLimits :: proc(low, high: ^uintptr) ---
	RtlCaptureContext :: proc(at: rawptr) ---
	CreateThread :: proc(security: rawptr, stack: uint, entry: rawptr, data: rawptr, flags: u32, id: ^u32) -> rawptr ---
	WaitForSingleObject :: proc(handle: rawptr, ms: u32) -> u32 ---
	SwitchToThread :: proc() -> b32 ---
	Sleep :: proc(ms: u32) ---
	CloseHandle :: proc(handle: rawptr) -> b32 ---
	ExitProcess :: proc(code: u32) -> ! ---
	GetStdHandle :: proc(which: u32) -> rawptr ---
	GetConsoleMode :: proc(handle: rawptr, mode: ^u32) -> b32 ---
	WriteConsoleW :: proc(handle: rawptr, text: [^]u16, n: u32, written: ^u32, _: rawptr) -> b32 ---
	ReadFile :: proc(handle: rawptr, buf: rawptr, n: u32, got: ^u32, _: rawptr) -> b32 ---
	WriteFile :: proc(handle: rawptr, buf: rawptr, n: u32, put: ^u32, _: rawptr) -> b32 ---
	CreateFileW :: proc(path: [^]u16, access, share: u32, security: rawptr, how, flags: u32, template: rawptr) -> rawptr ---
	GetFileSizeEx :: proc(handle: rawptr, size: ^i64) -> b32 ---
	GetCurrentDirectoryW :: proc(n: u32, buf: [^]u16) -> u32 ---
	MultiByteToWideChar :: proc(page, flags: u32, from: rawptr, n: i32, to: [^]u16, cap: i32) -> i32 ---
	WideCharToMultiByte :: proc(page, flags: u32, from: cstring16, n: i32, to: [^]u8, cap: i32, _: cstring, _: ^b32) -> i32 ---
	GetSystemTimePreciseAsFileTime :: proc(at: ^u64) ---
	FileTimeToSystemTime :: proc(at: ^u64, out: ^System_Time) -> b32 ---
	SystemTimeToFileTime :: proc(at: ^System_Time, out: ^u64) -> b32 ---
	GetDynamicTimeZoneInformation :: proc(out: ^Time_Zone) -> u32 ---
	GetTimeZoneInformationForYear :: proc(year: u16, zone, out: ^Time_Zone) -> b32 ---
	SystemTimeToTzSpecificLocalTime :: proc(zone: ^Time_Zone, from, to: ^System_Time) -> b32 ---
}
@(private = "file", default_calling_convention = "system")
foreign platform_sync {
	WaitOnAddress :: proc(at, expected: rawptr, size: uint, ms: u32) -> b32 ---
	WakeByAddressSingle :: proc(at: rawptr) ---
	WakeByAddressAll :: proc(at: rawptr) ---
}

@(private = "file") MEM_COMMIT :: u32(0x1000)
@(private = "file") MEM_RESERVE :: u32(0x2000)
@(private = "file") MEM_DECOMMIT :: u32(0x4000)
@(private = "file") MEM_RELEASE :: u32(0x8000)
@(private = "file") PAGE_READWRITE :: u32(4)
@(private = "file") FOREVER :: ~u32(0)
@(private = "file") UTF8 :: u32(65001)
@(private = "file") PATH_MAX :: 32 << 10

native_stack_bounds :: proc "contextless" () -> (low, high: uintptr) {
	when EMBED { if stack_override[1] != 0 { return stack_override[0], stack_override[1] } }
	GetCurrentThreadStackLimits(&low, &high)
	return
}

@(private = "file") CONTEXT_BYTES :: 1232
Registers :: struct #align (16) { bytes: [CONTEXT_BYTES]u8 }
registers_save :: #force_inline proc "contextless" (at: rawptr) { RtlCaptureContext(at) }

Thread :: distinct rawptr
@(private = "file") STACK_SIZE_IS_RESERVATION :: u32(0x10000)
sys_thread_open :: proc "contextless" (stack: uint, entry: Thread_Entry, data: rawptr) -> (t: Thread, ok: bool) {
	t = Thread(CreateThread(nil, stack, rawptr(entry), data, STACK_SIZE_IS_RESERVATION, nil))
	return t, t != nil
}
sys_thread_join :: proc "contextless" (t: Thread) {
	WaitForSingleObject(rawptr(t), FOREVER)
	CloseHandle(rawptr(t))
}
sys_thread :: proc "contextless" (stack: uint, entry: Thread_Entry, data: rawptr) -> bool {
	t, ok := sys_thread_open(stack, entry, data)
	if ok { CloseHandle(rawptr(t)) }
	return ok
}
sys_yield :: proc "contextless" () { SwitchToThread() }
sys_forks :: proc "contextless" (begins, ends, made: Fork_Step) -> bool { return true }
sys_process :: proc "contextless" () -> i32 { return 1 }

@(private = "file") ms_round_up :: proc "contextless" (ns: i64) -> u32 { return u32(clamp((ns + 999_999) / 1_000_000, 0, i64(FOREVER) - 1)) }
futex_wait :: proc "contextless" (at: ^u32, expected: u32, ns: i64) {
	expected := expected
	WaitOnAddress(at, &expected, size_of(u32), ns > 0 ? ms_round_up(ns) : FOREVER)
}
futex_wake :: proc "contextless" (at: ^u32, all: bool) { if all { WakeByAddressAll(at) } else { WakeByAddressSingle(at) } }
sys_nanosleep :: proc "contextless" (t: ^[2]i64) { Sleep(ms_round_up(t[0] * 1_000_000_000 + t[1])) }

pages_map :: proc "contextless" (n: uint, at: uintptr = 0) -> uintptr { return VirtualAlloc(at, n, MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE) }
pages_unmap :: proc "contextless" (at: uintptr, n: uint) { VirtualFree(at, 0, MEM_RELEASE) }
pages_reserve :: proc "contextless" (n: uint) -> uintptr { return VirtualAlloc(0, n, MEM_RESERVE, PAGE_READWRITE) }
pages_commit :: proc "contextless" (at: uintptr, n: uint) -> bool { return VirtualAlloc(at, n, MEM_COMMIT, PAGE_READWRITE) != 0 }
pages_claim :: proc "contextless" (at: uintptr, n: uint) -> bool { return pages_commit(at, n) }
pages_unclaim :: proc "contextless" (at: uintptr, n: uint) { VirtualFree(at, n, MEM_DECOMMIT) }
page_size :: #force_inline proc "contextless" () -> uintptr { return 4 << 10 }
pages_renew :: proc "contextless" (at: uintptr, n: uint) -> bool {
	if !VirtualFree(at, n, MEM_DECOMMIT) { return false }
	if !pages_commit(at, n) { memory_lost("out of memory") }
	return true
}
pages_retire :: proc "contextless" (at: uintptr, n: uint) { VirtualFree(at, n, MEM_DECOMMIT) }
pages_touch :: #force_inline proc "contextless" (at: uintptr, n: uint) {}

@(private = "file") handle_of :: proc "contextless" (fd: int) -> rawptr {
	return fd <= STDERR ? GetStdHandle(~u32(9 + fd)) : rawptr(uintptr(fd))
}

sys_exit :: proc "contextless" (code: int) -> ! { ExitProcess(u32(code)) }

sys_read :: proc "contextless" (fd: int, buf: []u8) -> int {
	n: u32
	if ReadFile(handle_of(fd), raw_data(buf), u32(min(len(buf), 1 << 30)), &n, nil) { return int(n) }
	return fd == STDIN ? 0 : -1
}

@(private = "file") CONSOLE_PART :: 2048
sys_write_some :: proc "contextless" (fd: int, text: string) -> int {
	handle := handle_of(fd)
	n: u32
	if GetConsoleMode(handle, &n) {
		part := min(len(text), CONSOLE_PART)
		if part < len(text) { for part > CONSOLE_PART - 4 && text[part] & 0xc0 == 0x80 { part -= 1 } }
		wide: [CONSOLE_PART]u16 = ---
		units := MultiByteToWideChar(UTF8, 0, raw_data(text), i32(part), &wide[0], CONSOLE_PART)
		return WriteConsoleW(handle, &wide[0], u32(units), &n, nil) ? part : -1
	}
	return WriteFile(handle, raw_data(text), u32(min(len(text), 1 << 30)), &n, nil) ? int(n) : -1
}

@(private = "file") GENERIC_READ :: u32(0x8000_0000)
@(private = "file") SHARE_ALL :: u32(7)
@(private = "file") OPEN_EXISTING :: u32(3)
@(private = "file") LONG_PATH :: 248

sys_open :: proc "contextless" (path: cstring) -> (fd, size: int, ok: bool) {
	Path :: struct { prefix: [4]u16, text: [PATH_MAX]u16 }
	wide := (^Path)(runtime.heap_alloc(size_of(Path), false))
	if wide == nil { return }
	defer runtime.heap_free(wide)
	n := MultiByteToWideChar(UTF8, 0, rawptr(path), -1, &wide.text[0], PATH_MAX)
	if n <= 0 { return }
	for &c in wide.text[:n] { if c == '/' { c = '\\' } }
	at := ([^]u16)(&wide.text[0])
	if n > LONG_PATH && wide.text[1] == ':' {
		wide.prefix = {'\\', '\\', '?', '\\'}
		at = &wide.prefix[0]
	}
	handle := CreateFileW(at, GENERIC_READ, SHARE_ALL, nil, OPEN_EXISTING, 0, nil)
	if handle == rawptr(~uintptr(0)) { return }
	bytes: i64
	GetFileSizeEx(handle, &bytes)
	return int(uintptr(handle)), int(bytes), true
}
sys_close :: proc "contextless" (fd: int) { CloseHandle(rawptr(uintptr(fd))) }

sys_getcwd :: proc "contextless" (buf: [^]u8, n: uint) -> cstring {
	wide: [1024]u16 = ---
	units := GetCurrentDirectoryW(len(wide), &wide[0])
	if units == 0 || units >= len(wide) { return nil }
	bytes := WideCharToMultiByte(UTF8, 0, cstring16(&wide[0]), -1, buf, i32(n), nil, nil)
	if bytes <= 0 { return nil }
	for &c in buf[:bytes] { if c == '\\' { c = '/' } }
	return cstring(buf)
}

@(private = "file") EPOCH_TICKS :: i64(116_444_736_000_000_000)
@(private = "file") TICKS_PER_SECOND :: i64(10_000_000)
@(private = "file") LAST_SECOND :: i64(900_000_000_000)

sys_wall_ms :: proc "contextless" () -> i64 {
	at: u64
	GetSystemTimePreciseAsFileTime(&at)
	return (i64(at) - EPOCH_TICKS) / 10_000
}

@(private = "file") zone_here: struct { using zone: Time_Zone, names: [2][128]u8, lock: Lock, ready: bool }

sys_tzset :: proc "contextless" () {
	lock_scope(&zone_here.lock)
	if zone_here.ready { return }
	GetDynamicTimeZoneInformation(&zone_here.zone)
	WideCharToMultiByte(UTF8, 0, cstring16(&zone_here.standard_name[0]), -1, &zone_here.names[0][0], len(zone_here.names[0]) - 1, nil, nil)
	WideCharToMultiByte(UTF8, 0, cstring16(&zone_here.daylight_name[0]), -1, &zone_here.names[1][0], len(zone_here.names[1]) - 1, nil, nil)
	zone_here.ready = true
}

@(private = "file", thread_local) zone_year: struct { zone: Time_Zone, year: u16 }
@(private = "file") zone_of_year :: proc "contextless" (year: u16) -> bool {
	if zone_year.year == year { return true }
	zone_year.year = 0
	if !GetTimeZoneInformationForYear(year, &zone_here.zone, &zone_year.zone) { return false }
	zone_year.year = year
	return true
}

sys_zone :: proc "contextless" (sec: i64) -> (offset: i32, name: string) {
	standard := -(zone_here.bias + zone_here.standard_bias) * 60
	offset = standard
	at := EPOCH_TICKS + sec * TICKS_PER_SECOND
	if sec > -EPOCH_TICKS / TICKS_PER_SECOND + 366 * 86_400 && sec < LAST_SECOND {
		utc, here: System_Time
		ticks, moved := u64(at), u64(0)
		if FileTimeToSystemTime(&ticks, &utc) && zone_of_year(utc.year) && SystemTimeToTzSpecificLocalTime(&zone_year.zone, &utc, &here) && SystemTimeToFileTime(&here, &moved) {
			offset = i32((i64(moved) - at) / TICKS_PER_SECOND)
		}
	}
	return offset, string(cstring(&zone_here.names[offset == standard ? 0 : 1][0]))
}
