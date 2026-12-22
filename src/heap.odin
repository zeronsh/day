package day

import "base:intrinsics"
import "base:runtime"
import "base:sanitizer"
import "core:time"

GC_STRESS :: #config(DAY_GC_STRESS, 0)
ASAN :: .Address in ODIN_SANITIZER_FLAGS
TSAN :: .Thread in ODIN_SANITIZER_FLAGS

asan_poison :: #force_inline proc "contextless" (p: uintptr, size: int) { when ASAN { sanitizer.address_poison_rawptr(rawptr(p), size) } }
asan_unpoison :: #force_inline proc "contextless" (p: uintptr, size: int) { when ASAN { sanitizer.address_unpoison_rawptr(rawptr(p), size) } }

GRANULE_SHIFT :: 4
BLOCK_SHIFT :: 15
BLOCK_SIZE :: 1 << BLOCK_SHIFT
BLOCK_GRANULES :: BLOCK_SIZE >> GRANULE_SHIFT
BLOCK_MARK_WORDS :: BLOCK_GRANULES / 64
RESERVE_BYTES :: 32 << 30
MAX_BLOCKS :: RESERVE_BYTES >> BLOCK_SHIFT
FIRST_BLOCKS :: (16 << 20 when ODIN_OS == .Windows else 128 << 20) >> BLOCK_SHIFT
GROW_BLOCKS :: FIRST_BLOCKS / 2
HEAP_SLOT :: uintptr(64 << 30)
HEAP_SLOTS :: 512
HEAP_SPACE :: uintptr(0x2000_0000_0000)
MARKS_AT :: uintptr(RESERVE_BYTES)
LAST_MARKS_AT :: MARKS_AT + 1 << 30
BLOCKS_AT :: LAST_MARKS_AT + 1 << 30
SMALL_DIRECT_MAX :: 128
SMALL_MAX :: 16384
CHUNK_GRANULES :: 1024

@(private = "file", rodata)
class_units := [?]u16{0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 14, 16, 20, 24, 28, 32, 40, 48, 64, 80, 96, 128, 170, 256, 512, 682, 1024, 4}
N_CLASSES :: 29
CLASS_SHAPE :: 28

class_for :: #force_inline proc "contextless" (vm: ^VM, size: int) -> int { return int(vm_region(vm).classes[(size + 15) >> GRANULE_SHIFT]) }

Heap_Block_State :: enum u8 { Free, Small, Large, Large_Tail }
Heap_Block :: struct {
	state: Heap_Block_State,
	class: u8,
	clean: bool,
	units: u16,
	sweep: u16,
	next:  u32,
	link:  u32,
	bytes: u64,
}

Span :: struct { start, n: u32 }
Free_Run :: struct { cur, end: uintptr }
Finalizer :: #type proc "contextless" (vm: ^VM, c: ^Cell)
Final_Entry :: struct { cell: ^Cell, fn: Finalizer }
Gc_Hooks :: struct {
	trace:      proc "contextless" (vm: ^VM, o: ^Object, weak: bool),
	sweep:      proc "contextless" (vm: ^VM, o: ^Object),
}
Gc_Job :: struct { fn: Native_Fn, arg: ^Object }

Heap :: struct {
	base:       uintptr,
	bump:       [N_CLASSES]Free_Run,
	marks:      [^]u64,
	last_marks: [^]u64,
	blocks:     [^]Heap_Block,
	n_blocks:   u32,
	max_blocks: u32,
	mapped:     u32,
	avail:      [N_CLASSES]u32,
	spans:      Vec(Span),
	remembered: Vec(^Cell),
	mark_stack: Vec(^Cell),
	finals:     Vec(Final_Entry),
	finals_old: int,
	weak:       Vec(^Object),
	codes:      Vec(^Code),
	after:      Vec(Gc_Job),
	hooks:      [Kind]Gc_Hooks,
	kept_alive: Vec(^Cell),
	kept_epoch: u32,
	kept_old:   int,
	young:      int,
	young_limit: int,
	live:       int,
	external:   int,
	major_at:   int,
	passing, passing_counted: int,
	live_large: int,
	survival:   int,
	mark_work:  int,
	disabled:   int,
	limit:      int,
	limit_at:   int,
	exhausted:  bool,
	refused:    bool,
	scrub:      bool,
	str_max:    int,
	big_bits:   int,
	verifying:  ^Cell,
	verifying_size: int,
	full:       bool,
	collecting: bool,
	stress:     int,
	stack_base: uintptr,
	stats:      Gc_Stats,
	refills:    int,
	young_bytes: int,
}
Gc_Stats :: struct { minor, major: int, total_ns, max_ns: i64 }

NURSERY_MIN :: 1 << 19
NURSERY_MAX :: 64 << 20
NURSERY_REFILLS :: 160
MAJOR_MIN :: 1 << 20
MARK_WORK_HIGH :: 50
TOUCH_FROM :: 32
MARK_RING :: 16

Vec :: struct($T: typeid) { p: [^]T, n, cap: int }

vec_push :: #force_inline proc "contextless" (v: ^Vec($T), x: T) {
	if v.n == v.cap { vec_grow(v) }
	v.p[v.n] = x
	v.n += 1
}
vec_free :: proc "contextless" (v: ^Vec($T)) {
	runtime.heap_free(v.p)
	v^ = {}
}
@(private = "file")
vec_grow :: #force_no_inline proc "contextless" (v: ^Vec($T)) {
	v.cap = max(64, v.cap * 2)
	v.p = ([^]T)(runtime.heap_resize(v.p, v.cap * size_of(T)))
	if v.p == nil { panic_contextless("out of memory") }
}

CLAIM_UNIT :: uintptr(64 << 10)
@(private = "file")
claimed :: #force_inline proc "contextless" (base: uintptr, unit, n: u32) -> uintptr {
	return (base + uintptr(n) * uintptr(unit) + CLAIM_UNIT - 1) &~ (CLAIM_UNIT - 1)
}

@(private = "file")
region_extend :: proc "contextless" (base: uintptr, unit, from, to: u32) -> bool {
	at, end := claimed(base, unit, from), claimed(base, unit, to)
	return at == end || pages_claim(at, uint(end - at))
}

@(private = "file")
heap_extend :: proc "contextless" (h: ^Heap, to: u32) -> bool {
	Region :: struct { base: uintptr, unit: u32 }
	regions := [?]Region{{h.base, BLOCK_SIZE}, {uintptr(h.marks), BLOCK_MARK_WORDS * 8}, {uintptr(h.last_marks), BLOCK_MARK_WORDS * 8}, {uintptr(h.blocks), size_of(Heap_Block)}}
	for r, i in regions {
		if region_extend(r.base, r.unit, h.mapped, to) { continue }
		for done in regions[:i] {
			at := claimed(done.base, done.unit, h.mapped)
			pages_unclaim(at, uint(claimed(done.base, done.unit, to) - at))
		}
		return false
	}
	h.mapped = to
	return true
}

@(private = "file")
heap_grow :: #force_no_inline proc "contextless" (h: ^Heap, need: u32) -> bool {
	if need > h.max_blocks { return false }
	if need <= h.mapped { return true }
	least := min((need + GROW_BLOCKS - 1) &~ (GROW_BLOCKS - 1), h.max_blocks)
	ahead := h.mapped + GROW_BLOCKS * 8 when ODIN_OS == .Windows else h.mapped * 2
	return heap_extend(h, clamp(least, ahead, h.max_blocks)) || heap_extend(h, least)
}

@(private = "file")
heap_layout :: proc "contextless" (h: ^Heap, at: uintptr) {
	h.max_blocks = MAX_BLOCKS
	h.base, h.marks, h.last_marks, h.blocks = at, ([^]u64)(at + MARKS_AT), ([^]u64)(at + LAST_MARKS_AT), ([^]Heap_Block)(at + BLOCKS_AT)
}

when ODIN_OS == .Windows {

@(private = "file")
heap_place :: proc "contextless" (h: ^Heap) -> bool {
	at := pages_reserve(uint(BLOCKS_AT) + MAX_BLOCKS * size_of(Heap_Block))
	if at == 0 { return false }
	heap_layout(h, at)
	if heap_extend(h, FIRST_BLOCKS) { return true }
	pages_unmap(at, 0)
	return false
}
@(private = "file") heap_reserve :: proc "contextless" (h: ^Heap) -> bool { return false }
@(private = "file") heap_unmap :: proc "contextless" (h: ^Heap) { pages_unmap(h.base, 0) }

} else {

@(private = "file") heap_slot: u64

@(private = "file")
heap_place :: proc "contextless" (h: ^Heap) -> bool {
	if intrinsics.atomic_load(&heap_slot) == 0 {
		probe: u8 = ---
		intrinsics.atomic_compare_exchange_strong(&heap_slot, 0, u64(uintptr(h)) >> 4 ~ u64(uintptr(&probe)) >> 4 ~ u64(time.tick_now()._nsec) | 1)
	}
	for _ in 0 ..< 4 {
		heap_layout(h, HEAP_SPACE + uintptr(intrinsics.atomic_add(&heap_slot, 1) % HEAP_SLOTS) * HEAP_SLOT)
		if heap_extend(h, FIRST_BLOCKS) {
			pages_keep_small(h.base, FIRST_BLOCKS << BLOCK_SHIFT)
			return true
		}
	}
	return false
}

@(private = "file")
heap_reserve :: proc "contextless" (h: ^Heap) -> bool {
	size := uint(RESERVE_BYTES)
	raw: uintptr
	for {
		raw = pages_map(size + BLOCK_SIZE)
		if raw != 0 { break }
		size /= 2
		if size < 64 << 20 { return false }
	}
	h.base = (raw + BLOCK_SIZE - 1) &~ (BLOCK_SIZE - 1)
	h.max_blocks = u32(size >> BLOCK_SHIFT)
	h.mapped = h.max_blocks
	h.marks = ([^]u64)(pages_map(size >> 7))
	h.last_marks = ([^]u64)(pages_map(size >> 7))
	h.blocks = ([^]Heap_Block)(pages_map(uint(claimed(0, size_of(Heap_Block), h.max_blocks))))
	return h.marks != nil && h.last_marks != nil && h.blocks != nil
}

@(private = "file")
heap_unmap :: proc "contextless" (h: ^Heap) {
	size := uint(h.mapped) << BLOCK_SHIFT
	pages_unmap(h.base, size)
	pages_unmap(uintptr(h.marks), size >> 7)
	pages_unmap(uintptr(h.last_marks), size >> 7)
	pages_unmap(uintptr(h.blocks), uint(claimed(0, size_of(Heap_Block), h.mapped)))
}

}

heap_init :: proc "contextless" (vm: ^VM) -> bool {
	h := &vm.heap
	c := 1
	for u in 1 ..= SMALL_MAX / 16 {
		if u > int(class_units[c]) { c += 1 }
		vm_region(vm).classes[u] = u8(c)
	}
	if !heap_place(h) && !heap_reserve(h) { return false }
	h.n_blocks = 1
	h.disabled = 1
	h.young_limit = NURSERY_MIN
	h.major_at = MAJOR_MIN
	_, h.stack_base = native_stack_bounds()
	heap_set_limit(vm, HEAP_LIMIT_DEFAULT)
	return true
}

heap_destroy :: proc(vm: ^VM) {
	h := &vm.heap
	for i in 0 ..< h.finals.n { h.finals.p[i].fn(vm, h.finals.p[i].cell) }
	heap_unmap(h)
	runtime.heap_free(h.spans.p)
	runtime.heap_free(h.remembered.p)
	runtime.heap_free(h.mark_stack.p)
	runtime.heap_free(h.finals.p)
	runtime.heap_free(h.weak.p)
	runtime.heap_free(h.codes.p)
	runtime.heap_free(h.after.p)
	runtime.heap_free(h.kept_alive.p)
	h^ = {}
}

run_alloc :: #force_inline proc "contextless" (vm: ^VM, class: int, size: int) -> (c: ^Cell, ok: bool) {
	b := &vm.heap.bump[class]
	p := b.cur
	n := p + uintptr(size)
	if intrinsics.expect(n > b.end, false) { return nil, false }
	b.cur = n
	asan_unpoison(p, size)
	return (^Cell)(p), true
}

alloc_uninit :: #force_inline proc "contextless" (vm: ^VM, size: int) -> ^Cell {
	if size > SMALL_DIRECT_MAX { return alloc_sized(vm, size) }
	units := (size + 15) >> GRANULE_SHIFT
	c, ok := run_alloc(vm, units, units << GRANULE_SHIFT)
	if intrinsics.expect(!ok, false) { return alloc_refill(vm, units) }
	return c
}

alloc :: #force_inline proc "contextless" (vm: ^VM, size: int, kind: Kind) -> ^Cell {
	c := alloc_uninit(vm, size)
	(^u64)(c)^ = u64(kind) << 32
	return c
}

alloc_bump :: #force_inline proc "contextless" (vm: ^VM, size: uintptr) -> ^Cell {
	rounded := (size + 15) &~ 15
	b := &vm.heap.bump[rounded >> GRANULE_SHIFT]
	p := b.cur
	if intrinsics.expect(p + rounded > b.end, false) { return nil }
	b.cur = p + rounded
	asan_unpoison(p, int(size))
	return (^Cell)(p)
}

alloc_fast :: #force_inline proc "contextless" (vm: ^VM, size: int, kind: Kind) -> ^Cell {
	if size > SMALL_DIRECT_MAX { return nil }
	c := alloc_bump(vm, uintptr(size))
	if c == nil { return nil }
	(^u64)(c)^ = u64(kind) << 32
	return c
}

gc_tenure :: #force_inline proc "contextless" (vm: ^VM, c: ^Cell) {
	g := (uintptr(c) - vm.heap.base) >> GRANULE_SHIFT
	w := &vm.heap.marks[g >> 6]
	bit := u64(1) << (g & 63)
	if w^ & bit != 0 { return }
	w^ |= bit
	c.gc = 0
	vec_push(&vm.heap.remembered, c)
}

alloc_usable :: proc "contextless" (vm: ^VM, size: int) -> int {
	if size <= SMALL_MAX { return int(class_units[class_for(vm, size)]) << GRANULE_SHIFT }
	return (size + 16383) &~ 16383
}

@(private = "file")
alloc_sized :: #force_no_inline proc "contextless" (vm: ^VM, size: int) -> ^Cell {
	if size > SMALL_MAX { return alloc_large(vm, size) }
	class := class_for(vm, size)
	c, ok := run_alloc(vm, class, int(class_units[class]) << GRANULE_SHIFT)
	return ok ? c : alloc_refill(vm, class)
}

@(private = "file")
gc_poll :: #force_inline proc "contextless" (vm: ^VM, pending := 0) {
	h := &vm.heap
	forced := false
	when GC_STRESS > 0 {
		h.stress += 1
		forced = h.stress >= GC_STRESS
		if forced && h.disabled == 0 { h.stress = 0 }
	}
	if h.young + pending < h.young_limit && !forced || h.disabled != 0 { return }
	total := h.live + h.external
	growth := h.young + pending
	if h.mark_work < MARK_WORK_HIGH { growth = growth / 100 * h.survival }
	full := total + growth + finals_weight(h) >= h.major_at || total + h.young + pending >= h.limit_at || vm.proto_epoch >= EPOCH_RENEW || forced && (h.stats.minor + h.stats.major) % 4 == 3
	gc_collect(vm, full)
	if !full { return }
	total = h.live + h.external + pending
	if total < h.limit - h.limit >> 5 { h.limit_at = h.limit } else if total >= h.limit_at - h.limit_at >> 5 { heap_exhaust(vm) }
}

HEAP_STEP :: 64 << 10
when EMBED { FINAL_WEIGHT :: 256 } else { FINAL_WEIGHT :: 0 }

@(private = "file")
finals_weight :: #force_inline proc "contextless" (h: ^Heap) -> int { return h.finals.n * FINAL_WEIGHT }

@(private = "file")
heap_exhaust :: proc "contextless" (vm: ^VM) {
	h := &vm.heap
	total := h.live + h.external
	h.limit_at = total + max((h.limit + h.limit >> 3 - total) >> 1, HEAP_STEP)
	h.young_limit = min(h.young_limit, h.limit_at - total)
	stack_limits_close(vm)
}

heap_over :: #force_no_inline proc "contextless" (vm: ^VM) -> bool {
	h := &vm.heap
	when EMBED { if interrupt_pending(vm) { return true } }
	if h.refused { return true }
	if h.young > 0 { gc_collect(vm, true) }
	if h.live + h.external >= h.limit - h.limit >> 5 { return true }
	h.limit_at = h.limit
	shared_store(&h.exhausted, false)
	stack_limits_reset(vm)
	return shared_load(&h.exhausted)
}

heap_spent :: #force_inline proc "contextless" (vm: ^VM) -> bool { return intrinsics.expect(shared_load(&vm.heap.exhausted), false) && heap_over(vm) }

heap_ok :: #force_inline proc "contextless" (vm: ^VM) -> bool { return intrinsics.expect(!shared_load(&vm.heap.exhausted), true) || heap_recheck(vm) }

@(private = "file")
heap_recheck :: #force_no_inline proc "contextless" (vm: ^VM) -> bool {
	if !heap_over(vm) { return true }
	throw_stack_overflow(vm)
	return false
}

heap_refuse :: #force_no_inline proc "contextless" (vm: ^VM) {
	heap_exhaust(vm)
	vm.heap.refused = true
}

heap_claim :: proc "contextless" (vm: ^VM, bytes: int) -> bool {
	if heap_admits(vm, bytes) { return true }
	heap_refuse(vm)
	return false
}

heap_require :: proc "contextless" (vm: ^VM, bytes: int) -> bool {
	if bytes < HEAP_STEP || heap_claim(vm, bytes) { return true }
	throw_stack_overflow(vm)
	return false
}

HEAP_LIMIT_DEFAULT :: 4 << 30
HEAP_LIMIT_MIN :: 8 << 20

heap_set_limit :: proc "contextless" (vm: ^VM, bytes: int) {
	h := &vm.heap
	h.limit = clamp(bytes, HEAP_LIMIT_MIN, int(h.max_blocks) << BLOCK_SHIFT / 4 * 3)
	h.limit_at = h.limit
	h.str_max = min(STR_MAX_LEN, h.limit / 4)
	h.big_bits = min(BIG_MAX_BITS, h.limit)
	vm.regexp.vm = vm
	vm.regexp.most = min(RE_STACK_RESERVE, h.limit / 4)
	h.young_limit = min(h.young_limit, h.limit)
}

alloc_data :: #force_inline proc "contextless" (vm: ^VM, size: int, kind: Kind) -> ^Cell {
	c := size > SMALL_MAX ? alloc_large(vm, size, false) : alloc_uninit(vm, size)
	(^u64)(c)^ = u64(kind) << 32
	return c
}

heap_admits :: proc "contextless" (vm: ^VM, bytes: int) -> bool {
	h := &vm.heap
	if h.live + h.external + h.young + bytes <= h.limit || h.disabled != 0 { return true }
	if h.refused { return false }
	gc_collect(vm, true)
	if h.live + h.external + bytes <= h.limit { return true }
	h.scrub = true
	return false
}

alloc_refill :: #force_no_inline proc "contextless" (vm: ^VM, class: int) -> ^Cell {
	h := &vm.heap
	gc_poll(vm)
	units := class_units[class]
	size := uintptr(units) << GRANULE_SHIFT
	b := &h.bump[class]
	for {
		idx := h.avail[class]
		if idx == 0 {
			idx = take_blocks(vm, 1)
			info := &h.blocks[idx]
			if info.clean && idx >= TOUCH_FROM { pages_touch(h.base + uintptr(idx) << BLOCK_SHIFT, BLOCK_SIZE) }
			info.state = .Small
			info.class = u8(class)
			info.units = units
			info.sweep = 0
			info.next = 0
			h.avail[class] = idx
		}
		if start, end, ok := next_run(h, idx); ok {
			when GC_STRESS > 0 { end = start + size; h.blocks[idx].sweep = u16((end - h.base) >> GRANULE_SHIFT & (BLOCK_GRANULES - 1)); if h.blocks[idx].sweep == 0 { h.blocks[idx].sweep = BLOCK_GRANULES } }
			if !h.blocks[idx].clean {
				asan_unpoison(start, int(end - start))
				intrinsics.mem_zero(rawptr(start), int(end - start))
			}
			asan_poison(start, int(end - start))
			asan_unpoison(start, int(size))
			h.young += int(end - start)
			h.refills += 1
			b.cur = start + size
			b.end = end
			return (^Cell)(start)
		}
		h.avail[class] = h.blocks[idx].next
	}
}

@(private = "file")
next_run :: proc "contextless" (h: ^Heap, idx: u32) -> (start, end: uintptr, ok: bool) {
	info := &h.blocks[idx]
	units := int(info.units)
	usable := BLOCK_GRANULES / units * units
	words := h.marks[int(idx) * BLOCK_MARK_WORDS:]
	g := int(info.sweep)
	for g < usable && words[g >> 6] >> uint(g & 63) & 1 != 0 { g += units }
	if g >= usable {
		info.sweep = BLOCK_GRANULES
		return
	}
	limit := min(usable, g + CHUNK_GRANULES / units * units)
	e := g
	w := e >> 6
	bits := words[w] >> uint(e & 63) << uint(e & 63)
	for {
		if bits != 0 {
			e = w << 6 + int(intrinsics.count_trailing_zeros(bits))
			break
		}
		w += 1
		e = w << 6
		if e >= limit { break }
		bits = words[w]
	}
	e = min(e, limit)
	info.sweep = u16(e)
	block := h.base + uintptr(idx) << BLOCK_SHIFT
	return block + uintptr(g) << GRANULE_SHIFT, block + uintptr(e) << GRANULE_SHIFT, true
}

@(private = "file")
take_blocks :: proc "contextless" (vm: ^VM, n: u32) -> u32 {
	h := &vm.heap
	for i in 0 ..< h.spans.n {
		s := &h.spans.p[i]
		if s.n < n { continue }
		start := s.start
		s.start += n
		s.n -= n
		if s.n == 0 {
			for j in i ..< h.spans.n - 1 { h.spans.p[j] = h.spans.p[j + 1] }
			h.spans.n -= 1
		} else { h.blocks[s.start].link = s.n }
		return start
	}
	if h.n_blocks + n >= h.mapped && !heap_grow(h, h.n_blocks + n + 1) { panic_contextless("out of memory") }
	start := h.n_blocks
	h.n_blocks += n
	for i in start ..< start + n { h.blocks[i].clean = true }
	return start
}

large_extend :: proc "contextless" (vm: ^VM, c: ^Cell, size: int) -> bool {
	h := &vm.heap
	start := u32((uintptr(c) - h.base) >> BLOCK_SHIFT)
	head := &h.blocks[start]
	if head.state != .Large || u64(size) > u64(h.max_blocks) << BLOCK_SHIFT { return false }
	gc_poll(vm, size - int(head.bytes))
	n := u32((size + BLOCK_SIZE - 1) >> BLOCK_SHIFT)
	at := start + head.link
	if extra := n - head.link; n > head.link && !take_blocks_at(h, at, extra) { return false }
	old := int(head.bytes)
	asan_unpoison(uintptr(c) + uintptr(old), size - old)
	intrinsics.mem_zero(rawptr(uintptr(c) + uintptr(old)), min(size, int(head.link) << BLOCK_SHIFT) - old)
	for i in at ..< start + n {
		info := &h.blocks[i]
		if !info.clean { intrinsics.mem_zero(rawptr(h.base + uintptr(i) << BLOCK_SHIFT), min(size - int(i - start) << BLOCK_SHIFT, BLOCK_SIZE)) }
		info.state = .Large_Tail
		info.clean = false
		info.link = start
	}
	head.link = max(n, head.link)
	head.bytes = u64(size)
	h.young += size - old
	return true
}

@(private = "file")
take_blocks_at :: proc "contextless" (h: ^Heap, at, n: u32) -> bool {
	if at == h.n_blocks {
		if at + n >= h.mapped && !heap_grow(h, at + n + 1) { return false }
		h.n_blocks += n
		for i in at ..< at + n { h.blocks[i].clean = true }
		return true
	}
	if h.blocks[at].state != .Free { return false }
	for i in 0 ..< h.spans.n {
		s := &h.spans.p[i]
		if s.start != at { continue }
		if s.n < n { return false }
		s.start += n
		s.n -= n
		if s.n == 0 {
			for j in i ..< h.spans.n - 1 { h.spans.p[j] = h.spans.p[j + 1] }
			h.spans.n -= 1
		} else { h.blocks[s.start].link = s.n }
		return true
	}
	return false
}

@(private = "file")
alloc_large :: proc "contextless" (vm: ^VM, size: int, zeroed := true) -> ^Cell {
	h := &vm.heap
	if u64(size) > u64(h.max_blocks) << BLOCK_SHIFT { panic_contextless("out of memory") }
	gc_poll(vm, size)
	h.young += size
	n := u32((size + BLOCK_SIZE - 1) >> BLOCK_SHIFT)
	start := take_blocks(vm, n)
	p := h.base + uintptr(start) << BLOCK_SHIFT
	asan_unpoison(p, size)
	left := size
	for i in start ..< start + n {
		info := &h.blocks[i]
		if !info.clean && zeroed { intrinsics.mem_zero(rawptr(h.base + uintptr(i) << BLOCK_SHIFT), min(left, BLOCK_SIZE)) }
		left -= BLOCK_SIZE
		info.state = .Large_Tail
		info.clean = false
		info.link = start
	}
	head := &h.blocks[start]
	head.state = .Large
	head.link = n
	head.bytes = u64(size)
	return (^Cell)(p)
}

large_free :: proc "contextless" (vm: ^VM, c: ^Cell) {
	h := &vm.heap
	start := u32((uintptr(c) - h.base) >> BLOCK_SHIFT)
	head := &h.blocks[start]
	if head.state != .Large || gc_is_marked(vm, c) { return }
	n := head.link
	h.young = max(h.young - int(head.bytes), 0)
	for i in start ..< start + n { h.blocks[i].state = .Free }
	asan_poison(uintptr(c), int(n) << BLOCK_SHIFT)
	at := 0
	for at < h.spans.n && h.spans.p[at].start < start { at += 1 }
	vec_push(&h.spans, Span{})
	for i := h.spans.n - 1; i > at; i -= 1 { h.spans.p[i] = h.spans.p[i - 1] }
	h.spans.p[at] = {start, n}
	span_join(h, at)
	if at > 0 && span_join(h, at - 1) { at -= 1 }
	h.blocks[h.spans.p[at].start].link = h.spans.p[at].n
}

@(private = "file")
span_join :: proc "contextless" (h: ^Heap, at: int) -> bool {
	if at + 1 >= h.spans.n { return false }
	s, next := &h.spans.p[at], h.spans.p[at + 1]
	if s.start + s.n != next.start { return false }
	s.n += next.n
	h.spans.n -= 1
	for i in at + 1 ..< h.spans.n { h.spans.p[i] = h.spans.p[i + 1] }
	return true
}

gc_external :: proc "contextless" (vm: ^VM, delta: int) {
	vm.heap.external += delta
	if delta <= 0 { return }
	vm.heap.young += delta
	if vm.heap.young >= vm.heap.young_limit { vm.heap.bump = {} }
}

gc_finalizer :: proc "contextless" (vm: ^VM, c: ^Cell, fn: Finalizer) {
	vec_push(&vm.heap.finals, Final_Entry{c, fn})
}

cell_set_header :: #force_inline proc "contextless" (c: ^Cell, header: u64) {
	gc := u64(0xff) << 48
	(^u64)(c)^ = header &~ gc | (^u64)(c)^ & gc
}

barrier :: #force_inline proc "contextless" (vm: ^VM, owner: ^Cell, v: Value) {
	if owner.gc & GC_BLACK != 0 && is_cell(v) { gc_remember(vm, owner) }
}
barrier_cell :: #force_inline proc "contextless" (vm: ^VM, owner: ^Cell) {
	if owner.gc & GC_BLACK != 0 { gc_remember(vm, owner) }
}
gc_remember :: #force_no_inline proc "contextless" (vm: ^VM, owner: ^Cell) {
	owner.gc &= ~GC_BLACK
	vec_push(&vm.heap.remembered, owner)
}

gc_hooks :: proc "contextless" (vm: ^VM, kind: Kind, hooks: Gc_Hooks) { vm.heap.hooks[kind] = hooks }
gc_after :: proc "contextless" (vm: ^VM, fn: Native_Fn, arg: ^Object) { vec_push(&vm.heap.after, Gc_Job{fn, arg}) }
gc_keep_alive :: proc "contextless" (vm: ^VM, c: ^Cell) { vec_push(&vm.heap.kept_alive, c) }
gc_clear_kept :: proc "contextless" (vm: ^VM) {
	vm.heap.kept_alive.n = 0
	vm.heap.kept_old = 0
	vm.heap.kept_epoch += 1
}

cell_is_live :: proc "contextless" (vm: ^VM, c: rawptr) -> bool { return gc_is_marked(vm, c) }
gc_is_marked :: #force_inline proc "contextless" (vm: ^VM, c: rawptr) -> bool {
	g := (uintptr(c) - vm.heap.base) >> GRANULE_SHIFT
	return vm.heap.marks[g >> 6] >> (g & 63) & 1 != 0
}

heap_cell_size :: proc "contextless" (vm: ^VM, c: rawptr) -> int {
	info := &vm.heap.blocks[(uintptr(c) - vm.heap.base) >> BLOCK_SHIFT]
	return info.state == .Small ? int(info.units) << GRANULE_SHIFT : int(info.bytes)
}

gc_collect :: #force_no_inline proc "contextless" (vm: ^VM, full: bool) {
	h := &vm.heap
	if h.collecting { return }
	h.collecting = true
	registers: Registers
	registers_save(&registers)
	started := time.tick_now()
	collect(vm, full, uintptr(&registers))
	ns := i64(time.tick_since(started))
	h.stats.total_ns += ns
	h.stats.max_ns = max(h.stats.max_ns, ns)
	if full { h.stats.major += 1 } else { h.stats.minor += 1 }
	h.collecting = false
	when QUICKJS { if vm.embed.compat.rt != nil { vm.embed.compat.collected(vm) } }
	for h.after.n > 0 {
		h.after.n -= 1
		job := h.after.p[h.after.n]
		enqueue_job(vm, job.fn, from_cell(job.arg))
	}
}

@(private = "file")
collect :: #force_no_inline proc "contextless" (vm: ^VM, full: bool, sp: uintptr) {
	h := &vm.heap
	h.bump = {}
	json_cache_remember(vm)
	when GC_STRESS > 0 { verify_old_cells(vm) }
	h.full = full
	if full {
		h.marks, h.last_marks = h.last_marks, h.marks
		intrinsics.mem_zero(h.marks, int(h.n_blocks) * BLOCK_MARK_WORDS * 8)
	} else {
		for i in 0 ..< h.remembered.n { vec_push(&h.mark_stack, h.remembered.p[i]) }
	}
	h.remembered.n = 0

	mark_range(h, sp, h.stack_base)
	if full {
		mark_shape_ids(h, sp, h.stack_base)
		mark_guard_shapes(h, &vm.builtins.array_ctor_guard)
		mark_guard_shapes(h, &vm.builtins.array_species_guard)
		mark_guard_shapes(h, &vm.builtins.date)
		mark_guard_shapes(h, &vm.builtins.promise.guard)
		mark_guard_shapes(h, &vm.builtins.typed)
		mark_guard_shapes(h, &vm.builtins.regexp.proto_shape)
		mark_guard_shapes(h, &vm.builtins.regexp.species_guard)
	}
	mark_range(h, uintptr(&vm.base), uintptr(&vm.heap))
	mark_range(h, uintptr(&vm.shapes), uintptr(&vm.native_limit))
	if len(vm.stack) > 0 { mark_range(h, uintptr(raw_data(vm.stack)), uintptr(vm.top)) }
	for i in (full ? 0 : h.kept_old) ..< h.kept_alive.n { mark_cell(h, h.kept_alive.p[i]) }
	h.kept_old = h.kept_alive.n
	for i in 0 ..< h.after.n { mark_cell(h, h.after.p[i].arg) }
	shapes_mark_roots(vm)
	atoms_roots(vm, full, visit_cell)
	jobs_roots(vm, full, visit_cell)
	when EMBED { embed_roots(vm) }
	drain(vm)

	if full {
		ephemerons_converge(vm, trace)
		for i in 0 ..< h.weak.n { h.hooks[h.weak.p[i].kind].sweep(vm, h.weak.p[i]) }
		shapes_sweep(vm)
		for i in 0 ..< h.codes.n { code_drop_dead_caches(vm, h.codes.p[i]) }
		interp_drop_caches(vm)
		promise_drop_caches(vm)
		vm.builtins.json_writer.plans = {}
		h.weak.n = 0
		h.codes.n = 0
	}
	atoms_sweep(vm, full, visit_live)
	run_finalizers(vm, full ? 0 : h.finals_old)
	when QUICKJS { if vm.embed.compat.rt != nil { vm.embed.compat.swept(vm) } }
	free_before := free_blocks(h)
	live, live_large := h.live, h.live_large
	small, large := rebuild_blocks(h)
	if !full { small, large = h.live - h.live_large - (live - live_large), h.live_large - live_large }
	steady := h.mark_work >= MARK_WORK_HIGH
	if h.young >= NURSERY_MIN / 2 {
		h.survival = clamp((small + large) / (h.young / 100), 0, 100)
		h.mark_work = clamp(small / (h.young / 100), 0, 100)
	}

	total := h.live + h.external
	if full {
		h.major_at = total * 2 + finals_weight(h) * 2 + MAJOR_MIN
		h.passing_counted = h.passing
		release_memory(h, min(max((h.major_at - total) >> BLOCK_SHIFT, int(free_blocks(h) - free_before)), (h.limit - total) >> BLOCK_SHIFT))
	}
	least := h.young_bytes > h.young / 2 ? 4 * NURSERY_MIN : h.refills < NURSERY_REFILLS ? NURSERY_MIN : 2 * NURSERY_MIN
	h.young, h.young_bytes, h.refills = 0, 0, 0
	nursery := steady && h.mark_work >= MARK_WORK_HIGH && (!EMBED || h.finals.n == 0) ? max(int) : clamp(total / 2, least, NURSERY_MAX)
	h.young_limit = max(min(max(min(nursery, h.major_at - total), least), h.limit_at - total), HEAP_STEP)
}

when GC_STRESS > 0 {
	@(private = "file") GC_LISTED :: u8(2)

	@(private = "file")
	verify_old_cells :: proc "contextless" (vm: ^VM) {
		h := &vm.heap
		h.full = false
		for i in 0 ..< h.remembered.n { h.remembered.p[i].gc |= GC_LISTED }
		for i in u32(1) ..< h.n_blocks {
			info := &h.blocks[i]
			if info.state == .Small {
				for g := u32(0); g + u32(info.units) <= BLOCK_GRANULES; g += u32(info.units) { verify_cell(vm, i * BLOCK_GRANULES + g) }
			} else if info.state == .Large { verify_cell(vm, i * BLOCK_GRANULES) }
		}
		h.verifying = nil
		for i in 0 ..< h.remembered.n { h.remembered.p[i].gc &~= GC_LISTED }
	}

	@(private = "file")
	verify_cell :: proc "contextless" (vm: ^VM, granule: u32) {
		h := &vm.heap
		c := (^Cell)(h.base + uintptr(granule) << GRANULE_SHIFT)
		if h.marks[granule >> 6] >> (granule & 63) & 1 == 0 || c.gc & GC_LISTED != 0 { return }
		#partial switch c.kind {
		case .Aux, .Sparse, .Bytes, .Prop_Table: return
		}
		if c.gc & GC_BLACK == 0 { verify_failed("the gc byte was cleared without remembering the cell", c, nil) }
		h.verifying, h.verifying_size = c, heap_cell_size(vm, c)
		trace(vm, c)
	}

	@(private = "file")
	verify_reference :: proc "contextless" (h: ^Heap, c: rawptr) {
		g := (uintptr(c) - h.base) >> GRANULE_SHIFT
		if h.verifying.kind == .Internal && uintptr(c) == uintptr(h.verifying) + uintptr(h.verifying_size) { return }
		if g >= uintptr(h.n_blocks) * BLOCK_GRANULES { verify_failed("reference outside the heap", h.verifying, c) }
		if h.marks[g >> 6] >> (g & 63) & 1 == 0 { verify_failed("reference to a young cell without a barrier", h.verifying, c) }
	}

	@(private = "file")
	verify_failed :: proc "contextless" (what: string, owner: ^Cell, to: rawptr) {
		runtime.print_strings("heap check: ", what, "\n  owner kind ")
		runtime.print_int(int(owner.kind))
		runtime.print_string(" address ")
		runtime.print_uintptr(uintptr(owner))
		if to != nil {
			runtime.print_string("\n  target ")
			runtime.print_uintptr(uintptr(to))
			runtime.print_string(" header ")
			runtime.print_u64((^u64)(to)^)
		}
		runtime.print_string("\n  owner words")
		for i in 0 ..< 10 {
			runtime.print_string(" ")
			runtime.print_uintptr(([^]uintptr)(owner)[i])
		}
		runtime.print_string("\n")
		intrinsics.trap()
	}
}

@(private = "file")
visit_cell :: #force_inline proc "contextless" (vm: ^VM, c: ^Cell) { mark_cell(&vm.heap, c) }
@(private = "file")
visit_live :: proc "contextless" (vm: ^VM, c: ^Cell) -> bool { return gc_is_marked(vm, c) }

@(private = "file")
run_finalizers :: proc "contextless" (vm: ^VM, from: int) {
	h := &vm.heap
	keep := from
	for i in from ..< h.finals.n {
		e := h.finals.p[i]
		if gc_is_marked(vm, e.cell) {
			h.finals.p[keep] = e
			keep += 1
		} else { e.fn(vm, e.cell) }
	}
	h.finals.n = keep
	h.finals_old = keep
}

@(private = "file")
rebuild_blocks :: proc "contextless" (h: ^Heap) -> (small, large: int) {
	tails: [N_CLASSES]u32
	h.avail = {}
	h.spans.n = 0
	h.live_large = 0
	live := 0
	i := u32(1)
	for i < h.n_blocks {
		info := &h.blocks[i]
		words := h.marks[int(i) * BLOCK_MARK_WORDS:]
		old := h.last_marks[int(i) * BLOCK_MARK_WORDS:]
		n := u32(1)
		#partial switch info.state {
		case .Free: n = info.link
		case .Small:
			count := 0
			for w in 0 ..< BLOCK_MARK_WORDS { count += int(intrinsics.count_ones(words[w])) }
			if h.full {
				added := 0
				for w in 0 ..< BLOCK_MARK_WORDS { added += int(intrinsics.count_ones(words[w] &~ old[w])) }
				small += added * int(info.units) << GRANULE_SHIFT
			}
			info.clean = false
			if count == 0 {
				info.state = .Free
			} else {
				live += count * int(info.units) << GRANULE_SHIFT
				if cells := BLOCK_GRANULES / int(info.units); count < cells - cells / 8 {
					info.sweep = 0
					info.next = 0
					if tails[info.class] == 0 { h.avail[info.class] = i } else { h.blocks[tails[info.class]].next = i }
					tails[info.class] = i
				} else { info.sweep = 0 }
				when GC_STRESS > 0 || ASAN { poison(h, i) }
			}
		case .Large:
			n = info.link
			if words[0] & 1 != 0 {
				live += int(info.bytes)
				h.live_large += int(info.bytes)
				if old[0] & 1 == 0 { large += int(info.bytes) }
			} else {
				for j in i ..< i + n { h.blocks[j].state = .Free }
			}
		}
		if info.state == .Free {
			asan_poison(h.base + uintptr(i) << BLOCK_SHIFT, int(n) << BLOCK_SHIFT)
			last := h.spans.n - 1
			if last >= 0 && h.spans.p[last].start + h.spans.p[last].n == i { h.spans.p[last].n += n } else { vec_push(&h.spans, Span{i, n}) }
		}
		i += n
	}
	for s in h.spans.p[:h.spans.n] { h.blocks[s.start].link = s.n }
	h.live = live
	return
}

@(private = "file")
poison :: proc "contextless" (h: ^Heap, idx: u32) {
	units := int(h.blocks[idx].units)
	words := h.marks[int(idx) * BLOCK_MARK_WORDS:]
	block := h.base + uintptr(idx) << BLOCK_SHIFT
	for g := 0; g + units <= BLOCK_GRANULES; g += units {
		if words[g >> 6] >> uint(g & 63) & 1 == 0 {
			at := block + uintptr(g) << GRANULE_SHIFT
			asan_unpoison(at, units << GRANULE_SHIFT)
			p := ([^]u64)(at)
			for k in 0 ..< units * 2 { p[k] = 0x0000_dead_dead_dea0 }
			asan_poison(at, units << GRANULE_SHIFT)
		}
	}
}

@(private = "file")
free_blocks :: proc "contextless" (h: ^Heap) -> (n: u32) {
	for s in h.spans.p[:h.spans.n] { n += s.n }
	return
}

@(private = "file")
release_memory :: proc "contextless" (h: ^Heap, blocks: int) {
	keep := blocks
	for i in 0 ..< h.spans.n {
		s := h.spans.p[i]
		b := s.start
		for b < s.start + s.n {
			if h.blocks[b].clean { b += 1; continue }
			e := b
			for e < s.start + s.n && !h.blocks[e].clean { e += 1 }
			if keep > 0 {
				k := min(u32(keep), e - b)
				keep -= int(k)
				b += k
			}
			if b < e {
				addr := h.base + uintptr(b) << BLOCK_SHIFT
				if pages_clear(addr, uint(e - b) << BLOCK_SHIFT) { for j in b ..< e { h.blocks[j].clean = true } }
			}
			b = e
		}
	}
}

mark_value :: #force_inline proc "contextless" (h: ^Heap, v: Value) { if is_cell(v) { mark_cell(h, rawptr(uintptr(v))) } }

mark_cell :: #force_inline proc "contextless" (h: ^Heap, c: rawptr) {
	if c == nil { return }
	if mark_only(h, c) { vec_push(&h.mark_stack, (^Cell)(c)) }
}

mark_only :: #force_inline proc "contextless" (h: ^Heap, c: rawptr) -> (fresh: bool) {
	when GC_STRESS > 0 { if h.verifying != nil { verify_reference(h, c); return false } }
	g := (uintptr(c) - h.base) >> GRANULE_SHIFT
	w := &h.marks[g >> 6]
	old := w^
	bit := u64(1) << (g & 63)
	if old & bit != 0 { return false }
	w^ = old | bit
	return true
}

MARK_LANES :: 8

@(no_sanitize_address, no_sanitize_thread)
mark_range :: #force_no_inline proc "contextless" (h: ^Heap, from, to: uintptr) {
	V :: #simd[MARK_LANES]u64
	base, limit := h.base, uintptr(h.n_blocks) << BLOCK_SHIFT
	p := from &~ 7
	for p + 8 <= to {
		if p + size_of(V) <= to {
			inside := intrinsics.simd_lanes_lt(intrinsics.unaligned_load((^V)(p)) - V(u64(base)), V(u64(limit)))
			if intrinsics.simd_reduce_or(inside) == 0 { p += size_of(V); continue }
		}
		for end := min(p + size_of(V), to &~ 7); p < end; p += 8 {
			off := (^uintptr)(p)^ - base
			if off >= limit { continue }
			when GC_STRESS == 0 { if off & 15 == 0 && h.marks[off >> 10] >> (off >> 4 & 63) & 1 != 0 { continue } }
			mark_conservative(h, off)
		}
	}
}

mark_values :: #force_inline proc "contextless" (h: ^Heap, vals: [^]Value, n: int) {
	V :: #simd[MARK_LANES]u64
	i := 0
	for ; i + MARK_LANES <= n; i += MARK_LANES {
		v := intrinsics.unaligned_load((^V)(&vals[i]))
		cells := intrinsics.simd_lanes_eq(v & V(NOT_CELL_MASK), V(0)) & intrinsics.simd_lanes_ne(v, V(0))
		if intrinsics.simd_reduce_or(cells) == 0 { continue }
		for x in vals[i:i + MARK_LANES] { mark_value(h, x) }
	}
	for ; i < n; i += 1 { mark_value(h, vals[i]) }
}

@(private = "file")
mark_guard_shapes :: proc "contextless" (h: ^Heap, guard: ^$T) { mark_shape_ids(h, uintptr(guard), uintptr(guard) + size_of(T)) }

@(private = "file", no_sanitize_address)
mark_shape_ids :: #force_no_inline proc "contextless" (h: ^Heap, from, to: uintptr) {
	for p := from &~ 3; p + 4 <= to; p += 4 {
		id := (^u32)(p)^
		idx := id / BLOCK_GRANULES
		if idx < h.n_blocks && h.blocks[idx].state == .Small && h.blocks[idx].class == CLASS_SHAPE { mark_conservative(h, uintptr(id) << GRANULE_SHIFT) }
	}
}

@(private = "file", no_sanitize_address)
mark_conservative :: proc "contextless" (h: ^Heap, off: uintptr) {
	when GC_STRESS > 0 { if h.verifying != nil && (h.verifying.kind == .Generator || h.verifying.kind == .Async_Generator) { return } }
	idx := u32(off >> BLOCK_SHIFT)
	info := &h.blocks[idx]
	switch info.state {
	case .Free: return
	case .Large_Tail:
		idx = info.link
		if off - uintptr(idx) << BLOCK_SHIFT >= uintptr(h.blocks[idx].bytes) { return }
		mark_cell(h, rawptr(h.base + uintptr(idx) << BLOCK_SHIFT))
	case .Large: mark_cell(h, rawptr(h.base + uintptr(idx) << BLOCK_SHIFT))
	case .Small:
		units := u32(info.units)
		g := u32(off & (BLOCK_SIZE - 1)) >> GRANULE_SHIFT
		g -= g % units
		if g + units > BLOCK_GRANULES { return }
		c := (^Cell)(h.base + uintptr(idx) << BLOCK_SHIFT + uintptr(g) << GRANULE_SHIFT)
		live := c.kind != .Free
		if g >= u32(info.sweep) {
			at := idx * BLOCK_GRANULES + g
			live = h.full && h.last_marks[at >> 6] >> (at & 63) & 1 != 0
		}
		if live { mark_cell(h, c) }
	}
}

@(private = "file")
drain :: proc "contextless" (vm: ^VM) {
	h := &vm.heap
	ring: [MARK_RING]^Cell
	i := 0
	idle := 0
	for idle < MARK_RING || h.mark_stack.n > 0 {
		c: ^Cell
		if h.mark_stack.n > 0 {
			h.mark_stack.n -= 1
			c = h.mark_stack.p[h.mark_stack.n]
			intrinsics.prefetch_read_data(c, 3)
			intrinsics.prefetch_read_data(rawptr(uintptr(c) + 48), 3)
			idle = 0
		} else { idle += 1 }
		old := ring[i]
		ring[i] = c
		i = (i + 1) & (MARK_RING - 1)
		if old != nil { trace_common(vm, old) }
	}
}

@(private = "file")
trace_common :: #force_inline proc "contextless" (vm: ^VM, c: ^Cell) {
	h := &vm.heap
	#partial switch c.kind {
	case .Object:
		c.gc |= GC_BLACK
		o := (^Object)(c)
		object_trace(vm, o)
		slots := obj_inline(o)
		for i in 0 ..< int(o.aux) { mark_value(h, slots[i]) }
	case .Array:
		c.gc |= GC_BLACK
		object_trace(vm, (^Object)(c))
	case: trace(vm, c)
	}
}

@(private = "file")
trace :: proc "contextless" (vm: ^VM, c: ^Cell) {
	h := &vm.heap
	c.gc |= GC_BLACK
	switch c.kind {
	case .Free, .BigInt, .Bytes:
	case .Shape: shape_trace(vm, (^Shape)(c))
	case .Prop_Table: table_trace(h, (^Prop_Table)(c))
	case .Box: mark_value(h, (^Box)(c).value)
	case .Code: code_trace(vm, (^Code)(c))
	case .Retired_Table: retired_table_trace(h, (^Hash_Table)(c))
	case .Internal:
		if h.full { mark_shape_ids(h, uintptr(c), uintptr(c) + 4) }
		mark_range(h, uintptr(c) + 8, uintptr(c) + uintptr(heap_cell_size(vm, c)))
	case .Aux, .Sparse: mark_range(h, uintptr(c) + 8, uintptr(c) + uintptr(heap_cell_size(vm, c)))
	case .Symbol: mark_value(h, (^Symbol)(c).desc)
	case .String:
		f := transmute(u8)c.flags
		if f & STR_ROPE != 0 {
			r := (^Str_Rope)(uintptr(c) + size_of(String))
			mark_cell(h, r.left)
			mark_cell(h, r.right)
		} else if f & STR_SLICE != 0 {
			mark_cell(h, (^Str_Slice)(uintptr(c) + size_of(String)).parent)
		}
	case .Object:
		o := (^Object)(c)
		object_trace(vm, o)
		slots := obj_inline(o)
		for i in 0 ..< int(o.aux) { mark_value(h, slots[i]) }
	case .Array: object_trace(vm, (^Object)(c))
	case .Function:
		f := (^Function)(c)
		object_trace(vm, f)
		mark_cell(h, f.home)
		if f.code != nil {
			mark_cell(h, f.code)
			up := fn_upvals(f)
			for i in 0 ..< int(f.code.n_upvals) { mark_value(h, up[i]) }
		}
	case .Native_Function:
		f := (^Native_Function)(c)
		object_trace(vm, f)
		mark_cell(h, f.name)
		mark_value(h, f.data[0])
		mark_value(h, f.data[1])
	case .Boolean, .Number, .String_Object, .Symbol_Object, .BigInt_Object, .Raw_JSON:
		object_trace(vm, (^Object)(c))
		mark_value(h, (^Wrapper)(c).value)
	case .Map, .Set, .Weak_Map, .Weak_Set, .Weak_Ref, .Finalization_Registry, .Bound_Function, .Error, .Arguments, .Date, .RegExp, .Array_Buffer, .Shared_Array_Buffer, .Typed_Array,
	     .Data_View, .Promise, .Generator, .Async_Generator, .Proxy, .Global, .Module_Namespace, .Iterator, .Disposable_Stack, .Host:
		object_trace(vm, (^Object)(c))
		hooks := &h.hooks[c.kind]
		weak := h.full && hooks.sweep != nil
		if weak { vec_push(&h.weak, (^Object)(c)) }
		if hooks.trace != nil {
			hooks.trace(vm, (^Object)(c), weak)
		} else {
			mark_range(h, uintptr(c) + size_of(Object), uintptr(c) + uintptr(heap_cell_size(vm, c)))
		}
	}
}

@(private = "file")
code_trace :: proc "contextless" (vm: ^VM, code: ^Code) {
	h := &vm.heap
	mark_range(h, uintptr(code) + 8, uintptr(code) + size_of(Code))
	for i in 0 ..< int(code.n_k) { mark_value(h, code.k[i]) }
	for c in code.inner { mark_cell(h, c) }
	if h.full { vec_push(&h.codes, code) }
}
