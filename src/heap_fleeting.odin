package day

GC_FLEETING :: u8(32)
GC_ASIDE :: u8(64)
FLEETING_MAX :: 128
FLEETING_WORK :: 64 << 10

Fleeting :: struct {
	aside, cells, next:       [FLEETING_MAX]^Cell,
	n_aside, n_cells, n_next: int,
	large, passed:            int,
	asking, forgotten:        bool,
}

@(private = "file") FLEETING_KINDS :: bit_set[Kind; u64]{.Aux, .Box, .Bytes, .String, .BigInt, .Object, .Array, .Function, .Arguments, .Array_Buffer, .Typed_Array, .Data_View}

fleeting_forget :: proc "contextless" (h: ^Heap) {
	f := &h.fleeting
	f.forgotten = f.n_cells > 0
	for c in f.cells[:f.n_cells] {
		g := (uintptr(c) - h.base) >> GRANULE_SHIFT
		h.marks[g >> 6] &~= 1 << (g & 63)
	}
}

fleeting_promote :: #force_no_inline proc "contextless" (h: ^Heap) {
	f := &h.fleeting
	for c in f.cells[:f.n_cells] {
		c.gc &~= GC_FLEETING
		if mark_only(h, c) || !f.forgotten { mark_push(h, c) }
	}
	f.n_cells, f.large, f.forgotten = 0, 0, false
}

fleeting_drop :: proc "contextless" (h: ^Heap) {
	f := &h.fleeting
	for c in f.cells[:f.n_cells] {
		c.gc &~= GC_FLEETING
		if f.forgotten { mark_only(h, c) }
	}
	f.n_cells, f.large, f.forgotten = 0, 0, false
}

fleeting_find :: #force_no_inline proc "contextless" (h: ^Heap, c: ^Cell) -> int {
	for x, i in h.fleeting.cells[:h.fleeting.n_cells] { if x == c { return i } }
	return -1
}

fleeting_tenure :: #force_no_inline proc "contextless" (h: ^Heap, c: ^Cell) -> bool {
	f := &h.fleeting
	i := fleeting_find(h, c)
	if i < 0 { return false }
	f.n_cells -= 1
	f.cells[i] = f.cells[f.n_cells]
	return true
}

fleeting_aside :: #force_no_inline proc "contextless" (h: ^Heap, c: ^Cell) -> bool {
	f := &h.fleeting
	if c.gc & GC_ASIDE != 0 || gc_marked(h, c) { return true }
	if f.n_aside == FLEETING_MAX || c.kind not_in FLEETING_KINDS || h.full && c.kind == .Function { return false }
	c.gc |= GC_ASIDE
	f.aside[f.n_aside] = c
	f.n_aside += 1
	return true
}

fleeting_abandon :: proc "contextless" (h: ^Heap) {
	for c in h.fleeting.aside[:h.fleeting.n_aside] { c.gc &~= GC_ASIDE }
	h.fleeting.n_aside = 0
}

fleeting_settle :: proc "contextless" (vm: ^VM) -> bool {
	h := &vm.heap
	f := &h.fleeting
	aside := f.aside[:f.n_aside]
	fleeting_abandon(h)
	for c in aside { if c.kind >= .Object && c.shape != 0 { mark_cell(h, obj_shape(vm, (^Object)(c))) } }
	if !drain(vm) { return false }
	for c in aside { mark_cell(h, c) }
	f.n_next = 0
	ok := !h.full || h.weak.n == 0
	left := h.work
	h.work = max(int)
	for room := max(h.young, FLEETING_WORK); ok && h.mark_stack.n > 0; {
		h.mark_stack.n -= 1
		c := h.mark_stack.p[h.mark_stack.n]
		if uintptr(c) & SCAN_OF != 0 { scan_resume(vm, c) } else { ok = fleeting_trace(vm, c, &room) }
	}
	h.work = left
	ok &&= !h.overflowed
	if !drain(vm) { return false }
	for c in f.cells[:f.n_cells] { c.gc &~= GC_FLEETING }
	f.passed, f.large, f.forgotten = f.large, 0, false
	f.n_cells = ok ? f.n_next : 0
	for c, i in f.next[:f.n_cells] {
		f.cells[i] = c
		c.gc = c.gc &~ GC_BLACK | GC_FLEETING
		if info := &h.blocks[(uintptr(c) - h.base) >> BLOCK_SHIFT]; info.state == .Large { f.large += int(info.bytes) }
	}
	return true
}

@(private = "file")
fleeting_trace :: proc "contextless" (vm: ^VM, c: ^Cell, room: ^int) -> bool {
	h := &vm.heap
	f := &h.fleeting
	storage: ^Cell
	known := c.kind in FLEETING_KINDS && f.n_next + 2 <= FLEETING_MAX
	leaf := false
	if known && c.kind == .String {
		flags := transmute(u8)c.flags
		leaf = flags & STR_ATOM != 0
		known = !leaf || flags & (STR_ROPE | STR_SLICE) == 0
	}
	if known && c.kind >= .Object {
		o := (^Object)(c)
		if o.shape != 0 && o.bf != nil && o.bf != empty_elements() {
			known = !elem_is_sparse(o) || elems_blank(vm, o)
			if storage = obj_storage(vm, o); storage != nil && gc_marked(h, storage) { storage = nil }
		}
	}
	if known && !leaf {
		f.next[f.n_next] = c
		f.n_next += 1
		if storage != nil {
			f.next[f.n_next] = storage
			f.n_next += 1
			room^ -= heap_cell_size(vm, storage)
		} else if c.kind == .Aux { room^ -= heap_cell_size(vm, c) }
	}
	trace(vm, c)
	return known && room^ >= 0
}
