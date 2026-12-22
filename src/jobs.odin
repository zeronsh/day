package day

Job_Kind :: enum u8 { Fulfilled, Rejected, Adopt, Callback, Native }
Job :: struct { cell: u64, arg: Value }
JOB_KIND_MASK :: u64(15)

Job_Queue :: struct {
	ring:       [^]Job,
	mask:       int,
	room:       int,
	head, tail: int,
	old:        int,
	rejected:   [dynamic]^Promise,
	compact_at: int,
}

JOB_RING_MIN :: 256
JOB_RING_KEEP :: 1 << 16
REJECTED_MIN :: 64

Native_Job :: struct { using cell: Cell, fn: Native_Fn, argc: int, args: [0]Value }

jobs_init :: proc "contextless" (vm: ^VM) { vm.jobs.mask, vm.jobs.room = -1, -1 }

jobs_destroy :: proc(vm: ^VM) {
	q := &vm.jobs
	if q.ring != nil { delete(q.ring[:q.mask + 1]) }
	delete(q.rejected)
	q^ = {}
}

jobs_roots :: proc "contextless" (vm: ^VM, full: bool, $visit: proc "contextless" (vm: ^VM, c: ^Cell)) {
	q := &vm.jobs
	for i in (full ? q.head : max(q.head, q.old)) ..< q.tail {
		j := q.ring[i & q.mask]
		visit(vm, (^Cell)(uintptr(j.cell &~ JOB_KIND_MASK)))
		if is_cell(j.arg) { visit(vm, as_cell(j.arg)) }
	}
	q.old = q.tail
	for p in q.rejected { visit(vm, p) }
}

@(private="file")
jobs_grow :: #force_no_inline proc "contextless" (q: ^Job_Queue, vm: ^VM) {
	context = vm.ctx
	n := q.tail - q.head
	cap := q.mask + 1
	ring, ok := try_make(vm, Job, max(JOB_RING_MIN, cap * 2))
	if !ok {
		if n > q.mask { out_of_memory(vm) }
		memory_refuse(vm)
		return
	}
	for i in 0 ..< n { ring[i] = q.ring[(q.head + i) & q.mask] }
	if q.ring != nil { delete(q.ring[:cap]) }
	gc_external(vm, (len(ring) - max(cap, 0)) * size_of(Job))
	q.ring = raw_data(ring)
	q.mask = len(ring) - 1
	q.room = q.mask - len(ring) / 8
	q.old = max(q.old - q.head, 0)
	q.head = 0
	q.tail = n
}

job_push :: #force_inline proc "contextless" (vm: ^VM, kind: Job_Kind, cell: ^Cell, arg: Value) {
	q := &vm.jobs
	if q.tail - q.head > q.room { jobs_grow(q, vm) }
	q.ring[q.tail & q.mask] = {u64(uintptr(cell)) | u64(kind), arg}
	q.tail += 1
}

enqueue_job :: proc "contextless" (vm: ^VM, fn: Native_Fn, args: ..Value) {
	j := (^Native_Job)(alloc(vm, size_of(Native_Job) + 8 * len(args), .Internal))
	j.fn = fn
	j.argc = len(args)
	out := ([^]Value)(&j.args)
	for a, i in args { out[i] = a }
	job_push(vm, .Native, j, UNDEFINED)
}

run_job :: #force_inline proc "contextless" (vm: ^VM) -> bool {
	q := &vm.jobs
	j := q.ring[q.head & q.mask]
	q.head += 1
	cell := (^Cell)(uintptr(j.cell &~ JOB_KIND_MASK))
	switch Job_Kind(j.cell & JOB_KIND_MASK) {
	case .Fulfilled: run_reaction(vm, cell, j.arg, false) or_return
	case .Rejected:  run_reaction(vm, cell, j.arg, true) or_return
	case .Adopt:     promise_adopt(vm, (^Promise)(cell), (^Promise)(as_object(j.arg))) or_return
	case .Callback:  call(vm, from_cell(cell), UNDEFINED) or_return
	case .Native:
		n := (^Native_Job)(cell)
		n.fn(vm, UNDEFINED, ([^]Value)(&n.args), n.argc) or_return
	}
	when EMBED { if vm.embed.stopping { vm.exception = vm.embed.stopped; return false } }
	gc_clear_kept(vm)
	return true
}

run_jobs :: proc "contextless" (vm: ^VM) -> bool {
	q := &vm.jobs
	gc_clear_kept(vm)
	for q.head != q.tail { run_job(vm) or_return }
	if q.mask >= JOB_RING_KEEP {
		context = vm.ctx
		delete(q.ring[:q.mask + 1])
		gc_external(vm, -(q.mask + 1) * size_of(Job))
		q.ring = nil
		q.mask, q.room = -1, -1
	}
	q.head, q.tail, q.old = 0, 0, 0
	return true
}

queue_microtask :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	fn := arg(args, argc, 0)
	if !is_callable(fn) { return throw_type(vm, "queueMicrotask: callback is not a function") }
	job_push(vm, .Callback, as_cell(fn), UNDEFINED)
	return UNDEFINED, true
}

track_rejection :: proc "contextless" (vm: ^VM, p: ^Promise) {
	when QUICKJS {
		vm.embed.compat.rejection(vm, p, false)
		return
	}
	q := &vm.jobs
	context = vm.ctx
	if len(q.rejected) >= max(q.compact_at, REJECTED_MIN) {
		n := 0
		for r in q.rejected { if !r.handled { q.rejected[n] = r; n += 1 } }
		resize(&q.rejected, n)
		q.compact_at = n * 2
	}
	if !try_append(vm, &q.rejected, p) { memory_refuse(vm) }
}

unhandled_rejection :: proc "contextless" (vm: ^VM) -> (reason: Value, found: bool) {
	q := &vm.jobs
	for p, i in q.rejected {
		if p.handled { continue }
		p.handled = true
		context = vm.ctx
		remove_range(&q.rejected, 0, i + 1)
		return p.value, true
	}
	context = vm.ctx
	clear(&q.rejected)
	q.compact_at = 0
	return UNDEFINED, false
}
