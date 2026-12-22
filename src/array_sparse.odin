package day

Hole_Walk :: struct { table: ^Sparse, keys: []u32, pos: int, used, probes: u32 }

@(private = "file")
walk_refresh :: proc "contextless" (vm: ^VM, w: ^Hole_Walk, t: ^Sparse) -> bool {
	if w.table == t && w.used == t.used { return true }
	if w.probes < t.n {
		w.probes += 1
		return false
	}
	w^ = {table = t, used = t.used, keys = sparse_sorted(vm, t)}
	return true
}

skip_holes :: proc "contextless" (vm: ^VM, w: ^Hole_Walk, o: ^Object, hole, end: i64) -> i64 {
	limit := min(end, i64(max(u32)))
	from := hole + 1
	if from >= limit || o.kind in INDEX_SPECIAL || !prototypes_have_no_elements(vm, o) { return hole }
	if !elem_is_sparse(o) {
		n := min(limit, i64(elem_hdr(o).len))
		for i in from ..< n { if o.bf[i] != EMPTY { return i - 1 } }
		return limit - 1
	}
	if !walk_refresh(vm, w, obj_sparse(o)) { return hole }
	for w.pos < len(w.keys) && i64(w.keys[w.pos]) < from { w.pos += 1 }
	return (w.pos < len(w.keys) ? min(i64(w.keys[w.pos]), limit) : limit) - 1
}

skip_holes_down :: proc "contextless" (vm: ^VM, w: ^Hole_Walk, o: ^Object, hole: i64) -> i64 {
	from := hole - 1
	if from < 0 || hole > i64(max(u32)) || o.kind in INDEX_SPECIAL || !prototypes_have_no_elements(vm, o) { return hole }
	if !elem_is_sparse(o) {
		for i := min(from, i64(elem_hdr(o).len) - 1); i >= 0; i -= 1 { if o.bf[i] != EMPTY { return i + 1 } }
		return 0
	}
	if !walk_refresh(vm, w, obj_sparse(o)) { return hole }
	n := len(w.keys)
	for w.pos < n && i64(w.keys[n - 1 - w.pos]) > from { w.pos += 1 }
	return w.pos < n ? i64(w.keys[n - 1 - w.pos]) + 1 : 0
}

sparse_is_movable :: proc "contextless" (vm: ^VM, o: ^Object) -> bool {
	if (o.kind != .Array && o.kind != .Object) || !elem_is_sparse(o) || .Non_Extensible in o.flags { return false }
	if .Fixed_Length in obj_shape(vm, o).sflags || !prototypes_have_no_elements(vm, o) { return false }
	t := obj_sparse(o)
	for e in sparse_entries(t)[:t.cap] { if e.state == .Live && e.attrs != ATTR_DEFAULT { return false } }
	return true
}

sparse_move :: proc "contextless" (vm: ^VM, o: ^Object, from, to, count: i64) -> (ok: bool) {
	t := obj_sparse(o)
	copies := u32(0)
	for e in sparse_entries(t)[:t.cap] { if e.state == .Live && i64(e.index) >= from && i64(e.index) < from + count { copies += 1 } }
	moved := sparse_new(vm, (t.n + copies + 1) * 2)
	beyond: ^Object
	length := i64(elem_hdr(o).len)
	for e in sparse_entries(t)[:t.cap] {
		if e.state != .Live { continue }
		i := i64(e.index)
		if i < to || i >= to + count { sparse_insert(moved, e.index, e.value, e.attrs) }
		if i < from || i >= from + count { continue }
		i += to - from
		if i < i64(max(u32)) {
			sparse_insert(moved, u32(i), e.value, e.attrs)
			length = max(length, i + 1)
			continue
		}
		if beyond == nil { beyond = new_array(vm, 0) }
		array_push(vm, beyond, from_i64(i))
		array_push(vm, beyond, e.value)
	}
	o.bf[0] = from_cell(moved)
	if o.kind == .Array { elem_hdr(o).len = u32(length) }
	barrier_cell(vm, o)
	if beyond == nil { return true }
	for k := u32(0); k < elem_hdr(beyond).len; k += 2 { set_index(vm, from_cell(o), i64(as_num(beyond.bf[k])), beyond.bf[k + 1]) or_return }
	return true
}

sparse_reverse :: proc "contextless" (vm: ^VM, o: ^Object, length: i64) {
	t := obj_sparse(o)
	turned := sparse_new(vm, (t.n + 1) * 2)
	for e in sparse_entries(t)[:t.cap] {
		if e.state != .Live { continue }
		i := i64(e.index)
		sparse_insert(turned, u32(i < length ? length - 1 - i : i), e.value, e.attrs)
	}
	o.bf[0] = from_cell(turned)
	barrier_cell(vm, o)
}
