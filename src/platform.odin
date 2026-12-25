package day

import "base:intrinsics"
import "base:runtime"

when EMBED { @(thread_local) stack_override: [2]uintptr }

Thread_Entry :: #type proc "c" (data: rawptr) -> rawptr
Fork_Step :: #type proc "c" ()

Lock :: distinct u32
Signal :: distinct u32

lock :: proc "contextless" (l: ^Lock) {
	if _, free := intrinsics.atomic_compare_exchange_strong(l, 0, 1); free { return }
	for intrinsics.atomic_exchange(l, 2) != 0 { futex_wait((^u32)(l), 2, 0) }
}
unlock :: proc "contextless" (l: ^Lock) { if intrinsics.atomic_exchange(l, 0) == 2 { futex_wake((^u32)(l), false) } }

@(deferred_in = unlock)
lock_scope :: proc "contextless" (l: ^Lock) { lock(l) }

signal_wait :: proc "contextless" (s: ^Signal, l: ^Lock, ns: i64 = 0) { signal_wait_since(s, intrinsics.atomic_load(s), l, ns) }
signal_wait_since :: proc "contextless" (s: ^Signal, seen: Signal, l: ^Lock, ns: i64) {
	unlock(l)
	futex_wait((^u32)(s), u32(seen), ns)
	lock(l)
}
signal_all :: proc "contextless" (s: ^Signal) {
	intrinsics.atomic_add(s, 1)
	futex_wake((^u32)(s), true)
}

CLEAR_BY_PAGES :: 16 << 20
memory_clear :: proc "contextless" (p: rawptr, n: int) {
	if n < CLEAR_BY_PAGES || !pages_clear(uintptr(p), uint(n)) { intrinsics.mem_zero(p, n) }
}

pages_clear :: proc "contextless" (at: uintptr, n: uint) -> bool {
	page, end := page_size(), at + uintptr(n)
	from, to := (at + page - 1) &~ (page - 1), end &~ (page - 1)
	if from >= to {
		intrinsics.mem_zero(rawptr(at), int(n))
		return true
	}
	if !pages_renew(from, uint(to - from)) { return false }
	if from != at { intrinsics.mem_zero(rawptr(at), int(from - at)) }
	if to != end { intrinsics.mem_zero(rawptr(to), int(end - to)) }
	return true
}

STDIN, STDOUT, STDERR :: 0, 1, 2
READ_CHUNK :: 32 << 10

sys_write :: proc "contextless" (fd: int, parts: ..string) -> bool {
	for part in parts {
		rest := part
		for len(rest) > 0 {
			n := sys_write_some(fd, rest)
			if n <= 0 { return false }
			rest = rest[n:]
		}
	}
	return true
}

read_file :: proc(path: string, allocator := context.allocator) -> (text: string, ok: bool) {
	name := make([]u8, len(path) + 1)
	defer delete(name)
	copy(name, path)
	fd, size := sys_open(cstring(raw_data(name))) or_return
	defer sys_close(fd)
	data, _ := runtime.mem_alloc_non_zeroed(size > 0 && size < 1 << 40 ? size + 1 : READ_CHUNK / 4, 1, allocator)
	used := 0
	for {
		n := sys_read(fd, data[used:])
		if n < 0 {
			delete(data, allocator)
			return
		}
		if n == 0 { return string(data[:used]), true }
		used += n
		if used == len(data) {
			grown := make([]u8, len(data) * 2, allocator)
			copy(grown, data)
			delete(data, allocator)
			data = grown
		}
	}
}

ARENA_CHUNK_MIN :: 8 << 10
ARENA_CHUNK_MAX :: 1 << 20
ARENA_MAP_MIN :: 128 << 10
ARENA_MAP_UNIT :: 16 << 10
ARENA_TOUCH :: 64 << 10
Arena_Chunk :: struct { prev: ^Arena_Chunk, size, used, touched: uintptr }
Arena_Mark :: struct { chunk: ^Arena_Chunk, at: uintptr }
Arena :: struct { chunk, spare: ^Arena_Chunk, at, end: uintptr, backing: runtime.Allocator, vm: ^VM, floor: ^uintptr, tree: ^Tree }

arena_of :: proc(a: runtime.Allocator) -> ^Arena { return a.procedure == arena_proc ? (^Arena)(a.data) : nil }

@(private = "file") arena_account :: proc(a: ^Arena, bytes: int) {
	if a.vm == nil { return }
	gc_external(a.vm, bytes)
	h := &a.vm.heap
	h.passing += bytes
	if bytes < 0 { h.young = max(h.young + bytes, 0) }
	if h.passing < h.passing_counted {
		h.major_at -= (h.passing_counted - h.passing) * 2
		h.passing_counted = h.passing
	}
	if bytes < 0 || !a.vm.heap.refused && heap_claim(a.vm, 0) { return }
	if a.floor != nil { a.floor^ = max(uintptr) }
}

arena_allocator :: proc(a: ^Arena) -> runtime.Allocator {
	if a.backing.procedure == nil { a.backing = context.allocator }
	return {arena_proc, a}
}

@(private = "file") arena_release :: proc(a: ^Arena, c: ^Arena_Chunk) {
	arena_account(a, -int(c.size))
	if c.size < ARENA_MAP_MIN {
		free(c, a.backing)
		return
	}
	drop := c
	if a.vm != nil && a.vm.compiler.sources >= SOURCES_REPEAT && int(c.size) <= min(ARENA_CHUNK_MAX, a.vm.heap.limit >> 6) {
		kept := &a.vm.compiler.block
		if kept^ == nil || kept^.size < c.size { drop, kept^ = kept^, c }
		a.vm.compiler.block_idle = false
	}
	if drop != nil { pages_unmap(uintptr(drop), uint(drop.size)) }
}

@(private = "file") arena_reuse :: proc(a: ^Arena, want: int) -> ^Arena_Chunk {
	if a.vm == nil || a.vm.compiler.block == nil || int(a.vm.compiler.block.size) < want { return nil }
	c := a.vm.compiler.block
	a.vm.compiler.block, a.vm.compiler.block_idle = nil, false
	from := uintptr(c) + size_of(Arena_Chunk)
	runtime.mem_zero(rawptr(from), int(c.used - from))
	return c
}

block_drop :: proc "contextless" (vm: ^VM) {
	c := vm.compiler.block
	if c != nil { pages_unmap(uintptr(c), uint(c.size)) }
	vm.compiler.block, vm.compiler.sources = nil, 0
}

ARENAS_KEPT :: 2
GENS_KEPT :: 2
GEN_KEPT_BYTES :: 8 << 10
SOURCES_REPEAT :: 3
Compile_Cache :: struct { chunks: [ARENAS_KEPT]^Arena_Chunk, block: ^Arena_Chunk, sources: int, block_idle: bool, gens: [GENS_KEPT]^Gen, stacks: Parser_Stacks, kept: Tree, trees: u32, compiled: int, scratch, whole: bool, active: int, parsing: ^Parser_Stacks, resolver: ^Resolver }

arena_destroy :: proc(a: ^Arena) {
	if a.spare != nil { arena_release(a, a.spare); a.spare = nil }
	if a.chunk != nil { a.chunk.used = a.at }
	if a.vm != nil && a.chunk != nil && a.backing == a.vm.ctx.allocator {
		first := a.chunk
		for first.prev != nil { first = first.prev }
		for &kept in a.vm.compiler.chunks {
			if kept != nil || first.size != ARENA_CHUNK_MIN { continue }
			for a.chunk != first {
				prev := a.chunk.prev
				arena_release(a, a.chunk)
				a.chunk = prev
			}
			arena_account(a, -int(first.size))
			from := uintptr(first) + size_of(Arena_Chunk)
			runtime.mem_zero(rawptr(from), int(first.used - from))
			asan_poison(from, ARENA_CHUNK_MIN - size_of(Arena_Chunk))
			kept = first
			a^ = {}
			return
		}
	}
	for c := a.chunk; c != nil; {
		prev := c.prev
		arena_release(a, c)
		c = prev
	}
	a^ = {}
}

arena_mark :: proc(a: ^Arena) -> Arena_Mark {
	if a.chunk == nil { arena_take(a, 0, 1) }
	return {a.chunk, a.at}
}

arena_rewind :: proc(a: ^Arena, m: Arena_Mark) {
	used := a.at
	for a.chunk != m.chunk {
		c := a.chunk
		a.chunk = c.prev
		if a.spare == nil && c.size >= ARENA_MAP_MIN && c.size <= ARENA_CHUNK_MAX {
			from := uintptr(c) + size_of(Arena_Chunk)
			runtime.mem_zero(rawptr(from), int(used - from))
			c.used = from
			a.spare = c
		} else { arena_release(a, c) }
		used = a.chunk.used
	}
	runtime.mem_zero(rawptr(m.at), int(used - m.at))
	a.at, a.end = m.at, uintptr(a.chunk) + a.chunk.touched
}

@(private = "file") arena_extend :: #force_no_inline proc(a: ^Arena, end: uintptr) -> bool {
	c := a.chunk
	if c == nil || end > uintptr(c) + c.size { return false }
	n := min((end - a.end + ARENA_TOUCH - 1) &~ (ARENA_TOUCH - 1), uintptr(c) + c.size - a.end)
	pages_touch(a.end, uint(n))
	a.end += n
	c.touched += n
	return true
}

arena_take :: #force_inline proc(a: ^Arena, size, align: int) -> [^]u8 {
	at := (a.at + uintptr(align - 1)) &~ uintptr(align - 1)
	if at + uintptr(size) > a.end || a.chunk == nil { return arena_take_slow(a, size, align) }
	a.at = at + uintptr(size)
	return ([^]u8)(at)
}

@(private = "file") arena_take_slow :: #force_no_inline proc(a: ^Arena, size, align: int) -> [^]u8 {
	at := (a.at + uintptr(align - 1)) &~ uintptr(align - 1)
	if (at + uintptr(size) > a.end || a.chunk == nil) && !arena_extend(a, at + uintptr(size)) {
		want := a.chunk == nil ? ARENA_CHUNK_MIN : min(int(a.chunk.size) * 2, ARENA_CHUNK_MAX)
		want = max(want, size + align + size_of(Arena_Chunk))
		c: ^Arena_Chunk
		if a.spare != nil && uintptr(want) <= a.spare.size {
			c, a.spare = a.spare, nil
			c.prev = a.chunk
			if a.chunk != nil { a.chunk.used = a.at }
			a.chunk, a.at, a.end = c, uintptr(c) + size_of(Arena_Chunk), uintptr(c) + c.touched
			return arena_take(a, size, align)
		}
		if a.chunk == nil && a.vm != nil && want == ARENA_CHUNK_MIN && a.backing == a.vm.ctx.allocator {
			for &kept in a.vm.compiler.chunks { if kept != nil { c, kept = kept, nil; break } }
			if c != nil { asan_unpoison(uintptr(c), ARENA_CHUNK_MIN) }
		}
		old := want >= ARENA_MAP_MIN ? arena_reuse(a, want) : nil
		if old != nil { c, want = old, int(old.size) } else if c != nil {} else if want >= ARENA_MAP_MIN {
			want = (want + ARENA_MAP_UNIT - 1) &~ (ARENA_MAP_UNIT - 1)
			c = (^Arena_Chunk)(pages_map(uint(want)))
		} else {
			bytes, _ := runtime.mem_alloc_bytes(want, 16, a.backing)
			c = (^Arena_Chunk)(raw_data(bytes))
		}
		if c == nil {
			if a.vm != nil { out_of_memory(a.vm) }
			return nil
		}
		touched := uintptr(want)
		if want >= ARENA_MAP_MIN {
			touched = min(touched, (uintptr(size + align) + size_of(Arena_Chunk) + ARENA_TOUCH - 1) &~ (ARENA_TOUCH - 1))
			had := old != nil ? old.touched : 0
			if had < touched { pages_touch(uintptr(c) + had, uint(touched - had)) } else { touched = had }
		}
		c^ = {a.chunk, uintptr(want), 0, touched}
		if a.chunk != nil { a.chunk.used = a.at }
		a.chunk = c
		arena_account(a, want)
		a.end = uintptr(c) + touched
		at = (uintptr(c) + size_of(Arena_Chunk) + uintptr(align - 1)) &~ uintptr(align - 1)
	}
	a.at = at + uintptr(size)
	return ([^]u8)(at)
}

arena_grow :: proc(a: ^Arena, old: rawptr, old_size, size, align: int) -> rawptr {
	if old == nil { return arena_take(a, size, align) }
	if size <= old_size { return old }
	if uintptr(old) + uintptr(old_size) == a.at && (uintptr(old) + uintptr(size) <= a.end || arena_extend(a, uintptr(old) + uintptr(size))) {
		a.at = uintptr(old) + uintptr(size)
		return old
	}
	p := arena_take(a, size, align)
	if p != nil { copy_bytes(p, ([^]u8)(old), old_size) }
	return p
}

@(private = "file") arena_proc :: proc(data: rawptr, mode: runtime.Allocator_Mode, size, align: int, old: rawptr, old_size: int, loc := #caller_location) -> ([]byte, runtime.Allocator_Error) {
	a := (^Arena)(data)
	#partial switch mode {
	case .Alloc, .Alloc_Non_Zeroed, .Resize, .Resize_Non_Zeroed:
		p := arena_grow(a, old, old_size, size, align)
		if p == nil { return nil, .Out_Of_Memory }
		return ([^]byte)(p)[:size], nil
	case .Free: return nil, nil
	case .Free_All:
		arena_destroy(a)
		return nil, nil
	case .Query_Features:
		(^runtime.Allocator_Mode_Set)(old)^ = {.Alloc, .Alloc_Non_Zeroed, .Resize, .Resize_Non_Zeroed, .Free, .Free_All, .Query_Features}
		return nil, nil
	}
	return nil, .Mode_Not_Implemented
}
