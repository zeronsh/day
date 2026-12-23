package day

op_get_mod :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> bool {
	at := ins_bc(i)
	box := (^Box)(as_cell(k[at]))
	v := box.value
	if v == EMPTY {
		throw_reference(vm, "Cannot access '%s' before initialization", key_for_message(vm, k[at + 1]))
		return false
	}
	r[ins_a(i)] = v
	if box.aux & BOX_CONST != 0 {
		k[at + 1] = v
		barrier(vm, frame_code(r), v)
		vm.pc[-1] = mk_ins_bc(.LoadK, int(ins_a(i)), at + 1)
	} else {
		vm.pc[-1] = mk_ins_bc(.GetModBox, int(ins_a(i)), at)
	}
	return true
}

op_set_mod :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> bool {
	at := ins_bc(i)
	box := (^Box)(as_cell(k[at]))
	if ins_x(i) == 0 {
		if box.value == EMPTY {
			throw_reference(vm, "Cannot access '%s' before initialization", key_for_message(vm, k[at + 1]))
			return false
		}
		vm.pc[-1] = mk_ins_bc(.SetModBox, int(ins_a(i)), at)
	}
	v := r[ins_a(i)]
	box.value = v
	barrier(vm, box, v)
	return true
}

op_get_mod_box :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	r[ins_a(i)] = (^Box)(uintptr(k[ins_bc(i)])).value
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_set_mod_box :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	box := (^Box)(uintptr(k[ins_bc(i)]))
	if box.gc & GC_BLACK != 0 { return #must_tail op_set_mod_barrier(i, pc, r, d, vm, k, t, m, acc, prev) }
	box.value = r[ins_a(i)]
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_set_mod_barrier :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	box := (^Box)(uintptr(k[ins_bc(i)]))
	v := r[ins_a(i)]
	box.value = v
	barrier(vm, box, v)
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_import_call :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> bool {
	v, ok := import_dynamic(vm, frame_code(r), r[ins_b(i)], r[ins_c(i)])
	r[ins_a(i)] = v
	return ok
}

op_import_meta :: proc "contextless" (vm: ^VM, i: Ins, r, k: [^]Value) -> bool {
	v, ok := import_meta(vm, frame_code(r))
	r[ins_a(i)] = v
	return ok
}

register_module_ops :: proc(d: Dispatch) {
	d[Op.GetMod] = slow(op_get_mod, 0)
	d[Op.SetMod] = slow(op_set_mod, 0)
	d[Op.GetModBox] = op_get_mod_box
	d[Op.SetModBox] = op_set_mod_box
	d[Op.ImportCall] = slow(op_import_call, 0)
	d[Op.ImportMeta] = slow(op_import_meta, 0)
}
