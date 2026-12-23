package day

import "base:intrinsics"
import "core:simd"

Regexp_Cell :: struct {
	using cell: Cell,
	re:         ^Regexp,
	source:     ^String,
	escaped:    ^String,
	groups:     ^Object,
	accounted:  int,
	mode:       Re_Flags,
	legacy:     bool,
}

RegExp_Object :: struct {
	using obj:  Object,
	last_index: Value,
	program:    ^Regexp_Cell,
}
#assert(size_of(RegExp_Object) == 32)

Re_Method :: enum u8 { Match, Match_All, Replace, Replace_All, Search, Split }

RE_CACHE_SIZE :: 64
RE_PROTO_SLOTS :: 16
RE_UNICODE_MODES :: Re_Flags{.Unicode, .Unicode_Sets}
RE_GROUPS_INLINE :: 30

Regexp_State :: struct {
	cache:         [RE_CACHE_SIZE]^Regexp_Cell,
	pristine:      [RE_PROTO_SLOTS]Value,
	proto_shape:   u32,
	altered_shape: u32,
	shape:         u32,
	match_shapes:  [2]^Shape,
	template:      ^RegExp_Object,
	exec:          Value,
	species_guard: Slot_Guard,
	last_input:    ^String,
	last_program:  ^Regexp_Cell,
	last_start:    int,
	last_repeats:  bool,
	legacy_input:  Value,
}

@(private = "file")
Captures :: struct { list: []i32, small: [32]i32 }

@(private = "file")
captures_init :: #force_inline proc "contextless" (vm: ^VM, c: ^Captures, n_groups: int) {
	if n_groups * 2 <= len(c.small) { c.list = c.small[:n_groups * 2]; return }
	storage := alloc(vm, size_of(Cell) + n_groups * 2 * size_of(i32), .Bytes)
	c.list = ([^]i32)(uintptr(storage) + size_of(Cell))[:n_groups * 2]
}

@(private = "file")
as_regexp :: #force_inline proc "contextless" (v: Value) -> ^RegExp_Object { return (^RegExp_Object)(uintptr(v)) }

@(private = "file")
is_unicode :: #force_inline proc "contextless" (flags: Re_Flags) -> bool { return flags & RE_UNICODE_MODES != {} }

@(private = "file")
proto_keys :: proc "contextless" (vm: ^VM) -> [RE_PROTO_SLOTS]Key {
	n := &vm.names
	return {
		n.constructor, n.exec, n.flags, n.hasIndices, n.global, n.ignoreCase, n.multiline, n.dotAll, n.unicode, n.unicodeSets, n.sticky,
		n.Symbol_match, n.Symbol_matchAll, n.Symbol_replace, n.Symbol_search, n.Symbol_split,
	}
}

@(private = "file")
repin_proto :: #force_no_inline proc "contextless" (vm: ^VM) -> bool {
	st := &vm.builtins.regexp
	proto := vm.protos[.RegExp]
	if proto.shape == st.altered_shape { return false }
	st.altered_shape = proto.shape
	for key, i in proto_keys(vm) {
		slot, _, found := shape_find(vm, Shape_Id(proto.shape), key)
		if !found || slot != i { return false }
	}
	st.altered_shape = 0
	st.proto_shape = proto.shape
	return true
}

@(private = "file")
proto_is_pristine :: #force_inline proc "contextless" (vm: ^VM) -> bool {
	st := &vm.builtins.regexp
	proto := vm.protos[.RegExp]
	if proto.shape != st.proto_shape && !repin_proto(vm) { return false }
	now := ([^]u8)(uintptr(proto.bf) - (RE_PROTO_SLOTS + 1) * size_of(Value))
	was := ([^]u8)(&st.pristine)
	diff: simd.u8x16
	#unroll for i in 0 ..< RE_PROTO_SLOTS / 2 {
		diff = simd.bit_or(diff, simd.bit_xor(load(simd.u8x16, now[i * 16:]), load(simd.u8x16, was[i * 16:])))
	}
	rest := transmute(simd.u64x2)diff
	return simd.extract(rest, 0) | simd.extract(rest, 1) == 0
}

@(private = "file")
EXEC_SLOT :: 1

@(private = "file")
exec_is_pristine :: #force_inline proc "contextless" (vm: ^VM, o: ^Object) -> bool {
	st := &vm.builtins.regexp
	proto := vm.protos[.RegExp]
	if o.shape != st.shape || proto.shape != st.proto_shape && !repin_proto(vm) { return false }
	return proto.bf[-2 - EXEC_SLOT] == st.exec
}

regexp_is_pristine :: #force_inline proc "contextless" (vm: ^VM, o: ^Object) -> bool {
	return o.shape == vm.builtins.regexp.shape && is_int((^RegExp_Object)(o).last_index) && proto_is_pristine(vm)
}

@(private = "file")
program_release :: proc "contextless" (vm: ^VM, c: ^Cell) {
	p := (^Regexp_Cell)(c)
	if p.re == nil { return }
	gc_external(vm, -p.accounted)
	context = vm.ctx
	re_release(p.re)
	p.re = nil
}

@(private = "file")
program_account :: #force_no_inline proc "contextless" (vm: ^VM, p: ^Regexp_Cell) {
	gc_external(vm, p.re.bytes - p.accounted)
	p.accounted = p.re.bytes
}

@(private = "file")
program_new :: proc "contextless" (vm: ^VM, source: ^String, flags: Re_Flags, legacy: bool) -> ^Regexp_Cell {
	p := (^Regexp_Cell)(alloc(vm, size_of(Regexp_Cell), .Internal))
	p.source = source
	p.mode = flags
	p.legacy = legacy
	return p
}

@(private = "file")
program_compile :: #force_no_inline proc "contextless" (vm: ^VM, p: ^Regexp_Cell) -> (re: ^Regexp, ok: bool) {
	message: string
	heap_require(vm, int(p.source.len) * 4) or_return
	if !finalizers_ready(vm) {
		memory_throw(vm)
		return nil, false
	}
	{
		context = vm.ctx
		re, message = re_compile(vm, p.source, p.mode)
	}
	if vm.heap.refused {
		if re != nil {
			context = vm.ctx
			re_release(re)
		}
		throw_stack_overflow(vm)
		return nil, false
	}
	if message != "" {
		throw_syntax(vm, "Invalid regular expression: /%s/: %s", p.source, message)
		return nil, false
	}
	p.re = re
	gc_finalizer(vm, p, program_release)
	program_account(vm, p)
	return re, true
}

@(private = "file")
engine_of :: #force_inline proc "contextless" (vm: ^VM, p: ^Regexp_Cell) -> (^Regexp, bool) {
	if p.re != nil { return p.re, true }
	return program_compile(vm, p)
}

@(private = "file")
program_for :: proc "contextless" (vm: ^VM, source: ^String, flags: Re_Flags, legacy: bool) -> (p: ^Regexp_Cell, ok: bool) {
	view := str_view(vm, source)
	hash := view.l1 != nil ? hash_bytes(view.l1, view.len) : hash_bytes(([^]u8)(view.u16s), view.len * 2)
	entry := &vm.builtins.regexp.cache[(hash + u32(transmute(u8)flags) * 0x9e37 + u32(legacy)) % RE_CACHE_SIZE]
	if p = entry^; p != nil && p.mode == flags && p.legacy == legacy && str_eq(vm, p.source, source) { return p, true }
	p = program_new(vm, source, flags, legacy)
	program_compile(vm, p) or_return
	entry^ = p
	return p, true
}

@(private = "file")
regexp_shape :: proc "contextless" (vm: ^VM, proto: ^Object) -> ^Shape {
	return shape_extend(vm, shape_root(vm, proto, .RegExp, 1), vm.names.lastIndex, {.Writable})
}

@(private = "file")
regexp_alloc :: proc "contextless" (vm: ^VM, p: ^Regexp_Cell, header: u64) -> ^RegExp_Object {
	o := (^RegExp_Object)(alloc(vm, size_of(RegExp_Object), .RegExp))
	cell_set_header(o, header)
	o.bf = empty_elements()
	o.last_index = from_int(0)
	o.program = p
	return o
}

@(private = "file")
template_header :: #force_inline proc "contextless" (o: ^Object) -> u64 {
	h := o.cell
	h.gc = 0
	return transmute(u64)h
}

@(private = "file")
regexp_create :: proc "contextless" (vm: ^VM, p: ^Regexp_Cell, proto: ^Object) -> ^RegExp_Object {
	pristine := proto == vm.protos[.RegExp]
	if pristine { object_ready(vm, proto) }
	return regexp_alloc(vm, p, pristine ? template_header(vm.builtins.regexp.template) : regexp_shape(vm, proto).header)
}

regexp_literal :: proc "contextless" (vm: ^VM, source: ^String, flags: Re_Flags) -> ^RegExp_Object {
	return regexp_create(vm, program_new(vm, source, flags, true), vm.protos[.RegExp])
}

regexp_clone :: proc "contextless" (vm: ^VM, literal: Value) -> Value {
	return from_cell(regexp_alloc(vm, as_regexp(literal).program, template_header(vm.builtins.regexp.template)))
}

@(private = "file")
op_new_regexp :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> (ok: bool) {
	r[ins_a(i)] = regexp_clone(vm, k[ins_bc(i)])
	return true
}

register_regexp_ops :: proc(d: Dispatch) { d[Op.NewRegExp] = slow(op_new_regexp, 0) }

@(private = "file")
flags_from_value :: proc "contextless" (vm: ^VM, v: Value) -> (flags: Re_Flags, ok: bool) {
	s := to_str(vm, v) or_return
	view := str_view(vm, s)
	valid := view.l1 != nil
	if valid { flags, valid = re_parse_flags(string(view.l1[:view.len])) }
	if !valid { throw_syntax(vm, "Invalid flags supplied to RegExp constructor '%s'", s) }
	return flags, valid
}

@(private = "file")
program_from_values :: proc "contextless" (vm: ^VM, pattern, flags: Value, legacy: bool) -> (p: ^Regexp_Cell, ok: bool) {
	source := str_empty(vm)
	if pattern != UNDEFINED { source = to_str(vm, pattern) or_return }
	parsed: Re_Flags
	if flags != UNDEFINED { parsed = flags_from_value(vm, flags) or_return }
	return program_for(vm, source, parsed, legacy)
}

is_regexp :: proc "contextless" (vm: ^VM, v: Value) -> (yes: bool, ok: bool) {
	if !is_object(v) { return false, true }
	if regexp_is_pristine(vm, as_object(v)) { return true, true }
	matcher := get(vm, v, vm.names.Symbol_match) or_return
	if matcher != UNDEFINED { return to_bool(matcher), true }
	return cell_kind(v) == .RegExp, true
}

@(private = "file")
regexp_new :: proc "contextless" (vm: ^VM, pattern, flags, new_target: Value, called: bool) -> (res: Value, ok: bool) {
	self := from_cell(vm.ctors[.RegExp])
	from_regexp := is_regexp(vm, pattern) or_return
	if called && from_regexp && flags == UNDEFINED {
		ctor := get(vm, pattern, vm.names.constructor) or_return
		if ctor == self { return pattern, true }
	}
	legacy := new_target == self
	if is_kind(pattern, .RegExp) {
		p := as_regexp(pattern).program
		proto := proto_from_ctor(vm, new_target, .RegExp) or_return
		parsed := p.mode
		if flags != UNDEFINED { parsed = flags_from_value(vm, flags) or_return }
		if parsed != p.mode || p.legacy != legacy { p = program_for(vm, p.source, parsed, legacy) or_return }
		return from_cell(regexp_create(vm, p, proto)), true
	}
	source, mode := pattern, flags
	if from_regexp {
		source = get(vm, pattern, vm.names.source) or_return
		if flags == UNDEFINED { mode = get(vm, pattern, vm.names.flags) or_return }
	}
	proto := proto_from_ctor(vm, new_target, .RegExp) or_return
	p := program_from_values(vm, source, mode, legacy) or_return
	return from_cell(regexp_create(vm, p, proto)), true
}

@(private = "file")
regexp_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return regexp_new(vm, arg(args, argc, 0), arg(args, argc, 1), this, false)
}

@(private = "file")
regexp_as_function :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return regexp_new(vm, arg(args, argc, 0), arg(args, argc, 1), from_cell(vm.ctors[.RegExp]), true)
}

@(private = "file")
this_regexp :: #force_inline proc "contextless" (vm: ^VM, this: Value, method: string) -> (^RegExp_Object, bool) {
	if is_kind(this, .RegExp) { return as_regexp(this), true }
	throw_type(vm, "RegExp.prototype.%s called on incompatible receiver", method)
	return nil, false
}

@(private = "file")
this_object :: #force_inline proc "contextless" (vm: ^VM, this: Value, method: string) -> (^Object, bool) {
	if is_object(this) { return as_object(this), true }
	throw_type(vm, "RegExp.prototype.%s called on incompatible receiver", method)
	return nil, false
}

@(private = "file")
regexp_compile :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	r := this_regexp(vm, this, "compile") or_return
	if !r.program.legacy { return throw_type(vm, "RegExp.prototype.compile called on a subclass instance") }
	pattern, flags := arg(args, argc, 0), arg(args, argc, 1)
	p: ^Regexp_Cell
	if is_kind(pattern, .RegExp) {
		if flags != UNDEFINED { return throw_type(vm, "Invalid flags supplied to RegExp.prototype.compile") }
		p = as_regexp(pattern).program
		if !p.legacy { p = program_for(vm, p.source, p.mode, true) or_return }
	} else {
		p = program_from_values(vm, pattern, flags, true) or_return
	}
	r.program = p
	barrier(vm, r, from_cell(p))
	set_last_index(vm, r, 0) or_return
	return this, true
}

@(private = "file")
set_last_index :: #force_inline proc "contextless" (vm: ^VM, r: ^RegExp_Object, i: int) -> bool {
	if r.shape == vm.builtins.regexp.shape { r.last_index = from_int(i32(i)); return true }
	return set(vm, from_cell(r), vm.names.lastIndex, from_int(i32(i)), true)
}

@(private = "file")
match_at :: #force_inline proc "contextless" (vm: ^VM, p: ^Regexp_Cell, re: ^Regexp, input: Re_Subject, start: int, sticky: bool, captures: []i32) -> (matched, ok: bool) {
	return match_result(vm, p, re, re_exec(&vm.regexp, re, input.data, input.length, start, raw_data(captures), re_mode(input.shift, sticky, len(captures) / 2)))
}

@(private = "file")
match_next :: proc "contextless" (vm: ^VM, p: ^Regexp_Cell, run: ^Re_Run_State, start: int, captures: []i32) -> (matched, ok: bool) {
	return match_result(vm, p, run.re, re_next(run, start, raw_data(captures)))
}

@(private = "file")
match_result :: #force_inline proc "contextless" (vm: ^VM, p: ^Regexp_Cell, re: ^Regexp, result: Re_Result) -> (matched, ok: bool) {
	if re.bytes != p.accounted { program_account(vm, p) }
	if result == .Too_Complex {
		stopped := vm.heap.refused
		when EMBED { stopped ||= interrupt_pending(vm) }
		if stopped { throw_stack_overflow(vm) } else { throw_range(vm, "Regular expression too complex") }
		return false, false
	}
	return result == .Match, true
}

@(private = "file")
remember_match :: #force_inline proc "contextless" (vm: ^VM, p: ^Regexp_Cell, s: ^String, start: int) {
	st := &vm.builtins.regexp
	st.last_input = s
	st.last_program = p
	st.last_start = start
	st.last_repeats = false
	st.legacy_input = EMPTY
}

@(private = "file")
RE_THREW :: RE_UNDECIDED

@(private = "file")
probe :: #force_no_inline proc "contextless" (vm: ^VM, p: ^Regexp_Cell, s: ^String, start: int, sticky: bool) -> (found: u64) {
	if p.re == nil { return probe_slow(vm, p, s, start, sticky) }
	found = re_probe(&vm.regexp, p.re, re_subject(vm, s), start, sticky)
	if found >= RE_UNDECIDED {
		if found == RE_UNDECIDED { return probe_slow(vm, p, s, start, sticky) }
		return found
	}
	remember_match(vm, p, s, int(u32(found)))
	return found
}

@(private = "file")
probe_slow :: #force_no_inline proc "contextless" (vm: ^VM, p: ^Regexp_Cell, s: ^String, start: int, sticky: bool) -> u64 {
	re, ready := engine_of(vm, p)
	if !ready { return RE_THREW }
	bounds: [2]i32
	matched, ok := match_at(vm, p, re, re_subject(vm, s), start, sticky, bounds[:])
	if !ok { return RE_THREW }
	if !matched { return RE_NONE }
	remember_match(vm, p, s, int(bounds[0]))
	return transmute(u64)bounds
}

@(private = "file")
advance :: #force_inline proc "contextless" (v: Str_View, i: int, unicode: bool) -> int {
	if !unicode || v.l1 != nil || i + 1 >= v.len { return i + 1 }
	return v.u16s[i] & 0xfc00 == 0xd800 && v.u16s[i + 1] & 0xfc00 == 0xdc00 ? i + 2 : i + 1
}

@(private = "file")
substring :: #force_inline proc "contextless" (vm: ^VM, s: ^String, subject: Re_Subject, start, end: int) -> ^String {
	n := end - start
	if subject.shift == 0 && uint(n - 1) <= STR_SHORT - 1 {
		text := ([^]u8)(subject.data + uintptr(start))
		return n == 1 ? vm.atoms.chars[text[0]] : str_short(vm, text, n)
	}
	return str_slice(vm, s, start, end)
}

@(private = "file")
capture_value :: #force_inline proc "contextless" (vm: ^VM, s: ^String, subject: Re_Subject, captures: []i32, group: int) -> Value {
	start := captures[group * 2]
	if start < 0 { return UNDEFINED }
	return from_cell(substring(vm, s, subject, int(start), int(captures[group * 2 + 1])))
}

@(private = "file")
groups_template :: #force_no_inline proc "contextless" (vm: ^VM, p: ^Regexp_Cell) -> ^Object {
	o := new_object(vm, nil, min(len(p.re.names), RE_GROUPS_INLINE))
	for n in p.re.names { put(vm, o, atom(vm, n.name), UNDEFINED) }
	p.groups = o
	barrier(vm, p, from_cell(o))
	return o
}

@(private = "file")
name_is_repeated :: #force_inline proc "contextless" (names: []Re_Name, i: int) -> bool {
	for n in names[:i] { if n.name == names[i].name { return true } }
	return false
}

@(private = "file")
name_slot :: #force_no_inline proc "contextless" (vm: ^VM, o: ^Object, name: string) -> int {
	slot, _, _ := shape_find(vm, Shape_Id(o.shape), atom(vm, name))
	return slot
}

@(private = "file")
groups_object :: proc "contextless" (vm: ^VM, p: ^Regexp_Cell, values: [^]Value) -> Value {
	names := p.re.names
	if len(names) == 0 { return UNDEFINED }
	template := p.groups != nil ? p.groups : groups_template(vm, p)
	has_duplicates := len(names) != int(obj_shape(vm, template).slots)
	if len(names) <= RE_GROUPS_INLINE {
		o := (^Object)(alloc(vm, size_of(Object) + int(template.aux) * size_of(Value), .Object))
		cell_set_header(o, template_header(template))
		o.bf = empty_elements()
		slots := obj_inline(o)
		if !has_duplicates {
			for name, i in names { slots[i] = values[name.group] }
			return from_cell(o)
		}
		n := 0
		for name, i in names {
			v := values[name.group]
			if !name_is_repeated(names, i) {
				slots[n] = v
				n += 1
			} else if v != UNDEFINED { slots[name_slot(vm, o, name.name)] = v }
		}
		return from_cell(o)
	}
	o := new_object(vm, nil)
	for name, i in names {
		v := values[name.group]
		if v != UNDEFINED || !has_duplicates || !name_is_repeated(names, i) { put(vm, o, atom(vm, name.name), v) }
	}
	return from_cell(o)
}

@(private = "file")
indices_array :: proc "contextless" (vm: ^VM, p: ^Regexp_Cell, captures: []i32) -> ^Object {
	n := len(captures) / 2
	a := new_array(vm, 0, u32(n))
	for i in 0 ..< n {
		v := UNDEFINED
		if captures[i * 2] >= 0 { v = from_cell(new_array_from(vm, {from_int(captures[i * 2]), from_int(captures[i * 2 + 1])})) }
		array_push(vm, a, v)
	}
	if int(elem_hdr(a).len) == n { put(vm, a, vm.names.groups, groups_object(vm, p, a.bf)) }
	return a
}

@(private = "file")
MATCH_INDEX, MATCH_INPUT, MATCH_GROUPS, MATCH_INDICES :: 0, 1, 2, 3

@(private = "file")
match_array :: proc "contextless" (vm: ^VM, p: ^Regexp_Cell, s: ^String, subject: Re_Subject, captures: []i32) -> ^Object {
	n := len(captures) / 2
	has_indices := .Has_Indices in p.mode
	shape := vm.builtins.regexp.match_shapes[int(has_indices)]
	bf, cap := storage_alloc(vm, ool_cap_for(shape, shape.slots), n)
	(^Elem_Hdr)(&bf[-1])^ = {u32(n), cap}
	a := (^Object)(alloc(vm, size_of(Object), .Array))
	cell_set_header(a, shape.header)
	a.bf = bf
	slots := ([^]Value)(uintptr(bf) - uintptr(2 + MATCH_INDICES) * size_of(Value))
	slots[MATCH_INDICES - MATCH_INDEX] = from_int(captures[0])
	slots[MATCH_INDICES - MATCH_INPUT] = from_cell(s)
	for i in 0 ..< n {
		bf[i] = capture_value(vm, s, subject, captures, i)
		barrier(vm, a, bf[i])
	}
	slots[MATCH_INDICES - MATCH_GROUPS] = len(p.re.names) == 0 ? UNDEFINED : groups_object(vm, p, bf)
	barrier_cell(vm, a)
	if has_indices { slots[0] = from_cell(indices_array(vm, p, captures)) }
	barrier_cell(vm, a)
	return a
}

@(private = "file")
STATEFUL :: Re_Flags{.Global, .Sticky}

@(private = "file")
builtin_exec :: proc "contextless" (vm: ^VM, r: ^RegExp_Object, s: ^String, $TEST: bool) -> (res: Value, ok: bool) {
	last: i64
	if is_int(r.last_index) { last = max(0, i64(as_int(r.last_index))) } else { last = to_length(vm, r.last_index) or_return }
	p := r.program
	stateful := p.mode & STATEFUL != {}
	if !stateful { last = 0 }
	when TEST {
		found := RE_NONE
		if last <= i64(s.len) { found = probe(vm, p, s, int(last), .Sticky in p.mode) }
		if found == RE_THREW { return EXC, false }
		if stateful { set_last_index(vm, r, found == RE_NONE ? 0 : int(found >> 32)) or_return }
		return from_bool(found != RE_NONE), true
	} else {
		re := engine_of(vm, p) or_return
		matched := false
		captures: Captures = ---
		subject: Re_Subject
		if last <= i64(s.len) {
			captures_init(vm, &captures, re.n_groups)
			subject = re_subject(vm, s)
			matched = match_at(vm, p, re, subject, int(last), .Sticky in p.mode, captures.list[:]) or_return
		}
		if !matched {
			if stateful { set_last_index(vm, r, 0) or_return }
			return NULL, true
		}
		if stateful { set_last_index(vm, r, int(captures.list[1])) or_return }
		remember_match(vm, p, s, int(captures.list[0]))
		return from_cell(match_array(vm, p, s, subject, captures.list[:])), true
	}
}

@(private = "file")
regexp_exec :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	r := this_regexp(vm, this, "exec") or_return
	s := to_str(vm, arg(args, argc, 0)) or_return
	return builtin_exec(vm, r, s, false)
}

@(private = "file")
exec_any :: proc "contextless" (vm: ^VM, o: ^Object, s: ^String, $TEST: bool) -> (res: Value, ok: bool) {
	exec := get_from(vm, o, vm.names.exec, from_cell(o)) or_return
	if is_callable(exec) && !(exec == vm.builtins.regexp.exec && o.kind == .RegExp) {
		result := call(vm, exec, from_cell(o), from_cell(s)) or_return
		if result != NULL && !is_object(result) { return throw_type(vm, "RegExp exec method returned neither an object nor null") }
		return TEST ? from_bool(result != NULL) : result, true
	}
	r := this_regexp(vm, from_cell(o), "exec") or_return
	return builtin_exec(vm, r, s, TEST)
}

@(private = "file")
regexp_test :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := this_object(vm, this, "test") or_return
	s := to_str(vm, arg(args, argc, 0)) or_return
	if exec_is_pristine(vm, o) { return builtin_exec(vm, (^RegExp_Object)(o), s, true) }
	return exec_any(vm, o, s, true)
}

@(private = "file")
regexp_call :: proc($M: Intrinsic) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64) -> Value {
		f := r[ins_b(i) + THIS_SLOT:]
		tested := ins_x(i) & RESULT_TESTED != 0
		matcher, subject := f[0], f[1]
		when M == .String_Match { matcher, subject = subject, matcher }
		if ins_c(i) == 0 || !is_string(subject) || !is_kind(matcher, .RegExp) { return #must_tail op_call_native(i, pc, r, d, vm, k, t, m, acc) }
		o := (^RegExp_Object)(uintptr(matcher))
		when M == .Regexp_Exec { fits := is_int(o.last_index) }
		when M == .Regexp_Test { fits := is_int(o.last_index) && exec_is_pristine(vm, o) }
		when M == .String_Match { fits := tested && regexp_is_pristine(vm, o) }
		if !fits { return #must_tail op_call_native(i, pc, r, d, vm, k, t, m, acc) }
		vm.pc, vm.base, vm.top = pc, r, f[1 + ins_c(i):]
		if (M == .Regexp_Test || tested) && o.program.mode & STATEFUL == {} {
			found := probe(vm, o.program, as_string(subject), 0, false)
			if intrinsics.expect(found == RE_THREW, false) { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0) }
			when M == .Regexp_Test { r[ins_a(i)] = from_bool(found != RE_NONE) } else { r[ins_a(i)] = found == RE_NONE ? NULL : TRUE }
			if heap_spent(vm) { return #must_tail op_heap_exhausted(i, pc, r, d, vm, k, t, m, 0) }
			return #must_tail next(i, pc[1:], r, d, vm, k, t, m, 0)
		}
		v: Value
		ok: bool
		when M == .String_Match {
			if .Global in o.program.mode { v, ok = any_match(vm, o, as_string(subject)) } else { v, ok = builtin_exec(vm, o, as_string(subject), true) }
		} else when M == .Regexp_Test {
			v, ok = builtin_exec(vm, o, as_string(subject), true)
		} else {
			if tested { v, ok = builtin_exec(vm, o, as_string(subject), true) } else { v, ok = builtin_exec(vm, o, as_string(subject), false) }
		}
		if intrinsics.expect(!ok, false) { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0) }
		when M != .Regexp_Test { if v == FALSE { v = NULL } }
		r[ins_a(i)] = v
		if heap_spent(vm) { return #must_tail op_heap_exhausted(i, pc, r, d, vm, k, t, m, 0) }
		return #must_tail next(i, pc[1:], r, d, vm, k, t, m, 0)
	}
}

regexp_intrinsics :: proc(h: ^[Intrinsic]Op_Handler) {
	h[.Regexp_Exec] = regexp_call(.Regexp_Exec)
	h[.Regexp_Test] = regexp_call(.Regexp_Test)
	h[.String_Match] = regexp_call(.String_Match)
}

@(private = "file")
any_match :: proc "contextless" (vm: ^VM, r: ^RegExp_Object, s: ^String) -> (res: Value, ok: bool) {
	p := r.program
	found := probe(vm, p, s, 0, .Sticky in p.mode)
	if found == RE_THREW { return EXC, false }
	r.last_index = from_int(0)
	if found == RE_NONE { return FALSE, true }
	vm.builtins.regexp.last_repeats = true
	return TRUE, true
}

@(private = "file")
regexp_to_string :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := this_object(vm, this, "toString") or_return
	source := get_from(vm, o, vm.names.source, this) or_return
	source_text := to_str(vm, source) or_return
	flags := get_from(vm, o, vm.names.flags, this) or_return
	flags_text := to_str(vm, flags) or_return
	sb: Str_Builder = ---
	sb_init(vm, &sb)
	sb_byte(&sb, '/')
	sb_str(&sb, source_text)
	sb_byte(&sb, '/')
	sb_str(&sb, flags_text)
	s := sb_finish(&sb) or_return
	return from_cell(s), true
}

@(private = "file")
escape_source :: proc "contextless" (vm: ^VM, source: ^String) -> (s: ^String, ok: bool) {
	v := str_view(vm, source)
	if v.len == 0 { return str_from_utf8(vm, "(?:)"), true }
	sb: Str_Builder = ---
	sb_init(vm, &sb)
	copied := 0
	escaped, in_class := false, false
	for i in 0 ..< v.len {
		c := view_at(v, i)
		replacement := ""
		switch c {
		case '\n':   replacement = "\\n"
		case '\r':   replacement = "\\r"
		case 0x2028: replacement = "\\u2028"
		case 0x2029: replacement = "\\u2029"
		case '/':    if !escaped && !in_class { replacement = "\\/" }
		case '[':    if !escaped { in_class = true }
		case ']':    if !escaped { in_class = false }
		}
		if replacement != "" {
			sb_view(&sb, view_sub(v, copied, i))
			sb_ascii(&sb, escaped ? replacement[1:] : replacement)
			copied = i + 1
		}
		escaped = c == '\\' && !escaped
	}
	if copied == 0 { return source, true }
	sb_view(&sb, view_sub(v, copied, v.len))
	return sb_finish(&sb)
}

@(private = "file")
regexp_source :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	if this == from_cell(vm.protos[.RegExp]) { return from_cell(str_from_utf8(vm, "(?:)")), true }
	r := this_regexp(vm, this, "source") or_return
	p := r.program
	if p.escaped == nil {
		p.escaped = escape_source(vm, p.source) or_return
		barrier(vm, p, from_cell(p.escaped))
	}
	return from_cell(p.escaped), true
}

@(private = "file")
flags_to_str :: proc "contextless" (vm: ^VM, flags: Re_Flags) -> ^String {
	chars := RE_FLAG_CHARS
	text: [8]u8
	n := 0
	for f in Re_Flag {
		if f in flags {
			text[n] = chars[int(f)]
			n += 1
		}
	}
	return str_from_latin1(vm, text[:n])
}

@(private = "file")
regexp_flags :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := this_object(vm, this, "flags") or_return
	if regexp_is_pristine(vm, o) { return from_cell(flags_to_str(vm, (^RegExp_Object)(o).program.mode)), true }
	names := [Re_Flag]Key {
		.Has_Indices = vm.names.hasIndices, .Global = vm.names.global, .Ignore_Case = vm.names.ignoreCase, .Multiline = vm.names.multiline,
		.Dot_All = vm.names.dotAll, .Unicode = vm.names.unicode, .Unicode_Sets = vm.names.unicodeSets, .Sticky = vm.names.sticky,
	}
	flags: Re_Flags
	for f in Re_Flag {
		v := get_from(vm, o, names[f], this) or_return
		if to_bool(v) { flags += {f} }
	}
	return from_cell(flags_to_str(vm, flags)), true
}

@(private = "file")
regexp_has_flag :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	flag := Re_Flag(as_int((^Native_Function)(vm.callee).data[0]))
	if is_kind(this, .RegExp) { return from_bool(flag in as_regexp(this).program.mode), true }
	if this == from_cell(vm.protos[.RegExp]) { return UNDEFINED, true }
	return throw_type(vm, "RegExp flag getter called on incompatible receiver")
}

@(private = "file")
Flag_Text :: struct { global, unicode, sticky: bool, text: ^String }

@(private = "file")
read_flags :: proc "contextless" (vm: ^VM, o: ^Object) -> (f: Flag_Text, ok: bool) {
	v := get_from(vm, o, vm.names.flags, from_cell(o)) or_return
	f.text = to_str(vm, v) or_return
	text := str_view(vm, f.text)
	for i in 0 ..< text.len {
		switch view_at(text, i) {
		case 'g': f.global = true
		case 'y': f.sticky = true
		case 'u', 'v': f.unicode = true
		}
	}
	return f, true
}

@(private = "file")
Generic :: struct { vm: ^VM, o: ^Object, s: ^String, unicode: bool }

@(private = "file")
generic_last_index :: proc "contextless" (g: ^Generic) -> (i: i64, ok: bool) {
	v := get_from(g.vm, g.o, g.vm.names.lastIndex, from_cell(g.o)) or_return
	return to_length(g.vm, v)
}

@(private = "file")
generic_seek :: proc "contextless" (g: ^Generic, i: i64) -> bool {
	return set(g.vm, from_cell(g.o), g.vm.names.lastIndex, from_i64(i), true)
}

@(private = "file")
generic_advance :: proc "contextless" (g: ^Generic, i: i64) -> i64 {
	return i >= i64(g.s.len) ? i + 1 : i64(advance(str_view(g.vm, g.s), int(i), g.unicode))
}

@(private = "file")
generic_step_over_empty :: proc "contextless" (g: ^Generic) -> (ok: bool) {
	i := generic_last_index(g) or_return
	return generic_seek(g, generic_advance(g, i))
}

@(private = "file")
match_text :: #force_inline proc "contextless" (vm: ^VM, result: Value) -> (s: ^String, ok: bool) {
	v := get_index(vm, result, 0) or_return
	return to_str(vm, v)
}

@(private = "file")
match_all_texts :: proc "contextless" (vm: ^VM, r: ^RegExp_Object, s: ^String) -> (res: Value, ok: bool) {
	p := r.program
	re := engine_of(vm, p) or_return
	r.last_index = from_int(0)
	subject := re_subject(vm, s)
	view := re_view(subject)
	unicode, sticky := is_unicode(p.mode), .Sticky in p.mode
	bounds: [2]i32
	a: ^Object
	last_start := 0
	run := re_begin(&vm.regexp, re, subject, sticky, 1)
	direct := Re_Direct.None
	operand: uintptr
	if !re.indirect && subject.shift == 0 && !sticky { direct, operand = re_direct(&vm.regexp, re, subject.length) }
	for at := 0; at <= view.len; {
		heap_ok(vm) or_return
		if direct != .None {
			from, to := re_find_direct(direct, operand, view.l1[at:], view.l1[view.len:])
			if from == nil { break }
			bounds = {i32(uintptr(from) - subject.data), i32(uintptr(to) - subject.data)}
		} else {
			matched := match_next(vm, p, &run, at, bounds[:]) or_return
			if !matched { break }
		}
		if a == nil { a = new_array(vm, 0) }
		start, end := int(bounds[0]), int(bounds[1])
		array_append(vm, a, from_cell(substring(vm, s, subject, start, end))) or_return
		last_start = start
		at = end > start ? end : advance(view, end, unicode)
	}
	if a == nil { return NULL, true }
	remember_match(vm, p, s, last_start)
	return from_cell(a), true
}

@(private = "file")
regexp_match :: proc "contextless" (vm: ^VM, o: ^Object, s: ^String) -> (res: Value, ok: bool) {
	if regexp_is_pristine(vm, o) {
		r := (^RegExp_Object)(o)
		if .Global in r.program.mode { return match_all_texts(vm, r, s) }
		return builtin_exec(vm, r, s, false)
	}
	flags := read_flags(vm, o) or_return
	if !flags.global { return exec_any(vm, o, s, false) }
	g := Generic{vm, o, s, flags.unicode}
	generic_seek(&g, 0) or_return
	a: ^Object
	for {
		result := exec_any(vm, o, s, false) or_return
		if result == NULL { return a == nil ? NULL : from_cell(a), true }
		text := match_text(vm, result) or_return
		if a == nil { a = new_array(vm, 0) }
		array_append(vm, a, from_cell(text)) or_return
		if text.len == 0 { generic_step_over_empty(&g) or_return }
	}
}

@(private = "file")
regexp_symbol_match :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := this_object(vm, this, "[Symbol.match]") or_return
	s := to_str(vm, arg(args, argc, 0)) or_return
	return regexp_match(vm, o, s)
}

@(private = "file")
regexp_search :: proc "contextless" (vm: ^VM, o: ^Object, s: ^String) -> (res: Value, ok: bool) {
	if exec_is_pristine(vm, o) && is_int((^RegExp_Object)(o).last_index) {
		p := (^RegExp_Object)(o).program
		found := probe(vm, p, s, 0, .Sticky in p.mode)
		if found == RE_THREW { return EXC, false }
		return from_int(i32(found)), true
	}
	self := from_cell(o)
	previous := get_from(vm, o, vm.names.lastIndex, self) or_return
	if !same_value(vm, previous, from_int(0)) { set(vm, self, vm.names.lastIndex, from_int(0), true) or_return }
	result := exec_any(vm, o, s, false) or_return
	current := get_from(vm, o, vm.names.lastIndex, self) or_return
	if !same_value(vm, current, previous) { set(vm, self, vm.names.lastIndex, previous, true) or_return }
	if result == NULL { return from_int(-1), true }
	return get(vm, result, vm.names.index)
}

@(private = "file")
regexp_symbol_search :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := this_object(vm, this, "[Symbol.search]") or_return
	s := to_str(vm, arg(args, argc, 0)) or_return
	return regexp_search(vm, o, s)
}

@(private = "file")
species_pristine :: #force_inline proc "contextless" (vm: ^VM, o: ^Object) -> bool {
	return regexp_is_pristine(vm, o) && guard_holds(&vm.builtins.regexp.species_guard)
}

@(private = "file")
ITER_GLOBAL :: u8(1)
@(private = "file")
ITER_UNICODE :: u8(2)
@(private = "file")
ITER_DONE :: u8(4)

@(private = "file")
string_iterator_new :: proc "contextless" (vm: ^VM, matcher: ^Object, s: ^String, global, unicode: bool) -> Value {
	it := (^Builtin_Iterator)(new_object_kind(vm, .Iterator, size_of(Builtin_Iterator), vm.protos[.RegExp_String_Iterator]))
	it.sub = .RegExp_String
	it.state = (global ? ITER_GLOBAL : 0) | (unicode ? ITER_UNICODE : 0)
	it.a = from_cell(matcher)
	it.b = from_cell(s)
	it.c = UNDEFINED
	return from_cell(it)
}

@(private = "file")
string_iterator_step :: proc "contextless" (vm: ^VM, it: ^Builtin_Iterator) -> (v: Value, done: bool, ok: bool) {
	if it.state & ITER_DONE != 0 { return UNDEFINED, true, true }
	o, s := as_object(it.a), as_string(it.b)
	if exec_is_pristine(vm, o) {
		v = builtin_exec(vm, (^RegExp_Object)(o), s, false) or_return
	} else {
		v = exec_any(vm, o, s, false) or_return
	}
	if v == NULL {
		it.state |= ITER_DONE
		return UNDEFINED, true, true
	}
	if it.state & ITER_GLOBAL == 0 {
		it.state |= ITER_DONE
		return v, false, true
	}
	text := match_text(vm, v) or_return
	if text.len == 0 {
		g := Generic{vm, o, s, it.state & ITER_UNICODE != 0}
		generic_step_over_empty(&g) or_return
	}
	return v, false, true
}

@(private = "file")
regexp_match_all :: proc "contextless" (vm: ^VM, o: ^Object, s: ^String) -> (res: Value, ok: bool) {
	if species_pristine(vm, o) {
		r := (^RegExp_Object)(o)
		p := r.program
		matcher := regexp_alloc(vm, p, template_header(vm.builtins.regexp.template))
		matcher.last_index = r.last_index
		return string_iterator_new(vm, matcher, s, .Global in p.mode, is_unicode(p.mode)), true
	}
	ctor := species_constructor(vm, o, vm.ctors[.RegExp]) or_return
	flags := read_flags(vm, o) or_return
	made := construct(vm, from_cell(ctor), from_cell(ctor), from_cell(o), from_cell(flags.text)) or_return
	source := Generic{vm, o, s, flags.unicode}
	last := generic_last_index(&source) or_return
	matcher := Generic{vm, as_object(made), s, flags.unicode}
	generic_seek(&matcher, last) or_return
	return string_iterator_new(vm, matcher.o, s, flags.global, flags.unicode), true
}

@(private = "file")
regexp_symbol_match_all :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := this_object(vm, this, "[Symbol.matchAll]") or_return
	s := to_str(vm, arg(args, argc, 0)) or_return
	return regexp_match_all(vm, o, s)
}

@(private = "file")
Part_Kind :: enum i32 { Literal, Match, Before, After, Group, Named }
@(private = "file")
Part :: struct { kind: Part_Kind, a, b: i32 }
@(private = "file")
Template :: struct { text: Str_View, parts: []Part, small: [12]Part }

@(private = "file")
template_push :: proc "contextless" (vm: ^VM, t: ^Template, n: ^int, part: Part) {
	if n^ == len(t.parts) {
		cap := n^ * 2
		storage := alloc(vm, size_of(Cell) + cap * size_of(Part), .Bytes)
		grown := ([^]Part)(uintptr(storage) + size_of(Cell))[:cap]
		copy(grown, t.parts)
		t.parts = grown
	}
	t.parts[n^] = part
	n^ += 1
}

@(private = "file")
dollar_in :: proc "contextless" (vm: ^VM, text: Str_View) -> int {
	return text.len == 0 ? -1 : view_index_of(text, str_view(vm, vm.atoms.chars['$']), 0)
}

@(private = "file")
template_parse :: proc "contextless" (vm: ^VM, t: ^Template, text: Str_View, first, n_captures: int, named: bool) {
	t.text = text
	t.parts = t.small[:]
	n, from := 0, 0
	dollar, close := str_view(vm, vm.atoms.chars['$']), str_view(vm, vm.atoms.chars['>'])
	for i := first; i >= 0 && i + 1 < text.len; {
		part: Part
		used := 0
		c := view_at(text, i + 1)
		switch c {
		case '$':  part, used = {.Literal, i32(i), i32(i + 1)}, 2
		case '&':  part, used = {.Match, 0, 0}, 2
		case '`':  part, used = {.Before, 0, 0}, 2
		case '\'': part, used = {.After, 0, 0}, 2
		case '0' ..= '9':
			group := int(c - '0')
			used = 2
			if i + 2 < text.len {
				d := int(view_at(text, i + 2)) - '0'
				if d >= 0 && d <= 9 && group * 10 + d >= 1 && group * 10 + d <= n_captures {
					group = group * 10 + d
					used = 3
				}
			}
			if group == 0 || group > n_captures { used = 0 }
			part = {.Group, i32(group), 0}
		case '<':
			if !named { break }
			end := view_index_of(text, close, i + 2)
			if end >= 0 { part, used = {.Named, i32(i + 2), i32(end)}, end + 1 - i }
		}
		if used == 0 {
			i = view_index_of(text, dollar, i + 1)
			continue
		}
		if i > from { template_push(vm, t, &n, {.Literal, i32(from), i32(i)}) }
		template_push(vm, t, &n, part)
		from = i + used
		i = view_index_of(text, dollar, from)
	}
	if from < text.len { template_push(vm, t, &n, {.Literal, i32(from), i32(text.len)}) }
	t.parts = t.parts[:n]
}

@(private = "file")
name_equals :: proc "contextless" (v: Str_View, name: string) -> bool {
	i, k := 0, 0
	for i < v.len {
		cp, units := view_code_point(v, i)
		buf: [4]u8
		n := utf8_put(raw_data(buf[:]), cp)
		if k + n > len(name) || string(buf[:n]) != name[k:k + n] { return false }
		i += units
		k += n
	}
	return k == len(name)
}

@(private = "file")
template_bind_names :: proc "contextless" (t: ^Template, names: []Re_Name) {
	for &part in t.parts {
		if part.kind != .Named { continue }
		name := view_sub(t.text, int(part.a), int(part.b))
		part.a = -1
		for n, i in names { if name_equals(name, n.name) { part.a = i32(i); break } }
	}
}

@(private = "file")
template_expand :: proc "contextless" (sb: ^Str_Builder, t: ^Template, subject: Str_View, captures: []i32, names: []Re_Name) {
	for part in t.parts {
		group := -1
		switch part.kind {
		case .Literal: sb_view(sb, view_sub(t.text, int(part.a), int(part.b)))
		case .Match:   group = 0
		case .Before:  sb_view(sb, view_sub(subject, 0, int(captures[0])))
		case .After:   sb_view(sb, view_sub(subject, int(captures[1]), subject.len))
		case .Group:   group = int(part.a)
		case .Named:
			if part.a < 0 { continue }
			first := names[part.a]
			group = first.group
			if captures[group * 2] < 0 {
				for n in names[part.a + 1:] { if captures[n.group * 2] >= 0 && n.name == first.name { group = n.group; break } }
			}
		}
		if group >= 0 && captures[group * 2] >= 0 { sb_view(sb, view_sub(subject, int(captures[group * 2]), int(captures[group * 2 + 1]))) }
	}
}

sb_substitution :: #force_inline proc "contextless" (sb: ^Str_Builder, tpl, subject: Str_View, start, end: int) {
	t: Template = ---
	template_parse(sb.vm, &t, tpl, dollar_in(sb.vm, tpl), 0, false)
	template_expand(sb, &t, subject, {i32(start), i32(end)}, nil)
}

@(private = "file")
Pieces :: struct { sb: Str_Builder, s: ^String, view: Str_View, subject: Re_Subject, from, to: int, started: bool }

@(private = "file")
pieces_keep :: #force_inline proc "contextless" (p: ^Pieces, from, to: int) {
	if from == to { return }
	if p.started { sb_view(&p.sb, view_sub(p.view, from, to)); return }
	if p.from == p.to { p.from, p.to = from, to; return }
	pieces_start(p)
	sb_view(&p.sb, view_sub(p.view, from, to))
}

@(private = "file")
pieces_start :: #force_no_inline proc "contextless" (p: ^Pieces) {
	p.started = true
	sb_init(p.sb.vm, &p.sb, p.view.len)
	sb_view(&p.sb, view_sub(p.view, p.from, p.to))
}

@(private = "file")
pieces_finish :: proc "contextless" (p: ^Pieces) -> (res: Value, ok: bool) {
	if !p.started { return from_cell(substring(p.sb.vm, p.s, p.subject, p.from, p.to)), true }
	out := sb_finish(&p.sb) or_return
	return from_cell(out), true
}

@(private = "file")
replace_direct :: #force_no_inline proc "contextless" (vm: ^VM, p: ^Regexp_Cell, s: ^String, base: [^]u8, plain: Str_View, direct: Re_Direct, operand: uintptr, first, first_end: [^]u8) -> (res: Value, ok: bool) {
	from, to := first, first_end
	length := int(s.len)
	end := base[length:]
	sb: Str_Builder = ---
	sb_init(vm, &sb, length)
	global := .Global in p.mode
	vectors := global && direct == .Unit && plain.len <= 16
	text: [16]u8
	if vectors { copy_bytes(&text, plain.l1, plain.len) }
	c := Re_Copy{from = base}
	for {
		heap_ok(vm) or_return
		n := int(uintptr(from) - uintptr(c.from))
		if sb.len + n + plain.len <= sb.cap {
			out := ([^]u8)(sb.data)[sb.len:]
			copy_bytes(out, c.from, n)
			copy_bytes(out[n:], plain.l1, plain.len)
			sb.len += n + plain.len
		} else {
			sb_view(&sb, {n, c.from, nil})
			sb_view(&sb, plain)
			if sb.overflow { break }
		}
		c.from, c.last = to, from
		if !global { break }
		if vectors {
			data := ([^]u8)(sb.data)
			c.to = data[sb.len:]
			re_replace_units(operand, end, data[sb.cap:], transmute(simd.u8x16)text, plain.len, &c)
			sb.len = int(uintptr(c.to) - uintptr(data))
		}
		from, to = re_find_direct(direct, operand, c.from, end)
		if from == nil { break }
	}
	remember_match(vm, p, s, int(uintptr(c.last) - uintptr(base)))
	sb_view(&sb, {int(uintptr(end) - uintptr(c.from)), c.from, nil})
	out := sb_finish(&sb) or_return
	return from_cell(out), true
}

@(private = "file")
replace_pristine :: proc "contextless" (vm: ^VM, r: ^RegExp_Object, s: ^String, replacement: Value) -> (res: Value, ok: bool) {
	p := r.program
	re := engine_of(vm, p) or_return
	subject := re_subject(vm, s)
	plain: ^String
	if is_string(replacement) { plain = as_string(replacement) }
	at := 0
	if .Global in p.mode { r.last_index = from_int(0) } else if .Sticky in p.mode { at = max(0, int(as_int(r.last_index))) }
	if !re.indirect && plain != nil && subject.shift == 0 && .Sticky not_in p.mode && (plain.len == 0 || str_is_latin1(plain)) {
		if direct, operand := re_direct(&vm.regexp, re, subject.length); direct != .None {
			base := ([^]u8)(subject.data)
			first, first_end := re_find_direct(direct, operand, base, base[subject.length:])
			if first == nil { return from_cell(s), true }
			view := str_view(vm, plain)
			if view.len == 0 || dollar_in(vm, view) < 0 { return replace_direct(vm, p, s, base, view, direct, operand, first, first_end) }
		}
	}
	captures: Captures = ---
	sticky := .Sticky in p.mode
	if re.n_groups > 1 && (plain == nil || has_dollar(vm, plain)) {
		captures_init(vm, &captures, re.n_groups)
		if at <= subject.length {
			matched := match_at(vm, p, re, subject, at, sticky, captures.list) or_return
			if matched { return replace_matches(vm, r, re, s, subject, replacement, captures.list) }
		}
	} else if at <= subject.length {
		found := probe(vm, p, s, at, sticky)
		if found == RE_THREW { return EXC, false }
		if found != RE_NONE {
			captures.list = captures.small[:2]
			(^u64)(&captures.small)^ = found
			if p.mode & STATEFUL == {} && plain != nil && (re.n_groups > 1 || !has_dollar(vm, plain)) {
				if res, done := replace_once(vm, s, subject, int(captures.list[0]), int(captures.list[1]), plain); done { return res, true }
			}
			return replace_matches(vm, r, re, s, subject, replacement, captures.list)
		}
	}
	if sticky { r.last_index = from_int(0) }
	return from_cell(s), true
}

@(private = "file")
has_dollar :: #force_inline proc "contextless" (vm: ^VM, plain: ^String) -> bool { return plain.len > 0 && dollar_in(vm, str_view(vm, plain)) >= 0 }

@(private = "file")
REPLACE_ONCE_MAX :: 1024

@(private = "file")
replace_once :: #force_inline proc "contextless" (vm: ^VM, s: ^String, subject: Re_Subject, start, end: int, plain: ^String) -> (res: Value, done: bool) {
	if plain.len == 0 && (start == 0 || end == subject.length) {
		if start == 0 { return from_cell(substring(vm, s, subject, end, subject.length)), true }
		return from_cell(substring(vm, s, subject, 0, start)), true
	}
	length := subject.length - (end - start) + int(plain.len)
	if subject.shift != 0 || length < 2 || length > REPLACE_ONCE_MAX || str_flags(plain) & (STR_LATIN1 | STR_ROPE | STR_SLICE) != STR_LATIN1 { return UNDEFINED, false }
	made, out := str_new_latin1(vm, length)
	base := ([^]u8)(subject.data)
	copy_bytes(out, base, start)
	copy_bytes(out[start:], str_bytes(plain), int(plain.len))
	copy_bytes(out[start + int(plain.len):], base[end:], subject.length - end)
	return from_cell(made), true
}

@(private = "file")
replace_matches :: #force_no_inline proc "contextless" (vm: ^VM, r: ^RegExp_Object, re: ^Regexp, s: ^String, subject: Re_Subject, replacement: Value, captures: []i32) -> (res: Value, ok: bool) {
	p := r.program
	global, sticky, unicode := .Global in p.mode, .Sticky in p.mode, is_unicode(p.mode)
	functional := !is_string(replacement)
	named := len(re.names) > 0
	template: Template = ---
	cb: Callback = ---
	args: [^]Value
	plain: Str_View
	dollar := -1
	defer if args != nil { callback_end(vm, &cb) }
	pieces: Pieces = ---
	pieces.sb.vm, pieces.s, pieces.view, pieces.subject = vm, s, re_view(subject), subject
	pieces.from, pieces.to, pieces.started = 0, 0, false
	if functional {
		callback_init(vm, &cb, replacement, UNDEFINED, re.n_groups + 2 + int(named)) or_return
		args = cb.frame[1:]
	} else {
		plain = str_view(vm, as_string(replacement))
		dollar = dollar_in(vm, plain)
		if dollar >= 0 {
			template_parse(vm, &template, plain, dollar, re.n_groups - 1, named)
			template_bind_names(&template, re.names)
		}
	}
	copied, last := 0, int(captures[0])
	run := re_begin(&vm.regexp, re, subject, sticky, len(captures) / 2)
	if functional {
		remember_match(vm, p, s, last)
		vm.builtins.regexp.last_repeats = global
	}
	for {
		start, end := int(captures[0]), int(captures[1])
		if sticky && !global { r.last_index = from_int(i32(end)) }
		pieces_keep(&pieces, copied, start)
		copied, last = end, start
		if functional {
			for i in 0 ..< re.n_groups { args[i] = capture_value(vm, s, subject, captures, i) }
			args[re.n_groups] = from_int(i32(start))
			args[re.n_groups + 1] = from_cell(s)
			if named { args[re.n_groups + 2] = groups_object(vm, p, args) }
			result := callback_run(vm, &cb) or_return
			text := to_str(vm, result) or_return
			if !pieces.started { pieces_start(&pieces) }
			sb_str(&pieces.sb, text)
		} else if dollar >= 0 {
			if !pieces.started { pieces_start(&pieces) }
			template_expand(&pieces.sb, &template, pieces.view, captures, re.names)
		} else if plain.len > 0 {
			if !pieces.started { pieces_start(&pieces) }
			sb_view(&pieces.sb, plain)
		}
		if !global || pieces.started && pieces.sb.overflow { break }
		at := end > start ? end : advance(pieces.view, end, unicode)
		if at > subject.length { break }
		heap_ok(vm) or_return
		matched := match_next(vm, p, &run, at, captures) or_return
		if !matched { break }
	}
	if !functional { remember_match(vm, p, s, last) }
	pieces_keep(&pieces, copied, subject.length)
	return pieces_finish(&pieces)
}

@(private = "file")
expand_generic :: proc "contextless" (vm: ^VM, sb: ^Str_Builder, tpl, subject: Str_View, position: int, args: []Value, groups: Value) -> (ok: bool) {
	matched := str_view(vm, as_string(args[0]))
	t: Template = ---
	template_parse(vm, &t, tpl, dollar_in(vm, tpl), len(args) - 1, groups != UNDEFINED)
	for part in t.parts {
		switch part.kind {
		case .Literal: sb_view(sb, view_sub(tpl, int(part.a), int(part.b)))
		case .Match:   sb_view(sb, matched)
		case .Before:  sb_view(sb, view_sub(subject, 0, position))
		case .After:   sb_view(sb, view_sub(subject, min(position + matched.len, subject.len), subject.len))
		case .Group:   if v := args[part.a]; v != UNDEFINED { sb_str(sb, as_string(v)) }
		case .Named:
			v := get(vm, groups, key_of_view(vm, view_sub(tpl, int(part.a), int(part.b)))) or_return
			if v == UNDEFINED { continue }
			text := to_str(vm, v) or_return
			sb_str(sb, text)
		}
	}
	return true
}

@(private = "file")
replace_generic :: proc "contextless" (vm: ^VM, o: ^Object, s: ^String, replacement: Value) -> (res: Value, ok: bool) {
	flags := read_flags(vm, o) or_return
	g := Generic{vm, o, s, flags.unicode}
	if flags.global { generic_seek(&g, 0) or_return }
	results := new_array(vm, 0)
	for {
		result := exec_any(vm, o, s, false) or_return
		if result == NULL { break }
		array_append(vm, results, result) or_return
		if !flags.global { break }
		text := match_text(vm, result) or_return
		if text.len == 0 { generic_step_over_empty(&g) or_return }
	}
	functional := is_callable(replacement)
	view := str_view(vm, s)
	sb: Str_Builder = ---
	sb_init(vm, &sb, view.len)
	copied := 0
	for i in 0 ..< int(elem_hdr(results).len) {
		result := results.bf[i]
		n := length_of(vm, as_object(result)) or_return
		matched := match_text(vm, result) or_return
		index := get(vm, result, vm.names.index) or_return
		position_number := to_integer(vm, index) or_return
		position := int(clamp(position_number, 0, f64(view.len)))
		args := new_array(vm, 0)
		array_append(vm, args, from_cell(matched)) or_return
		for k in 1 ..< n {
			v := get_index(vm, result, k) or_return
			if v != UNDEFINED {
				text := to_str(vm, v) or_return
				v = from_cell(text)
			}
			array_append(vm, args, v) or_return
		}
		groups := get(vm, result, vm.names.groups) or_return
		piece: Str_Builder = ---
		sb_init(vm, &piece)
		if functional {
			array_append(vm, args, from_int(i32(position))) or_return
			array_append(vm, args, from_cell(s)) or_return
			if groups != UNDEFINED { array_append(vm, args, groups) or_return }
			made := call_ptr(vm, replacement, UNDEFINED, args.bf, int(elem_hdr(args).len)) or_return
			text := to_str(vm, made) or_return
			sb_str(&piece, text)
		} else {
			if groups != UNDEFINED {
				coerced := to_object(vm, groups) or_return
				groups = from_cell(coerced)
			}
			expand_generic(vm, &piece, str_view(vm, as_string(replacement)), view, position, elements(args), groups) or_return
		}
		text := sb_finish(&piece) or_return
		if position >= copied {
			sb_view(&sb, view_sub(view, copied, position))
			sb_str(&sb, text)
			copied = position + int(matched.len)
		}
	}
	if copied < view.len { sb_view(&sb, view_sub(view, copied, view.len)) }
	out := sb_finish(&sb) or_return
	return from_cell(out), true
}

@(private = "file")
regexp_replace :: proc "contextless" (vm: ^VM, o: ^Object, subject, replacement: Value) -> (res: Value, ok: bool) {
	s := to_str(vm, subject) or_return
	replacement := replacement
	if !is_callable(replacement) {
		text := to_str(vm, replacement) or_return
		replacement = from_cell(text)
	}
	if regexp_is_pristine(vm, o) { return replace_pristine(vm, (^RegExp_Object)(o), s, replacement) }
	return replace_generic(vm, o, s, replacement)
}

@(private = "file")
regexp_symbol_replace :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := this_object(vm, this, "[Symbol.replace]") or_return
	return regexp_replace(vm, o, arg(args, argc, 0), arg(args, argc, 1))
}

@(private = "file")
split_pristine :: proc "contextless" (vm: ^VM, r: ^RegExp_Object, s: ^String, limit: u32) -> (res: Value, ok: bool) {
	p := r.program
	re := engine_of(vm, p) or_return
	a := new_array(vm, 0)
	if limit == 0 { return from_cell(a), true }
	subject := re_subject(vm, s)
	view := re_view(subject)
	captures: Captures = ---
	captures_init(vm, &captures, re.n_groups)
	if view.len == 0 {
		matched := match_at(vm, p, re, subject, 0, true, captures.list) or_return
		if matched { remember_match(vm, p, s, 0) } else { array_append(vm, a, from_cell(s)) or_return }
		return from_cell(a), true
	}
	unicode := is_unicode(p.mode)
	piece, count := 0, u32(0)
	run := re_begin(&vm.regexp, re, subject, false, re.n_groups)
	for at := 0; at < view.len; {
		heap_ok(vm) or_return
		matched := match_next(vm, p, &run, at, captures.list) or_return
		if !matched { break }
		start, end := int(captures.list[0]), int(captures.list[1])
		if start >= view.len { break }
		remember_match(vm, p, s, start)
		if end == piece {
			at = advance(view, start, unicode)
			continue
		}
		array_append(vm, a, from_cell(substring(vm, s, subject, piece, start))) or_return
		count += 1
		if count == limit { return from_cell(a), true }
		piece, at = end, end
		for i in 1 ..< re.n_groups {
			array_append(vm, a, capture_value(vm, s, subject, captures.list, i)) or_return
			count += 1
			if count == limit { return from_cell(a), true }
		}
	}
	array_append(vm, a, from_cell(substring(vm, s, subject, piece, view.len))) or_return
	return from_cell(a), true
}

@(private = "file")
split_generic :: proc "contextless" (vm: ^VM, o: ^Object, s: ^String, limit: Value) -> (res: Value, ok: bool) {
	ctor := species_constructor(vm, o, vm.ctors[.RegExp]) or_return
	flags := read_flags(vm, o) or_return
	if !flags.sticky { flags.text = str_concat(vm, flags.text, str_char(vm, 'y')) or_return }
	made := construct(vm, from_cell(ctor), from_cell(ctor), from_cell(o), from_cell(flags.text)) or_return
	splitter := Generic{vm, as_object(made), s, flags.unicode}
	max_pieces := max(u32)
	if limit != UNDEFINED { max_pieces = to_uint32(vm, limit) or_return }
	a := new_array(vm, 0)
	if max_pieces == 0 { return from_cell(a), true }
	if s.len == 0 {
		result := exec_any(vm, splitter.o, s, false) or_return
		if result == NULL { array_append(vm, a, from_cell(s)) or_return }
		return from_cell(a), true
	}
	size := i64(s.len)
	piece, count := i64(0), u32(0)
	for at := i64(0); at < size; {
		generic_seek(&splitter, at) or_return
		result := exec_any(vm, splitter.o, s, false) or_return
		end := piece
		if result != NULL { end = generic_last_index(&splitter) or_return }
		end = min(end, size)
		if end == piece {
			at = generic_advance(&splitter, at)
			continue
		}
		array_append(vm, a, from_cell(str_slice(vm, s, int(piece), int(at)))) or_return
		count += 1
		if count == max_pieces { return from_cell(a), true }
		piece, at = end, end
		n := length_of(vm, as_object(result)) or_return
		for i in 1 ..< n {
			v := get_index(vm, result, i) or_return
			array_append(vm, a, v) or_return
			count += 1
			if count == max_pieces { return from_cell(a), true }
		}
	}
	array_append(vm, a, from_cell(str_slice(vm, s, int(piece), int(size)))) or_return
	return from_cell(a), true
}

@(private = "file")
regexp_split :: proc "contextless" (vm: ^VM, o: ^Object, subject, limit: Value) -> (res: Value, ok: bool) {
	s := to_str(vm, subject) or_return
	if (limit == UNDEFINED || is_number(limit)) && species_pristine(vm, o) {
		n := max(u32)
		if limit != UNDEFINED { n = to_uint32(vm, limit) or_return }
		return split_pristine(vm, (^RegExp_Object)(o), s, n)
	}
	return split_generic(vm, o, s, limit)
}

@(private = "file")
regexp_symbol_split :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := this_object(vm, this, "[Symbol.split]") or_return
	return regexp_split(vm, o, arg(args, argc, 0), arg(args, argc, 1))
}

@(private = "file")
method_key :: proc "contextless" (vm: ^VM, m: Re_Method) -> Key {
	switch m {
	case .Match:                 return vm.names.Symbol_match
	case .Match_All:             return vm.names.Symbol_matchAll
	case .Replace, .Replace_All: return vm.names.Symbol_replace
	case .Search:                return vm.names.Symbol_search
	case .Split:                 return vm.names.Symbol_split
	}
	return 0
}

@(private = "file")
run_method :: proc "contextless" (vm: ^VM, m: Re_Method, o: ^Object, subject, extra: Value) -> (res: Value, ok: bool) {
	#partial switch m {
	case .Replace, .Replace_All: return regexp_replace(vm, o, subject, extra)
	case .Split:                 return regexp_split(vm, o, subject, extra)
	}
	s := to_str(vm, subject) or_return
	#partial switch m {
	case .Match:     return regexp_match(vm, o, s)
	case .Match_All: return regexp_match_all(vm, o, s)
	}
	return regexp_search(vm, o, s)
}

@(private = "file")
require_global :: proc "contextless" (vm: ^VM, pattern: Value, method: string) -> (ok: bool) {
	yes := is_regexp(vm, pattern) or_return
	if !yes { return true }
	flags := get(vm, pattern, vm.names.flags) or_return
	if !is_nullish(flags) {
		text := to_str(vm, flags) or_return
		if view_index_of(str_view(vm, text), str_view(vm, vm.atoms.chars['g']), 0) >= 0 { return true }
	}
	throw_type(vm, "String.prototype.%s called with a non-global RegExp argument", method)
	return false
}

string_replace_regexp :: proc "contextless" (vm: ^VM, this, pattern, replacement: Value, all: bool) -> (res: Value, handled: bool, ok: bool) {
	if is_string(this) && is_kind(pattern, .RegExp) && (is_string(replacement) || is_callable(replacement)) {
		r := as_regexp(pattern)
		if (!all || .Global in r.program.mode) && regexp_is_pristine(vm, r) {
			res = replace_pristine(vm, r, as_string(this), replacement) or_return
			return res, true, true
		}
	}
	return string_regexp_delegate(vm, all ? .Replace_All : .Replace, this, pattern, replacement)
}

string_regexp_delegate :: proc "contextless" (vm: ^VM, m: Re_Method, this, pattern, extra: Value) -> (res: Value, handled: bool, ok: bool) {
	if !is_object(pattern) { return UNDEFINED, false, true }
	o := as_object(pattern)
	needs_global := m == .Match_All || m == .Replace_All
	if regexp_is_pristine(vm, o) && (!needs_global || .Global in (^RegExp_Object)(o).program.mode) {
		res = run_method(vm, m, o, this, extra) or_return
		return res, true, true
	}
	if needs_global { require_global(vm, pattern, m == .Match_All ? "matchAll" : "replaceAll") or_return }
	method := get(vm, pattern, method_key(vm, m)) or_return
	if is_nullish(method) { return UNDEFINED, false, true }
	args := [2]Value{this, extra}
	takes_extra := m == .Replace || m == .Replace_All || m == .Split
	res = call_ptr(vm, method, pattern, raw_data(args[:]), takes_extra ? 2 : 1) or_return
	return res, true, true
}

@(private = "file")
string_regexp_method :: proc "contextless" (vm: ^VM, m: Re_Method, name: string, this, pattern: Value) -> (res: Value, ok: bool) {
	if is_nullish(this) { return throw_type(vm, "String.prototype.%s called on null or undefined", name) }
	handled: bool
	res, handled = string_regexp_delegate(vm, m, this, pattern, UNDEFINED) or_return
	if handled { return res, true }
	s := to_str(vm, this) or_return
	flags := m == .Match_All ? from_cell(str_char(vm, 'g')) : UNDEFINED
	p := program_from_values(vm, pattern, flags, true) or_return
	o := regexp_create(vm, p, vm.protos[.RegExp])
	if proto_is_pristine(vm) { return run_method(vm, m, o, from_cell(s), UNDEFINED) }
	method := get(vm, from_cell(o), method_key(vm, m)) or_return
	return call(vm, method, from_cell(o), from_cell(s))
}

string_match :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return string_regexp_method(vm, .Match, "match", this, arg(args, argc, 0))
}
string_match_all :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return string_regexp_method(vm, .Match_All, "matchAll", this, arg(args, argc, 0))
}
string_search :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return string_regexp_method(vm, .Search, "search", this, arg(args, argc, 0))
}

@(private = "file")
sb_hex :: proc "contextless" (sb: ^Str_Builder, prefix: string, v: u32, digits: uint) {
	sb_ascii(sb, prefix)
	for i := digits; i > 0; i -= 1 { sb_byte(sb, DIGITS[v >> ((i - 1) * 4) & 15]) }
}

@(private = "file")
ascii_in :: proc "contextless" (c: u32, set: string) -> bool {
	for b in transmute([]u8)set { if u32(b) == c { return true } }
	return false
}

@(private = "file")
regexp_escape :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	input := arg(args, argc, 0)
	if !is_string(input) { return throw_type(vm, "RegExp.escape requires a string argument") }
	v := str_view(vm, as_string(input))
	sb: Str_Builder = ---
	sb_init(vm, &sb, v.len)
	control := "tnvfr"
	for i := 0; i < v.len; {
		cp, units := view_code_point(v, i)
		first := i == 0
		i += units
		c := u32(cp)
		switch {
		case first && (c - '0' < 10 || (c | 32) - 'a' < 26):
			sb_hex(&sb, "\\x", c, 2)
		case c >= '\t' && c <= '\r':
			sb_byte(&sb, '\\')
			sb_byte(&sb, control[c - '\t'])
		case ascii_in(c, "^$\\.*+?()[]{}|/"):
			sb_byte(&sb, '\\')
			sb_byte(&sb, u8(c))
		case ascii_in(c, ",-=<>#&!%:;@~'`\" "), c == 0xa0:
			sb_hex(&sb, "\\x", c, 2)
		case c >= 0x100 && c < 0x10000 && (is_space(u16(c)) || c & 0xf800 == 0xd800):
			sb_hex(&sb, "\\u", c, 4)
		case:
			sb_rune(&sb, cp)
		}
	}
	s := sb_finish(&sb) or_return
	return from_cell(s), true
}

@(private = "file")
Legacy :: enum i32 { Match = 0, Group_9 = 9, Paren, Left, Right, Input }

@(private = "file")
require_regexp_ctor :: proc "contextless" (vm: ^VM, this: Value) -> bool {
	if this == from_cell(vm.ctors[.RegExp]) { return true }
	throw_type(vm, "RegExp static property accessed on an incompatible receiver")
	return false
}

@(private = "file")
regexp_legacy_get :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	which := Legacy(as_int((^Native_Function)(vm.callee).data[0]))
	require_regexp_ctor(vm, this) or_return
	st := &vm.builtins.regexp
	empty := from_cell(str_empty(vm))
	if which == .Input && st.legacy_input != EMPTY { return st.legacy_input, true }
	s, p := st.last_input, st.last_program
	if p == nil { return empty, true }
	if !p.legacy { return throw_type(vm, "RegExp static property is not available") }
	if which == .Input { return from_cell(s), true }
	re := engine_of(vm, p) or_return
	subject := re_subject(vm, s)
	view := re_view(subject)
	captures: Captures = ---
	captures_init(vm, &captures, re.n_groups)
	if st.last_repeats {
		for at := st.last_start; at <= view.len; {
			found := match_at(vm, p, re, subject, at, .Sticky in p.mode, captures.list) or_return
			if !found { break }
			st.last_start = int(captures.list[0])
			end := int(captures.list[1])
			at = end > st.last_start ? end : advance(view, end, is_unicode(p.mode))
		}
		st.last_repeats = false
	}
	matched := match_at(vm, p, re, subject, st.last_start, true, captures.list) or_return
	if !matched { return empty, true }
	group := int(which)
	#partial switch which {
	case .Left:  return from_cell(substring(vm, s, subject, 0, int(captures.list[0]))), true
	case .Right: return from_cell(substring(vm, s, subject, int(captures.list[1]), view.len)), true
	case .Paren:
		group = re.n_groups - 1
		if group == 0 { return empty, true }
	}
	if group >= re.n_groups { return empty, true }
	v := capture_value(vm, s, subject, captures.list, group)
	return v == UNDEFINED ? empty : v, true
}

@(private = "file")
regexp_legacy_set_input :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	require_regexp_ctor(vm, this) or_return
	s := to_str(vm, arg(args, argc, 0)) or_return
	vm.builtins.regexp.legacy_input = from_cell(s)
	return UNDEFINED, true
}

@(private = "file")
def_indexed_getter :: proc "contextless" (vm: ^VM, o: ^Object, name: string, fn: Native_Fn, data: int, setter: Native_Fn = nil) {
	key := atom(vm, name)
	getter := native_alloc(vm, function_name_string(vm, key, "get"), 0, fn)
	getter.data[0] = from_int(i32(data))
	d := Prop_Desc{mask = {.Enumerable, .Configurable}, attrs = {.Configurable}, value = EMPTY, get = from_cell(getter), set = UNDEFINED}
	if setter != nil { d.set = from_cell(native_alloc(vm, function_name_string(vm, key, "set"), 1, setter)) }
	define_own(vm, o, key, d, false)
}

@(private = "file")
build_regexp_proto :: proc "contextless" (vm: ^VM, o: ^Object) {
	st := &vm.builtins.regexp
	proto_open(vm, o, 1 + 1 + len(Re_Flag) + 8 + 1)
	st.exec = from_cell(def_fn(vm, o, "exec", 1, regexp_exec))
	def_getter(vm, o, "flags", regexp_flags)
	flag_names := [Re_Flag]string {
		.Has_Indices = "hasIndices", .Global = "global", .Ignore_Case = "ignoreCase", .Multiline = "multiline",
		.Dot_All = "dotAll", .Unicode = "unicode", .Unicode_Sets = "unicodeSets", .Sticky = "sticky",
	}
	for name, flag in flag_names { def_indexed_getter(vm, o, name, regexp_has_flag, int(flag)) }
	def_fns(vm, o, {
		{"@@match", 1, regexp_symbol_match}, {"@@matchAll", 1, regexp_symbol_match_all}, {"@@replace", 2, regexp_symbol_replace},
		{"@@search", 1, regexp_symbol_search}, {"@@split", 2, regexp_symbol_split},
		{"test", 1, regexp_test}, {"toString", 0, regexp_to_string}, {"compile", 2, regexp_compile},
	})
	def_getter(vm, o, "source", regexp_source)

	shape := regexp_shape(vm, o)
	st.shape = u32(shape_id(vm, shape))
	st.template = regexp_alloc(vm, program_new(vm, str_empty(vm), {}, true), shape.header)
	repin_proto(vm)
	matched := new_array(vm, 0)
	for key in ([?]Key{vm.names.index, vm.names.input, vm.names.groups}) { put(vm, matched, key, UNDEFINED) }
	st.match_shapes[0] = obj_shape(vm, matched)
	put(vm, matched, vm.names.indices, UNDEFINED)
	st.match_shapes[1] = obj_shape(vm, matched)
	for i in 0 ..< RE_PROTO_SLOTS { st.pristine[i] = ([^]Value)(uintptr(o.bf) - (RE_PROTO_SLOTS + 1) * size_of(Value))[i] }
}

@(private = "file")
build_regexp_ctor :: proc "contextless" (vm: ^VM, o: ^Object) {
	ctor_open(vm, o, 1 + 1 + 2 + 8 + 9)
	def_species(vm, o)
	def_fn(vm, o, "escape", 1, regexp_escape)
	def_indexed_getter(vm, o, "input", regexp_legacy_get, int(Legacy.Input), regexp_legacy_set_input)
	def_indexed_getter(vm, o, "$_", regexp_legacy_get, int(Legacy.Input), regexp_legacy_set_input)
	for l in ([?]struct { name, alias: string, which: Legacy } {
		{"lastMatch", "$&", .Match}, {"lastParen", "$+", .Paren}, {"leftContext", "$`", .Left}, {"rightContext", "$'", .Right},
	}) {
		def_indexed_getter(vm, o, l.name, regexp_legacy_get, int(l.which))
		def_indexed_getter(vm, o, l.alias, regexp_legacy_get, int(l.which))
	}
	for i in 1 ..= 9 {
		name := [2]u8{'$', '0' + u8(i)}
		def_indexed_getter(vm, o, string(name[:]), regexp_legacy_get, i)
	}
	vm.builtins.regexp.species_guard = slot_guard(vm, o, vm.names.Symbol_species)
}

@(private = "file")
build_regexp_iterator :: proc "contextless" (vm: ^VM, o: ^Object) { iterator_open(vm, o, "RegExp String Iterator", {.RegExp_String}, string_iterator_step) }

init_regexp :: proc(vm: ^VM) {
	vm.builtins.regexp.legacy_input = EMPTY
	object_lazy(vm, vm.protos[.Object], build_regexp_proto, .RegExp)
	vm.builtins.regexp.species_guard.object = ctor_global(vm, .RegExp, "RegExp", 2, regexp_as_function, regexp_construct, build_regexp_ctor)
	object_lazy(vm, vm.protos[.Iterator], build_regexp_iterator, .RegExp_String_Iterator)
}
