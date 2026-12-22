package day


Job_Queue :: struct {
	items: ^Object,
	head:  int,
}

JOB_COMPACT_THRESHOLD :: 4096

jobs_init :: proc "contextless" (vm: ^VM) {
	vm.jobs.items = new_array(vm, 0)
	vm.jobs.head = 0
}

enqueue_job :: proc "contextless" (vm: ^VM, fn: Native_Fn, args: ..Value) {
	q := vm.jobs.items
	array_push(vm, q, box_double(transmute(f64)u64(uintptr(rawptr(fn)))))
	array_push(vm, q, from_int(i32(len(args))))
	for a in args { array_push(vm, q, a) }
}

run_jobs :: proc "contextless" (vm: ^VM) -> bool {
	args: [16]Value
	for {
		q := vm.jobs.items
		n := int(elem_hdr(q).len)
		head := vm.jobs.head
		if head >= n {
			for i in 0 ..< n { q.bf[i] = EMPTY }
			elem_hdr(q).len = 0
			vm.jobs.head = 0
			return true
		}
		if head >= JOB_COMPACT_THRESHOLD && head * 2 >= n {
			rest := new_array_from(vm, q.bf[head:n])
			vm.jobs.items = rest
			vm.jobs.head = 0
			continue
		}
		fn := transmute(Native_Fn)uintptr(transmute(u64)as_double(q.bf[head]))
		argc := int(as_int(q.bf[head + 1]))
		for i in 0 ..< argc { args[i] = q.bf[head + 2 + i] }
		vm.jobs.head = head + 2 + argc
		_, ok := fn(vm, UNDEFINED, &args[0], argc)
		if !ok { return false }
	}
}

run_callback_job :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	return call(vm, args[0], UNDEFINED, ..args[1:argc])
}

queue_microtask :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	fn := arg(args, argc, 0)
	if !is_callable(fn) { return throw_type(vm, "queueMicrotask: callback is not a function") }
	enqueue_job(vm, run_callback_job, fn)
	return UNDEFINED, true
}
