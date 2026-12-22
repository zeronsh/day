package day

Module_Request :: struct { specifier: string, attrs: [][2]string, pos: Pos }
Module_Import :: struct { request: int, name: Key, slot: int, pos: Pos }
Module_Export_Kind :: enum u8 { Local, Indirect, Star, Namespace }
Module_Export :: struct { kind: Module_Export_Kind, name, import_name: Key, request, slot: int, pos: Pos }
Module_Slot :: struct { box: ^Box, name: Key, code: ^Code }
Module_Ref :: struct { code: ^Code, k: u32, slot: u32 }
Module_Info :: struct {
	requests:   [dynamic]Module_Request,
	imports:    [dynamic]Module_Import,
	exports:    [dynamic]Module_Export,
	slots:      [dynamic]Module_Slot,
	refs:       [dynamic]Module_Ref,
	by_name:    map[Key]int,
	exported:   map[Key]int,
	namespaces: map[Key]int,
}

BOX_CONST :: u8(1)
NAMESPACE_IMPORT :: Key(0)
DEFAULT_BINDING :: "*default*"

new_box :: proc "contextless" (vm: ^VM, v: Value) -> ^Box {
	b := (^Box)(alloc(vm, size_of(Box), .Box))
	b.value = v
	return b
}

module_slot :: proc(vm: ^VM, info: ^Module_Info, name: string, initial := EMPTY) -> int {
	key := module_key(vm, name)
	if slot, found := info.by_name[key]; found { return slot }
	box := new_box(vm, initial)
	module_root(vm, from_cell(box))
	append(&info.slots, Module_Slot{box = box, name = key})
	info.by_name[key] = len(info.slots) - 1
	return len(info.slots) - 1
}

module_slot_function :: proc(vm: ^VM, info: ^Module_Info, slot: int, code: ^Code) {
	info.slots[slot].code = code
	module_root(vm, from_cell(code))
}

module_slot_const :: proc(info: ^Module_Info, slot: int) { info.slots[slot].box.aux |= BOX_CONST }

module_member_slot :: proc(vm: ^VM, info: ^Module_Info, namespace, member: string) -> (slot: int, ok: bool) {
	request := info.namespaces[module_key(vm, namespace)] or_return
	name := module_key(vm, member)
	for i in info.imports { if i.request == request && i.name == name { return i.slot, true } }
	append(&info.slots, Module_Slot{name = name})
	slot = len(info.slots) - 1
	append(&info.imports, Module_Import{request = request, name = name, slot = slot, pos = NO_IMPORT_POS})
	return slot, true
}

module_ref :: proc(info: ^Module_Info, code: ^Code, k, slot: int) -> (box: Value) {
	b := info.slots[slot].box
	if b == nil {
		append(&info.refs, Module_Ref{code, u32(k), u32(slot)})
		return UNDEFINED
	}
	return from_cell(b)
}

NO_IMPORT_POS :: max(Pos)

@(private = "file") module_key :: proc(vm: ^VM, name: string) -> Key {
	key := atom(vm, name)
	if !key_is_index(key) { module_root(vm, from_cell(rawptr(uintptr(key)))) }
	return key
}

@(private = "file") add_request :: proc(info: ^Module_Info, from: string, attrs: [][2]string, pos: Pos) -> int {
	search: for r, i in info.requests {
		if r.specifier != from || len(r.attrs) != len(attrs) { continue }
		for a in attrs {
			found := false
			for b in r.attrs { if a == b { found = true } }
			if !found { continue search }
		}
		return i
	}
	kept := make([][2]string, len(attrs))
	for a, i in attrs { kept[i] = {clone_string(a[0]), clone_string(a[1])} }
	append(&info.requests, Module_Request{clone_string(from), kept, pos})
	return len(info.requests) - 1
}

@(private = "file") clone_string :: proc(s: string) -> string {
	out := make([]u8, len(s))
	copy(out, s)
	return string(out)
}

@(private = "file") Scan :: struct { vm: ^VM, info: ^Module_Info }

@(private = "file") add_export :: proc(info: ^Module_Info, e: Module_Export) {
	if e.kind != .Star {
		if e.name in info.exported { return }
		info.exported[e.name] = len(info.exports)
	}
	append(&info.exports, e)
}

@(private = "file") add_local :: proc(s: ^Scan, local, exported: string, pos: Pos, initial := EMPTY) {
	info := s.info
	name := module_key(s.vm, exported)
	slot := module_slot(s.vm, info, local, initial)
	if slot < len(info.imports) && info.imports[slot].name != NAMESPACE_IMPORT {
		i := info.imports[slot]
		add_export(info, {kind = .Indirect, name = name, import_name = i.name, request = i.request, pos = pos})
	} else {
		add_export(info, {kind = .Local, name = name, slot = slot, pos = pos})
	}
}

@(private = "file") add_pattern :: proc(s: ^Scan, p: Pattern, initial: Value) {
	switch t in p {
	case Expr:
		if id, ok := t.(^E_Ident); ok { add_local(s, id.name, id.name, id.pos, initial) }
	case ^P_Array:
		for e in t.elems { if x, ok := e.?; ok { add_pattern(s, x.target, initial) } }
		add_pattern(s, t.rest, initial)
	case ^P_Object:
		for x in t.props { add_pattern(s, x.value.target, initial) }
		add_pattern(s, t.rest, initial)
	}
}

module_scan :: proc(vm: ^VM, fn: ^Func) -> ^Module_Info {
	persistent := vm.ctx.allocator
	info := new(Module_Info, persistent)
	context.allocator = persistent
	s := Scan{vm, info}
	vars: map[string]bool
	defer delete(vars)
	for d in fn.body_scope.decls { if d.kind == .Var { vars[d.name] = true } }
	for stmt in fn.body {
		#partial switch x in stmt {
		case ^S_Import:
			request := add_request(info, x.from, x.attrs, x.pos)
			for spec in x.specs {
				local := module_key(vm, spec.local)
				slot := len(info.slots)
				name := NAMESPACE_IMPORT
				if spec.star {
					info.namespaces[local] = request
					module_slot(vm, info, spec.local)
					module_slot_const(info, slot)
				} else {
					name = module_key(vm, spec.imported)
					append(&info.slots, Module_Slot{name = local})
					info.by_name[local] = slot
				}
				append(&info.imports, Module_Import{request, name, slot, spec.pos})
			}
		case ^S_Export:
			if x.has_from { add_request(info, x.from, x.attrs, x.pos) }
		}
	}
	for stmt in fn.body {
		x := stmt.(^S_Export) or_continue
		if x.has_from {
			request := add_request(info, x.from, x.attrs, x.pos)
			for spec in x.specs {
				e := Module_Export{request = request, pos = spec.pos}
				switch {
				case spec.star && spec.exported == "": e.kind = .Star
				case spec.star: e.kind, e.name = .Namespace, module_key(vm, spec.exported)
				case: e.kind, e.name, e.import_name = .Indirect, module_key(vm, spec.exported), module_key(vm, spec.local)
				}
				add_export(info, e)
			}
			continue
		}
		local := DEFAULT_BINDING
		#partial switch d in x.decl {
		case ^S_Var:
			for decl in d.decls { add_pattern(&s, decl.target, d.kind == .Var ? UNDEFINED : EMPTY) }
		case ^S_Func:
			if d.fn.name != "" { local = d.fn.name }
			if !x.is_default { add_local(&s, local, local, d.pos) }
		case ^S_Class:
			if d.class.name != "" { local = d.class.name }
			if !x.is_default { add_local(&s, local, local, d.pos) }
		}
		if x.is_default { add_local(&s, local, "default", x.pos) }
		for spec in x.specs { add_local(&s, spec.local, spec.exported, spec.pos, spec.local in vars ? UNDEFINED : EMPTY) }
	}
	return info
}
