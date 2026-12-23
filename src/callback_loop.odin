package day

import "base:intrinsics"

Loop_Kind :: enum u8 { For_Each, Map, Filter, Some, Every, Find, Find_Index, Reduce }

LOOP_SLOTS :: 6
L_OUT :: -1
L_ARRAY :: -2
L_INDEX :: -3
L_LENGTH :: -4
L_THIS :: -5
L_ITEM :: -6
L_RESULT :: 2
L_CALLEE :: 3
L_FRAME :: 7

BUILTIN_CODE_WORDS :: 3

@(rodata) builtin_code := [1 + len(Loop_Kind)][BUILTIN_CODE_WORDS]Ins{
	{Ins(u64(Op.Call) | 2 << 16), Ins(Op.Nop), Ins(Op.IterResult)},
	{Ins(u64(Op.Call) | 2 << 16 | 3 << 48), Ins(Op.Nop), Ins(Op.LoopStep)},
	{Ins(u64(Op.Call) | 2 << 16 | 3 << 48), Ins(Op.Nop), Ins(u64(Op.LoopStep) | 1 << 16)},
	{Ins(u64(Op.Call) | 2 << 16 | 3 << 48), Ins(Op.Nop), Ins(u64(Op.LoopStep) | 2 << 16)},
	{Ins(u64(Op.Call) | 2 << 16 | 3 << 48), Ins(Op.Nop), Ins(u64(Op.LoopStep) | 3 << 16)},
	{Ins(u64(Op.Call) | 2 << 16 | 3 << 48), Ins(Op.Nop), Ins(u64(Op.LoopStep) | 4 << 16)},
	{Ins(u64(Op.Call) | 2 << 16 | 3 << 48), Ins(Op.Nop), Ins(u64(Op.LoopStep) | 5 << 16)},
	{Ins(u64(Op.Call) | 2 << 16 | 3 << 48), Ins(Op.Nop), Ins(u64(Op.LoopStep) | 6 << 16)},
	{Ins(u64(Op.Call) | 2 << 16 | 4 << 48), Ins(Op.Nop), Ins(u64(Op.LoopStep) | 7 << 16)},
}

is_builtin_frame :: #force_inline proc "contextless" (r: [^]Value) -> bool { return uintptr(r[F_RET]) - uintptr(&builtin_code) < size_of(builtin_code) }

builtin_frame_link :: #force_inline proc "contextless" (r: [^]Value) -> Frame_Link {
	l := ([^]Value)(uintptr(r[F_BASE]))
	return {([^]Value)(uintptr(l[0])), ([^]Ins)(uintptr(l[1]))}
}

@(private = "file")
loop_enter :: #force_inline proc "contextless" (r: [^]Value, first: u64) -> ^Code {
	code := (^Function)(uintptr(r[L_CALLEE])).code
	r[L_FRAME - 1] = Value(uintptr(code.k))
	for j := first; intrinsics.expect(j <= u64(code.nparams), false); j += 1 { intrinsics.volatile_store(&r[L_FRAME + j], UNDEFINED) }
	return code
}

@(private = "file")
loop_finish :: #force_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	base := ([^]Value)(uintptr(r[0]))
	back := ([^]Ins)(uintptr(r[1]))
	base[ins_a(back[-1])] = r[L_RESULT]
	return #must_tail next(i, back[1:], base, d, vm, ([^]Value)(uintptr(base[-1])), t, m, acc, prev)
}

@(private = "file")
loop_element :: #force_inline proc "contextless" (r: [^]Value, kind: Loop_Kind, at, item: Value) {
	f := r[L_FRAME:]
	r[L_INDEX] = at
	if kind == .Reduce {
		f[0], f[1], f[2], f[3], f[4] = UNDEFINED, r[L_OUT], item, at, r[L_ARRAY]
	} else {
		if kind == .Filter || kind == .Find { r[L_ITEM] = item }
		f[0], f[1], f[2], f[3] = r[L_THIS], item, at, r[L_ARRAY]
	}
}

@(private = "file")
loop_step :: proc($KIND: Loop_Kind) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
		v := r[L_RESULT]
		at := u64(r[L_INDEX])
		when KIND == .Reduce { r[L_OUT] = v }
		when KIND == .Map {
			out := as_object(r[L_OUT])
			slot := &out.bf[u32(at)]
			slot^ = v
			if intrinsics.expect(out.gc & GC_BLACK != 0, false) { return #must_tail op_loop_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
		}
		when KIND >= .Filter && KIND <= .Find_Index {
			if intrinsics.expect(u64(v) &~ 1 != u64(FALSE), false) { return #must_tail op_loop_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
			if v == TRUE {
				when KIND == .Filter {
					out := as_object(r[L_OUT])
					e := elem_hdr(out)
					n := e.len
					if intrinsics.expect(n >= e.cap || out.gc & GC_BLACK != 0, false) { return #must_tail op_loop_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
					out.bf[n] = r[L_ITEM]
					e.len = n + 1
				} else {
					when KIND == .Find { r[L_RESULT] = r[L_ITEM] }
					when KIND == .Find_Index { r[L_RESULT] = Value(at) }
					when KIND == .Every {} else { return #must_tail loop_finish(i, pc, r, d, vm, k, t, m, acc, prev) }
				}
			} else {
				when KIND == .Every { return #must_tail loop_finish(i, pc, r, d, vm, k, t, m, acc, prev) }
			}
		}
		at += 1
		if at == u64(r[L_LENGTH]) {
			r[L_RESULT] = r[L_OUT]
			return #must_tail loop_finish(i, pc, r, d, vm, k, t, m, acc, prev)
		}
		o := as_object(r[L_ARRAY])
		if .Slow_Elements in o.flags || u32(at) >= elem_hdr(o).len { return #must_tail op_loop_seek(i, pc, r, d, vm, k, t, m, acc, prev) }
		item := o.bf[u32(at)]
		if item == EMPTY { return #must_tail op_loop_seek(i, pc, r, d, vm, k, t, m, acc, prev) }
		loop_element(r, KIND, Value(at), item)
		code := loop_enter(r, KIND == .Reduce ? 5 : 4)
		return #must_tail next(i, code.ins, r[L_FRAME:], d, vm, code.k, t, m, acc, prev)
	}
}

@(private = "file")
loop_sync :: #force_inline proc "contextless" (vm: ^VM, r: [^]Value) {
	vm.base = ([^]Value)(uintptr(r[0]))
	vm.pc = ([^]Ins)(uintptr(r[1]))
	vm.top = r[L_FRAME + 5:]
}

@(private = "file")
op_loop_slow :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	kind := Loop_Kind(ins_a(i))
	v := r[L_RESULT]
	out := as_object(r[L_OUT])
	if kind == .Map {
		barrier_at(vm, out, &out.bf[u32(r[L_INDEX])], v)
		return #must_tail op_loop_seek(i, pc, r, d, vm, k, t, m, 0, EMPTY)
	}
	if v == TRUE {
		loop_sync(vm, r)
		if !array_append(vm, out, r[L_ITEM]) { return #must_tail op_unwind(i, vm.pc, vm.base, d, vm, k, t, m, 0, EMPTY) }
		r[L_RESULT] = FALSE
	} else { r[L_RESULT] = from_bool(to_bool(v)) }
	return #must_tail op_loop_step(i, pc, r, d, vm, k, t, m, 0, EMPTY)
}

@(private = "file")
loop_seek :: proc "contextless" (vm: ^VM, r: [^]Value, kind: Loop_Kind) -> (found: bool, ok: bool) {
	o := as_object(r[L_ARRAY])
	w: Hole_Walk
	len := i64(as_int(r[L_LENGTH]))
	for at := i64(as_int(r[L_INDEX])) + 1; at < len; at += 1 {
		item: Value
		if kind == .Find || kind == .Find_Index { item = element_get(vm, o, at) or_return } else { item = element_if_present(vm, o, at) or_return }
		if item == EMPTY { at = skip_holes(vm, &w, o, at, len); continue }
		loop_element(r, kind, from_int(i32(at)), item)
		return true, true
	}
	r[L_RESULT] = r[L_OUT]
	return false, true
}

@(private = "file")
op_loop_seek :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	loop_sync(vm, r)
	found, ok := loop_seek(vm, r, Loop_Kind(ins_a(i)))
	if !ok { return #must_tail op_unwind(i, vm.pc, vm.base, d, vm, k, t, m, 0, EMPTY) }
	if !found { return #must_tail loop_finish(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	code := loop_enter(r, Loop_Kind(ins_a(i)) == .Reduce ? 5 : 4)
	return #must_tail next(i, code.ins, r[L_FRAME:], d, vm, code.k, t, m, 0, EMPTY)
}

@(private = "file")
loop_open :: proc "contextless" (vm: ^VM, kind: Loop_Kind, base, site: [^]Value, argc: int, pc: [^]Ins) -> (r: [^]Value) {
	this, callback := site[0], argc > 0 ? site[1] : UNDEFINED
	if !is_cell(this) || !is_cell(callback) { return nil }
	o, fn := as_object(this), as_object(callback)
	if o.kind != .Array || fn.kind != .Function || (o.flags & {.Slow_Elements}) != {} || .Class_Ctor in fn.flags { return nil }
	len := elem_hdr(o).len
	r = base[int(frame_code(base).nregs) + LOOP_SLOTS:]
	if len == 0 || len > DENSE_MAX || uintptr(r[L_FRAME:]) > uintptr(shared_load(&vm.stack_limit)) { return nil }
	at := u32(0)
	out := UNDEFINED
	#partial switch kind {
	case .Map, .Filter:
		if !species_is_pristine(vm, o) { return nil }
		a := new_array(vm, kind == .Map ? len : 0)
		if kind == .Map && (.Slow_Elements in a.flags || elem_hdr(a).len != len) { return nil }
		out = from_cell(a)
	case .Some:       out = FALSE
	case .Every:      out = TRUE
	case .Find_Index: out = from_int(-1)
	case .Reduce:
		if argc > 1 { out = site[2] } else {
			out = o.bf[0]
			at = 1
			if out == EMPTY || len == 1 { return nil }
		}
	}
	item := o.bf[at]
	if item == EMPTY { return nil }
	r[L_OUT], r[L_ARRAY], r[L_LENGTH] = out, this, from_int(i32(len))
	r[L_THIS] = argc > 1 ? site[2] : UNDEFINED
	r[L_ITEM] = EMPTY
	r[0], r[1], r[2], r[L_CALLEE] = Value(uintptr(base)), Value(uintptr(pc)), EMPTY, callback
	r[4] = Value(uintptr(&builtin_code[1 + int(kind)][1]))
	r[5] = Value(uintptr(r))
	loop_element(r, kind, from_int(i32(at)), item)
	return r
}

@(private = "file")
op_loop_start :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	f := r[ins_b(i) + THIS_SLOT:]
	argc := int(ins_c(i))
	kind := Loop_Kind(u16((^Native_Function)(uintptr(f[F_CALLEE])).intrinsic) - u16(Intrinsic.Array_For_Each))
	vm.pc, vm.base, vm.top = pc, r, f[1 + argc:]
	s := loop_open(vm, kind, r, f, argc, pc)
	if s == nil || heap_spent(vm) { return #must_tail op_call_native(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	code := loop_enter(s, kind == .Reduce ? 5 : 4)
	return #must_tail next(i, code.ins, s[L_FRAME:], d, vm, code.k, t, m, 0, EMPTY)
}

op_loop_step :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	return #must_tail vm_region(vm).intrinsics[Intrinsic(ins_a(i) + u64(Intrinsic.Loop_For_Each))](i, pc, r, d, vm, k, t, m, acc, prev)
}

loop_intrinsics :: proc(h: ^[Intrinsic]Op_Handler) {
	for id in Intrinsic.Array_For_Each ..= Intrinsic.Array_Reduce { h[id] = op_loop_start }
	h[.Loop_For_Each] = loop_step(.For_Each)
	h[.Loop_Map] = loop_step(.Map)
	h[.Loop_Filter] = loop_step(.Filter)
	h[.Loop_Some] = loop_step(.Some)
	h[.Loop_Every] = loop_step(.Every)
	h[.Loop_Find] = loop_step(.Find)
	h[.Loop_Find_Index] = loop_step(.Find_Index)
	h[.Loop_Reduce] = loop_step(.Reduce)
}
