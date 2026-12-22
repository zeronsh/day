package main

import "base:runtime"
import "core:strings"
import win "core:sys/windows"
import day "../../src"

arguments :: proc() -> []string {
	raw := runtime.args__.([]cstring16)[1:]
	args := make([]string, len(raw))
	for a, i in raw { args[i], _ = win.utf16_to_utf8(([^]u16)(a)[:len(a)], context.allocator) }
	return args
}

path_from :: proc(text: string) -> string {
	path, _ := strings.replace_all(text, "\\", "/", context.temp_allocator)
	return path_root(path) == 1 && path_root(path[1:]) == 3 ? path[1:] : path
}
path_shown :: proc(path: string) -> string {
	shown, _ := strings.replace_all(path, "/", "\\", context.temp_allocator)
	return shown
}
path_root :: proc(path: string) -> int {
	if len(path) >= 3 && path[1] == ':' && path[2] == '/' && (path[0] | 0x20) - 'a' < 26 { return 3 }
	if strings.has_prefix(path, "//") { return 2 }
	return strings.has_prefix(path, "/") ? 1 : 0
}
url_from :: proc(path: string) -> string { return path_root(path) == 3 ? strings.concatenate({"/", path}, context.temp_allocator) : path }

SIGNAL_CRASH :: 11
SIGNAL_TIMEOUT :: 14

@(private = "file") put_argument :: proc(out: ^strings.Builder, text: string) {
	strings.write_string(out, strings.builder_len(out^) > 0 ? " \"" : "\"")
	strings.write_string(out, text)
	strings.write_byte(out, '"')
}

test262_isolate :: proc(vm: ^day.VM, line: string, job: Test262_Job) -> (kind: string, code: i32) {
	command := strings.builder_make()
	defer strings.builder_destroy(&command)
	arguments := runtime.args__.([]cstring16)
	for a, i in arguments {
		text, _ := win.utf16_to_utf8(([^]u16)(a)[:len(a)], context.temp_allocator)
		put_argument(&command, i == 1 ? "--test262-job" : text)
		if i == 1 { put_argument(&command, line) }
	}
	wide := win.utf8_to_wstring(strings.to_string(command), context.temp_allocator)
	output := win.GetStdHandle(win.STD_OUTPUT_HANDLE)
	win.SetHandleInformation(output, win.HANDLE_FLAG_INHERIT, win.HANDLE_FLAG_INHERIT)
	startup := win.STARTUPINFOW{cb = size_of(win.STARTUPINFOW), dwFlags = win.STARTF_USESTDHANDLES, hStdOutput = output, hStdError = output}
	process: win.PROCESS_INFORMATION
	if !win.CreateProcessW(nil, wide, nil, nil, true, 0, nil, nil, &startup, &process) { return "exit ", 2 }
	defer win.CloseHandle(process.hProcess)
	win.CloseHandle(process.hThread)
	if win.WaitForSingleObject(process.hProcess, u32(job.seconds) * 1000) != win.WAIT_OBJECT_0 {
		win.TerminateProcess(process.hProcess, 1)
		win.WaitForSingleObject(process.hProcess, win.INFINITE)
		return "signal ", SIGNAL_TIMEOUT
	}
	status: u32
	win.GetExitCodeProcess(process.hProcess, &status)
	if status > 255 { return "signal ", SIGNAL_CRASH }
	return "exit ", i32(status)
}

test262_single :: proc(line: string, preloads: []string) {
	vm := test262_preload(preloads)
	day.sys_exit(test262_run_job(vm, test262_job(strings.split(line, "\t"))) ? 0 : 1)
}
