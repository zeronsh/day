package day

import "core:reflect"
import "core:strings"

ATOMS_MIN :: 1024
ATOM_PTR_MASK :: u64(1) << 48 - 1

Atom_Table :: struct {
	slots:    []u64,
	count:    int,
	chars:    [256]^String,
	small:    [256]^String,
	numbers:  [256]Number_Cache_Entry,
	wide:     [128]^String,
	registry: ^Object,
	settled:  bool,
	young:    [dynamic]^String,
	resized:  bool,
	norm:     ^Norm_Table,
}
Number_Cache_Entry :: struct { bits: u64, str: ^String }

Names :: struct {
	length, prototype, constructor, name, message, cause, stack, errors, error, suppressed, value, done, next, return_, throw,
	get, set, enumerable, configurable, writable, toString, toLocaleString, valueOf, toJSON, join, index, has, keys, size,
	proxy, revoke, raw, anonymous, default_, globalThis, then, callee, caller, arguments, __proto__: Key,
	empty, undefined, object, boolean, number, string_, symbol, bigint, function, null, true_, false_, NaN, Infinity,
	input, groups, indices, lastIndex, source, flags, exec, global, ignoreCase, multiline, dotAll, unicode, unicodeSets, sticky, hasIndices,
	add, delete, clear, entries, values, forEach, at, push, pop, concat, slice, indexOf, resolve, reject, promise,
	apply, construct, defineProperty, deleteProperty, getOwnPropertyDescriptor, getPrototypeOf, setPrototypeOf, isExtensible,
	ownKeys, preventExtensions, description, bind, call, eval, async, let, static, meta, url, target, rawJSON,
	Object, Function, Array, String, Number, Boolean, Symbol, BigInt, Error, Math, JSON, Reflect, Proxy, Promise, RegExp, Date, Map, Set,
	print, fileName, lineNumber, columnNumber, mode, reason, status, fulfilled, rejected, maxByteLength, detached, buffer, byteLength, byteOffset, toISOString, stackTraceLimit, prepareStackTrace: Key,
	Symbol_iterator, Symbol_asyncIterator, Symbol_hasInstance, Symbol_toPrimitive, Symbol_toStringTag, Symbol_species,
	Symbol_isConcatSpreadable, Symbol_unscopables, Symbol_match, Symbol_matchAll, Symbol_replace, Symbol_search, Symbol_split,
	Symbol_dispose, Symbol_asyncDispose: Key,
}

@(private = "file") NAMES_TEXT :: "length prototype constructor name message cause stack errors error suppressed value done next return_ throw get set " +
	"enumerable configurable writable toString toLocaleString valueOf toJSON join index has keys size proxy revoke raw " +
	"anonymous default_ globalThis then callee caller arguments __proto__ empty undefined object boolean number string_ " +
	"symbol bigint function null true_ false_ NaN Infinity input groups indices lastIndex source flags exec global " +
	"ignoreCase multiline dotAll unicode unicodeSets sticky hasIndices add delete clear entries values forEach at push pop " +
	"concat slice indexOf resolve reject promise apply construct defineProperty deleteProperty getOwnPropertyDescriptor " +
	"getPrototypeOf setPrototypeOf isExtensible ownKeys preventExtensions description bind call eval async let static meta " +
	"url target rawJSON Object Function Array String Number Boolean Symbol BigInt Error Math JSON Reflect Proxy Promise " +
	"RegExp Date Map Set print fileName lineNumber columnNumber mode reason status fulfilled rejected maxByteLength " +
	"detached buffer byteLength byteOffset toISOString stackTraceLimit prepareStackTrace Symbol_iterator Symbol_asyncIterator Symbol_hasInstance " +
	"Symbol_toPrimitive Symbol_toStringTag Symbol_species Symbol_isConcatSpreadable Symbol_unscopables Symbol_match " +
	"Symbol_matchAll Symbol_replace Symbol_search Symbol_split Symbol_dispose Symbol_asyncDispose"

atoms_init :: proc(vm: ^VM) {
	t := &vm.atoms
	t.slots = vm_region(vm).atoms[:]
	t.young = make([dynamic]^String, 0, 512)
	names := NAMES_TEXT
	fields := ([^]Key)(&vm.names)
	when ODIN_DEBUG { assert(strings.join(reflect.struct_field_names(Names), " ", vm.ctx.allocator) == NAMES_TEXT) }
	vm.names.empty = Key(uintptr(intern_view(vm, {0, raw_data(string(" ")), nil})))
	for i in 0 ..< 256 {
		s, p := str_new_latin1(vm, 1)
		p[0] = u8(i)
		if i >= '0' && i <= '9' { s.idx = u32(i - '0') } else { s = intern_view(vm, str_view(vm, s), s) }
		t.chars[i] = s
	}
	for i in 0 ..< size_of(Names) / size_of(Key) {
		end := 0
		for end < len(names) && names[end] != ' ' { end += 1 }
		n := names[:end]
		names = names[min(end + 1, len(names)):]
		switch {
		case n == "empty":
		case strings.has_prefix(n, "Symbol_"):
			text: [32]u8
			copy(text[copy(text[:], "Symbol."):], n[7:])
			desc := str_from_utf8(vm, string(text[:len(n)]))
			fields[i] = Key(uintptr(new_symbol(vm, from_cell(desc))))
		case strings.has_suffix(n, "_") && !strings.has_suffix(n, "__"):
			fields[i] = atom(vm, n[:len(n) - 1])
		case:
			fields[i] = atom(vm, n)
		}
	}
}

atoms_roots :: proc "contextless" (vm: ^VM, full: bool, $visit: proc "contextless" (vm: ^VM, c: ^Cell)) {
	if vm.compiler.active > 0 {
		if full { for e in vm.atoms.slots { if e != 0 { visit(vm, atom_ptr(e)) } } } else { for s in vm.atoms.young { visit(vm, s) } }
	}
	if full || !vm.atoms.settled {
		fields := ([^]Key)(&vm.names)
		for i in 0 ..< size_of(Names) / size_of(Key) { if fields[i] != 0 { visit(vm, (^Cell)(uintptr(fields[i]))) } }
		for s in vm.atoms.chars { if s != nil { visit(vm, s) } }
		vm.atoms.settled = true
	}
	for s in vm.atoms.small { if s != nil { visit(vm, s) } }
	if vm.atoms.registry != nil { visit(vm, vm.atoms.registry) }
}

atoms_sweep :: proc "contextless" (vm: ^VM, full: bool, young: int, at: ^int, count: int) -> bool {
	t := &vm.atoms
	context = vm.ctx
	if !full {
		end := min(at^ + min(count, young), young)
		for s in t.young[at^:end] { if !gc_is_marked(vm, s) { atom_remove(t, atom_slot(t, s)) } }
		at^ = end
		if end < young { return false }
	} else {
		if t.resized { t.resized = false; at^ = 0 }
		end := min(at^ + min(count, len(t.slots)), len(t.slots))
		i := at^
		for i < end {
			if e := t.slots[i]; e != 0 && !gc_is_live(vm, atom_ptr(e)) { atom_remove(t, i) } else { i += 1 }
		}
		at^ = end
		if end < len(t.slots) { return false }
		if len(t.slots) > ATOMS_MIN && t.count * 8 < len(t.slots) { atoms_resize(vm, max(ATOMS_MIN, len(t.slots) / 4)) }
	}
	remove_range(&t.young, 0, young)
	return true
}

@(private = "file") atom_ptr :: #force_inline proc "contextless" (e: u64) -> ^String { return (^String)(uintptr(e & ATOM_PTR_MASK)) }

@(private = "file") atom_place :: #force_inline proc "contextless" (t: ^Atom_Table, e: u64, hash: u32) {
	mask := u64(len(t.slots) - 1)
	i := u64(hash) & mask
	for t.slots[i] != 0 { i = (i + 1) & mask }
	t.slots[i] = e
}

@(private = "file") atom_slot :: proc "contextless" (t: ^Atom_Table, s: ^String) -> int {
	mask := u64(len(t.slots) - 1)
	i := u64(s.shape) & mask
	for atom_ptr(t.slots[i]) != s { i = (i + 1) & mask }
	return int(i)
}

@(private = "file") atom_remove :: proc "contextless" (t: ^Atom_Table, at: int) {
	mask := u64(len(t.slots) - 1)
	i := u64(at)
	hole := i
	for {
		i = (i + 1) & mask
		e := t.slots[i]
		if e == 0 { break }
		home := u64(atom_ptr(e).shape) & mask
		if (i - home) & mask >= (i - hole) & mask {
			t.slots[hole] = e
			hole = i
		}
	}
	t.slots[hole] = 0
	t.count -= 1
}

@(private = "file") atoms_resize :: proc "contextless" (vm: ^VM, size: int) -> bool {
	context = vm.ctx
	t := &vm.atoms
	old := t.slots
	t.slots = try_make(vm, u64, size) or_else nil
	if t.slots == nil {
		t.slots = old
		return false
	}
	t.resized = true
	gc_external(vm, size * 8)
	for e in old { if e != 0 { atom_place(t, e, atom_ptr(e).shape) } }
	if raw_data(old) != raw_data(vm_region(vm).atoms[:]) {
		gc_external(vm, -len(old) * 8)
		delete(old)
	}
	return true
}

@(private = "file") atoms_grow :: #force_no_inline proc "contextless" (vm: ^VM) {
	t := &vm.atoms
	if atoms_resize(vm, len(t.slots) * 2) { return }
	if t.count * 8 > len(t.slots) * 7 { out_of_memory(vm) }
	memory_refuse(vm)
}

atoms_trim :: proc "contextless" (vm: ^VM) {
	context = vm.ctx
	if len(vm.atoms.young) == 0 { shrink(&vm.atoms.young) }
}

atoms_destroy :: proc(vm: ^VM) {
	t := &vm.atoms
	if raw_data(t.slots) != raw_data(vm_region(vm).atoms[:]) { delete(t.slots) }
	delete(t.young)
	free(t.norm)
}

@(private = "file") HASH_S0 :: u64(0xa0761d6478bd642f)
@(private = "file") HASH_S1 :: u64(0xe7037ed1a0b428db)

@(private = "file") hash_fold :: #force_inline proc "contextless" (a, b: u64) -> u64 { r := u128(a) * u128(b); return u64(r) ~ u64(r >> 64) }

@(private = "file") hash_finish :: #force_inline proc "contextless" (a, b, seed: u64) -> u32 {
	h := hash_fold(a ~ HASH_S1, b ~ seed)
	return u32(h) ~ u32(h >> 32) | 1 << 31
}

hash_short :: #force_inline proc "contextless" (p: [^]u8, n: int) -> u32 {
	a, b: u64
	if n >= 8 {
		a, b = load(u64, p), load(u64, p[n - 8:])
	} else if n >= 4 {
		a, b = u64(load(u32, p)), u64(load(u32, p[n - 4:]))
	} else if n > 0 {
		a = u64(p[0]) << 16 | u64(p[n >> 1]) << 8 | u64(p[n - 1])
	}
	return hash_finish(a, b, HASH_S0 ~ u64(n))
}

hash_bytes :: #force_inline proc "contextless" (p: [^]u8, n: int) -> u32 {
	if n <= 16 { return hash_short(p, n) }
	seed := HASH_S0 ~ u64(n)
	for i := 0; i + 16 < n; i += 16 { seed = hash_fold(load(u64, p[i:]) ~ HASH_S1, load(u64, p[i + 8:]) ~ seed) }
	return hash_finish(load(u64, p[n - 16:]), load(u64, p[n - 8:]), seed)
}

parse_index :: #force_inline proc "contextless" (v: Str_View) -> u32 {
	if v.len == 0 || v.len > 10 { return NO_INDEX }
	c := view_at(v, 0) - '0'
	if c > 9 { return NO_INDEX }
	if c == 0 { return v.len == 1 ? 0 : NO_INDEX }
	r := u64(c)
	for i in 1 ..< v.len {
		d := view_at(v, i) - '0'
		if d > 9 { return NO_INDEX }
		r = r * 10 + u64(d)
	}
	return r < u64(NO_INDEX) ? u32(r) : NO_INDEX
}

@(private = "file") atom_find :: #force_inline proc "contextless" (t: ^Atom_Table, v: Str_View, hash: u32) -> ^String {
	mask := u64(len(t.slots) - 1)
	tag := u64(hash >> 16)
	for i := u64(hash) & mask;; i = (i + 1) & mask {
		e := t.slots[i]
		if e == 0 { return nil }
		if e >> 48 != tag { continue }
		s := atom_ptr(e)
		if int(s.len) != v.len { continue }
		if v.l1 != nil {
			if str_is_latin1(s) && bytes_equal(str_bytes(s), v.l1, v.len) { return s }
		} else if !str_is_latin1(s) && bytes_equal(str_units(s), v.u16s, v.len * 2) { return s }
	}
}

@(private = "file") intern_view :: proc "contextless" (vm: ^VM, v: Str_View, reuse: ^String = nil, known_hash: u32 = 0, has_hash := false) -> ^String {
	t := &vm.atoms
	hash := has_hash ? known_hash : v.l1 != nil ? hash_bytes(v.l1, v.len) : hash_bytes(([^]u8)(v.u16s), v.len * 2)
	if s := atom_find(t, v, hash); s != nil {
		if gc_is_dead(vm, s) { gc_revive(vm, s) }
		return s
	}
	s := reuse
	if s == nil {
		if v.l1 != nil {
			p: [^]u8
			s, p = str_new_latin1(vm, v.len)
			copy_bytes(p, v.l1, v.len)
		} else {
			p: [^]u16
			s, p = str_new_utf16(vm, v.len)
			copy_bytes(p, v.u16s, v.len * 2)
		}
	}
	s.shape = hash
	str_set_flags(s, str_flags(s) | STR_ATOM | STR_HASHED | STR_NOT_INDEX)
	if (t.count + 1) * 2 > len(t.slots) { atoms_grow(vm) }
	atom_place(t, u64(uintptr(s)) | u64(hash >> 16) << 48, hash)
	t.count += 1
	if !try_append(vm, &t.young, s) { vm.heap.forgetful = true }
	return s
}

key_of_view :: proc "contextless" (vm: ^VM, v: Str_View) -> Key {
	if v.len == 0 { return vm.names.empty }
	if v.len == 1 { if c := view_at(v, 0); c < 256 { return key_from_str(vm, vm.atoms.chars[c]) } }
	if view_at(v, 0) - '0' <= 9 { if i := parse_index(v); i != NO_INDEX { return key_from_index(i) } }
	if v.l1 == nil && units_are_latin1(v.u16s, v.len) {
		s := str_from_utf16(vm, v.u16s[:v.len])
		return Key(uintptr(intern_view(vm, str_view(vm, s), s)))
	}
	return Key(uintptr(intern_view(vm, v)))
}

atom :: proc "contextless" (vm: ^VM, s: string) -> Key {
	if ascii_prefix(raw_data(s), len(s)) == len(s) { return key_of_view(vm, {len(s), raw_data(s), nil}) }
	return key_from_str(vm, str_from_utf8(vm, s))
}

key_from_str :: #force_inline proc "contextless" (vm: ^VM, s: ^String) -> Key {
	if str_flags(s) & STR_ATOM != 0 { return Key(uintptr(s)) }
	if s.idx != NO_INDEX { return key_from_index(s.idx) }
	return key_from_str_slow(vm, s)
}

@(private = "file") key_from_str_slow :: #force_no_inline proc "contextless" (vm: ^VM, s: ^String) -> Key {
	if s.len == 0 { return vm.names.empty }
	f := str_flags(s)
	if f & STR_SLICE != 0 {
		sl := str_slice_of(s)
		if sl.start == 0 && sl.parent.len == s.len && str_is_atom(sl.parent) { return Key(uintptr(sl.parent)) }
	}
	v := str_view(vm, s)
	f = str_flags(s)
	if f & STR_NOT_INDEX == 0 {
		if i := parse_index(v); i != NO_INDEX {
			s.idx = i
			return key_from_index(i)
		}
		f |= STR_NOT_INDEX
		str_set_flags(s, f)
	}
	if v.l1 == nil && units_are_latin1(v.u16s, v.len) {
		return key_of_view(vm, v)
	}
	hash := f & STR_HASHED != 0 ? s.shape : v.l1 != nil ? hash_bytes(v.l1, v.len) : hash_bytes(([^]u8)(v.u16s), v.len * 2)
	s.shape = hash
	str_set_flags(s, f | STR_HASHED)
	if f & STR_SLICE == 0 { return Key(uintptr(intern_view(vm, v, s, hash, true))) }
	a := intern_view(vm, v, nil, hash, true)
	str_slice_of(s)^ = {a, 0}
	barrier(vm, s, from_cell(a))
	return Key(uintptr(a))
}

key_to_value :: proc "contextless" (vm: ^VM, k: Key) -> Value {
	if key_is_index(k) { return from_cell(index_to_str(vm, key_index(k))) }
	return from_cell(rawptr(uintptr(k)))
}

index_to_str :: proc "contextless" (vm: ^VM, i: u32) -> ^String {
	return num_to_str(vm, f64(i))
}

new_symbol :: proc "contextless" (vm: ^VM, desc: Value) -> ^Symbol {
	s := (^Symbol)(alloc(vm, size_of(Symbol), .Symbol))
	s.desc = desc
	return s
}
