package day

import "base:intrinsics"
import "base:runtime"
import "core:strings"

IMAGE_MAGIC :: u32(0x59414400)
IMAGE_MAGIC_SWAPPED :: u32(0x00444159)
IMAGE_VERSION :: 0x80000000 | (#load_hash("bytecode.odin", "crc32") ~ #load_hash("image.odin", "crc32") ~ #load_hash("layout.odin", "crc32") ~ #load_hash("compiler.odin", "crc32") ~ #load_hash("compile_call.odin", "crc32") ~ #load_hash("compile_class.odin", "crc32") ~
	#load_hash("compile_eval.odin", "crc32") ~ #load_hash("compile_expr.odin", "crc32") ~ #load_hash("compile_func.odin", "crc32") ~ #load_hash("compile_pattern.odin", "crc32") ~ #load_hash("compile_stmt.odin", "crc32") ~ #load_hash("peephole.odin", "crc32") ~
	#load_hash("dispatch.odin", "crc32") ~ #load_hash("interp.odin", "crc32") ~ #load_hash("interp_alloc.odin", "crc32") ~ #load_hash("interp_cache.odin", "crc32") ~ #load_hash("interp_fused.odin", "crc32") ~ #load_hash("interp_prop.odin", "crc32") ~ #load_hash("interp_slow.odin", "crc32") ~
	#load_hash("call.odin", "crc32") ~ #load_hash("generator.odin", "crc32") ~ #load_hash("iteration.odin", "crc32") ~ #load_hash("ops_module.odin", "crc32") ~ #load_hash("ops_semantics.odin", "crc32") ~ #load_hash("builtin_disposable.odin", "crc32") ~ #load_hash("module.odin", "crc32") ~ #load_hash("module_scan.odin", "crc32") ~ #load_hash("resolve.odin", "crc32") ~ #load_hash("ast.odin", "crc32") ~ #load_hash("value.odin", "crc32") ~ #load_hash("atom.odin", "crc32"))
IMAGE_TAIL :: 16
IMAGE_ALIGN :: 4
ROUNDTRIP :: #config(DAY_ROUNDTRIP, false)

Image_Flag :: enum u32 { Module, Source }
Image_Header :: struct { magic, version, size, sum: u32, flags: bit_set[Image_Flag; u32], root, name, text, text_len, lines, n_lines, module: u32 }
Image_Strip :: enum u8 { Source, Lines }
Image_Load :: enum u8 { Trusted, Borrowed }

@(rodata) unloaded_code := [2]Ins{Ins(Op.LoadBody), Ins(Op.Nop)}

@(private = "file") UP_TO :: 0xfff0
@(private = "file") BELOW :: 0xfff8
@(private = "file") Field_Kind :: enum u8 { None, Byte, Half, Word, Index, Name, Key }
@(private = "file") Field :: struct { at: u8, kind: Field_Kind, limit: u16 }
@(private = "file") Record :: enum u8 { None, Code, Handler, Site, Table, Offset, Declared, Atom, Scope, Entry, Private, Env, Slot, Import, Export }
@(private = "file") Shape_Of :: struct { size: u8, fields: [8]Field }
@(private = "file") Part :: struct { at, count: u8, record: Record }
@(private = "file") Cell_Layout :: struct { size: u8, head: Record, parts: [5]Part }

@(private = "file", rodata) field_sizes := [Field_Kind]u8{.None = 0, .Byte = 1, .Half = 2, .Word = 4, .Index = 4, .Name = 8, .Key = 8}

@(private = "file", rodata)
record_shapes := #partial [Record]Shape_Of{
	.Code = {0, {
		0 = {u8(offset_of(Code, cflags)), .Half, 1 << u16(Code_Flag.Lazy) - 1}, 1 = {u8(offset_of(Code, nparams)), .Half, 0}, 2 = {u8(offset_of(Code, nregs)), .Word, MAX_REGS},
		3 = {u8(offset_of(Code, length)), .Half, 0}, 4 = {u8(offset_of(Code, ctor_inline_hint)), .Byte, 0}, 5 = {u8(offset_of(Code, name)), .Name, 0},
	}},
	.Handler = {size_of(Handler), {0 = {0, .Word, 0}, 1 = {4, .Word, 0}, 2 = {8, .Word, 0}, 3 = {12, .Word, 0}}},
	.Site = {0, {0 = {u8(offset_of(Template_Site, n)), .Word, 0}, 1 = {u8(offset_of(Template_Site, first)), .Word, 0}}},
	.Table = {0, {0 = {u8(offset_of(Jump_Table, lo)), .Word, 0}}},
	.Offset = {4, {0 = {0, .Word, 0}}},
	.Declared = {0, {0 = {u8(offset_of(Global_Decls, deletable)), .Byte, 1}}},
	.Atom = {8, {0 = {0, .Key, 1}}},
	.Scope = {0, {
		0 = {u8(offset_of(Eval_Scope, modes)), .Word, 1 << len(Eval_Flag) - 1}, 1 = {u8(offset_of(Eval_Scope, this)), .Index, UP_TO}, 2 = {u8(offset_of(Eval_Scope, new_target)), .Index, UP_TO},
		3 = {u8(offset_of(Eval_Scope, callee)), .Index, UP_TO}, 4 = {u8(offset_of(Eval_Scope, arguments)), .Index, UP_TO}, 5 = {u8(offset_of(Eval_Scope, field_init)), .Index, UP_TO},
	}},
	.Entry = {size_of(Eval_Entry), {
		0 = {u8(offset_of(Eval_Entry, name)), .Name, 0}, 1 = {u8(offset_of(Eval_Entry, kind)), .Byte, u16(max(Bind_Kind))}, 2 = {u8(offset_of(Eval_Entry, location)), .Byte, u16(max(Eval_Location))},
		3 = {u8(offset_of(Eval_Entry, boxed)), .Byte, 1}, 4 = {u8(offset_of(Eval_Entry, early)), .Byte, 1}, 5 = {u8(offset_of(Eval_Entry, index)), .Word, 0},
	}},
	.Private = {size_of(Eval_Private), {
		0 = {u8(offset_of(Eval_Private, name)), .Name, 0}, 1 = {u8(offset_of(Eval_Private, kind)), .Byte, u16(max(Prop_Kind))}, 2 = {u8(offset_of(Eval_Private, is_static)), .Byte, 1},
		3 = {u8(offset_of(Eval_Private, bindings)), .Index, UP_TO}, 4 = {u8(offset_of(Eval_Private, bindings) + 4), .Index, UP_TO},
		5 = {u8(offset_of(Eval_Private, bindings) + 8), .Index, UP_TO}, 6 = {u8(offset_of(Eval_Private, bindings) + 12), .Index, UP_TO},
	}},
	.Env = {size_of(Eval_Env), {
		0 = {u8(offset_of(Eval_Env, kind)), .Byte, u16(max(Env_Kind))}, 1 = {u8(offset_of(Eval_Env, scope_kind)), .Byte, u16(max(Scope_Kind))}, 2 = {u8(offset_of(Eval_Env, has_scope)), .Byte, 1},
		3 = {u8(offset_of(Eval_Env, object)), .Index, UP_TO}, 4 = {u8(offset_of(Eval_Env, entries)), .Word, UP_TO}, 5 = {u8(offset_of(Eval_Env, entries) + 4), .Word, UP_TO},
		6 = {u8(offset_of(Eval_Env, privates)), .Word, UP_TO + 1}, 7 = {u8(offset_of(Eval_Env, privates) + 4), .Word, UP_TO + 1},
	}},
	.Slot = {size_of(Module_Slot), {0 = {u8(offset_of(Module_Slot, name)), .Key, 0}}},
	.Import = {size_of(Module_Import), {
		0 = {u8(offset_of(Module_Import, request)), .Word, BELOW}, 1 = {u8(offset_of(Module_Import, name)), .Key, 0}, 2 = {u8(offset_of(Module_Import, slot)), .Word, BELOW + 1}, 3 = {u8(offset_of(Module_Import, pos)), .Word, 0},
	}},
	.Export = {size_of(Module_Export), {
		0 = {u8(offset_of(Module_Export, kind)), .Byte, u16(max(Module_Export_Kind))}, 1 = {u8(offset_of(Module_Export, name)), .Key, 0}, 2 = {u8(offset_of(Module_Export, import_name)), .Key, 0},
		3 = {u8(offset_of(Module_Export, request)), .Word, 0}, 4 = {u8(offset_of(Module_Export, slot)), .Word, 0}, 5 = {u8(offset_of(Module_Export, pos)), .Word, 0},
	}},
}

@(private = "file", rodata)
cell_layouts := #partial [Constant]Cell_Layout{
	.Template_Site = {size_of(Template_Site), .Site, {}},
	.Object_Template = {size_of(Object_Template), .None, {0 = {u8(offset_of(Object_Template, keys)), u8(offset_of(Object_Template, n)), .Atom}}},
	.Jump_Table = {size_of(Jump_Table), .Table, {0 = {u8(offset_of(Jump_Table, off)), u8(offset_of(Jump_Table, n)), .Offset}}},
	.Globals = {size_of(Global_Decls), .Declared, {
		0 = {u8(offset_of(Global_Decls, lets)), u8(offset_of(Global_Decls, lets) + 8), .Atom}, 1 = {u8(offset_of(Global_Decls, consts)), u8(offset_of(Global_Decls, consts) + 8), .Atom},
		2 = {u8(offset_of(Global_Decls, vars)), u8(offset_of(Global_Decls, vars) + 8), .Atom}, 3 = {u8(offset_of(Global_Decls, annex_b)), u8(offset_of(Global_Decls, annex_b) + 8), .Atom},
		4 = {u8(offset_of(Global_Decls, funcs)), u8(offset_of(Global_Decls, funcs) + 8), .Atom},
	}},
	.Eval_Scope = {size_of(Eval_Scope), .Scope, {
		0 = {u8(offset_of(Eval_Scope, entries)), u8(offset_of(Eval_Scope, entries) + 8), .Entry}, 1 = {u8(offset_of(Eval_Scope, privates)), u8(offset_of(Eval_Scope, privates) + 8), .Private},
		2 = {u8(offset_of(Eval_Scope, envs)), u8(offset_of(Eval_Scope, envs) + 8), .Env},
	}},
}

@(private = "file")
Writer :: struct { vm: ^VM, code: ^Code, info: ^Module_Info, strip: bit_set[Image_Strip; u8], arena: ^Arena, image: [dynamic]u8, strings, slots: map[Key]int, bad: bool }

@(private = "file")
Codec :: struct { vm: ^VM, w: ^Writer, out: ^[dynamic]u8, image: []u8, at: int, counts: [2]int, owner: ^Cell, bad: bool }

constant_kind :: proc "contextless" (code: ^Code, i: int) -> Constant {
	v := code.k[i]
	switch {
	case v == EMPTY: return .Hole
	case is_int(v): return .Int
	case is_number(v): return .Double
	case !is_cell(v): return is_unbound(v) ? .Module : .Primitive
	}
	#partial switch as_cell(v).kind {
	case .Internal: return Constant(as_cell(v).aux)
	case .Box: return .Module
	case .BigInt: return .BigInt
	case .RegExp: return .RegExp
	}
	if i > 0 && (is_unbound(code.k[i - 1]) || is_kind(code.k[i - 1], .Box)) { return .Module_Name }
	return str_is_atom(as_string(v)) ? .Atom : .String
}

@(private = "file")
put :: #force_no_inline proc(io: ^Codec, x: u64) {
	x := x
	for x >= 0x80 { append_one(io.out, u8(x) | 0x80); x >>= 7 }
	append_one(io.out, u8(x))
}

@(private = "file")
put_bytes :: #force_no_inline proc(out: ^[dynamic]u8, from: rawptr, n: int) { append(out, ..([^]u8)(from)[:n]) }

@(private = "file")
put_text :: proc(io: ^Codec, s: string) { put(io, u64(len(s))); put_bytes(io.out, raw_data(s), len(s)) }

@(private = "file")
align_out :: #force_no_inline proc(w: ^Writer) { for len(w.image) % IMAGE_ALIGN != 0 { append_one(&w.image, 0) } }

@(private = "file")
put_string :: #force_no_inline proc(io: ^Codec, k: Key) {
	w := io.w
	at, known := w.strings[k]
	if !known && k != 0 {
		v := str_view(w.vm, as_string(key_to_value(w.vm, k)))
		to := Codec{out = &w.image}
		at = len(w.image)
		put(&to, u64(v.len) << 1 | u64(v.l1 == nil))
		if v.l1 == nil && len(w.image) % 2 != 0 { append_one(&w.image, 0) }
		put_bytes(&w.image, v.l1 != nil ? rawptr(v.l1) : v.u16s, v.l1 != nil ? v.len : v.len * 2)
		w.strings[k] = at
	}
	put(io, u64(at))
}

@(private = "file")
get :: #force_no_inline proc "contextless" (io: ^Codec) -> (x: u64) {
	for shift := uint(0); io.at < len(io.image) - IMAGE_TAIL; shift += 7 {
		b := io.image[io.at]
		io.at += 1
		x |= u64(b & 0x7f) << shift
		if b < 0x80 { return }
	}
	io.bad = true
	return 0
}

@(private = "file")
get_bytes :: #force_no_inline proc "contextless" (io: ^Codec, n: u64) -> []u8 {
	if io.at < 0 || n > u64(max(len(io.image) - IMAGE_TAIL - io.at, 0)) { io.bad = true; return nil }
	if n == 0 { return nil }
	io.at += int(n)
	return io.image[io.at - int(n):][:n]
}

@(private = "file")
get_count :: #force_no_inline proc "contextless" (io: ^Codec) -> int {
	n := get(io)
	if n > u64(len(io.image) - io.at) { io.bad = true; return 0 }
	return int(n)
}

@(private = "file")
get_view :: #force_no_inline proc "contextless" (io: ^Codec, at: u64) -> (v: Str_View) {
	from := Codec{image = io.image, at = int(at & u64(max(u32)))}
	n := get(&from)
	v.len = int(n >> 1)
	if n & 1 != 0 { from.at += from.at & 1; v.u16s = ([^]u16)(raw_data(get_bytes(&from, n &~ 1))) } else { v.l1 = raw_data(get_bytes(&from, n >> 1)) }
	io.bad ||= from.bad
	if from.bad || v.len == 0 { v = {0, raw_data(io.image), nil} }
	return
}

@(private = "file")
records :: proc(io: ^Codec, base: rawptr, n: int, which: Record) {
	shape := &record_shapes[which]
	for i in 0 ..< n do for f in shape.fields {
		if f.kind == .None { break }
		at := rawptr(uintptr(base) + uintptr(i) * uintptr(shape.size) + uintptr(f.at))
		size := int(field_sizes[f.kind])
		x: u64
		if io.out != nil {
			runtime.mem_copy(&x, at, size)
			if f.kind >= .Name { put_string(io, Key(x)); continue }
			if f.kind == .Index { x = u64(u32(x) + 1) }
			put(io, x)
			continue
		}
		if f.kind >= .Name {
			if name := get(io); name != 0 {
				v := get_view(io, name)
				k := key_of_view(io.vm, v)
				if key_is_index(k) {
					if f.kind == .Name { k = Key(uintptr(str_from_view(io.vm, v))) } else if f.limit != 0 { io.bad = true; k = io.vm.names.empty }
				}
				x = u64(k)
				if io.owner != nil { barrier_cell(io.vm, io.owner) } else if !key_is_index(k) { module_root(io.vm, Value(k)) }
			} else if f.kind == .Name || f.limit != 0 { io.bad = true; x = u64(io.vm.names.empty) }
		} else {
			x = get(io)
			limit := i64(f.limit)
			switch {
			case limit == 0: limit = 1 << uint(size * 8) - 1
			case limit >= BELOW: limit = i64(io.counts[limit - BELOW]) - 1
			case limit >= UP_TO: limit = i64(io.counts[limit - UP_TO])
			}
			if x > u64(max(limit, 0)) || limit < 0 { io.bad = true; x = 0 }
			if f.kind == .Index { x = u64(u32(x) - 1) }
		}
		runtime.mem_copy(at, &x, size)
	}
}

@(private = "file")
cell_record :: proc(io: ^Codec, c: ^Cell, kind: Constant) -> ^Cell {
	c := c
	layout := &cell_layouts[kind]
	counts: [5]int
	size := int(layout.size)
	for p, i in layout.parts {
		if p.record == .None { break }
		if c != nil { counts[i] = int((^u32)(uintptr(c) + uintptr(p.count))^); put(io, u64(counts[i])) } else { counts[i] = get_count(io) }
		size += counts[i] * int(record_shapes[p.record].size)
	}
	io.counts = {counts[0], counts[1]}
	if c == nil {
		if !heap_require(io.vm, size) { io.bad = true; return nil }
		c = (^Cell)(alloc(io.vm, size, .Internal))
		c.aux = u8(kind)
		io.owner = c
		at := uintptr(c) + uintptr(layout.size)
		for p, i in layout.parts {
			if p.record == .None { break }
			(^u32)(uintptr(c) + uintptr(p.count))^ = u32(counts[i])
			(^uintptr)(uintptr(c) + uintptr(p.at))^ = at
			at += uintptr(counts[i] * int(record_shapes[p.record].size))
		}
	}
	records(io, c, 1, layout.head)
	for p, i in layout.parts { records(io, (^rawptr)(uintptr(c) + uintptr(p.at))^, counts[i], p.record) }
	return c
}

@(private = "file")
write_constant :: proc(io: ^Codec, code: ^Code, i: int) {
	v := code.k[i]
	kind := constant_kind(code, i)
	put(io, u64(kind))
	switch kind {
	case .Hole:
	case .Primitive: put(io, u64(v))
	case .Int: put(io, u64(u32(as_int(v) << 1) ~ u32(as_int(v) >> 31)))
	case .Double: put(io, intrinsics.byte_swap(transmute(u64)as_double(v)))
	case .Atom, .String, .Module_Name: put_string(io, Key(v))
	case .BigInt:
		b := as_bigint(v)
		put(io, u64(b.n) << 1 | u64(big_is_neg(b)))
		for limb in big_limbs(b)[:b.n] { put(io, limb) }
	case .RegExp:
		p := (^RegExp_Object)(as_object(v)).program
		put(io, u64(transmute(u8)p.mode))
		put_string(io, Key(uintptr(p.source)))
	case .Module: put(io, is_cell(v) ? u64(io.w.slots[Key(v)]) : u64(unbound_slot(v)))
	case .Template_Site, .Object_Template, .Jump_Table, .Globals, .Eval_Scope: cell_record(io, as_cell(v), kind)
	}
}

@(private = "file")
read_constant :: proc(io: ^Codec, code: ^Code) -> Value {
	vm := io.vm
	kind := get(io)
	switch kind {
	case u64(Constant.Hole): return EMPTY
	case u64(Constant.Primitive):
		v := Value(get(io))
		if v == UNDEFINED || v == NULL || v == TRUE || v == FALSE { return v }
	case u64(Constant.Int):
		z := u32(get(io))
		return from_int(i32(z >> 1) ~ -i32(z & 1))
	case u64(Constant.Double):
		f := transmute(f64)intrinsics.byte_swap(get(io))
		return f != f ? from_f64(f) : box_double(f)
	case u64(Constant.Atom):
		k := key_of_view(vm, get_view(io, get(io)))
		if !key_is_index(k) { return Value(k) }
	case u64(Constant.String), u64(Constant.Module_Name): return from_cell(str_from_view(vm, get_view(io, get(io))))
	case u64(Constant.BigInt):
		n := get(io)
		b := big_alloc(vm, max(min(int(n >> 1), len(io.image)), 1), n & 1 != 0)
		for &limb in big_limbs(b)[:b.n] { limb = n > 1 ? get(io) : 0 }
		return from_cell(big_trim(b))
	case u64(Constant.RegExp):
		flags := transmute(Re_Flags)u8(get(io))
		if !(flags >= {.Unicode, .Unicode_Sets}) { return from_cell(regexp_literal(vm, str_from_view(vm, get_view(io, get(io))), flags)) }
	case u64(Constant.Module):
		slot := get(io)
		if m := code.source.module; m != nil && slot < u64(len(m.info.slots)) && m.info.slots[slot].box != nil { return from_cell(m.info.slots[slot].box) }
	case u64(Constant.Template_Site) ..= u64(Constant.Eval_Scope): return from_cell(cell_record(io, nil, Constant(kind)))
	}
	io.bad = true
	return EMPTY
}

@(private = "file")
write_code :: proc(w: ^Writer, code: ^Code, outer: u32) -> int {
	inner := make([]int, len(code.inner))
	for c, j in code.inner { inner[j] = write_code(w, c, code.pos) }
	body: [dynamic]u8
	io := Codec{vm = w.vm, w = w, out = &body}
	records(&io, raw_data(code.handlers), len(code.handlers), .Handler)
	for j in 0 ..< int(code.n_k) { write_constant(&io, code, j) }
	for pc := 0; pc < int(code.n_ins); {
		i := code.ins[pc]
		bytes, mask := transmute([8]u8)i, u8(0)
		for j in 1 ..< 8 { mask |= u8(bytes[j] != 0) << uint(j) }
		append_one(&body, bytes[0])
		append_one(&body, mask)
		for j in 1 ..< 8 { if bytes[j] != 0 { append_one(&body, bytes[j]) } }
		if ins_op(i) == .CallEval { put(&io, u64(ins_bc(code.ins[pc + 1]))) }
		pc += 1 + op_words(ins_op(i))
	}
	mark := len(body)
	put_string(&io, Key(uintptr(code.name)))
	resize(&body, mark)
	if len(code.upvals) != 0 { align_out(w) }
	put_bytes(&w.image, raw_data(code.upvals), len(code.upvals) * size_of(Upval_Desc))
	head := len(w.image)
	io.out = &w.image
	records(&io, code, 1, .Code)
	for x in ([?]u32{u32(len(code.upvals)), code.pos - outer, code.end - code.pos}) { put(&io, u64(x)) }
	put_text(&io, .Lines in w.strip ? "" : string(code.lines))
	body_at := len(w.image)
	for x in ([?]int{len(inner), int(code.n_ins), int(code.n_k), len(code.handlers)}) { put(&io, u64(x)) }
	for x in inner { put(&io, u64(body_at - x)) }
	put_bytes(&w.image, raw_data(body), len(body))
	return head
}

@(private = "file")
list_record :: proc(io: ^Codec, list: ^runtime.Raw_Slice, size: int) {
	if io.out != nil { put(io, u64(list.len)); return }
	n := get_count(io)
	bytes, _ := runtime.mem_alloc(n * size, 8)
	list.data = raw_data(bytes)
	list.len = list.data == nil ? 0 : n
}

@(private = "file")
text_record :: #force_no_inline proc(io: ^Codec, s: ^string) { if io.out != nil { put_text(io, s^) } else { s^ = string(get_bytes(io, get(io))) } }

@(private = "file")
module_record :: proc(io: ^Codec, info: ^Module_Info, src: ^Source, codes: []int) {
	list_record(io, (^runtime.Raw_Slice)(&info.requests), size_of(Module_Request))
	for &q in info.requests {
		text_record(io, &q.specifier)
		list_record(io, (^runtime.Raw_Slice)(&q.attrs), size_of([2]string))
		for &a in q.attrs { text_record(io, &a[0]); text_record(io, &a[1]) }
		records(io, &q.pos, 1, .Offset)
	}
	list_record(io, (^runtime.Raw_Slice)(&info.slots), size_of(Module_Slot))
	records(io, raw_data(info.slots), len(info.slots), .Slot)
	for &s, i in info.slots {
		if io.out != nil {
			put(io, s.box == nil ? 0 : 1 | u64(s.box.aux & BOX_CONST) << 1 | u64(s.box.value == UNDEFINED) << 2)
			put(io, u64(codes[i]))
			continue
		}
		if bits := get(io); bits & 1 != 0 {
			s.box = new_box(io.vm, bits & 4 != 0 ? UNDEFINED : EMPTY)
			s.box.aux = u8(bits >> 1) & BOX_CONST
			module_root(io.vm, from_cell(s.box))
		}
		if at := get(io); at != 0 {
			s.code = code_stub(io.vm, src, at, 0)
			if s.box == nil || s.code == nil || s.code.n_upvals != 0 { io.bad = true; return }
			module_root(io.vm, from_cell(s.code))
		}
	}
	io.counts = {len(info.requests), len(info.slots)}
	list_record(io, (^runtime.Raw_Slice)(&info.imports), size_of(Module_Import))
	records(io, raw_data(info.imports), len(info.imports), .Import)
	list_record(io, (^runtime.Raw_Slice)(&info.exports), size_of(Module_Export))
	records(io, raw_data(info.exports), len(info.exports), .Export)
	if io.out != nil || io.bad { return }
	for i in info.imports { if i.name == NAMESPACE_IMPORT && info.slots[i.slot].box == nil { io.bad = true } }
	for e, i in info.exports {
		if e.kind == .Local ? e.slot >= len(info.slots) || info.slots[e.slot].box == nil : e.request >= len(info.requests) { io.bad = true }
		if e.kind == .Star { continue }
		if e.name == 0 || e.import_name == 0 && e.kind == .Indirect { io.bad = true }
		info.exported[e.name] = i
	}
}

image_build :: proc(data: rawptr) {
	w := (^Writer)(data)
	context.allocator = arena_allocator(w.arena)
	code, info := w.code, w.info
	text := code.source.text
	resize(&w.image, size_of(Image_Header))
	h := Image_Header{magic = IMAGE_MAGIC, version = IMAGE_VERSION}
	body: [dynamic]u8
	io := Codec{vm = w.vm, w = w, out = &body}
	if info != nil {
		codes := make([]int, len(info.slots))
		for s, i in info.slots {
			if s.box != nil { w.slots[Key(uintptr(s.box))] = i }
		}
		for s, i in info.slots { if s.code != nil { codes[i] = write_code(w, s.code, 0) } }
		module_record(&io, info, nil, codes)
		h.flags += {.Module}
		h.module = u32(len(w.image))
		put_bytes(&w.image, raw_data(body), len(body))
	}
	h.root = u32(write_code(w, code, 0))
	io.out = &w.image
	h.name = u32(len(w.image))
	put_text(&io, code.source.name)
	if w.strip == {} {
		h.flags += {.Source}
		h.text, h.text_len = u32(len(w.image)), u32(len(text))
		put_bytes(&w.image, raw_data(text), len(text))
	} else if .Lines not_in w.strip {
		h.lines = u32(len(w.image))
		start := 0
		for i in 0 ..< len(text) { if text[i] == '\n' { put(&io, u64(i + 1 - start)); start = i + 1; h.n_lines += 1 } }
	}
	resize(&w.image, len(w.image) + IMAGE_TAIL)
	h.size = u32(len(w.image))
	(^Image_Header)(raw_data(w.image))^ = h
	(^Image_Header)(raw_data(w.image)).sum = image_sum(w.image[:])
}

image_write :: proc(vm: ^VM, code: ^Code, info: ^Module_Info, strip: bit_set[Image_Strip; u8]) -> (image: []u8, ok: bool) {
	arena := Arena{vm = vm}
	defer arena_destroy(&arena)
	w := Writer{vm = vm, code = code, info = info, strip = strip, arena = &arena}
	if !attempt(vm, image_build, &w) { memory_throw(vm); return }
	heap_ok(vm) or_return
	if len(w.image) > int(max(i32)) { throw_range(vm, "Too large to save"); return }
	return copied(vm, w.image[:])
}

@(private = "file")
copied :: proc "contextless" (vm: ^VM, bytes: []u8) -> (out: []u8, ok: bool) {
	heap_require(vm, len(bytes)) or_return
	out = make_or_throw(vm, u8, len(bytes)) or_return
	copy(out, bytes)
	return out, true
}

image_save :: proc(vm: ^VM, fn: Value, strip: bit_set[Image_Strip; u8]) -> (image: []u8, ok: bool) {
	m := module_of(vm, fn)
	code := m != nil ? m.body.code : is_kind(fn, .Function) ? (^Function)(as_object(fn)).code : nil
	if code == nil || m == nil && code.cflags - {.Strict} != {.No_Construct} {
		throw_type(vm, "Only a compiled script or module can be saved")
		return
	}
	return image_of(vm, code, m != nil, strip)
}

image_of :: proc(vm: ^VM, code: ^Code, module: bool, strip: bit_set[Image_Strip; u8]) -> (image: []u8, ok: bool) {
	src := code.source
	if src.image != nil && src.text == "" { return copied(vm, src.image) }
	return image_compile(vm, src.name, src.text, {goal = module ? .Module : .Script, strict = .Strict in code.cflags, allow_await = .Async in code.cflags}, strip)
}

image_compile :: proc(vm: ^VM, name, text: string, opts: Parse_Options, strip: bit_set[Image_Strip; u8]) -> (image: []u8, ok: bool) {
	heap_require(vm, len(text) * 8) or_return
	text := string(copied(vm, transmute([]u8)text) or_return)
	vm.compiler.whole = true
	defer vm.compiler.whole = false
	if opts.goal != .Module { return image_write(vm, compile_source(vm, name, text, opts, true) or_return, nil, strip) }
	m := module_from_source(vm, name, text) or_return
	pop(&vm.modules.all)
	return image_write(vm, m.body.code, m.info, strip)
}

image_sum :: proc "contextless" (image: []u8) -> u32 { return hash_bytes(raw_data(image[16:]), len(image) - 16) }

@(private = "file")
code_stub :: proc(vm: ^VM, src: ^Source, at: u64, outer: u32) -> ^Code {
	io := Codec{vm = vm, image = src.image, at = int(at)}
	if at < size_of(Image_Header) || at > u64(len(src.image)) { return nil }
	if !finalizers_ready(vm) { memory_throw(vm); return nil }
	code := (^Code)(alloc(vm, size_of(Code), .Code))
	code.source = src
	src.refs += 1
	gc_finalizer(vm, code, code_release)
	code.ins = raw_data(&unloaded_code)
	io.owner = code
	records(&io, code, 1, .Code)
	n_upvals := get(&io)
	code.pos = outer + u32(get(&io))
	code.end = code.pos + u32(get(&io))
	code.lines = get_bytes(&io, get(&io))
	code.body = u32(io.at)
	size := n_upvals * size_of(Upval_Desc)
	if io.bad || code.nregs <= u32(code.nparams) || size > at - size_of(Image_Header) || size != 0 && at % IMAGE_ALIGN != 0 || n_upvals > u64(max(u16)) { return nil }
	if code.end < code.pos || src.text != "" && int(code.end) > len(src.text) { return nil }
	if .Class_Ctor in code.cflags && code.cflags & {.Generator, .Async, .Arrow, .Method} != {} { return nil }
	code.upvals, code.n_upvals = ([^]Upval_Desc)(raw_data(src.image[at - size:]))[:n_upvals], u16(n_upvals)
	for u, j in code.upvals { if (transmute([4]u8)u)[0] > 1 || u.last != (j == int(n_upvals) - 1) { return nil } }
	if src.text == "" { code.end = code.pos }
	code.entry = code_entry(code.ins, int(code.nparams), .Class_Ctor in code.cflags)
	return code
}

@(private = "file")
code_read :: proc(vm: ^VM, code: ^Code) -> (ok: bool) {
	src := code.source
	io := Codec{vm = vm, image = src.image, at = int(code.body), owner = code}
	n_inner, n_ins, n_k, n_handlers := get_count(&io), int(get(&io) & u64(max(u32))), get_count(&io), get_count(&io)
	if n_ins == 0 || n_ins > 2 * len(io.image) || io.bad { return }
	size := (n_ins + n_k + n_inner) * 8 + n_handlers * size_of(Handler)
	heap_require(vm, size) or_return
	code.block = raw_data(make_or_throw(vm, u64, size / 8) or_return)
	gc_external(vm, size)
	ins := ([^]Ins)(code.block)
	code.k = ([^]Value)(ins[n_ins:])
	inner := ([^]^Code)(code.k[n_k:])
	defer if !ok {
		gc_external(vm, -size)
		runtime.mem_free(code.block)
		code.block, code.k, code.inner, code.handlers, code.ins, code.n_k, code.n_ins = nil, nil, nil, nil, raw_data(&unloaded_code), 0, 0
	}
	for j in 0 ..< n_inner {
		inner[j] = code_stub(vm, src, u64(code.body) - get(&io), code.pos)
		if inner[j] == nil || !heap_ok(vm) { return }
		code.inner = inner[:j + 1]
		barrier_cell(vm, code)
	}
	handlers := ([^]Handler)(inner[n_inner:])[:n_handlers]
	records(&io, raw_data(handlers), n_handlers, .Handler)
	for j in 0 ..< n_k {
		code.k[j] = read_constant(&io, code)
		code.n_k = u32(j + 1)
		barrier_cell(vm, code)
		if io.bad || !heap_ok(vm) { return }
	}
	read_instructions(&io, ins[:n_ins])
	if io.bad { return }
	code.ins, code.n_ins, code.handlers = ins, u32(n_ins), handlers
	if .Trusted not_in src.how {
		arena := Arena{vm = vm}
		defer arena_destroy(&arena)
		Job :: struct { vm: ^VM, code: ^Code, arena: ^Arena, sound: bool }
		job := Job{vm = vm, code = code, arena = &arena}
		if !attempt(vm, proc(data: rawptr) {
			job := (^Job)(data)
			context.allocator = arena_allocator(job.arena)
			job.sound = verify(job.vm, job.code)
		}, &job) { memory_throw(vm) }
		if !job.sound { return }
	}
	code.entry = code_entry(ins, int(code.nparams), .Class_Ctor in code.cflags)
	return true
}

@(private = "file")
read_instructions :: proc "contextless" (io: ^Codec, ins: []Ins) {
	for at := 0; at < len(ins); {
		if io.at >= len(io.image) - IMAGE_TAIL || io.image[io.at] >= u8(Op.Q_LAST) { io.bad = true; return }
		p := raw_data(io.image)[io.at:]
		op, i, n := Op(p[0]), u64(p[0]), 2
		for mask, shift := p[1] >> 1, uint(8); mask != 0; mask, shift = mask >> 1, shift + 8 {
			if mask & 1 != 0 { i |= u64(p[n]) << shift; n += 1 }
		}
		io.at += n
		ins[at] = Ins(i)
		if at + op_words(op) >= len(ins) { io.bad = true; return }
		if op == .CallEval { ins[at + 1] = mk_ins_bc(.Nop, 0, int(u32(get(io)))) }
		at += 1 + op_words(op)
	}
}

code_load :: proc "contextless" (vm: ^VM, code: ^Code) -> bool {
	if code.ins != raw_data(&unloaded_code) { return true }
	if .Lazy in code.cflags { return compile_lazy(vm, code) }
	context = vm.ctx
	if code_read(vm, code) { return true }
	if vm.exception == EMPTY { throw_syntax(vm, "Compiled code of '%s' is damaged", code.source.name) }
	return false
}

@(private = "file")
op_load_body :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
	code := frame_code(r)
	vm.pc, vm.base = pc, r
	vm.top = r[max(int(code.nregs), frame_argc(vm, r) + 1):]
	if !code_load(vm, code) { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0) }
	r[-1] = Value(uintptr(code.k))
	if heap_spent(vm) { return #must_tail op_heap_exhausted(i, code.ins[1:], r, d, vm, code.k, t, m, 0) }
	return #must_tail next(i, code.ins, r, d, vm, code.k, t, m, 0)
}

register_image_ops :: proc(d: Dispatch) { d[Op.LoadBody] = op_load_body }

is_image :: proc "contextless" (bytes: string) -> bool {
	if len(bytes) < 4 { return false }
	magic := intrinsics.unaligned_load((^u32)(raw_data(bytes)))
	return magic == IMAGE_MAGIC || magic == IMAGE_MAGIC_SWAPPED
}

image_load :: proc(vm: ^VM, bytes: string, how: bit_set[Image_Load; u8]) -> (fn: ^Function, m: ^Module, ok: bool) {
	h: Image_Header
	runtime.mem_copy(&h, raw_data(bytes), min(len(bytes), size_of(h)))
	image, how := transmute([]u8)bytes, how
	why := "it is cut off or damaged"
	switch {
	case !is_image(bytes): why = "it is something else"
	case h.magic != IMAGE_MAGIC: why = "it is for machines of the other byte order"
	case h.version != IMAGE_VERSION: why = "it is from another version of the engine"
	case int(h.size) > len(bytes) || h.size < size_of(h) + IMAGE_TAIL || h.size > u32(max(i32)):
	case .Trusted not_in how && h.sum != image_sum(image[:h.size]):
	case:
		image = image[:h.size]
		if uintptr(raw_data(image)) % IMAGE_ALIGN != 0 { how -= {.Borrowed} }
		if .Borrowed not_in how {
			image = copied(vm, image) or_return
		}
		src := new(Source)
		defer source_release(vm, src)
		src.image, src.how, src.owned, src.refs = image, how, true, 1
		gc_external(vm, source_size(src))
		io := Codec{vm = vm, image = image, at = int(h.text)}
		if .Source in h.flags { src.text = string(get_bytes(&io, u64(h.text_len))) }
		io.at = int(h.name)
		text_record(&io, &src.name)
		if io.bad { break }
		code := code_stub(vm, src, u64(h.root), 0)
		if code == nil || code.n_upvals != 0 { break }
		if .Module not_in h.flags { return new_closure(vm, code), nil, true }
		io.at = int(h.module)
		Job :: struct { io: ^Codec, src: ^Source, code: ^Code, m: ^Module }
		job := Job{io = &io, src = src, code = code}
		if !attempt(vm, proc(data: rawptr) {
			job := (^Job)(data)
			info := new(Module_Info)
			module_record(job.io, info, job.src, nil)
			if !job.io.bad { job.m = module_create(job.io.vm, job.src.name, job.src, info, job.code) }
		}, &job) { memory_throw(vm) }
		if job.m != nil { return nil, job.m, true }
	}
	if vm.exception == EMPTY { throw_syntax(vm, "Cannot load compiled code: %s", why) }
	return
}

when ROUNDTRIP {
	image_again :: proc(vm: ^VM, code: ^Code, info: ^Module_Info) -> (loaded: ^Code, module: ^Module) {
		image, ok := image_write(vm, code, info, {})
		if !ok { return }
		defer delete(image)
		fn, m, _ := image_load(vm, string(image), {})
		return fn == nil ? nil : fn.code, m
	}
}

image_lines :: proc "contextless" (src: ^Source) -> []u32 {
	h := (^Image_Header)(raw_data(src.image))
	io := Codec{image = src.image, at = int(h.lines)}
	n := min(int(h.n_lines), len(src.image))
	starts := ([^]u32)(runtime.heap_alloc((n + 1) * size_of(u32), false))
	if starts == nil { return nil }
	starts[0] = 0
	for i in 0 ..< n { starts[i + 1] = starts[i] + u32(get(&io)) }
	return starts[:h.lines == 0 ? 0 : n + 1]
}
