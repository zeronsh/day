package day

import "base:intrinsics"
import "base:runtime"
import "base:sanitizer"
import "core:time"

GC_STRESS :: #config(DAY_GC_STRESS, 0)
GC_SLICE :: #config(DAY_GC_SLICE, 0)
GC_VERIFY :: #config(DAY_GC_VERIFY, 1)
GC_LOG :: #config(DAY_GC_LOG, false)
GC_LOG_FD :: 3
ASAN :: .Address in ODIN_SANITIZER_FLAGS
TSAN :: .Thread in ODIN_SANITIZER_FLAGS

asan_poison :: #force_inline proc "contextless" (p: uintptr, size: int) { when ASAN { sanitizer.address_poison_rawptr(rawptr(p), size) } }
asan_unpoison :: #force_inline proc "contextless" (p: uintptr, size: int) { when ASAN { sanitizer.address_unpoison_rawptr(rawptr(p), size) } }

GRANULE_SHIFT :: 4
BLOCK_SHIFT :: 15
BLOCK_SIZE :: 1 << BLOCK_SHIFT
BLOCK_GRANULES :: BLOCK_SIZE >> GRANULE_SHIFT
BLOCK_MARK_WORDS :: BLOCK_GRANULES / 64
RESERVE_BYTES :: 31 << 30
MAX_BLOCKS :: RESERVE_BYTES >> BLOCK_SHIFT
FIRST_BLOCKS :: #config(DAY_FIRST_BLOCKS, (2 << 20 when ODIN_OS == .Windows else 128 << 20) >> BLOCK_SHIFT)
GROW_BLOCKS :: #config(DAY_GROW_BLOCKS, FIRST_BLOCKS / 2)
SPARE_BLOCKS :: #config(DAY_SPARE_BLOCKS, 32 when ODIN_OS == .Windows else 128)
AHEAD_BLOCKS :: 2048 when ODIN_OS == .Windows else MAX_BLOCKS
SPARE_BLOCKS_LOW :: SPARE_BLOCKS / 2
MARKS_KEPT :: 1024
HEAP_SLOT :: uintptr(32 << 30)
HEAP_SLOTS :: 1024
HEAP_SPACE :: uintptr(0x2000_0000_0000)
MARKS_AT :: uintptr(RESERVE_BYTES)
LAST_MARKS_AT :: MARKS_AT + 1 << 28
BLOCKS_AT :: LAST_MARKS_AT + 1 << 28
TABLES_NEAR :: 16
TABLES_MIDDLE :: 64
#assert(RESERVE_BYTES >> 7 <= 1 << 28 && BLOCKS_AT + MAX_BLOCKS * size_of(Heap_Block) <= HEAP_SLOT)
SMALL_DIRECT_MAX :: 128
SMALL_MAX :: 16384
CHUNK_GRANULES :: 1024
FRESH_SHIFT :: 4

@(private = "file", rodata)
class_units := [?]u16{0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 14, 16, 20, 24, 28, 32, 40, 48, 64, 80, 96, 128, 170, 256, 512, 682, 1024, 4, 1, 2, 3, 4, 5, 6, 7, 8}
N_CLASSES :: 37
CLASS_SHAPE :: 28
CLASS_LEAF :: 29

@(private = "file", rodata)
class_lenders := [N_CLASSES]u8{0, 2, 0, 4, 0, 12, 12, 12, 12, 12, 12, 12, 19, 16, 16, 16, 19, 19, 19, 0, 24, 24, 24, 24, 0, 0, 0, 0, 4, 1, 2, 3, 4, 5, 6, 7, 8}
@(private = "file", rodata)
class_loans := [N_CLASSES]u8{0, 255, 0, 192, 0, 32, 32, 32, 32, 32, 32, 32, 8, 8, 8, 8, 8, 8, 8, 0, 2, 2, 2, 2, 0, 0, 0, 0, 192, LEAF_LOANS, LEAF_LOANS, LEAF_LOANS, LEAF_LOANS, LEAF_LOANS, LEAF_LOANS, LEAF_LOANS, LEAF_LOANS}
LEAF_LOANS :: 200
SHAPES_LENT :: 1
ZEROED_PAST :: 2
LEND_UNTIL :: 16

class_for :: #force_inline proc "contextless" (vm: ^VM, size: int) -> int { return int(vm_region(vm).classes[(size + 15) >> GRANULE_SHIFT]) }

Heap_Block_State :: enum u8 { Free, Small, Large, Large_Tail }
Heap_Block :: struct {
	state: Heap_Block_State,
	class: u8,
	clean: bool,
	fresh: u8,
	units: u16,
	sweep: u16,
	next:  u32,
	link:  u32,
	bytes: u64,
	dirty: u64,
}

Heap_Tables :: struct { marks, last_marks: [^]u64, blocks: [^]Heap_Block }
Near_Tables :: struct {
	blocks:     [TABLES_NEAR]Heap_Block,
	marks:      [TABLES_NEAR * BLOCK_MARK_WORDS]u64,
	last_marks: [TABLES_NEAR * BLOCK_MARK_WORDS]u64,
}

Span :: struct { start, n: u32 }
Free_Run :: struct { cur, end: uintptr }
#assert(size_of(Free_Run) == 1 << GRANULE_SHIFT)
Finalizer :: #type proc "contextless" (vm: ^VM, c: ^Cell)
Final_Entry :: struct { cell: ^Cell, fn: Finalizer }
Gc_Hooks :: struct {
	trace:      proc "contextless" (vm: ^VM, o: ^Object, weak: bool),
	sweep:      proc "contextless" (vm: ^VM, o: ^Object),
}
Gc_Phase :: enum u8 { Idle, Mark, Purge, Sweep }
Purge_Step :: enum u8 { Weak, Shapes, Atoms, Finals }
Gc_Job :: struct { fn: Native_Fn, arg: ^Object }

Heap :: struct {
	base:       uintptr,
	bump:       [N_CLASSES]Free_Run,
	edge:       [N_CLASSES]bool,
	lent:       [N_CLASSES]u8,
	using tables: Heap_Tables,
	taken:      [^]u64,
	far:        Heap_Tables,
	middle:     rawptr,
	tabled:     u32,
	n_blocks:   u32,
	max_blocks: u32,
	mapped:     u32,
	avail:      [N_CLASSES]u32,
	spans:      Vec(Span),
	remembered: Vec(^Cell),
	carded:     Vec(^Cell),
	carded_at:  int,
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
	turned:     bool,
	unturned:   int,
	rested:     int,
	trimmed:    bool,
	passing, passing_counted: int,
	live_large: int,
	survival:   int,
	mark_work:  int,
	disabled:   int,
	limit:      int,
	limit_at:   int,
	exhausted:  bool,
	refused:    bool,
	starved:    bool,
	scrub:      bool,
	scrub_from: [^]Value,
	overflowed: bool,
	forgetful:  bool,
	codes_lost: bool,
	kept_lost:  bool,
	str_max:    int,
	big_bits:   int,
	verify_in:  int,
	verifying:  ^Cell,
	verifying_size: int,
	full:       bool,
	collecting: bool,
	phase:      Gc_Phase,
	precise:    bool,
	prior:      int,
	scanned:    bool,
	tries:      int,
	work:       int,
	done:       int,
	density:    int,
	lead:       int,
	deadline:   i64,
	budget:     i64,
	begun:      int,
	paced:      int,
	brief:      bool,
	settled:    int,
	purge:      Purge_Step,
	purge_at:   int,
	purge_end:  int,
	purge_keep, purge_old: int,
	atoms_young: int,
	finals_end: int,
	sweep_at:   u32,
	sweep_end:  u32,
	sweep_free: u32,
	swept:      Gc_Swept,
	survived:   int,
	tails:      [N_CLASSES]u32,
	stress:     int,
	stack_base: uintptr,
	unaligned:  uintptr,
	spare:      u32,
	pledged:    int,
	stats:      Gc_Stats,
	refills:    int,
	young_bytes: int,
	least:      int,
	fleeting:   Fleeting,
}
Gc_Swept :: struct { live, large, leaves, small_new, large_new: int }
Gc_Stats :: struct { minor, major: int, total_ns, max_ns: i64 }

NURSERY_MIN :: 7 << 16
NURSERY_CALM :: 1 << 17
NURSERY_MAX :: 64 << 20
NURSERY_REFILLS :: 160
MAJOR_MIN :: 14 << 16
MAJOR_CALM :: 1 << 17
BUSY_BYTES :: 1 << 19
MARK_WORK_HIGH :: 50
SLICE_WORK :: 24000 when GC_STRESS > 0 else 8000
SLICE_BYTES :: (256 when GC_STRESS > 0 else 32) << 10
SLICE_NS :: 1_000_000
SLICE_CHECK :: 2048
ONE_STEP_WORK :: 24000
ONE_STEP_BYTES :: 256 << 10
SLICE_BLOCKS :: 256
PURGE_CHECK :: 64 when GC_SLICE > 0 else 2048
SWEEP_STEP :: 64
MARK_CHUNK :: 8 when GC_SLICE > 0 else 2048
MARK_LONG :: 8 when GC_SLICE > 0 else 256
CARD_SHIFT :: 9
CARD_BYTES :: 1 << CARD_SHIFT
CARDED_UNITS :: 4 * CARD_BYTES >> GRANULE_SHIFT
#assert(BLOCK_SIZE / CARD_BYTES == 64)
FINAL_TRIES :: 8
LATE_MIN :: 4 << 20
TOUCH_FROM :: 32
MARK_RING :: 32

Vec :: struct($T: typeid) { p: [^]T, n, cap: int }

vec_push :: #force_inline proc "contextless" (v: ^Vec($T), x: T) -> bool {
	if v.n == v.cap && !vec_grow(v) { return false }
	v.p[v.n] = x
	v.n += 1
	return true
}
vec_free :: proc "contextless" (v: ^Vec($T)) {
	runtime.heap_free(v.p)
	v^ = {}
}
vec_grow :: #force_no_inline proc "contextless" (v: ^Vec($T)) -> bool {
	cap := max(64, v.cap * 2)
	p := ([^]T)(runtime.heap_resize(v.p, cap * size_of(T)))
	if p == nil { return false }
	v.p, v.cap = p, cap
	return true
}

mark_push :: #force_inline proc "contextless" (h: ^Heap, c: ^Cell) {
	if h.mark_stack.n == h.mark_stack.cap {
		mark_push_slow(h, c)
		return
	}
	h.mark_stack.p[h.mark_stack.n] = c
	h.mark_stack.n += 1
}

@(private = "file")
mark_push_slow :: #force_no_inline proc "contextless" (h: ^Heap, c: ^Cell) {
	if !marks_grow(h) {
		mark_later(h, c)
		return
	}
	h.mark_stack.p[h.mark_stack.n] = c
	h.mark_stack.n += 1
}

@(private = "file")
mark_later :: proc "contextless" (h: ^Heap, c: ^Cell) {
	c.gc |= GC_PENDING
	h.overflowed = true
}

@(private = "file")
marks_grow :: #force_no_inline proc "contextless" (h: ^Heap) -> bool {
	s := &h.mark_stack
	if s.cap != MARKS_KEPT { return vec_grow(s) }
	p := ([^]^Cell)(runtime.heap_alloc(MARKS_KEPT * 2 * size_of(^Cell), false))
	if p == nil { return false }
	intrinsics.mem_copy_non_overlapping(p, s.p, s.n * size_of(^Cell))
	s.p, s.cap = p, MARKS_KEPT * 2
	return true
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
	regions := [?]Region{{h.base, BLOCK_SIZE}, {uintptr(h.far.marks), BLOCK_MARK_WORDS * 8}, {uintptr(h.far.last_marks), BLOCK_MARK_WORDS * 8}, {uintptr(h.far.blocks), size_of(Heap_Block)}}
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
	if need > h.max_blocks || need < h.n_blocks { return false }
	if need <= h.mapped { return true }
	least := min((need + GROW_BLOCKS - 1) &~ (GROW_BLOCKS - 1), h.max_blocks)
	ahead := h.mapped + min(h.mapped, AHEAD_BLOCKS)
	return GROW_BLOCKS * 2 == FIRST_BLOCKS && heap_extend(h, clamp(least, ahead, h.max_blocks)) || heap_extend(h, least)
}

@(private = "file")
heap_room :: proc "contextless" (h: ^Heap, n: u32) -> bool {
	if h.n_blocks + n + h.spare < h.mapped { return true }
	return span_holds(h, n) || heap_grow(h, h.n_blocks + n + h.spare + 1)
}

@(private = "file")
heap_relieved :: proc "contextless" (h: ^Heap) -> bool {
	if h.n_blocks + h.spare + SPARE_BLOCKS < h.mapped { return true }
	if h.spare > SPARE_BLOCKS ? span_holds(h, h.spare) : free_blocks(h) >= SPARE_BLOCKS { return true }
	return heap_grow(h, h.n_blocks + h.spare + SPARE_BLOCKS)
}

@(private = "file")
span_holds :: proc "contextless" (h: ^Heap, n: u32) -> bool {
	for s in h.spans.p[:h.spans.n] { if s.n >= n { return true } }
	return false
}

@(private = "file")
pledge_holds :: proc "contextless" (h: ^Heap, n: u32) -> bool { return span_holds(h, n) || heap_grow(h, h.n_blocks + n + 1) }

heap_pledge :: proc "contextless" (vm: ^VM, bytes: int) -> bool {
	h := &vm.heap
	need := pledge_blocks(bytes)
	if need <= h.spare && h.n_blocks + need < h.mapped { return true }
	if !pledge_holds(h, need) {
		if h.refused || h.disabled != 0 { return false }
		gc_collect(vm, true)
		if !pledge_holds(h, need) {
			memory_refuse(vm)
			return false
		}
	}
	h.spare = max(h.spare, need)
	return true
}

@(private = "file")
pledge_blocks :: #force_inline proc "contextless" (bytes: int) -> u32 { return SPARE_BLOCKS + u32(min((bytes + BLOCK_SIZE - 1) >> BLOCK_SHIFT, MAX_BLOCKS)) + 1 }

heap_starve :: #force_no_inline proc "contextless" (vm: ^VM) {
	if vm.heap.disabled != 0 { return }
	heap_exhaust(vm)
	vm.heap.starved = true
}

@(private = "file")
heap_squeeze :: #force_no_inline proc "contextless" (vm: ^VM) -> bool {
	h := &vm.heap
	if h.disabled != 0 || h.collecting { return false }
	fresh := h.young > 0 || !h.precise
	if fresh { gc_collect(vm, true) }
	if !heap_relieved(h) { heap_starve(vm) }
	return fresh
}

@(private = "file")
heap_layout :: proc "contextless" (h: ^Heap, at: uintptr) {
	h.max_blocks = MAX_BLOCKS
	h.base, h.far = at, {([^]u64)(at + MARKS_AT), ([^]u64)(at + LAST_MARKS_AT), ([^]Heap_Block)(at + BLOCKS_AT)}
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
	h.unaligned = raw
	h.far.marks = ([^]u64)(pages_map(size >> 7))
	h.far.last_marks = ([^]u64)(pages_map(size >> 7))
	h.far.blocks = ([^]Heap_Block)(pages_map(uint(claimed(0, size_of(Heap_Block), h.max_blocks))))
	if h.far.marks != nil && h.far.last_marks != nil && h.far.blocks != nil { return true }
	heap_unmap(h)
	return false
}

@(private = "file")
heap_unmap :: proc "contextless" (h: ^Heap) {
	size := uint(h.mapped) << BLOCK_SHIFT
	if h.unaligned != 0 { pages_unmap(h.unaligned, size + BLOCK_SIZE) } else { pages_unmap(h.base, size) }
	if h.far.marks != nil { pages_unmap(uintptr(h.far.marks), size >> 7) }
	if h.far.last_marks != nil { pages_unmap(uintptr(h.far.last_marks), size >> 7) }
	if h.far.blocks != nil { pages_unmap(uintptr(h.far.blocks), uint(claimed(0, size_of(Heap_Block), h.mapped))) }
}

}

@(private = "file")
tables_fit :: #force_inline proc "contextless" (h: ^Heap, to: u32) { if intrinsics.expect(to > h.tabled, false) { tables_move(h, to) } }

@(private = "file")
tables_move :: #force_no_inline proc "contextless" (h: ^Heap, to: u32) {
	next := h.far
	h.tabled = max(u32)
	if to <= TABLES_MIDDLE {
		words := TABLES_MIDDLE * BLOCK_MARK_WORDS
		if p := runtime.heap_alloc(TABLES_MIDDLE * size_of(Heap_Block) + words * 16); p != nil {
			h.middle, h.tabled = p, TABLES_MIDDLE
			next.blocks = ([^]Heap_Block)(p)
			next.marks = ([^]u64)(next.blocks[TABLES_MIDDLE:])
			next.last_marks = next.marks[words:]
		}
	}
	n := int(h.n_blocks)
	intrinsics.mem_copy_non_overlapping(next.marks, h.marks, n * BLOCK_MARK_WORDS * 8)
	intrinsics.mem_copy_non_overlapping(next.last_marks, h.last_marks, n * BLOCK_MARK_WORDS * 8)
	intrinsics.mem_copy_non_overlapping(next.blocks, h.blocks, n * size_of(Heap_Block))
	h.taken = h.taken == h.marks ? next.marks : next.last_marks
	h.tables = next
	if h.tabled == max(u32) {
		runtime.heap_free(h.middle)
		h.middle = nil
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
	near := &vm_region(vm).near
	h.tables = {raw_data(near.marks[:]), raw_data(near.last_marks[:]), raw_data(near.blocks[:])}
	h.tabled = TABLES_NEAR
	h.taken = h.marks
	h.n_blocks = 1
	h.disabled = 1
	h.density = 16
	h.spare = SPARE_BLOCKS
	h.mark_stack = {p = raw_data(vm_region(vm).marks[:]), cap = MARKS_KEPT}
	h.young_limit = NURSERY_CALM
	h.major_at = MAJOR_CALM
	_, h.stack_base = native_stack_bounds()
	if h.stack_base == 0 { return false }
	heap_set_limit(vm, HEAP_LIMIT_DEFAULT)
	return true
}

heap_destroy :: proc(vm: ^VM) {
	h := &vm.heap
	for i in 0 ..< h.finals.n {
		if h.phase == .Purge && h.purge == .Finals && i >= h.purge_keep && i < h.purge_at { continue }
		h.finals.p[i].fn(vm, h.finals.p[i].cell)
	}
	heap_unmap(h)
	runtime.heap_free(h.middle)
	runtime.heap_free(h.spans.p)
	runtime.heap_free(h.remembered.p)
	runtime.heap_free(h.carded.p)
	if h.mark_stack.cap != MARKS_KEPT { runtime.heap_free(h.mark_stack.p) }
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
	if w^ & bit != 0 && !(c.gc & GC_FLEETING != 0 && fleeting_tenure(&vm.heap, c)) { return }
	w^ |= bit
	c.gc = 0
	if !vec_push(&vm.heap.remembered, c) { vm.heap.forgetful = true }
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
	if h.young + pending < h.young_limit && !forced || h.disabled != 0 || h.collecting { return }
	if young_used(h) + pending < h.young_limit && !forced { return }
	total := h.live + h.external
	if h.phase != .Idle {
		if total + h.young + pending < h.limit_at {
			gc_enter(vm, .Slice, pending)
			if h.phase != .Idle { h.young_limit = min(h.young + slice_gap(h), max(h.limit_at - total, HEAP_STEP)) }
			return
		}
		gc_enter(vm, .Full)
		limit_check(vm, pending)
		return
	}
	growth := h.young + pending
	if h.mark_work < MARK_WORK_HIGH { growth = growth / 100 * h.survival }
	urgent := total + h.young + pending >= h.limit_at
	full := total - h.fleeting.large + growth + finals_weight(h) >= h.major_at - h.lead || urgent || vm.proto_epoch >= EPOCH_RENEW || forced && (h.stats.minor + h.stats.major) % 4 == 3
	if urgent || pending >= ONE_STEP_BYTES && h.live >> 10 * h.density < ONE_STEP_WORK {
		gc_enter(vm, full ? .Full : .Minor)
	} else {
		cycle_begin(vm, full)
		gc_enter(vm, .Slice, pending)
		if h.phase != .Idle { h.young_limit = min(h.young + slice_gap(h), max(h.limit_at - total, HEAP_STEP)) }
	}
	if full && h.phase == .Idle { limit_check(vm, pending) }
}

gc_idle :: proc "contextless" (vm: ^VM, ns: i64) -> (more: bool) {
	h := &vm.heap
	if h.disabled != 0 || h.collecting { return false }
	compile_rest(vm)
	end := time.tick_now()._nsec + ns
	for {
		full := h.live + h.external + h.young - h.settled > h.settled >> 2 + major_min(h)
		if h.phase == .Idle && !full && h.young < NURSERY_CALM / 2 { return ns > 0 && idle_rest(vm, end) }
		if time.tick_now()._nsec >= end { return true }
		if h.phase == .Idle { cycle_begin(vm, full) }
		gc_enter(vm, .Slice, 0, end)
	}
}

when QUICKJS {
	gc_press :: proc "contextless" (vm: ^VM, first: bool) -> (done: bool) {
		h := &vm.heap
		if h.disabled != 0 || h.collecting { return false }
		if first && h.phase != .Idle && !h.full { gc_enter(vm, .Minor) }
		if h.phase == .Idle {
			if !first { return true }
			cycle_begin(vm, true)
		}
		gc_enter(vm, .Slice)
		return h.phase == .Idle
	}
}

@(private = "file")
idle_rest :: proc "contextless" (vm: ^VM, end: i64) -> (more: bool) {
	h := &vm.heap
	used := h.live + h.external + young_used(h)
	if used != h.rested {
		h.rested, h.trimmed = used, false
		return false
	}
	if h.trimmed { return false }
	if !h.full || h.young > 0 {
		cycle_begin(vm, true)
		for h.phase != .Idle {
			gc_enter(vm, .Slice, 0, end)
			if h.phase != .Idle && time.tick_now()._nsec >= end { return true }
		}
	}
	heap_trim(vm)
	return false
}

heap_trim :: proc "contextless" (vm: ^VM) {
	h := &vm.heap
	if h.phase != .Idle || h.collecting || h.disabled != 0 || h.young != 0 || h.bump != {} { return }
	compile_rest(vm)
	release_memory(h, 0)
	page := page_size()
	granules := int(page >> GRANULE_SHIFT)
	for i in 1 ..< h.n_blocks {
		info := &h.blocks[i]
		if info.state != .Small || page > BLOCK_SIZE / 2 { continue }
		words, units := h.marks[int(i) * BLOCK_MARK_WORDS:], int(info.units)
		kept: u32
		for w in 0 ..< BLOCK_MARK_WORDS {
			for bits := words[w]; bits != 0; bits &= bits - 1 {
				g := w << 6 + int(intrinsics.count_trailing_zeros(bits))
				kept |= 2 << uint((g + units - 1) / granules) - 1 << uint(g / granules)
			}
		}
		used := info.link & ZEROED_PAST != 0 ? BLOCK_GRANULES / granules : (int(info.fresh) << FRESH_SHIFT + granules - 1) / granules
		info.link &~= ZEROED_PAST
		block := h.base + uintptr(i) << BLOCK_SHIFT
		for p := 0; p < used; {
			q := p + 1
			if kept >> uint(p) & 1 == 0 {
				for q < used && kept >> uint(q) & 1 == 0 { q += 1 }
				if pages_clear(block + uintptr(p) * page, uint(q - p) * uint(page)) && q == used { info.fresh = min(info.fresh, u8(p * granules >> FRESH_SHIFT)) }
			}
			p = q
		}
	}
	if h.mark_stack.cap != MARKS_KEPT {
		runtime.heap_free(h.mark_stack.p)
		h.mark_stack = {p = raw_data(vm_region(vm).marks[:]), cap = MARKS_KEPT}
	}
	caches_trim(vm)
	atoms_trim(vm)
	h.rested, h.trimmed = h.live + h.external, true
}

@(private = "file") heap_busy :: #force_inline proc "contextless" (h: ^Heap) -> bool { return h.unturned >= BUSY_BYTES }

@(private = "file") nursery_min :: #force_inline proc "contextless" (h: ^Heap) -> int { return heap_busy(h) ? NURSERY_MIN : NURSERY_CALM }
@(private = "file") major_min :: #force_inline proc "contextless" (h: ^Heap) -> int { return heap_busy(h) ? MAJOR_MIN : MAJOR_CALM }

@(private = "file")
gc_pace :: proc "contextless" (h: ^Heap) {
	was := heap_busy(h)
	h.unturned = h.turned ? 0 : min(h.unturned + h.young, BUSY_BYTES)
	h.turned = false
	if !was && heap_busy(h) { h.major_at += MAJOR_MIN - MAJOR_CALM }
}

@(private = "file")
slice_gap :: #force_inline proc "contextless" (h: ^Heap) -> int { return h.tries > (h.full ? 0 : 1) ? max(SLICE_BYTES >> uint(min(h.tries + 1, 5)), 8 << 10) : SLICE_BYTES }

@(private = "file")
limit_check :: proc "contextless" (vm: ^VM, pending: int) {
	h := &vm.heap
	total := h.live + h.external + pending
	if total < h.limit - h.limit >> 5 {
		h.limit_at = h.limit
	} else if total >= h.limit_at - h.limit_at >> 5 {
		if !h.precise {
			gc_enter(vm, .Full)
			total = h.live + h.external + pending
		}
		if total >= h.limit_at - h.limit_at >> 5 { heap_exhaust(vm) }
	}
}

@(private = "file")
gc_lead :: proc "contextless" (h: ^Heap, bytes: int) -> int {
	work := bytes >> 10 * h.density
	return work < ONE_STEP_WORK ? 0 : min(work / SLICE_WORK * SLICE_BYTES, h.major_at >> 3)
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
	if h.young > 0 || !h.precise { gc_collect(vm, true) }
	if h.live + h.external >= h.limit - h.limit >> 5 || h.starved && !heap_relieved(h) { return true }
	h.limit_at = h.limit
	h.starved = false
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
	if !vm.heap.refused && heap_admits(vm, bytes) { return true }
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
SPAN_SLACK :: 8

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

alloc_leaf :: #force_inline proc "contextless" (vm: ^VM, size: int, kind: Kind, filled := true) -> ^Cell {
	if size > SMALL_DIRECT_MAX { return alloc_data(vm, size, kind, filled) }
	units := (size + 15) >> GRANULE_SHIFT
	class := CLASS_LEAF - 1 + units
	c, ok := run_alloc(vm, class, units << GRANULE_SHIFT)
	if intrinsics.expect(!ok, false) { c = alloc_refill(vm, class) }
	(^u64)(c)^ = u64(kind) << 32
	return c
}

alloc_data :: #force_inline proc "contextless" (vm: ^VM, size: int, kind: Kind, filled := true) -> ^Cell {
	c := size > SMALL_MAX ? alloc_large(vm, size, false, filled) : alloc_uninit(vm, size)
	(^u64)(c)^ = u64(kind) << 32
	return c
}

@(private = "file")
heap_within :: proc "contextless" (vm: ^VM, bytes: int) -> bool {
	h := &vm.heap
	if h.live + h.external + h.young + bytes <= h.limit || h.disabled != 0 { return true }
	if h.refused { return false }
	gc_collect(vm, true)
	if h.live + h.external + bytes <= h.limit { return true }
	h.scrub = true
	return false
}

heap_admits :: proc "contextless" (vm: ^VM, bytes: int) -> bool {
	h := &vm.heap
	if !heap_within(vm, bytes) { return false }
	n := (bytes + BLOCK_SIZE - 1) >> BLOCK_SHIFT + SPAN_SLACK
	if bytes < HEAP_STEP || heap_room(h, u32(min(n, MAX_BLOCKS))) { return true }
	if h.refused || h.disabled != 0 { return false }
	gc_collect(vm, true)
	if heap_room(h, u32(min(n, MAX_BLOCKS))) { return true }
	h.scrub, h.starved = true, true
	return false
}

@(private = "file")
run_clear :: #force_inline proc "contextless" (start: uintptr, bytes: int) {
	if bytes > 256 {
		intrinsics.mem_zero(rawptr(start), bytes)
		return
	}
	for at := start; at < start + uintptr(bytes); at += 16 { intrinsics.volatile_store((^#simd[2]u64)(at), 0) }
}

alloc_refill :: #force_no_inline proc "contextless" (vm: ^VM, class: int) -> ^Cell {
	when GC_STRESS > 0 || ASAN || ODIN_DEBUG { return alloc_refill_slow(vm, class) }
	h := &vm.heap
	idx := h.avail[class]
	info := &h.blocks[idx]
	if idx == 0 || h.young >= h.young_limit || info.fresh != BLOCK_GRANULES >> FRESH_SHIFT { return alloc_refill_slow(vm, class) }
	units := uintptr(info.units)
	words := h.taken[int(idx) * BLOCK_MARK_WORDS:]
	g := uintptr(info.sweep)
	for ; g + units <= BLOCK_GRANULES && words[g >> 6] >> (g & 63) & 1 != 0; g += units { }
	if g + units > BLOCK_GRANULES { return alloc_refill_slow(vm, class) }
	e := g
	bits := words[e >> 6] >> (e & 63)
	for bits == 0 {
		e = e &~ 63 + 64
		if e == BLOCK_GRANULES { break }
		bits = words[e >> 6]
	}
	if e == BLOCK_GRANULES || e + intrinsics.count_trailing_zeros(uintptr(bits)) - g > CHUNK_GRANULES { return alloc_refill_slow(vm, class) }
	e += intrinsics.count_trailing_zeros(uintptr(bits))
	info.sweep = u16(e)
	info.link |= ZEROED_PAST
	start := h.base + (uintptr(idx) * BLOCK_GRANULES + g) << GRANULE_SHIFT
	bytes := int(e - g) << GRANULE_SHIFT
	if class < CLASS_LEAF { run_clear(start, bytes) }
	h.young += bytes
	h.refills += 1
	h.edge[class] = false
	h.bump[class] = {start + units << GRANULE_SHIFT, start + uintptr(bytes)}
	return (^Cell)(start)
}

@(private = "file")
alloc_refill_slow :: #force_no_inline proc "contextless" (vm: ^VM, class: int) -> ^Cell {
	h := &vm.heap
	gc_poll(vm)
	units := class_units[class]
	size := uintptr(units) << GRANULE_SHIFT
	b := &h.bump[class]
	for {
		idx := h.avail[class]
		if idx == 0 && h.phase == .Sweep {
			sweep_blocks(vm, SWEEP_STEP)
			continue
		}
		if idx == 0 {
			if h.lent[class] < class_loans[class] { return cell_lend(vm, class) }
			if !heap_room(h, 1) && heap_squeeze(vm) { continue }
			idx = take_blocks(vm, 1)
			info := &h.blocks[idx]
			if info.clean && idx >= TOUCH_FROM { pages_touch(h.base + uintptr(idx) << BLOCK_SHIFT, BLOCK_SIZE) }
			info.state = .Small
			info.class = u8(class)
			info.units = units
			info.sweep = 0
			info.link = 0
			info.fresh = info.clean ? 0 : u8(BLOCK_GRANULES >> FRESH_SHIFT)
			info.next = 0
			h.avail[class] = idx
		}
		if start, bytes, ok := next_run(h, idx); ok {
			info := &h.blocks[idx]
			when GC_STRESS > 0 {
				info.sweep -= u16((bytes - int(size)) >> GRANULE_SHIFT)
				bytes = int(size)
			}
			block := h.base + uintptr(idx) << BLOCK_SHIFT
			used := min(int(block) + int(info.fresh) << (FRESH_SHIFT + GRANULE_SHIFT) - int(start), bytes)
			if used > 0 && class < CLASS_LEAF {
				asan_unpoison(start, used)
				intrinsics.mem_zero(rawptr(start), used)
				info.link |= ZEROED_PAST
			}
			reaches := start + uintptr(bytes) - block >= uintptr(info.fresh) << (FRESH_SHIFT + GRANULE_SHIFT)
			h.edge[class] = reaches && (used <= 0 || class < CLASS_LEAF)
			if reaches { info.fresh = fresh_to(start + uintptr(bytes) - block) }
			when ODIN_DEBUG && !ASAN { if class >= CLASS_LEAF {
				for at := start; at < start + uintptr(bytes); at += 8 { (^u64)(at)^ = 0xdbdb_db00_dbdb_dbdb | u64(Kind.Code) << 32 }
				h.edge[class] = false
			} else { for at := start; at < start + uintptr(bytes); at += 8 { assert_contextless((^u64)(at)^ == 0, "a run is not clear") } } }
			asan_poison(start, bytes)
			asan_unpoison(start, int(size))
			h.young += bytes
			h.refills += 1
			b.cur = start + size
			b.end = start + uintptr(bytes)
			return (^Cell)(start)
		}
		h.avail[class] = h.blocks[idx].next
	}
}

@(private = "file")
cell_lend :: proc "contextless" (vm: ^VM, class: int) -> ^Cell {
	h := &vm.heap
	h.lent[class] += 1
	from := int(class_lenders[class])
	size, whole := int(class_units[class]) << GRANULE_SHIFT, int(class_units[from]) << GRANULE_SHIFT
	c, ok := run_alloc(vm, from, whole)
	if !ok { c = alloc_refill(vm, from) }
	if class == CLASS_SHAPE { h.blocks[(uintptr(c) - h.base) >> BLOCK_SHIFT].link |= SHAPES_LENT }
	asan_poison(uintptr(c) + uintptr(size), whole - size)
	return c
}

shape_block :: #force_inline proc "contextless" (info: ^Heap_Block) -> bool { return info.state == .Small && (info.class == CLASS_SHAPE || info.units == size_of(Shape) >> GRANULE_SHIFT && info.link & SHAPES_LENT != 0) }

@(private = "file") fresh_to :: #force_inline proc "contextless" (off: uintptr) -> u8 { return u8((off + 1 << (FRESH_SHIFT + GRANULE_SHIFT) - 1) >> (FRESH_SHIFT + GRANULE_SHIFT)) }

@(private = "file")
young_used :: proc "contextless" (h: ^Heap) -> int {
	unused := 0
	for b in h.bump { unused += int(b.end - b.cur) }
	return h.young - unused
}

@(private = "file")
runs_close :: proc "contextless" (h: ^Heap) {
	h.young = young_used(h)
	for b, class in h.bump {
		if b.cur == b.end || !h.edge[class] { continue }
		idx := (b.cur - h.base) >> BLOCK_SHIFT
		h.blocks[idx].fresh = fresh_to(b.cur - h.base - idx << BLOCK_SHIFT)
	}
	h.bump = {}
}

@(private = "file")
next_run :: proc "contextless" (h: ^Heap, idx: u32) -> (start: uintptr, bytes: int, ok: bool) {
	info := &h.blocks[idx]
	units := int(info.units)
	usable := BLOCK_GRANULES / units * units
	words := h.taken[int(idx) * BLOCK_MARK_WORDS:]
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
	return h.base + uintptr(int(idx) * BLOCK_GRANULES + g) << GRANULE_SHIFT, (e - g) << GRANULE_SHIFT, true
}

@(private = "file")
take_blocks :: proc "contextless" (vm: ^VM, n: u32) -> u32 {
	start := take_any_blocks(vm, n)
	if h := &vm.heap; h.spare > SPARE_BLOCKS && h.n_blocks + h.spare >= h.mapped && !pledge_holds(h, h.spare) { heap_starve(vm) }
	return start
}

@(private = "file")
take_any_blocks :: #force_inline proc "contextless" (vm: ^VM, n: u32) -> u32 {
	h := &vm.heap
	if h.phase == .Sweep { sweep_blocks(vm, h.n_blocks) }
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
	if h.n_blocks + n + h.spare >= h.mapped && !heap_grow(h, h.n_blocks + n + h.spare + 1) {
		heap_starve(vm)
		if h.n_blocks + n >= h.mapped { out_of_memory(vm) }
	}
	tables_fit(h, h.n_blocks + n)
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
	head = &h.blocks[start]
	old := int(head.bytes)
	asan_unpoison(uintptr(c) + uintptr(old), size - old)
	intrinsics.mem_zero(rawptr(uintptr(c) + uintptr(old)), min(size, int(head.link) << BLOCK_SHIFT) - old)
	for i in at ..< start + n {
		info := &h.blocks[i]
		if !info.clean { intrinsics.mem_zero(rawptr(h.base + uintptr(i) << BLOCK_SHIFT), min(size - int(i - start) << BLOCK_SHIFT, BLOCK_SIZE)) }
		info.state = .Large_Tail
		info.class = 0
		info.clean = false
		info.link = start
		info.dirty = 0
	}
	head.link = max(n, head.link)
	head.bytes = u64(size)
	h.young += size - old
	return true
}

@(private = "file")
take_blocks_at :: proc "contextless" (h: ^Heap, at, n: u32) -> bool {
	if at == h.n_blocks {
		if at + n + h.spare >= h.mapped && !heap_grow(h, at + n + h.spare + 1) { return false }
		tables_fit(h, at + n)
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
alloc_large :: proc "contextless" (vm: ^VM, size: int, zeroed := true, filled := false) -> ^Cell {
	h := &vm.heap
	if u64(size) > u64(h.max_blocks) << BLOCK_SHIFT { out_of_memory(vm) }
	gc_poll(vm, size)
	n := u32((size + BLOCK_SIZE - 1) >> BLOCK_SHIFT)
	if !heap_room(h, n) { heap_squeeze(vm) }
	if h.young == 0 { h.young_limit = max(h.young_limit, min(size + NURSERY_MIN / 2, h.limit_at - h.live - h.external)) }
	h.young += size
	start := take_blocks(vm, n)
	p := h.base + uintptr(start) << BLOCK_SHIFT
	asan_unpoison(p, size)
	if filled {
		clean := start
		for clean < start + n && !h.blocks[clean].clean { clean += 1 }
		if from := h.base + uintptr(clean) << BLOCK_SHIFT; clean >= TOUCH_FROM && from < p + uintptr(size) { pages_touch(from, uint(p + uintptr(size) - from)) }
	}
	left := size
	for i in start ..< start + n {
		info := &h.blocks[i]
		if !info.clean && zeroed { intrinsics.mem_zero(rawptr(h.base + uintptr(i) << BLOCK_SHIFT), min(left, BLOCK_SIZE)) }
		left -= BLOCK_SIZE
		info.state = .Large_Tail
		info.class = 0
		info.clean = false
		info.link = start
		info.dirty = 0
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
	if head.state != .Large || h.phase >= .Purge || gc_is_marked(vm, c) || h.phase == .Mark && h.full && h.last_marks[int(start) * BLOCK_MARK_WORDS] & 1 != 0 { return }
	n := head.link
	h.young = max(h.young - int(head.bytes), 0)
	for i in start ..< start + n { h.blocks[i].state = .Free }
	asan_poison(uintptr(c), int(n) << BLOCK_SHIFT)
	at := 0
	for at < h.spans.n && h.spans.p[at].start < start { at += 1 }
	if !vec_push(&h.spans, Span{}) { return }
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
	if vm.heap.young >= vm.heap.young_limit && young_used(&vm.heap) >= vm.heap.young_limit { vm.heap.bump = {} }
}

finalizers_ready :: proc "contextless" (vm: ^VM) -> bool {
	f := &vm.heap.finals
	return f.n < f.cap || vec_grow(f)
}

gc_finalizer :: proc "contextless" (vm: ^VM, c: ^Cell, fn: Finalizer) {
	if !vec_push(&vm.heap.finals, Final_Entry{c, fn}) { out_of_memory(vm) }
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
	if !vec_push(&vm.heap.remembered, owner) { vm.heap.forgetful = true }
}

barrier_at :: #force_inline proc "contextless" (vm: ^VM, owner: ^Cell, slot: ^Value, v: Value) {
	if owner.gc & GC_BLACK != 0 && is_cell(v) { gc_remember_at(vm, owner, slot) }
}
gc_remember_at :: #force_no_inline proc "contextless" (vm: ^VM, owner: ^Cell, slot: ^Value) {
	h := &vm.heap
	block := (uintptr(slot) - h.base) >> BLOCK_SHIFT
	stored := is_cell(slot^)
	if owner.kind == .Map || owner.kind == .Weak_Map { stored ||= is_cell((^Map_Entry)(slot).value) }
	if block >= uintptr(h.n_blocks) || !stored && owner.gc & GC_CELLS == 0 {
		gc_remember(vm, owner)
		return
	}
	info := &h.blocks[block]
	card := u64(1) << (uintptr(slot) >> CARD_SHIFT & 63)
	if info.state < .Large && (info.units < CARDED_UNITS || owner.gc & GC_CARDED != 0 && info.dirty & card != 0) {
		gc_remember(vm, owner)
		return
	}
	if !stored { return }
	info.dirty |= card
	if owner.gc & GC_CARDED != 0 { return }
	if vec_push(&h.carded, owner) { owner.gc |= GC_CARDED } else { gc_remember(vm, owner) }
}
barrier_moved :: #force_inline proc "contextless" (vm: ^VM, owner: ^Cell) { if vm.heap.phase == .Mark || owner.gc & GC_CARDED != 0 { barrier_cell(vm, owner) } }

gc_hooks :: proc "contextless" (vm: ^VM, kind: Kind, hooks: Gc_Hooks) { vm.heap.hooks[kind] = hooks }
gc_after :: proc "contextless" (vm: ^VM, fn: Native_Fn, arg: ^Object) -> bool { return vec_push(&vm.heap.after, Gc_Job{fn, arg}) }
gc_keep_alive :: proc "contextless" (vm: ^VM, c: ^Cell) {
	h := &vm.heap
	if vec_push(&h.kept_alive, c) { return }
	h.kept_lost = true
	if h.phase == .Mark { mark_cell(h, c) }
}
gc_clear_kept :: proc "contextless" (vm: ^VM) {
	vm.heap.kept_lost = false
	vm.heap.kept_alive.n = 0
	vm.heap.kept_old = 0
	vm.heap.kept_epoch += 1
}

cell_is_live :: proc "contextless" (vm: ^VM, c: rawptr) -> bool { return gc_is_marked(vm, c) && (^Cell)(c).gc & GC_FLEETING == 0 }
gc_is_marked :: #force_inline proc "contextless" (vm: ^VM, c: rawptr) -> bool { return gc_marked(&vm.heap, c) }
gc_marked :: #force_inline proc "contextless" (h: ^Heap, c: rawptr) -> bool {
	g := (uintptr(c) - h.base) >> GRANULE_SHIFT
	return h.marks[g >> 6] >> (g & 63) & 1 != 0
}

heap_cell_size :: proc "contextless" (vm: ^VM, c: rawptr) -> int {
	info := &vm.heap.blocks[(uintptr(c) - vm.heap.base) >> BLOCK_SHIFT]
	return info.state == .Small ? int(info.units) << GRANULE_SHIFT : int(info.bytes)
}

gc_collect :: proc "contextless" (vm: ^VM, full: bool) { gc_enter(vm, full ? .Full : .Minor) }

Gc_Request :: enum u8 { Minor, Full, Slice }

@(private = "file")
slices_late :: #force_no_inline proc "contextless" (h: ^Heap) -> int { return max(h.tries - FINAL_TRIES, (h.young - h.begun) / max(h.live + h.external, LATE_MIN)) }

@(private = "file")
gc_enter :: #force_no_inline proc "contextless" (vm: ^VM, request: Gc_Request, pending := 0, until := max(i64)) {
	h := &vm.heap
	if h.collecting { return }
	json_cache_remember(vm)
	request := h.forgetful ? .Full : request
	h.collecting = true
	registers: Registers
	registers_save(&registers)
	started := time.tick_now()
	h.deadline = 0
	if request == .Slice {
		late := uint(clamp(slices_late(h), 0, 20))
		grown := clamp(h.young - h.paced, SLICE_BYTES, SLICE_BYTES * 4)
		h.work = (GC_SLICE > 0 ? GC_SLICE : h.brief ? ONE_STEP_WORK : grown / 64 * SLICE_WORK / (SLICE_BYTES / 64)) << late + pending >> 7
		if GC_STRESS == 0 { h.deadline = min(started._nsec + SLICE_NS << late + i64(pending >> 3), until) }
		h.budget = h.deadline - started._nsec
	} else {
		h.work = max(int)
		if h.phase == .Purge { purge_run(vm) }
		if h.phase == .Sweep { sweep_blocks(vm, h.n_blocks) }
		if h.phase == .Idle || request == .Full { cycle_begin(vm, request == .Full) }
	}
	h.precise = request == .Full
	cycle_run(vm, uintptr(&registers))
	if h.phase == .Mark && h.fleeting.n_cells > 0 { fleeting_promote(h) }
	stack_wipe()
	ns := i64(time.tick_since(started))
	h.stats.total_ns += ns
	h.stats.max_ns = max(h.stats.max_ns, ns)
	when GC_LOG { gc_log(h, u64(h.full ? 1 : 0) | u64(h.phase == .Idle ? 0 : 2), ns) }
	h.collecting = false
	h.paced = h.young
	for h.after.n > 0 {
		h.after.n -= 1
		job := h.after.p[h.after.n]
		enqueue_job(vm, job.fn, from_cell(job.arg))
	}
}

@(private = "file")
stack_wipe :: #force_no_inline proc "contextless" () {
	area: [256]u64 = ---
	for &word in area { intrinsics.volatile_store(&word, 0) }
}

when GC_LOG {
	@(private = "file")
	gc_log :: proc "contextless" (h: ^Heap, kind: u64, ns: i64) {
		record := [?]u64{kind, u64(ns), u64(h.live + h.external)}
		sys_write(GC_LOG_FD, string(([^]u8)(&record)[:size_of(record)]))
	}
}

@(private = "file")
cycle_begin :: proc "contextless" (vm: ^VM, full: bool) {
	h := &vm.heap
	json_cache_remember(vm)
	full := full || h.forgetful
	when GC_STRESS > 0 { if full && h.phase == .Idle && !h.forgetful { verify_marked_cells(vm) } }
	h.full, h.forgetful, h.overflowed = full, false, false
	h.brief = (full ? h.live + h.young : h.young) >> 10 * h.density < ONE_STEP_WORK
	h.pledged = 0
	h.phase = .Mark
	h.scanned = false
	h.tries = 0
	h.begun = h.young
	h.done = 0
	h.mark_stack.n = 0
	h.weak.n = 0
	h.codes.n = 0
	if full { fleeting_drop(h) } else { fleeting_forget(h) }
	if full {
		if h.taken == h.marks { h.marks, h.last_marks = h.last_marks, h.marks }
		h.taken = h.last_marks
		intrinsics.mem_zero(h.marks, int(h.n_blocks) * BLOCK_MARK_WORDS * 8)
		h.remembered.n = 0
		for i in 0 ..< h.carded.n { h.carded.p[i].gc &~= GC_CARDED }
		h.carded.n, h.carded_at = 0, 0
		for i in 0 ..< h.n_blocks { h.blocks[i].dirty = 0 }
	}
}

@(private = "file")
cycle_run :: proc "contextless" (vm: ^VM, sp: uintptr) {
	h := &vm.heap
	if h.phase == .Mark {
		when GC_STRESS > 0 {
			h.verify_in -= 1
			if h.verify_in <= 0 && !h.forgetful {
				h.verify_in = GC_VERIFY
				verify_marked_cells(vm)
			}
		}
		if !drain(vm) || !cards_drain(vm) { return }
		if h.deadline != 0 && h.deadline - time.tick_now()._nsec < min(h.budget, SLICE_NS) / 2 { return }
		scan_roots(vm, sp)
		h.tries += 1
		if GC_SLICE == 0 { h.work = max(h.work, ONE_STEP_WORK) }
		if !drain(vm) {
			fleeting_abandon(h)
			return
		}
		if !fleeting_settle(vm) { return }
		cycle_finish(vm)
		if h.deadline != 0 && !h.brief && h.deadline - time.tick_now()._nsec < h.budget / 4 * 3 { return }
	}
	if h.phase == .Purge && !purge_run(vm) { return }
	if h.phase == .Sweep && GC_SLICE > 0 && h.work <= GC_SLICE { sweep_blocks(vm, 1) } else {
		for h.phase == .Sweep {
			sweep_blocks(vm, h.deadline == 0 ? h.n_blocks : SLICE_BLOCKS)
			if h.deadline != 0 && time.tick_now()._nsec >= h.deadline { return }
		}
	}
}

@(private = "file")
scan_roots :: proc "contextless" (vm: ^VM, sp: uintptr) {
	h := &vm.heap
	first := !h.scanned
	h.scanned = true
	for i in 0 ..< h.remembered.n { if c := h.remembered.p[i]; gc_is_marked(vm, c) { mark_push(h, c) } }
	h.remembered.n = 0
	h.fleeting.asking = !QUICKJS
	mark_range(h, sp, h.stack_base)
	if len(vm.stack) > 0 { mark_range(h, uintptr(raw_data(vm.stack)), uintptr(vm.top)) }
	h.fleeting.asking = false
	if h.full {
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
	for i in (h.full && first ? 0 : h.kept_old) ..< h.kept_alive.n { mark_cell(h, h.kept_alive.p[i]) }
	h.kept_old = h.kept_alive.n
	for i in 0 ..< h.after.n { mark_cell(h, h.after.p[i].arg) }
	shapes_mark_roots(vm)
	atoms_roots(vm, h.full, visit_cell)
	jobs_roots(vm, h.full && first, visit_cell)
	when EMBED { embed_roots(vm) }
	mark_value(h, vm.memory.error)
}

@(private = "file")
cycle_finish :: proc "contextless" (vm: ^VM) {
	h := &vm.heap
	if h.full {
		ephemerons_converge(vm, trace, scan_resume)
		when GC_STRESS > 0 && GC_SLICE > 0 { verify_marked_cells(vm) }
		roots_sweep(vm)
		for i in 0 ..< h.codes.n { code_drop_dead_caches(vm, h.codes.p[i]) }
		if h.codes_lost { marked_each(vm, code_revisit) }
		if h.n_blocks < LEND_UNTIL { h.lent = {} }
		h.codes_lost = false
		interp_drop_caches(vm)
		h.spare = h.pledged > HEAP_STEP ? pledge_blocks(h.pledged) : SPARE_BLOCKS
		promise_drop_caches(vm)
		vm.builtins.json_writer.plans = {}
		h.codes.n = 0
	}
	vm.atoms.numbers = {}
	vm.atoms.wide = {}
	h.taken = h.marks
	h.phase = .Purge
	h.purge = h.full ? .Weak : .Atoms
	h.purge_at = 0
	h.purge_end = h.full ? h.weak.n : len(vm.atoms.young)
	h.atoms_young = len(vm.atoms.young)
	h.finals_end = h.finals.n
	h.sweep_free = free_blocks(h)
	h.sweep_at = 1
	h.sweep_end = h.n_blocks
	h.swept = {}
	h.tails = {}
	runs_close(h)
	h.avail = {}
	h.spans.n = 0
	if h.full { h.passing_counted = h.passing }
	h.survived = h.young
	gc_pace(h)
	h.least = nursery_min(h) << uint(heap_busy(h) && (h.young_bytes > h.young / 2 || h.refills >= NURSERY_REFILLS))
	h.refills, h.young_bytes = 0, 0
	h.prior = h.live
	h.live += h.young
	h.young = 0
	if vm.compiler.active == 0 {
		tree_drop(vm)
		if vm.compiler.block_idle { block_drop(vm) }
		vm.compiler.block_idle = vm.compiler.block != nil
	}
	vm.interp.instances = {}
}

@(private = "file")
sweep_done :: proc "contextless" (vm: ^VM) {
	h := &vm.heap
	h.phase = .Idle
	small, large := h.swept.small_new, h.swept.large_new
	if !h.full { small, large = h.swept.live - h.swept.large - (h.prior - h.live_large), h.swept.large - h.live_large + h.fleeting.passed }
	large = max(large - h.fleeting.large, 0)
	h.live, h.live_large = h.swept.live, h.swept.large
	steady := h.mark_work >= MARK_WORK_HIGH
	if h.survived >= NURSERY_CALM / 2 {
		h.survival = clamp((small + large) / (h.survived / 100), 0, 100)
		h.mark_work = clamp(small / (h.survived / 100), 0, 100)
	}
	total := h.live + h.external
	if h.full {
		h.stats.major += 1
		h.density = h.done / (h.live / 1024 + 1)
		growth := total - h.swept.leaves / 4 * 3 + finals_weight(h)
		h.major_at = total + finals_weight(h) + (heap_busy(h) ? growth - growth >> 5 : growth / 2) + major_min(h)
		h.lead = gc_lead(h, total + max(total - h.settled, 0))
		h.settled = total
		if total < h.limit - h.limit >> 5 { h.limit_at = h.limit }
		release_memory(h, min(max((total + major_min(h)) >> BLOCK_SHIFT, int(free_blocks(h) - h.sweep_free)), (h.limit - total) >> BLOCK_SHIFT))
	} else { h.stats.minor += 1 }
	nursery := steady && h.mark_work >= MARK_WORK_HIGH && (!EMBED || h.finals.n == 0) ? max(int) : clamp((total - h.swept.leaves / 4 * 3) / 2, h.least, NURSERY_MAX)
	h.young_limit = max(min(max(min(nursery, h.major_at - h.lead - total + h.fleeting.large), h.least), h.limit_at - total), HEAP_STEP)
	when QUICKJS { if vm.embed.compat.rt != nil { vm.embed.compat.collected(vm) } }
}

when GC_STRESS > 0 {
	@(private = "file") GC_LISTED :: u8(2)

	@(private = "file")
	verify_marked_cells :: proc "contextless" (vm: ^VM) {
		h := &vm.heap
		for i in 0 ..< h.remembered.n { h.remembered.p[i].gc |= GC_LISTED }
		for i in h.carded_at ..< h.carded.n { h.carded.p[i].gc |= GC_LISTED }
		for i in 0 ..< h.mark_stack.n { if at := uintptr(h.mark_stack.p[i]); at & SCAN_AT == 0 { (^Cell)(at &~ SCAN_OF).gc |= GC_LISTED } }
		for i in u32(1) ..< h.n_blocks {
			info := &h.blocks[i]
			if info.state == .Small {
				for g := u32(0); g + u32(info.units) <= BLOCK_GRANULES; g += u32(info.units) { verify_cell(vm, i * BLOCK_GRANULES + g) }
			} else if info.state == .Large { verify_cell(vm, i * BLOCK_GRANULES) }
		}
		h.verifying = nil
		for i in 0 ..< h.remembered.n { h.remembered.p[i].gc &~= GC_LISTED }
		for i in h.carded_at ..< h.carded.n { h.carded.p[i].gc &~= GC_LISTED }
		for i in 0 ..< h.mark_stack.n { if at := uintptr(h.mark_stack.p[i]); at & SCAN_AT == 0 { (^Cell)(at &~ SCAN_OF).gc &~= GC_LISTED } }
	}

	@(private = "file")
	verify_cell :: proc "contextless" (vm: ^VM, granule: u32) {
		h := &vm.heap
		c := (^Cell)(h.base + uintptr(granule) << GRANULE_SHIFT)
		if h.blocks[granule / BLOCK_GRANULES].class >= CLASS_LEAF { return }
		if h.marks[granule >> 6] >> (granule & 63) & 1 == 0 || c.gc & (GC_LISTED | GC_PENDING) != 0 || c.gc & GC_FLEETING != 0 && fleeting_find(h, c) >= 0 { return }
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
gc_is_live :: #force_inline proc "contextless" (vm: ^VM, c: rawptr) -> bool {
	return gc_is_marked(vm, c) || (uintptr(c) - vm.heap.base) >> BLOCK_SHIFT >= uintptr(vm.heap.sweep_end)
}

gc_is_dead :: #force_inline proc "contextless" (vm: ^VM, c: rawptr) -> bool { return vm.heap.phase == .Purge && !gc_is_live(vm, c) }

gc_revive :: #force_no_inline proc "contextless" (vm: ^VM, c: ^Cell) {
	h := &vm.heap
	work, deadline := h.work, h.deadline
	h.work, h.deadline = max(int), 0
	if h.fleeting.n_cells > 0 && (c.kind != .String || transmute(u8)c.flags & (STR_ROPE | STR_SLICE) != 0) { fleeting_promote(h) }
	mark_cell(h, c)
	drain(vm)
	h.work, h.deadline = work, deadline
}

@(private = "file")
purge_run :: proc "contextless" (vm: ^VM) -> bool {
	h := &vm.heap
	when QUICKJS { h.work, h.deadline = max(int), 0 }
	for {
		part := h.deadline == 0 ? 1 << 32 : PURGE_CHECK
		when GC_SLICE > 0 {
			if h.work <= 0 { return false }
			if h.work <= GC_SLICE { part = PURGE_CHECK }
			h.work -= part
		}
		if h.deadline != 0 && time.tick_now()._nsec >= h.deadline { return false }
		switch h.purge {
		case .Weak:
			end := min(h.purge_at + part, h.purge_end)
			for i in h.purge_at ..< end { h.hooks[h.weak.p[i].kind].sweep(vm, h.weak.p[i]) }
			h.purge_at = end
			if end < h.purge_end { continue }
			h.weak.n = 0
			purge_next(h, 1, int(h.sweep_end))
		case .Shapes:
			end := min(h.purge_at + max(part / 16, 1), h.purge_end)
			shapes_sweep(vm, h.purge_at, end)
			h.purge_at = end
			if end < h.purge_end { continue }
			purge_next(h, 0, 0)
		case .Atoms:
			if !atoms_sweep(vm, h.full, h.atoms_young, &h.purge_at, part) { continue }
			from := h.full ? 0 : h.finals_old
			h.purge_keep, h.purge_old = from, from
			purge_next(h, from, h.finals_end)
		case .Finals:
			end := min(h.purge_at + part, h.purge_end)
			for h.purge_at < end {
				e := h.finals.p[h.purge_at]
				h.purge_at += 1
				if gc_is_marked(vm, e.cell) {
					h.finals.p[h.purge_keep] = e
					if e.cell.gc & GC_FLEETING == 0 {
						h.finals.p[h.purge_keep], h.finals.p[h.purge_old] = h.finals.p[h.purge_old], e
						h.purge_old += 1
					}
					h.purge_keep += 1
				} else { e.fn(vm, e.cell) }
			}
			if h.purge_at < h.purge_end { continue }
			h.finals_old = h.purge_old
			for i in h.purge_end ..< h.finals.n {
				h.finals.p[h.purge_keep] = h.finals.p[i]
				h.purge_keep += 1
			}
			h.finals.n = h.purge_keep
			when QUICKJS { if vm.embed.compat.rt != nil { vm.embed.compat.swept(vm) } }
			h.tails = h.avail
			h.phase = .Sweep
			return true
		}
	}
}

@(private = "file")
purge_next :: proc "contextless" (h: ^Heap, from, end: int) {
	h.purge += Purge_Step(1)
	h.purge_at, h.purge_end = from, end
}

@(private = "file")
sweep_blocks :: #force_no_inline proc "contextless" (vm: ^VM, count: u32) {
	h := &vm.heap
	i := h.sweep_at
	end := min(h.sweep_end, i + min(count, h.sweep_end))
	for i < end {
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
				h.swept.small_new += added * int(info.units) << GRANULE_SHIFT
			}
			info.clean = false
			info.sweep = 0
			if count == 0 {
				info.state = .Free
			} else {
				h.swept.live += count * int(info.units) << GRANULE_SHIFT
				if cells := BLOCK_GRANULES / int(info.units); count < cells - cells / 8 {
					info.next = 0
					if h.avail[info.class] == 0 { h.avail[info.class] = i } else { h.blocks[h.tails[info.class]].next = i }
					h.tails[info.class] = i
				}
				when GC_STRESS > 0 || ASAN {
					info.fresh = u8(BLOCK_GRANULES >> FRESH_SHIFT)
					poison(h, i)
				}
			}
		case .Large:
			n = info.link
			if words[0] & 1 != 0 {
				h.swept.live += int(info.bytes)
				h.swept.large += int(info.bytes)
				if kind := (^Cell)(h.base + uintptr(i) << BLOCK_SHIFT).kind; kind == .Bytes || kind == .String { h.swept.leaves += int(info.bytes) }
				if old[0] & 1 == 0 { h.swept.large_new += int(info.bytes) }
			} else {
				for j in i ..< i + n { h.blocks[j].state = .Free }
			}
		}
		if info.state == .Free {
			asan_poison(h.base + uintptr(i) << BLOCK_SHIFT, int(n) << BLOCK_SHIFT)
			last := h.spans.n - 1
			if last >= 0 && h.spans.p[last].start + h.spans.p[last].n == i { h.spans.p[last].n += n } else if vec_push(&h.spans, Span{i, n}) { last += 1 } else {
				info.link = n
				last = -1
			}
			if last >= 0 { h.blocks[h.spans.p[last].start].link = h.spans.p[last].n }
		}
		i += n
	}
	h.sweep_at = i
	if i >= h.sweep_end { sweep_done(vm) }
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
	if mark_only(h, c) { mark_push(h, (^Cell)(c)) }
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

SCAN_OF :: uintptr(1)
SCAN_AT :: uintptr(2)
Scan_Region :: struct { lo, hi, floor, top: uintptr, stride: uintptr }

mark_long :: #force_no_inline proc "contextless" (h: ^Heap, c: ^Cell, at: rawptr) {
	c.gc &~= GC_CELLS
	if h.mark_stack.n + 2 > h.mark_stack.cap && !marks_grow(h) { mark_later(h, c) } else { scan_push(h, uintptr(at), uintptr(c) | SCAN_OF) }
}

@(private = "file")
scan_push :: #force_inline proc "contextless" (h: ^Heap, at, tagged: uintptr) {
	s := &h.mark_stack
	s.p[s.n], s.p[s.n + 1] = (^Cell)(at | SCAN_AT), (^Cell)(tagged)
	s.n += 2
}

@(private = "file")
cell_regions :: proc "contextless" (vm: ^VM, c: ^Cell) -> (list: [3]Scan_Region) {
	#partial switch c.kind {
	case .Aux, .Sparse, .Internal:
		from := uintptr(c) + 8
		top := uintptr(c) + uintptr(heap_cell_size(vm, c))
		list[0] = {from, top, from, top, size_of(Value)}
		return
	case .Prop_Table:
		t := (^Prop_Table)(c)
		from := uintptr(table_entries(t))
		list[0] = {from, from + uintptr(t.n) * size_of(Prop_Entry), from, from + uintptr(t.cap) * size_of(Prop_Entry), size_of(Prop_Entry)}
		return
	case .Map, .Set, .Weak_Map, .Weak_Set:
		m := (^Collection)(c)
		from := uintptr(m.entries)
		width := uintptr(c.kind == .Map || c.kind == .Weak_Map ? size_of(Map_Entry) : size_of(Set_Entry))
		if from != 0 { list[2] = {from, from + uintptr(m.table.used) * width, from, from + uintptr(m.table.cap) * width, size_of(Value)} }
	}
	o := (^Object)(c)
	if o.shape == 0 || o.bf == nil || o.bf == empty_elements() { return }
	s := obj_shape(vm, o)
	if elem_is_sparse(o) {
		from := uintptr(sparse_entries(obj_sparse(o))) + offset_of(Sparse_Entry, value)
		end := from + uintptr(obj_sparse(o).cap) * size_of(Sparse_Entry)
		list[0] = {from, end, from, end, size_of(Sparse_Entry)}
	} else {
		from := uintptr(o.bf)
		list[0] = {from, from + uintptr(elem_hdr(o).len) * size_of(Value), from - uintptr(elems_trimmed(o, s)) * size_of(Value), from + uintptr(elem_hdr(o).cap) * size_of(Value), size_of(Value)}
	}
	if n := int(s.slots) - int(o.aux); n > 0 {
		from := uintptr(&o.bf[-1 - n])
		end := from + uintptr(n) * size_of(Value)
		list[1] = {from, end, from, end, size_of(Value)}
	}
	return
}

scan_resume :: #force_no_inline proc "contextless" (vm: ^VM, tagged: ^Cell) {
	h := &vm.heap
	h.mark_stack.n -= 1
	c, at := (^Cell)(uintptr(tagged) &~ SCAN_OF), uintptr(h.mark_stack.p[h.mark_stack.n]) &~ SCAN_AT
	for r in cell_regions(vm, c) {
		if at < r.floor || at > r.top || r.top == 0 { continue }
		if at >= r.hi { return }
		at = max(at, r.lo)
		end := min(at + MARK_CHUNK * r.stride, r.hi)
		if end < r.hi { scan_push(h, end, uintptr(tagged)) }
		if c.kind == .Aux || c.kind == .Sparse || c.kind == .Internal {
			h.work -= int((end - at) >> 5)
			mark_range(h, at, end)
		} else if mark_region(h, at, end, r.stride) { c.gc |= GC_CELLS }
		return
	}
	mark_push(h, c)
}

@(private = "file")
mark_region :: proc "contextless" (h: ^Heap, from, to, stride: uintptr) -> (cells: bool) {
	V :: #simd[MARK_LANES]u64
	h.work -= int((to - from) / stride) >> 2 + 1
	at := from
	if stride == size_of(Value) {
		for ; at + size_of(V) <= to; at += size_of(V) {
			v := intrinsics.unaligned_load((^V)(at))
			found := intrinsics.simd_lanes_eq(v & V(NOT_CELL_MASK), V(0)) & intrinsics.simd_lanes_ne(v, V(0))
			if intrinsics.simd_reduce_or(found) == 0 { continue }
			cells = true
			for x in ([^]Value)(at)[:MARK_LANES] { mark_value(h, x) }
		}
	}
	for ; at < to; at += stride {
		v := (^Value)(at)^
		if is_cell(v) {
			cells = true
			mark_cell(h, rawptr(uintptr(v)))
		}
	}
	return
}

@(private = "file")
cards_drain :: proc "contextless" (vm: ^VM) -> bool {
	h := &vm.heap
	left := h.work
	for ; h.carded_at < h.carded.n; h.carded_at += 1 {
		c := h.carded.p[h.carded_at]
		h.work = left
		done := !gc_is_marked(vm, c) || cards_scan(vm, c)
		left = h.work
		if !done { return false }
		c.gc &~= GC_CARDED
	}
	for c in h.carded.p[:h.carded.n] {
		for r in cell_regions(vm, c) { if r.lo < r.hi { h.blocks[(r.lo - h.base) >> BLOCK_SHIFT].dirty = 0 } }
	}
	h.carded.n, h.carded_at = 0, 0
	return true
}

@(private = "file")
cards_scan :: #force_no_inline proc "contextless" (vm: ^VM, c: ^Cell) -> bool {
	h := &vm.heap
	regions := cell_regions(vm, c)
	shared := regions[0].lo < regions[0].hi && regions[1].lo < regions[1].hi ? (regions[0].lo - h.base) >> BLOCK_SHIFT : 0
	for r in regions {
		if r.lo >= r.hi { continue }
		for b in (r.lo - h.base) >> BLOCK_SHIFT ..= (r.hi - 1 - h.base) >> BLOCK_SHIFT {
			dirty := h.blocks[b].dirty
			if dirty == 0 { continue }
			if h.work <= 0 || h.deadline != 0 && (h.blocks[b].state >= .Large || h.carded_at & 63 == 0) && time.tick_now()._nsec >= h.deadline { return false }
			for q in regions {
				if q.lo >= q.hi || b != shared && q != r { continue }
				for bits := dirty; bits != 0; bits &= bits - 1 {
					card := h.base + b << BLOCK_SHIFT + uintptr(intrinsics.count_trailing_zeros(bits)) << CARD_SHIFT
					from := card <= q.lo ? q.lo : q.lo + (card - q.lo + q.stride - 1) / q.stride * q.stride
					if to := min(card + CARD_BYTES, q.hi); from < to { mark_region(h, from, to, q.stride) }
				}
			}
			if h.blocks[b].state >= .Large { h.blocks[b].dirty = 0 }
		}
	}
	return true
}

@(private = "file")
mark_guard_shapes :: proc "contextless" (h: ^Heap, guard: ^$T) { mark_shape_ids(h, uintptr(guard), uintptr(guard) + size_of(T)) }

@(private = "file", no_sanitize_address)
mark_shape_ids :: #force_no_inline proc "contextless" (h: ^Heap, from, to: uintptr) {
	for p := from &~ 3; p + 4 <= to; p += 4 {
		id := (^u32)(p)^
		idx := id / BLOCK_GRANULES
		if idx >= h.n_blocks || !shape_block(&h.blocks[idx]) || (^Cell)(h.base + uintptr(id) << GRANULE_SHIFT).kind != .Shape { continue }
		mark_conservative(h, uintptr(id) << GRANULE_SHIFT)
	}
}

@(private = "file")
mark_found :: #force_inline proc "contextless" (h: ^Heap, c: ^Cell) { if !h.fleeting.asking || !fleeting_aside(h, c) { mark_cell(h, c) } }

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
		mark_found(h, (^Cell)(h.base + uintptr(idx) << BLOCK_SHIFT))
	case .Large: mark_found(h, (^Cell)(h.base + uintptr(idx) << BLOCK_SHIFT))
	case .Small:
		units := u32(info.units)
		g := u32(off & (BLOCK_SIZE - 1)) >> GRANULE_SHIFT
		g -= g % units
		if g + units > BLOCK_GRANULES { return }
		c := (^Cell)(h.base + uintptr(idx) << BLOCK_SHIFT + uintptr(g) << GRANULE_SHIFT)
		live := c.kind != .Free
		if g >= u32(info.sweep) {
			at := idx * BLOCK_GRANULES + g
			live = h.full ? h.last_marks[at >> 6] >> (at & 63) & 1 != 0 : c.gc & GC_FLEETING != 0 && fleeting_find(h, c) >= 0
		}
		if live && info.class >= CLASS_LEAF {
			mark_only(h, c)
			return
		}
		if live { mark_found(h, c) }
	}
}

drain :: proc "contextless" (vm: ^VM) -> bool {
	h := &vm.heap
	left := h.work
	for {
		part := h.deadline == 0 ? left : min(left, SLICE_CHECK)
		h.work = part
		empty := drain_some(vm)
		h.done += part - h.work
		left -= part - h.work
		h.work = left
		if empty {
			if intrinsics.expect(h.overflowed, false) { drain_overflow(vm) }
			return true
		}
		if left <= 0 || h.deadline != 0 && time.tick_now()._nsec >= h.deadline { return false }
	}
}

@(private = "file")
drain_overflow :: #force_no_inline proc "contextless" (vm: ^VM) {
	h := &vm.heap
	work, deadline := h.work, h.deadline
	h.work, h.deadline = max(int), 0
	for h.overflowed {
		h.overflowed = false
		marked_each(vm, pending_revisit)
	}
	h.work, h.deadline = work, deadline
}

@(private = "file")
pending_revisit :: proc "contextless" (vm: ^VM, c: ^Cell) {
	if c.gc & GC_PENDING == 0 { return }
	c.gc &~= GC_PENDING
	trace(vm, c)
	drain_some(vm)
}

@(private = "file")
code_revisit :: proc "contextless" (vm: ^VM, c: ^Cell) { if c.kind == .Code { code_drop_dead_caches(vm, (^Code)(c)) } }

@(private = "file")
marked_each :: #force_no_inline proc "contextless" (vm: ^VM, visit: proc "contextless" (vm: ^VM, c: ^Cell)) {
	h := &vm.heap
	for i in u32(1) ..< h.n_blocks {
		info := &h.blocks[i]
		words := h.marks[int(i) * BLOCK_MARK_WORDS:]
		if info.class >= CLASS_LEAF && info.state == .Small { continue }
		#partial switch info.state {
		case .Small:
			for g := 0; g + int(info.units) <= BLOCK_GRANULES; g += int(info.units) {
				if words[g >> 6] >> uint(g & 63) & 1 != 0 { visit(vm, (^Cell)(h.base + uintptr(i) << BLOCK_SHIFT + uintptr(g) << GRANULE_SHIFT)) }
			}
		case .Large: if words[0] & 1 != 0 { visit(vm, (^Cell)(h.base + uintptr(i) << BLOCK_SHIFT)) }
		}
	}
}

Marker :: struct { base: uintptr, marks: [^]u64, blocks: [^]Heap_Block, stack: [^]^Cell, n, cap: int }

@(private = "file")
marker_load :: #force_inline proc "contextless" (m: ^Marker, h: ^Heap) { m^ = {h.base, h.marks, h.blocks, h.mark_stack.p, h.mark_stack.n, h.mark_stack.cap} }

@(private = "file")
marker_mark :: #force_inline proc "contextless" (m: ^Marker, off: uintptr) { m.marks[off >> (GRANULE_SHIFT + 6)] |= 1 << (off >> GRANULE_SHIFT & 63) }

@(private = "file")
marker_push :: #force_inline proc "contextless" (m: ^Marker, off: uintptr) {
	w := &m.marks[off >> (GRANULE_SHIFT + 6)]
	old := w^
	at := off >> GRANULE_SHIFT & 63
	w^ = old | 1 << at
	m.stack[m.n] = (^Cell)(m.base + off)
	m.n += int(old >> at & 1 ~ 1) & int(m.blocks[off >> BLOCK_SHIFT].class < CLASS_LEAF)
}

@(private = "file")
marker_value :: #force_inline proc "contextless" (m: ^Marker, v: Value) { if off := uintptr(v) - m.base; off < RESERVE_BYTES { marker_push(m, off) } }

@(private = "file")
marker_values :: #force_inline proc "contextless" (m: ^Marker, vals: [^]Value, n: int) {
	V :: #simd[MARK_LANES]u64
	i := 0
	for ; i + MARK_LANES <= n; i += MARK_LANES {
		found := intrinsics.simd_lanes_lt(intrinsics.unaligned_load((^V)(&vals[i])) - V(u64(m.base)), V(u64(RESERVE_BYTES)))
		if intrinsics.simd_reduce_or(found) == 0 { continue }
		for x in vals[i:i + MARK_LANES] { marker_value(m, x) }
	}
	for ; i < n; i += 1 { marker_value(m, vals[i]) }
}

MARK_ROOM :: 256 + 8

@(private = "file")
drain_some :: proc "contextless" (vm: ^VM) -> bool {
	h := &vm.heap
	ring: [MARK_RING]^Cell
	i := uint(0)
	idle := 0
	work := h.work
	last := u32(0)
	m: Marker = ---
	marker_load(&m, h)
	for {
		c: ^Cell
		if m.n > 0 {
			if work <= 0 {
				h.mark_stack.n, h.work = m.n, work
				for c in ring { if c != nil { mark_push(h, c) } }
				return false
			}
			m.n -= 1
			c = m.stack[m.n]
			idle = 0
			if uintptr(c) & SCAN_OF != 0 {
				h.mark_stack.n, h.work = m.n, work
				scan_resume(vm, c)
				marker_load(&m, h)
				work = h.work
				continue
			}
			intrinsics.prefetch_read_data(c, 3)
			intrinsics.prefetch_read_data(rawptr(uintptr(c) + 48), 3)
			work -= 1
		} else {
			idle += 1
			if idle > MARK_RING { break }
		}
		c, ring[i] = ring[i], c
		i = (i + 1) & (MARK_RING - 1)
		if c == nil { continue }
		head := (^u64)(c)^
		if head & (u64(GC_BLACK) << 48) == 0 { c.gc |= GC_BLACK }
		if m.n + MARK_ROOM <= m.cap {
			o := (^Object)(c)
			kind := Kind(u8(head >> 32))
			id := u32(head)
			#partial switch kind {
			case .Object:
				if o.bf != empty_elements() { break }
				if id != last && id != 0 {
					last = id
					marker_push(&m, uintptr(id) << GRANULE_SHIFT)
				}
				slots := obj_inline(o)
				for j in 0 ..< int(head >> 56) { marker_value(&m, slots[j]) }
				continue
			case .Array:
				if id == 0 { break }
				if id != last {
					last = id
					marker_push(&m, uintptr(id) << GRANULE_SHIFT)
				}
				if o.bf == empty_elements() { continue }
				hdr := elem_hdr(o)^
				if hdr.cap & SPARSE_CAP != 0 || hdr.len > MARK_LONG || shape_ptr(vm, Shape_Id(id)).slots != 0 { break }
				if !bf_is_own(o) { marker_mark(&m, uintptr(o.bf) - uintptr(16 + 8 * (is_int(o.bf[-2]) ? int(as_int(o.bf[-2])) : 0)) - m.base) }
				work -= int(hdr.len >> 3)
				marker_values(&m, o.bf, int(hdr.len))
				continue
			case .Function:
				f := (^Function)(c)
				if f.bf != empty_elements() || f.code == nil || f.code.n_upvals > MARK_LONG { break }
				if id != last && id != 0 {
					last = id
					marker_push(&m, uintptr(id) << GRANULE_SHIFT)
				}
				if f.home != nil { marker_push(&m, uintptr(f.home) - m.base) }
				marker_push(&m, uintptr(f.code) - m.base)
				up := fn_upvals(f)
				for j in 0 ..< int(f.code.n_upvals) { marker_value(&m, up[j]) }
				continue
			case .Box:
				marker_value(&m, (^Box)(c).value)
				continue
			case .String:
				if u8(head >> 40) & (STR_ROPE | STR_SLICE) == 0 { continue }
			}
		}
		h.mark_stack.n, h.work = m.n, work
		trace(vm, c)
		marker_load(&m, h)
		work = h.work
	}
	h.mark_stack.n, h.work = 0, work
	return true
}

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
		mark_raw(vm, c)
	case .Aux, .Sparse: mark_raw(vm, c)
	case .Symbol: mark_value(h, (^Symbol)(c).desc)
	case .String:
		f := transmute(u8)c.flags
		if f & STR_ROPE != 0 {
			r := (^Str_Rope)(uintptr(c) + size_of(String))
			mark_cell(h, r.left)
			mark_cell(h, r.right)
			h.pledged = max(h.pledged, int((^String)(c).len) * (f & STR_LATIN1 != 0 ? 1 : 2))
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
		weak := h.full && hooks.sweep != nil && (h.verifying != nil || vec_push(&h.weak, (^Object)(c)))
		if hooks.trace != nil {
			hooks.trace(vm, (^Object)(c), weak)
		} else {
			mark_range(h, uintptr(c) + size_of(Object), uintptr(c) + uintptr(heap_cell_size(vm, c)))
		}
	}
}

@(private = "file")
mark_raw :: proc "contextless" (vm: ^VM, c: ^Cell) {
	h := &vm.heap
	size := heap_cell_size(vm, c)
	if size > MARK_LONG * size_of(Value) && h.verifying == nil { mark_long(h, c, rawptr(uintptr(c) + 8)) } else { mark_range(h, uintptr(c) + 8, uintptr(c) + uintptr(size)) }
}

@(private = "file")
code_trace :: proc "contextless" (vm: ^VM, code: ^Code) {
	h := &vm.heap
	mark_range(h, uintptr(code) + 8, uintptr(code) + size_of(Code))
	for i in 0 ..< int(code.n_k) { mark_value(h, code.k[i]) }
	for c in code.inner { mark_cell(h, c) }
	if h.full && h.verifying == nil && !vec_push(&h.codes, code) { h.codes_lost = true }
}
