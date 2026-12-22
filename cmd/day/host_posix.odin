#+build !windows
package main

import "base:runtime"
import "core:strings"
import day "../../src"

arguments :: proc() -> []string {
	raw := runtime.args__.([]cstring)[1:]
	args := make([]string, len(raw))
	for a, i in raw { args[i] = string(a) }
	return args
}

path_from :: proc(text: string) -> string { return text }
path_shown :: proc(path: string) -> string { return path }
path_root :: proc(path: string) -> int { return strings.has_prefix(path, "/") ? 1 : 0 }
url_from :: proc(path: string) -> string { return path }

test262_isolate :: proc(vm: ^day.VM, line: string, job: Test262_Job) -> (kind: string, code: i32) {
	pid := sys_fork()
	if pid == 0 {
		sys_dup2(day.STDOUT, day.STDERR)
		sys_alarm(u32(job.seconds))
		sys_quit(test262_run_job(vm, job) ? 0 : 1)
	}
	status: i32
	sys_waitpid(pid, &status, 0)
	if status & 0x7f != 0 { return "signal ", status & 0x7f }
	return "exit ", status >> 8 & 0xff
}

when !day.DAY_STATIC {
	sys_fork    :: proc() -> i32 { return day.lazy_c("fork", #type proc "c" () -> i32)() }
	sys_dup2    :: proc(from, to: i32) { day.lazy_c("dup2", #type proc "c" (from, to: i32) -> i32)(from, to) }
	sys_alarm   :: proc(seconds: u32) { day.lazy_c("alarm", #type proc "c" (seconds: u32) -> u32)(seconds) }
	sys_quit    :: proc(code: i32) { day.lazy_c("_exit", #type proc "c" (code: i32))(code) }
	sys_waitpid :: proc(pid: i32, status: ^i32, options: i32) { day.lazy_c("waitpid", #type proc "c" (pid: i32, status: ^i32, options: i32) -> i32)(pid, status, options) }
} else {
	foreign import libc "system:c"
	@(default_calling_convention = "c")
	foreign libc {
		@(link_name = "fork")    sys_fork    :: proc() -> i32 ---
		@(link_name = "dup2")    sys_dup2    :: proc(from, to: i32) -> i32 ---
		@(link_name = "alarm")   sys_alarm   :: proc(seconds: u32) -> u32 ---
		@(link_name = "_exit")   sys_quit    :: proc(code: i32) ---
		@(link_name = "waitpid") sys_waitpid :: proc(pid: i32, status: ^i32, options: i32) -> i32 ---
	}
}
