package day

import "base:runtime"

@(private = "file")
list_grow :: #force_no_inline proc(a: ^runtime.Raw_Dynamic_Array, size, align: int) {
	runtime._reserve_dynamic_array_unsafe(a, size, align, max(2 * a.cap, 8), false)
	if a.len == a.cap { panic_contextless("out of memory") }
}

append_one :: #force_inline proc(a: ^[dynamic]$T, v: T) {
	raw := (^runtime.Raw_Dynamic_Array)(a)
	if raw.len == raw.cap { list_grow(raw, size_of(T), align_of(T)) }
	([^]T)(raw.data)[raw.len] = v
	raw.len += 1
}
