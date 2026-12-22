package quickjs

import "base:runtime"
import "core:strings"
import day "../../src"

Module :: day.Module

Loader :: struct {
	normalize:       rawptr,
	load:            rawptr,
	check:           proc "c" (ctx: ^Context, opaque: rawptr, attributes: JSValue) -> i32,
	opaque:          rawptr,
	normalize_attrs: bool,
	load_attrs:      bool,
}
Normalize :: #type proc "c" (ctx: ^Context, base, name: cstring, opaque: rawptr) -> cstring
Normalize_Attrs :: #type proc "c" (ctx: ^Context, base, name: cstring, attributes: JSValue, opaque: rawptr) -> cstring
Load :: #type proc "c" (ctx: ^Context, name: cstring, opaque: rawptr) -> ^Module
Load_Attrs :: #type proc "c" (ctx: ^Context, name: cstring, opaque: rawptr, attributes: JSValue) -> ^Module
Module_Init :: #type proc "c" (ctx: ^Context, m: ^Module) -> i32

EVAL_MODULE :: i32(1)
EVAL_TYPE :: i32(3)
EVAL_STRICT :: i32(1 << 3)
EVAL_COMPILE_ONLY :: i32(1 << 5)
EVAL_ASYNC :: i32(1 << 7)

@(export, link_name = "JS_SetModuleLoaderFunc")
set_module_loader :: proc "c" (rt: ^Runtime, normalize, load, opaque: rawptr) { rt.loader = {normalize = normalize, load = load, opaque = opaque} }

@(export, link_name = "JS_SetModuleLoaderFunc2")
set_module_loader_attrs :: proc "c" (rt: ^Runtime, normalize, load: rawptr, check: proc "c" (ctx: ^Context, opaque: rawptr, attributes: JSValue) -> i32, opaque: rawptr) {
	rt.loader = {normalize = normalize, load = load, check = check, opaque = opaque, load_attrs = true}
}

@(export, link_name = "JS_SetModuleNormalizeFunc2")
set_module_normalize_attrs :: proc "c" (rt: ^Runtime, normalize: rawptr) { rt.loader.normalize, rt.loader.normalize_attrs = normalize, true }

relative_name :: proc(base, name: string) -> string {
	if !strings.has_prefix(name, "./") && !strings.has_prefix(name, "../") { return strings.clone(name) }
	folder, rest := base[:max(strings.last_index_byte(base, '/'), 0)], name
	for {
		if strings.has_prefix(rest, "./") {
			rest = rest[2:]
			continue
		}
		last := folder[strings.last_index_byte(folder, '/') + 1:]
		if !strings.has_prefix(rest, "../") || last == "" || last == "." || last == ".." { break }
		folder = folder[:max(len(folder) - len(last) - 1, 0)]
		rest = rest[3:]
	}
	return folder == "" ? strings.clone(rest) : strings.concatenate({folder, "/", rest})
}

module_name :: proc(ctx: ^Context, base, specifier: string, attributes: JSValue) -> (name: string, ok: bool) {
	l := &ctx.rt.loader
	if l.normalize == nil { return relative_name(base, specifier), true }
	a, b := strings.clone_to_cstring(base), strings.clone_to_cstring(specifier)
	defer { delete(a); delete(b) }
	text := l.normalize_attrs ? Normalize_Attrs(l.normalize)(ctx, a, b, attributes, l.opaque) : Normalize(l.normalize)(ctx, a, b, l.opaque)
	if text == nil {
		if ctx.vm.exception == day.EMPTY { day.throw_reference(ctx.vm, "could not resolve module '%s'", specifier) }
		return "", false
	}
	defer js_free(ctx, rawptr(text))
	return strings.clone(string(text)), true
}

attributes_open :: proc(vm: ^VM, attrs: day.Module_Attributes) -> (object: ^Object, id: string) {
	switch list in attrs {
	case [][2]string:
		if len(list) == 0 { return nil, "" }
		object = day.new_object(vm, vm.protos[.Object])
		for pair in list { day.put(vm, object, day.atom(vm, pair[0]), day.from_cell(day.str_from_utf8(vm, pair[1]))) }
	case ^Object: object = list
	}
	if object == nil { return nil, "" }
	text := strings.builder_make()
	keys := day.own_keys(vm, object, .Strings) or_else day.new_array(vm, 0)
	for i in 0 ..< int(day.elem_hdr(keys).len) {
		key := day.to_key(vm, keys.bf[i]) or_else vm.names.empty
		value := day.to_str(vm, day.get(vm, day.from_cell(object), key) or_else day.UNDEFINED) or_else day.str_empty(vm)
		strings.write_string(&text, day.str_to_utf8(vm, day.as_string(keys.bf[i])))
		strings.write_byte(&text, '=')
		strings.write_string(&text, day.str_to_utf8(vm, value))
		strings.write_byte(&text, ';')
	}
	return object, strings.to_string(text)
}

module_requested :: proc(vm: ^VM, specifier, referrer: string, attrs: day.Module_Attributes) -> (m: ^Module, ok: bool) {
	rt := runtime_of(vm)
	ctx := context_first(rt)
	l := &rt.loader
	object, kind := attributes_open(vm, attrs)
	attributes := object == nil ? JS_UNDEFINED : JSValue{u64(uintptr(object)), TAG_OBJECT}
	if l.check != nil && object != nil && l.check(ctx, l.opaque, attributes) < 0 { return nil, false }
	name := module_name(ctx, referrer, specifier, attributes) or_return
	defer delete(name)
	if known, found := vm.modules.registry[{name, kind}]; found { return known, true }
	if l.load == nil {
		day.throw_reference(vm, "could not load module '%s'", name)
		return nil, false
	}
	text := strings.clone_to_cstring(name)
	defer delete(text)
	m = l.load_attrs ? Load_Attrs(l.load)(ctx, text, l.opaque, attributes) : Load(l.load)(ctx, text, l.opaque)
	if m == nil {
		if vm.exception == day.EMPTY { day.throw_reference(vm, "could not load module '%s'", name) }
		return nil, false
	}
	if (day.Module_Id{name, kind}) not_in vm.modules.registry { vm.modules.registry[{strings.clone(name), kind}] = m }
	return m, true
}

module_register :: proc(vm: ^VM, m: ^Module) { if m.id not_in vm.modules.registry { vm.modules.registry[m.id] = m } }

text_own :: proc(name: string, source: [^]u8, length: uint) -> (label, text: string) {
	block := make([]u8, int(length) + len(name))
	copy(block, source[:length])
	copy(block[length:], name)
	return string(block[length:]), string(block[:length])
}

module_js :: proc "contextless" (m: ^Module) -> JSValue { return {u64(uintptr(m)), TAG_MODULE} }

module_compile :: proc(ctx: ^Context, name: string, source: [^]u8, length: uint) -> (m: ^Module, ok: bool) {
	label, text := text_own(name, source, length)
	m = day.module_from_source(ctx.vm, label, text) or_return
	module_register(ctx.vm, m)
	return m, true
}

module_evaluated :: proc(ctx: ^Context, m: ^Module) -> JSValue {
	p, ok := day.module_run(ctx.vm, m)
	return own_result(ctx, day.from_cell(p), ok)
}

script_run :: proc "contextless" (ctx: ^Context, code: ^day.Code, this: Value) -> (Value, bool) { return day.call(ctx.vm, day.from_cell(day.new_closure(ctx.vm, code)), this) }

async_result :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	out := day.new_object(vm, vm.protos[.Object])
	day.put(vm, out, vm.names.value, day.arg(args, argc, 0))
	day.put(vm, out, vm.names.done, day.FALSE)
	return day.from_cell(out), true
}

script_async :: proc "contextless" (ctx: ^Context, code: ^day.Code) -> JSValue {
	vm := ctx.vm
	v, ok := script_run(ctx, code, day.UNDEFINED)
	p: ^day.Promise
	if ok && .Async in code.cflags { p = (^day.Promise)(day.as_object(v)) } else {
		p = day.promise_new(vm)
		if ok { day.promise_fulfill(vm, p, v) } else {
			if vm.embed.stopping { return JS_EXCEPTION }
			day.promise_reject(vm, p, day.take_exception(vm))
		}
	}
	wrap := day.anonymous_native(vm, 1, async_result)
	return own_result(ctx, day.promise_then(vm, p, day.from_cell(wrap), day.UNDEFINED))
}

evaluate :: proc "contextless" (ctx: ^Context, this: Value, source: [^]u8, length: uint, name: cstring, flags: i32) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	vm := ctx.vm
	context = vm.ctx
	if length > uint(max(i32)) || !day.heap_ok(vm) || !day.heap_require(vm, int(length)) { return JS_EXCEPTION }
	label := name == nil ? "<input>" : string(name)
	if flags & EVAL_TYPE == EVAL_MODULE {
		m, ok := module_compile(ctx, label, source, length)
		if !ok { return JS_EXCEPTION }
		return flags & EVAL_COMPILE_ONLY != 0 ? module_js(m) : module_evaluated(ctx, m)
	}
	kept, text := text_own(label, source, length)
	code, ok := day.compile_source(vm, kept, text, {goal = .Script, strict = flags & EVAL_STRICT != 0, allow_await = flags & EVAL_ASYNC != 0}, true)
	if !ok { return JS_EXCEPTION }
	if flags & EVAL_COMPILE_ONLY != 0 { return own(ctx, day.from_cell(code)) }
	if flags & EVAL_ASYNC != 0 { return script_async(ctx, code) }
	return own_result(ctx, script_run(ctx, code, this))
}

@(export, link_name = "JS_Eval")
eval :: proc "c" (ctx: ^Context, source: [^]u8, length: uint, name: cstring, flags: i32) -> JSValue { return evaluate(ctx, day.UNDEFINED, source, length, name, flags) }

Eval_Options :: struct { version, flags: i32, name: cstring, line: i32 }

@(export, link_name = "JS_Eval2")
eval_options :: proc "c" (ctx: ^Context, source: [^]u8, length: uint, options: ^Eval_Options) -> JSValue { return evaluate(ctx, day.UNDEFINED, source, length, options.name, options.flags) }

@(export, link_name = "JS_EvalFunction")
eval_function :: proc "c" (ctx: ^Context, v: JSValue) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	context = ctx.vm.ctx
	if tag_of(v) == TAG_MODULE { return module_evaluated(ctx, (^Module)(uintptr(v.u))) }
	code := take(ctx, v)
	if tag_of(v) != TAG_BYTECODE { return thrown(ctx, day.throw_type(ctx.vm, "bytecode function expected")) }
	return own_result(ctx, script_run(ctx, (^day.Code)(day.as_cell(code)), day.UNDEFINED))
}

@(export, link_name = "JS_ResolveModule")
resolve_module :: proc "c" (ctx: ^Context, v: JSValue) -> i32 {
	if tag_of(v) != TAG_MODULE { return 0 }
	enter(ctx.rt); defer leave(ctx.rt)
	context = ctx.vm.ctx
	return day.module_load(ctx.vm, (^Module)(uintptr(v.u))) ? 0 : -1
}

@(export, link_name = "JS_LoadModule")
load_module :: proc "c" (ctx: ^Context, base, name: cstring, attributes: JSValue) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	vm := ctx.vm
	context = vm.ctx
	m, ok := module_requested(vm, string(name), base == nil ? "" : string(base), object_of(attributes))
	p: ^day.Promise
	if ok { p, ok = day.module_import(vm, m) }
	if !ok {
		p = day.promise_new(vm)
		day.promise_reject(vm, p, day.take_exception(vm))
	}
	return own(ctx, day.from_cell(p))
}

@(export, link_name = "JS_GetScriptOrModuleName")
get_script_or_module_name :: proc "c" (ctx: ^Context, levels: i32) -> JSAtom {
	vm := ctx.vm
	r := vm.base
	for i := i32(1); i < levels && r != nil; i += 1 { r = day.caller_frame(vm, r).base }
	if r == nil { return ATOM_NULL }
	enter(ctx.rt); defer leave(ctx.rt)
	return atom_own(ctx.rt, day.atom(vm, day.source_path(day.frame_code(r).source)))
}

@(export, link_name = "JS_GetModuleName")
get_module_name :: proc "c" (ctx: ^Context, m: ^Module) -> JSAtom {
	enter(ctx.rt); defer leave(ctx.rt)
	return m == nil ? ATOM_NULL : atom_own(ctx.rt, day.atom(ctx.vm, m.id.name))
}

@(export, link_name = "JS_GetModuleNamespace")
get_module_namespace :: proc "c" (ctx: ^Context, m: ^Module) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	context = ctx.vm.ctx
	return own(ctx, day.from_cell(day.module_namespace(ctx.vm, m)))
}

@(export, link_name = "JS_GetImportMeta")
get_import_meta :: proc "c" (ctx: ^Context, m: ^Module) -> JSValue {
	enter(ctx.rt); defer leave(ctx.rt)
	vm := ctx.vm
	if m.meta == nil {
		m.meta = day.new_object(vm, nil)
		day.module_root(vm, day.from_cell(m.meta))
	}
	return own(ctx, day.from_cell(m.meta))
}

module_native_run :: proc(vm: ^VM, m: ^Module) -> bool {
	rt := runtime_of(vm)
	ctx := context_first(rt)
	if Module_Init(m.native.init)(ctx, m) >= 0 { return true }
	_, _ = failed(ctx)
	return false
}

@(export, link_name = "JS_NewCModule")
new_c_module :: proc "c" (ctx: ^Context, name: cstring, init: Module_Init) -> ^Module {
	enter(ctx.rt); defer leave(ctx.rt)
	context = ctx.vm.ctx
	m := day.module_add(ctx.vm, {name = string(name)}, new(day.Module_Info))
	m.loaded = true
	m.native.run, m.native.init = module_native_run, rawptr(init)
	module_register(ctx.vm, m)
	return m
}

@(export, link_name = "JS_AddModuleExport")
add_module_export :: proc "c" (ctx: ^Context, m: ^Module, name: cstring) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	context = ctx.vm.ctx
	info := m.info
	key := day.module_key(ctx.vm, string(name))
	if key in info.exported { return 0 }
	slot := day.module_slot(ctx.vm, info, string(name), day.UNDEFINED)
	day.module_slot_const(info, slot)
	info.exported[key] = len(info.exports)
	append(&info.exports, day.Module_Export{kind = .Local, name = key, slot = slot})
	return 0
}

@(export, link_name = "JS_SetModuleExport")
set_module_export :: proc "c" (ctx: ^Context, m: ^Module, name: cstring, v: JSValue) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	context = ctx.vm.ctx
	value := take(ctx, v)
	i, found := m.info.exported[day.module_key(ctx.vm, string(name))]
	if !found { return -1 }
	day.box_store(ctx.vm, m.info.slots[m.info.exports[i].slot].box, value)
	return 0
}

@(export, link_name = "JS_AddModuleExportList")
add_module_export_list :: proc "c" (ctx: ^Context, m: ^Module, entries: [^]List_Entry, count: i32) -> i32 {
	for i in 0 ..< count { if add_module_export(ctx, m, entries[i].name) < 0 { return -1 } }
	return 0
}

@(export, link_name = "JS_SetModuleExportList")
set_module_export_list :: proc "c" (ctx: ^Context, m: ^Module, entries: [^]List_Entry, count: i32) -> i32 {
	enter(ctx.rt); defer leave(ctx.rt)
	for i in 0 ..< count {
		v, _, _, ok := list_value(ctx, ctx.vm.global, &entries[i])
		if !ok || set_module_export(ctx, m, entries[i].name, own(ctx, v)) < 0 { return -1 }
	}
	return 0
}

@(export, link_name = "JS_SetModulePrivateValue")
set_module_private :: proc "c" (ctx: ^Context, m: ^Module, v: JSValue) -> i32 {
	if m.native.private != day.EMPTY { release(ctx.rt, to_js(m.native.private)) }
	m.native.private = from_js(ctx.vm, v)
	return 0
}

@(export, link_name = "JS_GetModulePrivateValue")
get_module_private :: proc "c" (ctx: ^Context, m: ^Module) -> JSValue { return m.native.private == day.EMPTY ? JS_UNDEFINED : own(ctx, m.native.private) }

STORED_VERSION :: u8(#config(QUICKJS_BYTECODE, 29))
STORED_HEAD :: [4]u8{STORED_VERSION, 'd', 'a', 'y'}
WRITE_BYTECODE :: 1 << 0
WRITE_STRIP_SOURCE :: 1 << 4
WRITE_STRIP_DEBUG :: 1 << 5
READ_BYTECODE :: 1 << 0
Shared_Table :: struct { tab: [^][^]u8, len: uint }

stored_image :: proc(ctx: ^Context, v: JSValue, flags: i32) -> (image: []u8, ok: bool) {
	vm := ctx.vm
	strip: bit_set[day.Image_Strip; u8]
	if flags & WRITE_STRIP_SOURCE != 0 { strip += {.Source} }
	if flags & WRITE_STRIP_DEBUG != 0 { strip += {.Lines} }
	if tag_of(v) == TAG_BYTECODE { return day.image_of(vm, (^day.Code)(uintptr(v.u)), false, strip) }
	m := (^Module)(uintptr(v.u))
	code := m.body.code
	size := len(code.source.text)
	if m.status == .Unlinked && code.source.image == nil && (size < day.LAZY_SOURCE_MIN || size >= day.AST_SPLIT_MIN) { return day.image_write(vm, code, m.info, strip) }
	return day.image_of(vm, code, true, strip)
}

@(export, link_name = "JS_WriteObject")
write_object :: proc "c" (ctx: ^Context, size: ^uint, v: JSValue, flags: i32) -> [^]u8 {
	if flags & WRITE_BYTECODE == 0 || tag_of(v) != TAG_BYTECODE && (tag_of(v) != TAG_MODULE || (^Module)(uintptr(v.u)).body == nil) {
		quickjs_error(ctx, .Type, nil, "only modules and compiled scripts can be written", true)
		return nil
	}
	enter(ctx.rt); defer leave(ctx.rt)
	context = ctx.vm.ctx
	image, ok := stored_image(ctx, v, flags)
	if !ok { return nil }
	defer delete(image)
	n := size_of(STORED_HEAD) + len(image)
	out := ([^]u8)(js_malloc(ctx, uint(n)))
	if out == nil { return nil }
	(^[4]u8)(out)^ = STORED_HEAD
	copy(out[size_of(STORED_HEAD):n], image)
	if size != nil { size^ = uint(n) }
	return out
}

@(export, link_name = "JS_WriteObject2")
write_object_shared :: proc "c" (ctx: ^Context, size: ^uint, v: JSValue, flags: i32, table: ^Shared_Table) -> [^]u8 {
	if table != nil { table^ = {} }
	return write_object(ctx, size, v, flags)
}

@(export, link_name = "JS_ReadObject")
read_object :: proc "c" (ctx: ^Context, data: [^]u8, size: uint, flags: i32) -> JSValue {
	if flags & READ_BYTECODE == 0 || size < size_of(STORED_HEAD) || (^[4]u8)(data)^ != STORED_HEAD {
		return quickjs_error(ctx, .Syntax, nil, "invalid or foreign bytecode", true)
	}
	enter(ctx.rt); defer leave(ctx.rt)
	context = ctx.vm.ctx
	fn, m, ok := day.image_load(ctx.vm, string(data[size_of(STORED_HEAD):size]), {})
	if !ok { return JS_EXCEPTION }
	if m == nil { return own(ctx, day.from_cell(fn.code)) }
	module_register(ctx.vm, m)
	return module_js(m)
}

@(export, link_name = "JS_ReadObject2")
read_object_shared :: proc "c" (ctx: ^Context, data: [^]u8, size: uint, flags: i32, table: ^Shared_Table) -> JSValue {
	if table != nil { table^ = {} }
	return read_object(ctx, data, size, flags)
}
_ :: runtime
