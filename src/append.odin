package day

import "base:runtime"

@(private = "file")
list_grow :: #force_no_inline proc(a: ^runtime.Raw_Dynamic_Array, size, align: int) {
	if a.allocator.procedure == nil { a.allocator = context.allocator }
	want := max(2 * a.cap, 8)
	if arena := arena_of(a.allocator); arena != nil {
		p := arena_grow(arena, a.data, a.cap * size, want * size, align)
		if p != nil { a.data, a.cap = p, want }
	} else { runtime._reserve_dynamic_array_unsafe(a, size, align, want, false) }
	if a.len == a.cap { panic_contextless("out of memory") }
}

new :: #force_inline proc($T: typeid, allocator := context.allocator) -> ^T { return (^T)(new_zeroed(size_of(T), align_of(T), allocator)) }
new_clone :: #force_inline proc(v: $T, allocator := context.allocator) -> ^T {
	p := (^T)(new_zeroed(size_of(T), align_of(T), allocator))
	p^ = v
	return p
}

@(private = "file")
new_zeroed :: #force_no_inline proc(size, align: int, allocator: runtime.Allocator) -> rawptr {
	p: rawptr
	if arena := arena_of(allocator); arena != nil { p = arena_take(arena, size, align) } else {
		bytes, _ := runtime.mem_alloc_bytes(size, align, allocator)
		p = raw_data(bytes)
	}
	if p == nil { panic_contextless("out of memory") }
	return p
}

append_one :: #force_inline proc(a: ^[dynamic]$T, v: T) {
	raw := (^runtime.Raw_Dynamic_Array)(a)
	if raw.len == raw.cap { list_grow(raw, size_of(T), align_of(T)) }
	([^]T)(raw.data)[raw.len] = v
	raw.len += 1
}

make_list :: #force_inline proc($T: typeid, n: int, allocator := context.allocator) -> []T { return ([^]T)(n == 0 ? nil : new_zeroed(n * size_of(T), align_of(T), allocator))[:n] }

clone_list :: #force_inline proc(from: []$T) -> []T {
	to := make_list(T, len(from))
	copy(to, from)
	return to
}

make_dynamic :: #force_inline proc($T: typeid, room: int) -> [dynamic]T {
	return transmute([dynamic]T)runtime.Raw_Dynamic_Array{raw_data(make_list(T, room)), 0, room, context.allocator}
}

@(private = "file")
list_extend :: #force_no_inline proc(a: ^runtime.Raw_Dynamic_Array, size, align: int, from: rawptr, n: int) {
	if n == 0 { return }
	for a.len + n > a.cap {
		if a.allocator.procedure == nil { a.allocator = context.allocator }
		want := max(2 * a.cap, a.len + n)
		if arena := arena_of(a.allocator); arena != nil {
			p := arena_grow(arena, a.data, a.cap * size, want * size, align)
			if p != nil { a.data, a.cap = p, want }
		} else { runtime._reserve_dynamic_array_unsafe(a, size, align, want, false) }
		if a.len + n > a.cap { panic_contextless("out of memory") }
	}
	copy_bytes(([^]u8)(a.data)[a.len * size:], ([^]u8)(from), n * size)
	a.len += n
}

append_list :: #force_inline proc(a: ^[dynamic]$T, from: []T) { list_extend((^runtime.Raw_Dynamic_Array)(a), size_of(T), align_of(T), raw_data(from), len(from)) }
