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
	members:    map[Module_Member]int,
}
Module_Member :: struct { request: int, name: Key }

BOX_CONST :: u8(1)
NAMESPACE_IMPORT :: Key(0)
DEFAULT_BINDING :: DEFAULT_EXPORT_NAME

new_box :: proc "contextless" (vm: ^VM, v: Value) -> ^Box {
	b := (^Box)(alloc(vm, size_of(Box), .Box))
	b.value = v
	return b
}

UNBOUND :: u64(0x42)
unbound :: proc "contextless" (slot: int) -> Value { return Value(u64(slot) << 8 | UNBOUND) }
is_unbound :: proc "contextless" (v: Value) -> bool { return u64(v) & 0xff == UNBOUND && !is_number(v) }
unbound_slot :: proc "contextless" (v: Value) -> int { return int(u64(v) >> 8) }

module_slot :: proc(vm: ^VM, info: ^Module_Info, name: string, initial := EMPTY) -> int {
	key := module_key(vm, name)
	if slot, found := info.by_name[key]; found { return slot }
	box := new_box(vm, initial)
	module_root(vm, from_cell(box))
	append_one(&info.slots, Module_Slot{box = box, name = key})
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
	if slot, ok = info.members[{request, name}]; ok { return }
	append_one(&info.slots, Module_Slot{name = name})
	slot = len(info.slots) - 1
	append_one(&info.imports, Module_Import{request = request, name = name, slot = slot, pos = NO_IMPORT_POS})
	info.members[{request, name}] = slot
	return slot, true
}

module_ref :: proc(info: ^Module_Info, code: ^Code, k, slot: int) -> (box: Value) {
	b := info.slots[slot].box
	if b == nil {
		append_one(&info.refs, Module_Ref{code, u32(k), u32(slot)})
		return unbound(slot)
	}
	return from_cell(b)
}

NO_IMPORT_POS :: max(Pos)

module_key :: proc(vm: ^VM, name: string) -> Key {
	key := atom(vm, name)
	if !key_is_index(key) { module_root(vm, from_cell(rawptr(uintptr(key)))) }
	return key
}

@(private = "file") add_request :: proc(info: ^Module_Info, known: ^map[string]int, from: string, attrs: [][2]string, pos: Pos) -> int {
	first, seen := known[from]
	if !seen { first = len(info.requests) }
	search: for r, i in info.requests[first:] {
		if r.specifier != from || len(r.attrs) != len(attrs) { continue }
		for a in attrs {
			found := false
			for b in r.attrs { if a == b { found = true } }
			if !found { continue search }
		}
		return first + i
	}
	kept := make([][2]string, len(attrs))
	for a, i in attrs { kept[i] = {clone_string(a[0]), clone_string(a[1])} }
	append_one(&info.requests, Module_Request{clone_string(from), kept, pos})
	if !seen { known[from] = first }
	return len(info.requests) - 1
}

@(private = "file") clone_string :: proc(s: string) -> string {
	out := make([]u8, len(s))
	copy(out, s)
	return string(out)
}

@(private = "file") add_export :: proc(info: ^Module_Info, e: Module_Export) {
	if e.kind != .Star { info.exported[e.name] = len(info.exports) }
	append_one(&info.exports, e)
}

@(private = "file") add_local :: proc(vm: ^VM, info: ^Module_Info, spec: Export_Spec, initial: Value) {
	slot := module_slot(vm, info, spec.local, initial)
	e := Module_Export{kind = .Local, name = module_key(vm, spec.exported), slot = slot, pos = spec.pos}
	if slot < len(info.imports) {
		i := info.imports[slot]
		e.kind, e.request = .Namespace, i.request
		if i.name != NAMESPACE_IMPORT { e.kind, e.import_name = .Indirect, i.name }
	}
	add_export(info, e)
}

module_scan :: proc(vm: ^VM, fn: ^Func) -> ^Module_Info {
	context.allocator = vm.ctx.allocator
	info := new(Module_Info)
	info.slots, info.refs, info.imports = make([dynamic]Module_Slot), make([dynamic]Module_Ref), make([dynamic]Module_Import)
	info.by_name, info.members = make(map[Key]int), make(map[Module_Member]int)
	vars: map[string]bool
	known: map[string]int
	defer { delete(vars); delete(known) }
	for d in fn.body_scope.decls { if d.kind == .Var { vars[d.name] = true } }
	for stmt in fn.body {
		#partial switch tag(stmt) {
		case .S_Import:
			x := (^S_Import)(stmt)
			request := add_request(info, &known, x.from, x.attrs, x.pos)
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
					append_one(&info.slots, Module_Slot{name = local})
					info.by_name[local] = slot
				}
				append_one(&info.imports, Module_Import{request, name, slot, spec.pos})
			}
		case .S_Export:
			x := (^S_Export)(stmt)
			if x.has_from { add_request(info, &known, x.from, x.attrs, x.pos) }
		}
	}
	for stmt in fn.body {
		x := as(stmt, S_Export) or_continue
		if !x.has_from {
			for spec in x.specs { add_local(vm, info, spec, spec.local in vars ? UNDEFINED : EMPTY) }
			continue
		}
		request := add_request(info, &known, x.from, x.attrs, x.pos)
		for spec in x.specs {
			e := Module_Export{request = request, pos = spec.pos}
			switch {
			case spec.star && spec.local == "": e.kind = .Star
			case spec.star: e.kind, e.name = .Namespace, module_key(vm, spec.exported)
			case: e.kind, e.name, e.import_name = .Indirect, module_key(vm, spec.exported), module_key(vm, spec.local)
			}
			add_export(info, e)
		}
	}
	return info
}
