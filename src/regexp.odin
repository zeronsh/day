package day

import "base:intrinsics"
import "base:runtime"
import "core:mem/virtual"

Regexp :: struct {
	flags:        Re_Flags,
	n_groups:     int,
	names:        []Re_Name,
	refs:         i32,
	has_backrefs: bool,
	pattern:      []u16,
	bytes:        int,
	programs:     [2][2]^Re_Program,
}

Re_Context :: struct {
	stack:     []u64,
	committed: int,
	arena:     virtual.Arena,
}

Re_Result :: enum u8 { No_Match, Match, Too_Complex }

re_compile :: proc(pattern: []u16, flags: Re_Flags) -> (re: ^Regexp, err: string) {
	arena: virtual.Arena
	defer virtual.arena_destroy(&arena)
	heap := context.allocator
	context.allocator = virtual.arena_allocator(&arena)
	ast, message := re_parse(pattern, flags)
	if message != "" { return nil, message }
	context.allocator = heap
	re = new(Regexp)
	re.flags = flags
	re.refs = 1
	re.n_groups = ast.n_groups
	re.has_backrefs = ast.has_backrefs
	re.pattern = make([]u16, len(pattern))
	copy(re.pattern, pattern)
	re.bytes = size_of(Regexp) + len(pattern) * 2
	if len(ast.names) > 0 {
		re.names = make([]Re_Name, len(ast.names))
		for n, i in ast.names {
			text := make([]u8, len(n.name))
			copy(text, n.name)
			re.names[i] = {string(text), n.group}
			re.bytes += size_of(Re_Name) + len(text)
		}
	}
	return re, ""
}

re_retain :: proc "contextless" (re: ^Regexp) -> ^Regexp {
	re.refs += 1
	return re
}

re_release :: proc(re: ^Regexp) {
	re.refs -= 1
	if re.refs > 0 { return }
	for row in re.programs { for program in row { free(program) } }
	for n in re.names { delete(n.name) }
	delete(re.names)
	delete(re.pattern)
	free(re)
}

re_exec :: proc "contextless" (ctx: ^Re_Context, re: ^Regexp, input: Str_View, start: int, sticky: bool, captures: []i32) -> Re_Result {
	todo("re_exec")
}

Re_Program :: struct { bytes: int }
Re_First :: struct { bits: [4]u64, wide, end, nullable: bool }
_ :: intrinsics
_ :: runtime
