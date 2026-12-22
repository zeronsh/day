package main

import "core:strings"
import day "../../src"

FILE_URL :: "file://"

modules_init :: proc(vm: ^day.VM) { vm.modules.host = {module_path, module_text, module_meta} }

module_path :: proc(vm: ^day.VM, specifier, referrer: string) -> (path: string, ok: bool) {
	spec := specifier
	if strings.has_prefix(spec, FILE_URL) { spec = percent_decode(spec[len(FILE_URL):]) }
	spec = path_from(spec)
	if path_root(spec) == 0 {
		if referrer != "" && !strings.has_prefix(spec, "./") && !strings.has_prefix(spec, "../") && spec != "." && spec != ".." { return }
		dir := referrer[:strings.last_index_byte(referrer, '/') + 1]
		if path_root(dir) == 0 {
			buf: [4096]u8
			cwd := string(day.sys_getcwd(&buf[0], len(buf)))
			if cwd == "" { return }
			dir = strings.concatenate({cwd, "/", dir}, context.temp_allocator)
		}
		spec = strings.concatenate({dir, spec}, context.temp_allocator)
	}
	return clean_path(spec), true
}

clean_path :: proc(path: string) -> string {
	out := make([dynamic]u8, 0, len(path))
	root := max(path_root(path), 1) - 1
	append(&out, path[:root])
	rest := path[root:]
	for part in strings.split_iterator(&rest, "/") {
		switch part {
		case "", ".":
		case "..": resize(&out, max(strings.last_index_byte(string(out[:]), '/'), root))
		case:
			day.append_one(&out, '/')
			append(&out, part)
		}
	}
	if len(out) == root { day.append_one(&out, '/') }
	return string(out[:])
}

module_text :: proc(vm: ^day.VM, name, type: string) -> (text: string, m: ^day.Module, ok: bool) {
	text = day.read_file(name) or_return
	if type != "" || !day.is_image(text) { return text, nil, true }
	defer delete(text)
	_, m = day.image_load(vm, text, {}) or_return
	if m == nil { day.throw_type(vm, "Compiled script '%s' was loaded as a module", name) }
	return "", m, m != nil
}

module_meta :: proc(vm: ^day.VM, name: string, meta: ^day.Object) {
	put :: proc(vm: ^day.VM, meta: ^day.Object, key, value: string) {
		day.put(vm, meta, day.atom(vm, key), day.from_cell(day.str_from_utf8(vm, value)))
	}
	put(vm, meta, "url", strings.concatenate({FILE_URL, percent_encode(url_from(name))}, context.temp_allocator))
	put(vm, meta, "filename", path_shown(name))
	put(vm, meta, "dirname", path_shown(name[:max(strings.last_index_byte(name, '/'), path_root(name))]))
}

percent_encode :: proc(path: string) -> string {
	HEX := "0123456789ABCDEF"
	out := make([dynamic]u8, context.temp_allocator)
	for i in 0 ..< len(path) {
		c := path[i]
		switch c {
		case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '/', '-', '_', '.', '!', '~', '*', '\'', '(', ')', ';', ',', '&', '=', '+', '$', '@', ':': day.append_one(&out, c)
		case: append(&out, '%', HEX[c >> 4], HEX[c & 15])
		}
	}
	return string(out[:])
}

percent_decode :: proc(url: string) -> string {
	digit :: proc(c: u8) -> int {
		switch c {
		case '0' ..= '9': return int(c - '0')
		case 'a' ..= 'f': return int(c - 'a') + 10
		case 'A' ..= 'F': return int(c - 'A') + 10
		}
		return -1
	}
	out := make([dynamic]u8, context.temp_allocator)
	for i := 0; i < len(url); i += 1 {
		if url[i] == '%' && i + 2 < len(url) {
			hi, lo := digit(url[i + 1]), digit(url[i + 2])
			if hi >= 0 && lo >= 0 {
				day.append_one(&out, u8(hi << 4 | lo))
				i += 2
				continue
			}
		}
		day.append_one(&out, url[i])
	}
	return string(out[:])
}

run_module :: proc(vm: ^day.VM, path: string) -> bool {
	return finish_module(vm, day.module_main(vm, path) or_return)
}

finish_module :: proc(vm: ^day.VM, main: ^day.Promise) -> bool {
	run_event_loop(vm) or_return
	switch main.state {
	case .Fulfilled: return true
	case .Rejected:
		vm.exception = main.value
		return false
	case .Pending:
	}
	day.throw_value(vm, day.from_cell(day.str_from_utf8(vm, "Top-level await never settled")))
	return false
}
