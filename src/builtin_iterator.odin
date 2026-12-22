package day

import "base:intrinsics"

Iter_Step :: #type proc "contextless" (vm: ^VM, it: ^Builtin_Iterator) -> (v: Value, done: bool, ok: bool)
Iter_Method :: struct { next: Value, step: Iter_Step }
Iter_Record :: struct { iter, next: Value }
Iter_Result :: struct { using obj: Object, value, done: Value }

Cell_Header :: struct { bits: u64 }
CELL_GC_BITS :: u64(0xff) << (8 * offset_of(Cell, gc))

HELPER_KINDS :: bit_set[Iterator_Kind]{
	.Helper_Map, .Helper_Filter, .Helper_Take, .Helper_Drop, .Helper_Flat_Map, .Helper_Concat, .Helper_Zip,
	.Helper_Chunks, .Helper_Windows, .Helper_Windows_Partial,
}
HELPER_START     :: u8(0)
HELPER_YIELDED   :: u8(1)
HELPER_RUNNING   :: u8(2)
HELPER_COMPLETED :: u8(3)

TAKE_FOREVER :: max(i64)
MAX_SAFE_INTEGER :: 9007199254740991.0

Zip_Mode :: enum i64 { Shortest, Longest, Strict }

FLAT_FN, FLAT_ITER, FLAT_NEXT :: 0, 1, 2

iter_result :: #force_inline proc "contextless" (vm: ^VM, value: Value, done: bool) -> Value {
	r := (^Iter_Result)(alloc(vm, size_of(Iter_Result), .Object))
	template := vm.builtins.iter_result
	cell_set_header(r, (^Cell_Header)(template).bits)
	r.bf = template.bf
	r.value = value
	r.done = from_bool(done)
	return from_cell(r)
}

iter_step :: #force_inline proc "contextless" (vm: ^VM, iter, next: Value) -> (v: Value, done: bool, ok: bool) {
	if is_kind(iter, .Iterator) {
		it := (^Builtin_Iterator)(as_object(iter))
		m := &vm.builtins.iter_methods[it.sub]
		if m.next == next { return m.step(vm, it) }
	}
	return iter_step_slow(vm, iter, next)
}

iter_step_slow :: #force_no_inline proc "contextless" (vm: ^VM, iter, next: Value) -> (v: Value, done: bool, ok: bool) {
	if is_kind(iter, .Generator) && next == vm.builtins.generator_next { return gen_iter_step(vm, (^Generator)(as_object(iter))) }
	r := call(vm, next, iter) or_return
	return iter_unpack(vm, r)
}

iter_unpack :: proc "contextless" (vm: ^VM, r: Value) -> (v: Value, done: bool, ok: bool) {
	if !is_object(r) { throw_type(vm, "Iterator result %s is not an object", r); return }
	if o := (^Iter_Result)(as_object(r)); o.shape == vm.builtins.iter_result.shape {
		if to_bool(o.done) { return UNDEFINED, true, true }
		return o.value, false, true
	}
	d := get(vm, r, vm.names.done) or_return
	if to_bool(d) { return UNDEFINED, true, true }
	v = get(vm, r, vm.names.value) or_return
	return v, false, true
}

iter_skip :: proc "contextless" (vm: ^VM, iter, next: Value) -> (done: bool, ok: bool) {
	if is_kind(iter, .Iterator) {
		it := (^Builtin_Iterator)(as_object(iter))
		m := &vm.builtins.iter_methods[it.sub]
		if m.next == next {
			_, done, ok = m.step(vm, it)
			return
		}
	}
	r := call(vm, next, iter) or_return
	if !is_object(r) { throw_type(vm, "Iterator result %s is not an object", r); return }
	d := get(vm, r, vm.names.done) or_return
	return to_bool(d), true
}

get_method :: #force_inline proc "contextless" (vm: ^VM, v: Value, key: Key) -> (fn: Value, ok: bool) {
	fn = get(vm, v, key) or_return
	if is_nullish(fn) { return UNDEFINED, true }
	require_callable(vm, fn) or_return
	return fn, true
}

iterator_close :: proc "contextless" (vm: ^VM, iter: Value, throwing := false) -> (ok: bool) {
	if throwing {
		pending := vm.exception
		vm.exception = EMPTY
		if fn, found := get_method(vm, iter, vm.names.return_); found && fn != UNDEFINED { call(vm, fn, iter) }
		vm.exception = pending
		return false
	}
	fn := get_method(vm, iter, vm.names.return_) or_return
	if fn == UNDEFINED { return true }
	r := call(vm, fn, iter) or_return
	if !is_object(r) { throw_type(vm, "%s is not an object", r); return false }
	return true
}

iterator_abort :: #force_no_inline proc "contextless" (vm: ^VM, iter: Value) -> (Value, bool) {
	iterator_close(vm, iter, true)
	return EXC, false
}

new_builtin_iterator :: proc "contextless" (vm: ^VM, proto: Proto, sub: Iterator_Kind, a: Value) -> ^Builtin_Iterator {
	it := (^Builtin_Iterator)(new_object_kind(vm, .Iterator, size_of(Builtin_Iterator), vm.protos[proto]))
	it.sub = sub
	it.a, it.b, it.c = a, UNDEFINED, UNDEFINED
	return it
}

builtin_iterator_next :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	if is_kind(this, .Iterator) {
		it := (^Builtin_Iterator)(as_object(this))
		m := &vm.builtins.iter_methods[it.sub]
		if m.next == from_cell(vm.callee) {
			v, done := m.step(vm, it) or_return
			return iter_result(vm, v, done), true
		}
	}
	return throw_type(vm, "next method called on incompatible receiver %s", this)
}

iterator_open :: proc "contextless" (vm: ^VM, o: ^Object, tag: string, kinds: bit_set[Iterator_Kind], step: Iter_Step, more := 0) {
	build_open(vm, o, 2 + more)
	next := def_fn(vm, o, "next", 0, builtin_iterator_next)
	def_tag(vm, o, tag)
	for k in kinds { vm.builtins.iter_methods[k] = {from_cell(next), step} }
}

array_iterator_length :: #force_no_inline proc "contextless" (vm: ^VM, o: ^Object) -> (n: i64, ok: bool) {
	if o.kind == .Typed_Array {
		ta := (^Typed_Array)(o)
		typed_sync(vm, ta)
		if ta.out_of_bounds {
			throw_type(vm, "Cannot iterate a detached or out-of-bounds typed array")
			return
		}
		return i64(ta.len), true
	}
	return length_of(vm, o)
}

array_values_step :: proc "contextless" (vm: ^VM, it: ^Builtin_Iterator) -> (v: Value, done: bool, ok: bool) {
	if it.a != UNDEFINED {
		o := as_object(it.a)
		i := it.index
		if o.kind == .Array && is_dense(o) && i < i64(elem_hdr(o).len) {
			v = o.bf[i]
			if v != EMPTY {
				it.index = i + 1
				return v, false, true
			}
		}
	}
	return array_iterator_step(vm, it)
}

array_iterator_step :: #force_no_inline proc "contextless" (vm: ^VM, it: ^Builtin_Iterator) -> (v: Value, done: bool, ok: bool) {
	if it.a == UNDEFINED { return UNDEFINED, true, true }
	o := as_object(it.a)
	i := it.index
	n: i64
	if o.kind == .Array && is_dense(o) {
		n = i64(elem_hdr(o).len)
	} else {
		n = array_iterator_length(vm, o) or_return
	}
	if i >= n {
		it.a = UNDEFINED
		return UNDEFINED, true, true
	}
	it.index = i + 1
	if it.sub == .Array_Keys { return from_i64(i), false, true }
	v = o.kind == .Typed_Array ? typed_array_get(vm, (^Typed_Array)(o), int(i)) : element_get(vm, o, i) or_return
	if it.sub == .Array_Entries {
		pair := [2]Value{from_i64(i), v}
		v = from_cell(new_array_from(vm, pair[:]))
	}
	return v, false, true
}

@(private="file")
array_iterator_create :: #force_inline proc "contextless" (vm: ^VM, this: Value, sub: Iterator_Kind) -> (res: Value, ok: bool) {
	o := is_object(this) ? as_object(this) : to_object(vm, this) or_return
	return from_cell(new_builtin_iterator(vm, .Array_Iterator, sub, from_cell(o))), true
}

array_keys :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return array_iterator_create(vm, this, .Array_Keys) }
array_values :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return array_iterator_create(vm, this, .Array_Values) }
array_entries :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return array_iterator_create(vm, this, .Array_Entries) }

iterator_flattenable :: proc "contextless" (vm: ^VM, v: Value, allow_strings: bool) -> (r: Iter_Record, ok: bool) {
	if !is_object(v) && !(allow_strings && is_string(v)) { throw_type(vm, "%s is not an object", v); return }
	method := get_method(vm, v, vm.names.Symbol_iterator) or_return
	r.iter = v
	if method != UNDEFINED { r.iter = call(vm, method, v) or_return }
	if !is_object(r.iter) { throw_type(vm, "%s is not an object", r.iter); return }
	r.next = get(vm, r.iter, vm.names.next) or_return
	return r, true
}

@(private="file")
iterator_receiver :: #force_inline proc "contextless" (vm: ^VM, this: Value) -> bool {
	if is_object(this) { return true }
	throw_type(vm, "Iterator method called on incompatible receiver %s", this)
	return false
}

@(private="file")
direct_with_callback :: proc "contextless" (vm: ^VM, this, fn: Value) -> (next: Value, ok: bool) {
	iterator_receiver(vm, this) or_return
	if !is_callable(fn) {
		throw_type(vm, "%s is not a function", fn)
		return iterator_abort(vm, this)
	}
	return get(vm, this, vm.names.next)
}

@(private="file")
helper_create :: proc "contextless" (vm: ^VM, sub: Iterator_Kind, a, b, c: Value, index: i64 = 0) -> (Value, bool) {
	it := new_builtin_iterator(vm, .Iterator_Helper, sub, a)
	it.b, it.c, it.index = b, c, index
	return from_cell(it), true
}

@(private="file")
array_store :: #force_inline proc "contextless" (vm: ^VM, a: ^Object, i: int, v: Value) {
	a.bf[i] = v
	barrier(vm, a, v)
}

helper_step :: proc "contextless" (vm: ^VM, it: ^Builtin_Iterator) -> (v: Value, done: bool, ok: bool) {
	if it.state >= HELPER_RUNNING {
		if it.state == HELPER_COMPLETED { return UNDEFINED, true, true }
		throw_type(vm, "Iterator helper is already running")
		return
	}
	if native_stack_low(vm) { throw_stack_overflow(vm); return }
	it.state = HELPER_RUNNING
	#partial switch it.sub {
	case .Helper_Map:      v, done, ok = map_step(vm, it)
	case .Helper_Filter:   v, done, ok = filter_step(vm, it)
	case .Helper_Take:     v, done, ok = take_step(vm, it)
	case .Helper_Drop:     v, done, ok = drop_step(vm, it)
	case .Helper_Flat_Map: v, done, ok = flat_map_step(vm, it)
	case .Helper_Concat:   v, done, ok = concat_step(vm, it)
	case .Helper_Zip:      v, done, ok = zip_step(vm, it)
	case .Helper_Chunks:   v, done, ok = chunks_step(vm, it)
	case:                  v, done, ok = windows_step(vm, it)
	}
	if ok && !done { it.state = HELPER_YIELDED } else { helper_complete(it) }
	return
}

@(private="file")
helper_complete :: #force_inline proc "contextless" (it: ^Builtin_Iterator) {
	it.state = HELPER_COMPLETED
	it.a, it.b, it.c = UNDEFINED, UNDEFINED, UNDEFINED
}

@(private="file")
map_step :: proc "contextless" (vm: ^VM, it: ^Builtin_Iterator) -> (v: Value, done: bool, ok: bool) {
	v, done = iter_step(vm, it.a, it.b) or_return
	if done { return UNDEFINED, true, true }
	i := it.index
	it.index = i + 1
	v, ok = call_pair(vm, it.c, v, from_i64(i))
	if !ok { iterator_close(vm, it.a, true) }
	return
}

@(private="file")
filter_step :: proc "contextless" (vm: ^VM, it: ^Builtin_Iterator) -> (v: Value, done: bool, ok: bool) {
	for {
		v, done = iter_step(vm, it.a, it.b) or_return
		if done { return UNDEFINED, true, true }
		i := it.index
		it.index = i + 1
		keep, called := call_pair(vm, it.c, v, from_i64(i))
		if !called { iterator_close(vm, it.a, true); return EXC, false, false }
		if to_bool(keep) { return v, false, true }
	}
}

@(private="file")
take_step :: proc "contextless" (vm: ^VM, it: ^Builtin_Iterator) -> (v: Value, done: bool, ok: bool) {
	if it.index == 0 {
		iterator_close(vm, it.a) or_return
		return UNDEFINED, true, true
	}
	if it.index != TAKE_FOREVER { it.index -= 1 }
	return iter_step(vm, it.a, it.b)
}

@(private="file")
drop_step :: proc "contextless" (vm: ^VM, it: ^Builtin_Iterator) -> (v: Value, done: bool, ok: bool) {
	for it.index > 0 {
		if it.index != TAKE_FOREVER { it.index -= 1 }
		finished := iter_skip(vm, it.a, it.b) or_return
		if finished { return UNDEFINED, true, true }
	}
	return iter_step(vm, it.a, it.b)
}

@(private="file")
flat_map_step :: proc "contextless" (vm: ^VM, it: ^Builtin_Iterator) -> (v: Value, done: bool, ok: bool) {
	slots := as_object(it.c)
	for {
		if inner := slots.bf[FLAT_ITER]; inner != EMPTY {
			v, done, ok = iter_step(vm, inner, slots.bf[FLAT_NEXT])
			if !ok { iterator_close(vm, it.a, true); return }
			if !done { return }
			slots.bf[FLAT_ITER], slots.bf[FLAT_NEXT] = EMPTY, EMPTY
		}
		v, done = iter_step(vm, it.a, it.b) or_return
		if done { return UNDEFINED, true, true }
		i := it.index
		it.index = i + 1
		mapped, called := call_pair(vm, slots.bf[FLAT_FN], v, from_i64(i))
		r: Iter_Record
		if called { r, called = iterator_flattenable(vm, mapped, false) }
		if !called { iterator_close(vm, it.a, true); return EXC, false, false }
		array_store(vm, slots, FLAT_ITER, r.iter)
		array_store(vm, slots, FLAT_NEXT, r.next)
	}
}

@(private="file")
concat_step :: proc "contextless" (vm: ^VM, it: ^Builtin_Iterator) -> (v: Value, done: bool, ok: bool) {
	items := as_object(it.a)
	for {
		if it.b != UNDEFINED {
			v, done = iter_step(vm, it.b, it.c) or_return
			if !done { return v, false, true }
			it.b, it.c = UNDEFINED, UNDEFINED
		}
		i := it.index
		if i >= i64(elem_hdr(items).len) { return UNDEFINED, true, true }
		it.index = i + 2
		iter := call(vm, items.bf[i + 1], items.bf[i]) or_return
		if !is_object(iter) { throw_type(vm, "%s is not an object", iter); return }
		next := get(vm, iter, vm.names.next) or_return
		it.b, it.c = iter, next
		barrier(vm, it, iter)
		barrier(vm, it, next)
	}
}

@(private="file")
chunks_step :: proc "contextless" (vm: ^VM, it: ^Builtin_Iterator) -> (v: Value, done: bool, ok: bool) {
	if it.a == UNDEFINED { return UNDEFINED, true, true }
	chunk: ^Object
	for n := i64(0); n < it.index; n += 1 {
		v, done = iter_step(vm, it.a, it.b) or_return
		if done {
			if chunk == nil { return UNDEFINED, true, true }
			it.a = UNDEFINED
			break
		}
		if chunk == nil { chunk = new_array(vm, 0, u32(min(it.index, 16))) }
		array_append(vm, chunk, v) or_return
	}
	return from_cell(chunk), false, true
}

@(private="file")
windows_step :: proc "contextless" (vm: ^VM, it: ^Builtin_Iterator) -> (v: Value, done: bool, ok: bool) {
	if it.a == UNDEFINED { return UNDEFINED, true, true }
	window := as_object(it.c)
	for {
		v, done = iter_step(vm, it.a, it.b) or_return
		n := i64(elem_hdr(window).len)
		if done {
			if it.sub != .Helper_Windows_Partial || n == 0 || n >= it.index { return UNDEFINED, true, true }
			it.a = UNDEFINED
			return it.c, false, true
		}
		if n == it.index {
			intrinsics.mem_copy(window.bf, window.bf[1:], int(n - 1) * size_of(Value))
			barrier_moved(vm, window)
			array_store(vm, window, int(n - 1), v)
		} else {
			array_append(vm, window, v) or_return
			n += 1
		}
		if n == it.index { return from_cell(new_array_from(vm, window.bf[:n])), false, true }
	}
}

@(private="file")
close_all :: #force_inline proc "contextless" (vm: ^VM, iters: ^Object, throwing := false) -> (ok: bool) {
	ok = !throwing
	for i := int(elem_hdr(iters).len) - 2; i >= 0; i -= 2 {
		if iters.bf[i] != EMPTY { ok = iterator_close(vm, iters.bf[i], !ok) }
	}
	return
}

@(private="file")
zip_step :: proc "contextless" (vm: ^VM, it: ^Builtin_Iterator) -> (v: Value, done: bool, ok: bool) {
	iters := as_object(it.a)
	n := int(elem_hdr(iters).len) / 2
	if n == 0 { return UNDEFINED, true, true }
	mode := Zip_Mode(it.index)
	results := new_array(vm, 0, u32(n))
	for i in 0 ..< n {
		iter := iters.bf[2 * i]
		if iter == EMPTY {
			array_append(vm, results, as_object(it.b).bf[i]) or_return
			continue
		}
		v, done, ok = iter_step(vm, iter, iters.bf[2 * i + 1])
		if !ok {
			iters.bf[2 * i] = EMPTY
			close_all(vm, iters, true)
			return
		}
		if !done {
			array_append(vm, results, v) or_return
			continue
		}
		iters.bf[2 * i] = EMPTY
		switch mode {
		case .Shortest:
			close_all(vm, iters) or_return
			return UNDEFINED, true, true
		case .Strict:
			zip_finish_strict(vm, iters, i, n) or_return
			return UNDEFINED, true, true
		case .Longest:
			open := false
			for j in 0 ..< n { if iters.bf[2 * j] != EMPTY { open = true; break } }
			if !open { return UNDEFINED, true, true }
			array_append(vm, results, as_object(it.b).bf[i]) or_return
		}
	}
	if it.c == UNDEFINED { return from_cell(results), false, true }
	keys := as_object(it.c)
	out := new_object(vm, nil, min(n, 8))
	for i in 0 ..< n {
		key := to_key(vm, keys.bf[i]) or_return
		create_data(vm, out, key, results.bf[i]) or_return
	}
	return from_cell(out), false, true
}

@(private="file")
zip_finish_strict :: proc "contextless" (vm: ^VM, iters: ^Object, first, n: int) -> (ok: bool) {
	if first == 0 {
		mismatch := false
		for k in 1 ..< n {
			finished, stepped := iter_skip(vm, iters.bf[2 * k], iters.bf[2 * k + 1])
			if !stepped {
				iters.bf[2 * k] = EMPTY
				return close_all(vm, iters, true)
			}
			if !finished { mismatch = true; break }
			iters.bf[2 * k] = EMPTY
		}
		if !mismatch { return true }
	}
	throw_type(vm, "Iterator.zip: iterators have different lengths")
	return close_all(vm, iters, true)
}

@(private="file")
helper_close :: proc "contextless" (vm: ^VM, it: ^Builtin_Iterator) -> (ok: bool) {
	#partial switch it.sub {
	case .Helper_Concat:
		return it.b == UNDEFINED || iterator_close(vm, it.b)
	case .Helper_Zip:
		return close_all(vm, as_object(it.a))
	case .Helper_Flat_Map:
		inner := as_object(it.c).bf[FLAT_ITER]
		if inner != EMPTY && !iterator_close(vm, inner) { return iterator_close(vm, it.a, true) }
	}
	return it.a == UNDEFINED || iterator_close(vm, it.a)
}

helper_return :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	if !is_kind(this, .Iterator) || (^Builtin_Iterator)(as_object(this)).sub not_in HELPER_KINDS {
		return throw_type(vm, "return method called on incompatible receiver %s", this)
	}
	it := (^Builtin_Iterator)(as_object(this))
	switch it.state {
	case HELPER_RUNNING: return throw_type(vm, "Iterator helper is already running")
	case HELPER_START:
		it.state = HELPER_COMPLETED
		closed := helper_close(vm, it)
		helper_complete(it)
		if !closed { return EXC, false }
	case HELPER_YIELDED:
		it.state = HELPER_RUNNING
		closed := helper_close(vm, it)
		helper_complete(it)
		if !closed { return EXC, false }
	}
	return iter_result(vm, UNDEFINED, true), true
}

iterator_map :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	fn := arg(args, argc, 0)
	next := direct_with_callback(vm, this, fn) or_return
	return helper_create(vm, .Helper_Map, this, next, fn)
}

iterator_filter :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	fn := arg(args, argc, 0)
	next := direct_with_callback(vm, this, fn) or_return
	return helper_create(vm, .Helper_Filter, this, next, fn)
}

iterator_flat_map :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	slots := [3]Value{arg(args, argc, 0), EMPTY, EMPTY}
	next := direct_with_callback(vm, this, slots[FLAT_FN]) or_return
	return helper_create(vm, .Helper_Flat_Map, this, next, from_cell(new_array_from(vm, slots[:])))
}

@(private="file")
limit_argument :: proc "contextless" (vm: ^VM, this, limit: Value) -> (n: i64, next: Value, ok: bool) {
	iterator_receiver(vm, this) or_return
	f, converted := to_number(vm, limit)
	if !converted { iterator_close(vm, this, true); return }
	if f != f || f <= -1 || (f > MAX_SAFE_INTEGER && f <= max(f64)) {
		throw_range(vm, "%s is out of range", limit)
		iterator_close(vm, this, true)
		return
	}
	next = get(vm, this, vm.names.next) or_return
	return f > MAX_SAFE_INTEGER ? TAKE_FOREVER : i64(f), next, true
}

iterator_take :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	n, next := limit_argument(vm, this, arg(args, argc, 0)) or_return
	return helper_create(vm, .Helper_Take, this, next, UNDEFINED, n)
}

iterator_drop :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	n, next := limit_argument(vm, this, arg(args, argc, 0)) or_return
	return helper_create(vm, .Helper_Drop, this, next, UNDEFINED, n)
}

is_integral :: #force_inline proc "contextless" (f: f64) -> bool { return abs(f) >= 4503599627370496.0 ? abs(f) <= max(f64) : f64(i64(f)) == f }

@(private="file")
size_argument :: proc "contextless" (vm: ^VM, this, size: Value) -> (n: i64, ok: bool) {
	iterator_receiver(vm, this) or_return
	if !is_number(size) || !is_integral(as_num(size)) {
		throw_type(vm, "%s is not an integer", size)
	} else if f := as_num(size); f < 1 || f > f64(max(u32)) {
		throw_range(vm, "%s is out of range", size)
	} else { return i64(f), true }
	iterator_close(vm, this, true)
	return
}

iterator_chunks :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	n := size_argument(vm, this, arg(args, argc, 0)) or_return
	next := get(vm, this, vm.names.next) or_return
	return helper_create(vm, .Helper_Chunks, this, next, UNDEFINED, n)
}

@(private="file")
string_is :: proc "contextless" (vm: ^VM, v: Value, text: string) -> bool {
	return is_string(v) && str_eq(vm, as_string(v), (^String)(uintptr(atom(vm, text))))
}

iterator_windows :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	n := size_argument(vm, this, arg(args, argc, 0)) or_return
	undersized := arg(args, argc, 1)
	sub := Iterator_Kind.Helper_Windows
	if string_is(vm, undersized, "allow-partial") {
		sub = .Helper_Windows_Partial
	} else if undersized != UNDEFINED && !string_is(vm, undersized, "only-full") {
		throw_type(vm, "%s is not a valid undersized option", undersized)
		return iterator_abort(vm, this)
	}
	next := get(vm, this, vm.names.next) or_return
	return helper_create(vm, sub, this, next, from_cell(new_array(vm, 0, u32(min(n, 16)))), n)
}

iterator_to_array :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	iterator_receiver(vm, this) or_return
	next := get(vm, this, vm.names.next) or_return
	list := new_array(vm, 0)
	it := Iter{this, next, 0}
	iter_append(vm, list, &it) or_return
	return from_cell(list), true
}

iterator_for_each :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	fn := arg(args, argc, 0)
	next := direct_with_callback(vm, this, fn) or_return
	cb: Callback = ---
	callback_init(vm, &cb, fn, UNDEFINED, 2) or_return
	defer callback_end(vm, &cb)
	for i := i64(0); ; i += 1 {
		v, done := iter_step(vm, this, next) or_return
		if done { return UNDEFINED, true }
		if _, called := callback_pair(vm, &cb, v, from_i64(i)); !called { return iterator_abort(vm, this) }
	}
}

iterator_reduce :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	fn := arg(args, argc, 0)
	next := direct_with_callback(vm, this, fn) or_return
	acc := arg(args, argc, 1)
	i := i64(0)
	if argc < 2 {
		done: bool
		acc, done = iter_step(vm, this, next) or_return
		if done { return throw_type(vm, "Reduce of a done iterator with no initial value") }
		i = 1
	}
	cb: Callback = ---
	callback_init(vm, &cb, fn, UNDEFINED, 3) or_return
	defer callback_end(vm, &cb)
	for ; ; i += 1 {
		v, done := iter_step(vm, this, next) or_return
		if done { return acc, true }
		called: bool
		cb.frame[3] = from_i64(i)
		acc, called = callback_pair(vm, &cb, acc, v)
		if !called { return iterator_abort(vm, this) }
	}
}

@(private="file")
search_step :: proc "contextless" (vm: ^VM, this, fn: Value, want: bool) -> (v: Value, found: bool, ok: bool) {
	next := direct_with_callback(vm, this, fn) or_return
	cb: Callback = ---
	callback_init(vm, &cb, fn, UNDEFINED, 2) or_return
	defer callback_end(vm, &cb)
	for i := i64(0); ; i += 1 {
		done: bool
		v, done = iter_step(vm, this, next) or_return
		if done { return UNDEFINED, false, true }
		r, called := callback_pair(vm, &cb, v, from_i64(i))
		if !called { iterator_close(vm, this, true); return EXC, false, false }
		if to_bool(r) == want {
			iterator_close(vm, this) or_return
			return v, true, true
		}
	}
}

iterator_some :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	_, found := search_step(vm, this, arg(args, argc, 0), true) or_return
	return from_bool(found), true
}

iterator_every :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	_, found := search_step(vm, this, arg(args, argc, 0), false) or_return
	return from_bool(!found), true
}

iterator_find :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	v, _ := search_step(vm, this, arg(args, argc, 0), true) or_return
	return v, true
}

iterator_includes :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	iterator_receiver(vm, this) or_return
	wanted, skipped := arg(args, argc, 0), arg(args, argc, 1)
	skip: f64
	if skipped != UNDEFINED {
		skip = is_number(skipped) ? as_num(skipped) : transmute(f64)u64(0x7ff8_0000_0000_0000)
		if skip != skip || (abs(skip) <= max(f64) && !is_integral(skip)) {
			throw_type(vm, "%s is not an integer", skipped)
			return iterator_abort(vm, this)
		}
		if skip < 0 || (skip > MAX_SAFE_INTEGER && skip <= max(f64)) {
			throw_range(vm, "%s is out of range", skipped)
			return iterator_abort(vm, this)
		}
	}
	next := get(vm, this, vm.names.next) or_return
	for {
		v, done := iter_step(vm, this, next) or_return
		if done { return FALSE, true }
		if skip > 0 { skip -= 1; continue }
		if same_value_zero(vm, v, wanted) {
			iterator_close(vm, this) or_return
			return TRUE, true
		}
	}
}

iterator_join :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	iterator_receiver(vm, this) or_return
	sep := (^String)(uintptr(atom(vm, ",")))
	if v := arg(args, argc, 0); v != UNDEFINED {
		converted: bool
		sep, converted = to_str(vm, v)
		if !converted { return iterator_abort(vm, this) }
	}
	next := get(vm, this, vm.names.next) or_return
	sb: Str_Builder
	sb_init(vm, &sb)
	for first := true; ; first = false {
		v, done := iter_step(vm, this, next) or_return
		if done { break }
		if !first && sep.len > 0 { sb_str(&sb, sep) }
		if is_nullish(v) { continue }
		s, converted := to_str(vm, v)
		if !converted { return iterator_abort(vm, this) }
		sb_str(&sb, s)
	}
	s := sb_finish(&sb) or_return
	return from_cell(s), true
}

iterator_dispose :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	fn := get_method(vm, this, vm.names.return_) or_return
	if fn != UNDEFINED { call(vm, fn, this) or_return }
	return UNDEFINED, true
}

wrap_step :: proc "contextless" (vm: ^VM, it: ^Builtin_Iterator) -> (v: Value, done: bool, ok: bool) {
	if native_stack_low(vm) { throw_stack_overflow(vm); return }
	return iter_step(vm, it.a, it.b)
}

@(private="file")
wrap_receiver :: proc "contextless" (vm: ^VM, this: Value) -> (it: ^Builtin_Iterator, ok: bool) {
	if is_kind(this, .Iterator) && (^Builtin_Iterator)(as_object(this)).sub == .Wrap { return (^Builtin_Iterator)(as_object(this)), true }
	throw_type(vm, "Wrapped iterator method called on incompatible receiver %s", this)
	return
}

wrap_next :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	it := wrap_receiver(vm, this) or_return
	return call(vm, it.b, it.a)
}

wrap_return :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	it := wrap_receiver(vm, this) or_return
	fn := get_method(vm, it.a, vm.names.return_) or_return
	if fn == UNDEFINED { return iter_result(vm, UNDEFINED, true), true }
	return call(vm, fn, it.a)
}

iterator_from :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	r := iterator_flattenable(vm, arg(args, argc, 0), true) or_return
	inherits := ordinary_has_instance(vm, from_cell(vm.ctors[.Iterator]), r.iter) or_return
	if inherits { return r.iter, true }
	it := new_builtin_iterator(vm, .Wrap_For_Iterator, .Wrap, r.iter)
	it.b = r.next
	return from_cell(it), true
}

iterator_concat :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	items := new_array(vm, 0, u32(2 * argc))
	for i in 0 ..< argc {
		if !is_object(args[i]) { return throw_type(vm, "%s is not an object", args[i]) }
		method := get_method(vm, args[i], vm.names.Symbol_iterator) or_return
		if method == UNDEFINED { return throw_type(vm, "%s is not iterable", args[i]) }
		array_push_all(vm, items, args[i], method)
	}
	return helper_create(vm, .Helper_Concat, from_cell(items), UNDEFINED, UNDEFINED)
}

@(private="file")
zip_options :: proc "contextless" (vm: ^VM, args: [^]Value, argc: int) -> (mode: Zip_Mode, padding: Value, ok: bool) {
	iterables, options := arg(args, argc, 0), arg(args, argc, 1)
	if !is_object(iterables) { throw_type(vm, "%s is not an object", iterables); return }
	padding = UNDEFINED
	if options == UNDEFINED { return .Shortest, padding, true }
	if !is_object(options) { throw_type(vm, "%s is not an object", options); return }
	m := get(vm, options, vm.names.mode) or_return
	switch {
	case m == UNDEFINED || string_is(vm, m, "shortest"): return .Shortest, padding, true
	case string_is(vm, m, "strict"): return .Strict, padding, true
	case !string_is(vm, m, "longest"): throw_type(vm, "%s is not a valid mode", m); return
	}
	padding = get(vm, options, atom(vm, "padding")) or_return
	if padding != UNDEFINED && !is_object(padding) { throw_type(vm, "%s is not an object", padding); return }
	return .Longest, padding, true
}

@(private="file")
record_push :: proc "contextless" (vm: ^VM, list: ^Object, r: Iter_Record) {
	array_push_all(vm, list, r.iter, r.next)
}

@(private="file")
get_iterator :: proc "contextless" (vm: ^VM, v: Value) -> (r: Iter_Record, ok: bool) {
	method := get_method(vm, v, vm.names.Symbol_iterator) or_return
	if method == UNDEFINED { throw_type(vm, "%s is not iterable", v); return }
	r.iter = call(vm, method, v) or_return
	if !is_object(r.iter) { throw_type(vm, "%s is not an object", r.iter); return }
	r.next = get(vm, r.iter, vm.names.next) or_return
	return r, true
}

@(private="file")
zip_collect_positional :: proc "contextless" (vm: ^VM, iterables: Value, iters: ^Object) -> (ok: bool) {
	input := get_iterator(vm, iterables) or_return
	for {
		v, done, stepped := iter_step(vm, input.iter, input.next)
		if !stepped { return close_all(vm, iters, true) }
		if done { return true }
		r, flat := iterator_flattenable(vm, v, false)
		if !flat {
			close_all(vm, iters, true)
			return iterator_close(vm, input.iter, true)
		}
		record_push(vm, iters, r)
	}
}

@(private="file")
zip_collect_padding :: proc "contextless" (vm: ^VM, option: Value, list, iters: ^Object) -> (ok: bool) {
	n := int(elem_hdr(iters).len) / 2
	using_iterator := option != UNDEFINED
	pad: Iter_Record
	if using_iterator {
		opened: bool
		if pad, opened = get_iterator(vm, option); !opened { return close_all(vm, iters, true) }
	}
	for _ in 0 ..< n {
		v := UNDEFINED
		if using_iterator {
			done, stepped: bool
			if v, done, stepped = iter_step(vm, pad.iter, pad.next); !stepped { return close_all(vm, iters, true) }
			if done { using_iterator = false }
		}
		array_append(vm, list, v) or_return
	}
	if using_iterator && !iterator_close(vm, pad.iter) { return close_all(vm, iters, true) }
	return true
}

iterator_zip :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	mode, option := zip_options(vm, args, argc) or_return
	iters := new_array(vm, 0)
	zip_collect_positional(vm, args[0], iters) or_return
	padding := UNDEFINED
	if mode == .Longest {
		list := new_array(vm, 0)
		zip_collect_padding(vm, option, list, iters) or_return
		padding = from_cell(list)
	}
	return helper_create(vm, .Helper_Zip, from_cell(iters), padding, UNDEFINED, i64(mode))
}

@(private="file")
zip_collect_key :: proc "contextless" (vm: ^VM, iterables, name: Value, keys, iters: ^Object) -> (ok: bool) {
	key := to_key(vm, name) or_return
	p := get_own(vm, as_object(iterables), key) or_return
	if !p.found || .Enumerable not_in p.attrs { return true }
	v := get(vm, iterables, key) or_return
	if v == UNDEFINED { return true }
	r := iterator_flattenable(vm, v, false) or_return
	array_append(vm, keys, name) or_return
	record_push(vm, iters, r)
	return true
}

iterator_zip_keyed :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	mode, option := zip_options(vm, args, argc) or_return
	iters, keys := new_array(vm, 0), new_array(vm, 0)
	names := own_keys(vm, as_object(args[0]), .All) or_return
	for i := u32(0); i < elem_hdr(names).len; i += 1 {
		if !zip_collect_key(vm, args[0], names.bf[i], keys, iters) { close_all(vm, iters, true); return EXC, false }
	}
	padding := UNDEFINED
	if mode == .Longest {
		list := new_array(vm, 0)
		for i := u32(0); i < elem_hdr(keys).len; i += 1 {
			v := UNDEFINED
			if option != UNDEFINED {
				key, found := to_key(vm, keys.bf[i])
				if found { v, found = get(vm, option, key) }
				if !found { close_all(vm, iters, true); return EXC, false }
			}
			array_append(vm, list, v) or_return
		}
		padding = from_cell(list)
	}
	return helper_create(vm, .Helper_Zip, from_cell(iters), padding, from_cell(keys), i64(mode))
}

iterator_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	if this == UNDEFINED || this == from_cell(vm.ctors[.Iterator]) { return throw_type(vm, "Abstract class Iterator not directly constructable") }
	proto := proto_from_ctor(vm, this, .Iterator) or_return
	return from_cell(new_object(vm, proto)), true
}

@(private="file")
set_ignoring_prototype :: proc "contextless" (vm: ^VM, this: Value, key: Key, v: Value) -> (res: Value, ok: bool) {
	if !is_object(this) { return throw_type(vm, "%s is not an object", this) }
	o := as_object(this)
	if o == vm.protos[.Iterator] { return throw_type(vm, "Cannot assign to this property on Iterator.prototype") }
	exists := has_own(vm, o, key) or_return
	if exists { set(vm, this, key, v) or_return } else { create_data(vm, o, key, v) or_return }
	return UNDEFINED, true
}

iterator_get_constructor :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return from_cell(vm.ctors[.Iterator]), true }
iterator_set_constructor :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return set_ignoring_prototype(vm, this, vm.names.constructor, arg(args, argc, 0)) }
iterator_get_tag :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return from_cell(str_from_utf8(vm, "Iterator")), true }
iterator_set_tag :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return set_ignoring_prototype(vm, this, vm.names.Symbol_toStringTag, arg(args, argc, 0)) }

@(rodata)
ITERATOR_METHODS := [?]Fn_Spec{
	{"reduce", 1, iterator_reduce},
	{"toArray", 0, iterator_to_array},
	{"forEach", 1, iterator_for_each},
	{"some", 1, iterator_some},
	{"every", 1, iterator_every},
	{"find", 1, iterator_find},
	{"map", 1, iterator_map},
	{"filter", 1, iterator_filter},
	{"take", 1, iterator_take},
	{"drop", 1, iterator_drop},
	{"flatMap", 1, iterator_flat_map},
	{"chunks", 1, iterator_chunks},
	{"windows", 1, iterator_windows},
	{"includes", 1, iterator_includes},
	{"join", 1, iterator_join},
	{"@@iterator", 0, return_this},
	{"@@dispose", 0, iterator_dispose},
}

@(private = "file")
build_iterator_ctor :: proc "contextless" (vm: ^VM, o: ^Object) {
	ctor_open(vm, o, 4)
	def_fn(vm, o, "from", 1, iterator_from)
	def_fn(vm, o, "concat", 0, iterator_concat)
	def_fn(vm, o, "zip", 1, iterator_zip)
	def_fn(vm, o, "zipKeyed", 1, iterator_zip_keyed)
}

build_iterator_proto :: proc "contextless" (vm: ^VM, o: ^Object) {
	proto_open(vm, o, len(ITERATOR_METHODS) + 1)
	def_fns(vm, o, ITERATOR_METHODS[:])
	def_getter(vm, o, "constructor", iterator_get_constructor, iterator_set_constructor)
	def_getter(vm, o, "@@toStringTag", iterator_get_tag, iterator_set_tag)
}

@(private = "file")
build_array_iterator :: proc "contextless" (vm: ^VM, o: ^Object) {
	iterator_open(vm, o, "Array Iterator", {.Array_Keys, .Array_Values, .Array_Entries}, array_iterator_step)
	m := &vm.builtins.iter_methods[.Array_Values]
	m.step = array_values_step
	vm.interp.iter.next_fn = m.next
	vm.builtins.typed.iterator_guard = slot_guard(vm, o, vm.names.next)
}

@(private = "file")
build_iterator_helper :: proc "contextless" (vm: ^VM, o: ^Object) {
	iterator_open(vm, o, "Iterator Helper", HELPER_KINDS, helper_step, 1)
	def_fn(vm, o, "return", 0, helper_return)
}

@(private = "file")
build_iterator_wrap :: proc "contextless" (vm: ^VM, o: ^Object) {
	build_open(vm, o, 2)
	vm.builtins.iter_methods[.Wrap] = {from_cell(def_fn(vm, o, "next", 0, wrap_next)), wrap_step}
	def_fn(vm, o, "return", 0, wrap_return)
}

init_iterator :: proc(vm: ^VM) {
	template := new_object(vm, vm.protos[.Object], 2)
	put(vm, template, vm.names.value, UNDEFINED)
	put(vm, template, vm.names.done, FALSE)
	vm.builtins.iter_result = template
	ctor_global(vm, .Iterator, "Iterator", 0, nil, iterator_construct, build_iterator_ctor)
	vm.builtins.typed.iterator_guard.object = object_lazy(vm, vm.protos[.Iterator], build_array_iterator, .Array_Iterator)
	object_lazy(vm, vm.protos[.Iterator], build_iterator_helper, .Iterator_Helper)
	object_lazy(vm, vm.protos[.Iterator], build_iterator_wrap, .Wrap_For_Iterator)
}
