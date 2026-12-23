package day

import "base:intrinsics"

@(private = "file") Probe :: enum u8 { Miss, Hit, Slow }

@(private = "file")
probe_hash :: #force_inline proc "contextless" (key: Value, t, m: u64) -> (h: u64, content: bool) {
	if u64(key) < t {
		if u64(key) & m == 0 {
			s := as_string(key)
			if s.kind == .String {
				if str_flags(s) & STR_HASHED == 0 {
					if !str_is_short(s) { return 0, true }
					s.shape = hash_short(str_bytes(s), int(s.len))
					str_set_flags(s, str_flags(s) | STR_HASHED)
				}
				return u64(s.shape) * HASH_MULTIPLIER, true
			}
			if s.kind == .BigInt { return 0, true }
		} else if u64(key) & t != 0 { return 0, true }
	}
	return identity_hash(key), false
}

@(private = "file")
probe :: #force_inline proc "contextless" (c: ^Collection, $E: typeid, key: Value, h: u64, content: bool) -> (e: ^E, slot: u64, state: Probe) {
	mask := max(u64) >> (c.shift & 63)
	tag := u32(h >> HASH_TAG_SHIFT) &~ u32(mask)
	slots := table_slots(c.table)
	entries := ([^]E)(c.entries)
	i := h >> (c.shift & 63)
	for {
		s := slots[i]
		x := u64(s ~ tag) - 1
		if x < mask {
			e = &entries[x]
			if intrinsics.expect(e.key == key, true) { return e, i, .Hit }
			if content {
				if str_short_equal(e.key, as_string(key)) { return e, i, .Hit }
				return nil, i, .Slow
			}
		}
		if s == 0 { return nil, i, .Miss }
		i = (i + 1) & mask
	}
}

@(private = "file")
lookup_fast :: proc($K: Kind, $E: typeid, $GET: bool) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
		f := r[ins_b(i) + THIS_SLOT:]
		this := f[0]
		if ins_c(i) != 0 && u64(this) & m == 0 && as_cell(this).kind == K {
			if h, content := probe_hash(f[1], t, m); h != 0 {
				e, _, state := probe((^Collection)(as_object(this)), E, f[1], h, content)
				if state == .Hit {
					when GET { r[ins_a(i)] = e.value } else { r[ins_a(i)] = TRUE }
					return #must_tail next(i, pc[1:], r, d, vm, k, t, m, acc, prev)
				}
				if state == .Miss {
					r[ins_a(i)] = GET ? UNDEFINED : FALSE
					return #must_tail next(i, pc[1:], r, d, vm, k, t, m, acc, prev)
				}
			}
		}
		return #must_tail op_call_native(i, pc, r, d, vm, k, t, m, acc, prev)
	}
}

@(private = "file")
store_fast :: proc($K: Kind, $E: typeid) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
		IS_MAP :: E == Map_Entry
		f := r[ins_b(i) + THIS_SLOT:]
		this := f[0]
		if ins_c(i) >= (IS_MAP ? 2 : 1) && u64(this) & m == 0 && as_cell(this).kind == K {
			c := (^Collection)(as_object(this))
			if h, content := probe_hash(f[1], t, m); h != 0 {
				e, slot, state := probe(c, E, f[1], h, content)
				table := c.table
				if state == .Hit {
					when IS_MAP { e.value = f[2] }
				} else if state == .Miss && table.used < table.cap {
					n := table.used
					e = &([^]E)(c.entries)[n]
					e.key = f[1]
					when IS_MAP { e.value = f[2] }
					table_slots(table)[slot] = u32(h >> HASH_TAG_SHIFT) &~ u32(max(u64) >> (c.shift & 63)) | (n + 1)
					table.used = n + 1
					c.size += 1
					if content { table.content = true }
				} else { return #must_tail op_call_native(i, pc, r, d, vm, k, t, m, acc, prev) }
				r[ins_a(i)] = this
				if intrinsics.expect(c.gc & GC_BLACK != 0, false) { return #must_tail op_barrier_at(Ins(this), pc[1:], r, d, vm, ([^]Value)(e), t, m, acc, prev) }
				return #must_tail next(i, pc[1:], r, d, vm, k, t, m, acc, prev)
			}
		}
		return #must_tail op_call_native(i, pc, r, d, vm, k, t, m, acc, prev)
	}
}

@(private = "file")
remove_fast :: proc($K: Kind, $E: typeid) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
		f := r[ins_b(i) + THIS_SLOT:]
		this := f[0]
		if ins_c(i) != 0 && u64(this) & m == 0 && as_cell(this).kind == K {
			c := (^Collection)(as_object(this))
			if h, content := probe_hash(f[1], t, m); h != 0 {
				e, slot, state := probe(c, E, f[1], h, content)
				if state == .Miss {
					r[ins_a(i)] = FALSE
					return #must_tail next(i, pc[1:], r, d, vm, k, t, m, acc, prev)
				}
				table := c.table
				if state == .Hit && (table.cap <= 16 || c.size > table.cap >> 3) {
					collection_drop(c, table, e, slot)
					r[ins_a(i)] = TRUE
					return #must_tail next(i, pc[1:], r, d, vm, k, t, m, acc, prev)
				}
			}
		}
		return #must_tail op_call_native(i, pc, r, d, vm, k, t, m, acc, prev)
	}
}

COLLECTION_ITERATORS :: bit_set[Iterator_Kind]{.Map_Keys, .Map_Values, .Map_Entries, .Set_Values}

is_collection_iterator :: #force_inline proc "contextless" (vm: ^VM, iter, next: Value) -> bool {
	if !is_kind(iter, .Iterator) { return false }
	it := (^Builtin_Iterator)(as_object(iter))
	return it.sub in COLLECTION_ITERATORS && vm.builtins.iter_methods[it.sub].next == next
}

INDEXED_ITERATORS :: bit_set[Iterator_Kind]{.Array_Keys, .Array_Values, .Array_Entries, .String}

op_iterate_builtin :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	s := r[ins_b(i):]
	sub := (^Builtin_Iterator)(as_object(s[0])).sub
	if vm.builtins.iter_methods[sub].next == s[1] {
		if sub in COLLECTION_ITERATORS { return #must_tail op_iterate_collection(i, pc, r, d, vm, k, t, m, acc, prev) }
		if sub in INDEXED_ITERATORS { return #must_tail op_iterate_indexed(i, pc, r, d, vm, k, t, m, acc, prev) }
	}
	if is_kind(s[1], .Function) { return #must_tail op_iterate_call(i, pc, r, d, vm, k, t, m, acc, prev) }
	return #must_tail op_iter_next_op_cold(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_iterate_indexed :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	it := (^Builtin_Iterator)(as_object(r[ins_b(i)]))
	at := u64(it.index)
	v := EMPTY
	if it.a != UNDEFINED {
		o := as_object(it.a)
		if it.sub == .String {
			s := as_string(it.a)
			f := str_flags(s)
			if at < u64(s.len) && f & STR_ROPE == 0 {
				p := str_payload(s)
				if f & STR_SLICE != 0 { p = rawptr(uintptr(str_payload(str_slice_of(s).parent)) + uintptr(str_slice_of(s).start) << (f & STR_LATIN1 == 0 ? 1 : 0)) }
				c := f & STR_LATIN1 != 0 ? u16(([^]u8)(p)[at]) : ([^]u16)(p)[at]
				if c < 256 { v = from_cell(vm.atoms.chars[c]) }
			}
		} else {
			if o.kind == .Array {
				if is_dense(o) && at < u64(elem_hdr(o).len) { v = it.sub == .Array_Keys ? Value(t | at) : o.bf[at] }
			} else if o.kind == .Typed_Array {
				ta := (^Typed_Array)(o)
				if !ta.tracking && at < u64(ta.len) && ta.get_elem < .BigInt64 { v = it.sub == .Array_Keys ? Value(t | at) : elem_load_num(ta.data[at << ta.shift:], ta.get_elem) }
			}
			if it.sub == .Array_Entries && v != EMPTY {
				h := vm.interp.array_header
				a := h == 0 ? nil : (^Object)(alloc_bump(vm, ARRAY_BF_OFFSET + 3 * size_of(Value)))
				if a != nil {
					(^u64)(a)^ = h
					a.bf = ([^]Value)(uintptr(a) + ARRAY_BF_OFFSET)
					elem_hdr(a)^ = {2, 3}
					a.bf[0], a.bf[1], a.bf[2] = Value(t | at), v, EMPTY
					v = from_cell(a)
				} else { v = EMPTY }
			}
		}
	}
	if intrinsics.expect(v == EMPTY, false) { return #must_tail op_iter_next_op_cold(i, pc, r, d, vm, k, t, m, acc, prev) }
	it.index = i64(at + 1)
	r[ins_a(i)] = v
	if ins_x(i) != 0 { return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev) }
	return #must_tail next(i, pc[ins_sc(i):], r, d, vm, k, t, m, acc, prev)
}

op_iterate_collection :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	it := (^Builtin_Iterator)(as_object(r[ins_b(i)]))
	if it.a != UNDEFINED {
		c := (^Collection)(as_object(it.a))
		table := c.table
		if uintptr(it.b) == uintptr(table) {
			at, used := it.index, i64(table.used)
			is_set := it.sub == .Set_Values
			width := u64(is_set ? size_of(Set_Entry) : size_of(Map_Entry))
			p := uintptr(c.entries) + uintptr(u64(at) * width)
			for at < used {
				v := (^Value)(p)^
				if intrinsics.expect(v != EMPTY, true) {
					if it.sub == .Map_Values { v = (^Map_Entry)(p).value }
					if it.sub == .Map_Entries {
						h := vm.interp.array_header
						if h == 0 { break }
						a := (^Object)(alloc_bump(vm, ARRAY_BF_OFFSET + 3 * size_of(Value)))
						if a == nil { break }
						(^u64)(a)^ = h
						a.bf = ([^]Value)(uintptr(a) + ARRAY_BF_OFFSET)
						elem_hdr(a)^ = {2, 3}
						a.bf[0], a.bf[1], a.bf[2] = v, (^Map_Entry)(p).value, EMPTY
						v = from_cell(a)
					}
					it.index = at + 1
					r[ins_a(i)] = v
					if ins_x(i) != 0 { return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev) }
					return #must_tail next(i, pc[ins_sc(i):], r, d, vm, k, t, m, acc, prev)
				}
				at += 1
				p += uintptr(width)
			}
		}
	}
	return #must_tail op_iter_next_op_cold(i, pc, r, d, vm, k, t, m, acc, prev)
}

collection_intrinsics :: proc(h: ^[Intrinsic]Op_Handler) {
	h[.Map_Get] = lookup_fast(.Map, Map_Entry, true)
	h[.Map_Has] = lookup_fast(.Map, Map_Entry, false)
	h[.Map_Set] = store_fast(.Map, Map_Entry)
	h[.Set_Has] = lookup_fast(.Set, Set_Entry, false)
	h[.Set_Add] = store_fast(.Set, Set_Entry)
	h[.Map_Delete] = remove_fast(.Map, Map_Entry)
	h[.Set_Delete] = remove_fast(.Set, Set_Entry)
	h[.Weak_Map_Get] = lookup_fast(.Weak_Map, Map_Entry, true)
	h[.Weak_Map_Has] = lookup_fast(.Weak_Map, Map_Entry, false)
	h[.Weak_Set_Has] = lookup_fast(.Weak_Set, Set_Entry, false)
}
