package day

import "base:intrinsics"

is_constructor :: #force_inline proc "contextless" (v: Value) -> bool { return is_object(v) && .Constructor in as_cell(v).flags }

code_starts_at :: proc "contextless" (code: ^Code, at: [^]Ins) {
	code.start = at
	code.entry = u64(uintptr(at)) | u64(min(int(code.nparams), ENTRY_PARAMS_MAX)) << ENTRY_PARAMS_SHIFT | (.Class_Ctor in code.cflags ? ENTRY_CLASS : 0)
}
ENTRY_PARAMS_SHIFT :: 49
ENTRY_PARAMS_MAX :: 1 << 15 - 1
ENTRY_CLASS :: 2

op_call :: proc($HAS_THIS: bool, $MOVES: bool) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
		when MOVES {
			r[ins_a(i)] = r[at_b(i, pc)]
			i, pc := pc[0], pc[1:]
		}
		f := r[at_b(i, pc) + THIS_SLOT:]
		callee := f[F_CALLEE]
		when !HAS_THIS { f[0] = UNDEFINED }
		if u64(callee) & m != 0 { return #must_tail op_call_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
		fn := (^Function)(uintptr(callee))
		if fn.kind != .Function { return #must_tail op_call_other(i, pc, r, d, vm, k, t, m, acc, prev) }
		code := fn.code
		entry := u64(pc[0])
		if intrinsics.expect(code.entry != entry, false) { return #must_tail op_call_miss(i, pc, r, d, vm, k, t, m, acc, prev) }
		if intrinsics.expect(uintptr(f) > uintptr(shared_load(&vm.stack_limit)), false) { return #must_tail op_call_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
		callee_k := code.k
		f[F_RET] = Value(uintptr(pc))
		f[F_BASE] = Value(uintptr(r))
		f[-1] = Value(uintptr(callee_k))
		return #must_tail next(i, ([^]Ins)(uintptr(entry &~ m)), f, d, vm, callee_k, t, m, acc, prev)
	}
}

op_call_miss :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	f := r[ins_b(i) + THIS_SLOT:]
	code := (^Function)(uintptr(f[F_CALLEE])).code
	entry, argc, wanted := code.entry, ins_c(i), u64(code.nparams)
	if entry & ENTRY_CLASS != 0 || uintptr(f) > uintptr(shared_load(&vm.stack_limit)) { return #must_tail op_call_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	if argc >= wanted {
		if wanted < ENTRY_PARAMS_MAX { pc[0] = Ins(entry) }
	} else {
		for j := argc; intrinsics.expect(j < wanted, false); j += 1 { intrinsics.volatile_store(&f[1 + j], UNDEFINED) }
	}
	callee_k := code.k
	f[F_RET] = Value(uintptr(pc))
	f[F_BASE] = Value(uintptr(r))
	f[-1] = Value(uintptr(callee_k))
	return #must_tail next(i, code.start, f, d, vm, callee_k, t, m, acc, prev)
}

op_call_other :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	fn := (^Native_Function)(uintptr(r[ins_b(i)]))
	if fn.kind == .Bound_Function { return #must_tail op_call_bound(i, pc, r, d, vm, k, t, m, acc, prev) }
	if fn.kind != .Native_Function { return #must_tail op_call_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	if fn.intrinsic != .None { return #must_tail op_call_intrinsic(i, pc, r, d, vm, k, t, m, acc, prev) }
	return #must_tail op_call_native(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_call_native :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	f := r[at_b(i, pc) + THIS_SLOT:]
	fn := (^Native_Function)(uintptr(f[F_CALLEE]))
	argc := int(at_c(i, pc))
	vm.pc = pc
	vm.base = r
	vm.top = f[1 + argc:]
	vm.callee = fn
	v, ok := fn.call(vm, f[0], f[1:], argc)
	if intrinsics.expect(!ok, false) { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	r[ins_a(i)] = v
	if heap_spent(vm) { return #must_tail op_heap_exhausted(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	return #must_tail next(i, pc[1:], r, d, vm, k, t, m, 0, EMPTY)
}

op_call_slow :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	f := r[ins_b(i) + THIS_SLOT:]
	sync(vm, pc, r)
	argc, ok := spread_arguments(vm, i, f)
	if ok {
		callee := f[F_CALLEE]
		if !is_callable(callee) {
			throw_callee(vm, i, callee, "%s is not a function")
		} else if is_kind(callee, .Function) && .Class_Ctor not_in as_cell(callee).flags {
			code, entered := frame_enter(vm, f, argc, pc)
			if entered { return #must_tail next(i, code.start, f, d, vm, code.k, t, m, 0, EMPTY) }
		} else {
			vm.top = f[1 + argc:]
			v: Value
			v, ok = call_ptr(vm, callee, f[0], f[1:], argc)
			if ok {
				r[ins_a(i)] = v
				if heap_spent(vm) { return #must_tail op_heap_exhausted(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
				return #must_tail next(i, pc[1:], r, d, vm, k, t, m, 0, EMPTY)
			}
		}
	}
	return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0, EMPTY)
}

spread_arguments :: #force_inline proc "contextless" (vm: ^VM, i: Ins, f: [^]Value) -> (argc: int, ok: bool) {
	#partial switch ins_op(i) {
	case .CallSpread, .NewSpread, .SuperCallSpread:
	case .CallEval: if ins_x(i) & 1 == 0 { return int(ins_c(i)), true }
	case: return int(ins_c(i)), true
	}
	list := as_object(f[1])
	argc = int(elem_hdr(list).len)
	if stack_low(vm, f[argc:]) {
		throw_stack_overflow(vm)
		return 0, false
	}
	copy_bytes(&f[1], list.bf, argc * size_of(Value))
	fill_holes(f[1:][:argc])
	vm.argc = argc
	return argc, true
}

frame_enter :: #force_inline proc "contextless" (vm: ^VM, f: [^]Value, argc: int, ret: [^]Ins) -> (code: ^Code, ok: bool) {
	if stack_low(vm, f) {
		throw_stack_overflow(vm)
		return nil, false
	}
	code = frame_code(f)
	for j in argc ..< int(code.nparams) { f[1 + j] = UNDEFINED }
	f[F_RET] = Value(uintptr(ret))
	f[F_BASE] = Value(uintptr(vm.base))
	f[-1] = Value(uintptr(code.k))
	return code, true
}

op_new :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	f := r[at_b(i, pc) + THIS_SLOT:]
	callee := f[F_CALLEE]
	if u64(callee) & m != 0 { return #must_tail op_new_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	fn := (^Function)(uintptr(callee))
	if fn.kind != .Function { return #must_tail op_new_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	code := fn.code
	cache := &code.instance
	if cache.fn_shape != fn.shape || (^Value)(uintptr(fn.bf) + uintptr(cache.proto_offset))^ != cache.proto { return #must_tail op_new_other(i, pc, r, d, vm, k, t, m, acc, prev) }
	if at_c(i, pc) < u64(code.nparams) || uintptr(f) > uintptr(shared_load(&vm.stack_limit)) { return #must_tail op_new_other(i, pc, r, d, vm, k, t, m, acc, prev) }
	o := (^Object)(alloc_bump(vm, uintptr(cache.size)))
	if o == nil { return #must_tail op_new_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	(^u64)(o)^ = cache.header
	o.bf = empty_elements()
	callee_k := code.k
	f[0] = from_cell(o)
	f[F_RET] = Value(uintptr(pc))
	f[F_BASE] = Value(uintptr(r))
	f[-1] = Value(uintptr(callee_k))
	vm.new_target = callee
	return #must_tail next(i, code.start, f, d, vm, callee_k, t, m, acc, prev)
}

op_new_other :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	f := r[ins_b(i) + THIS_SLOT:]
	callee := f[F_CALLEE]
	code := (^Function)(uintptr(callee)).code
	if .Derived not_in code.cflags || ins_c(i) < u64(code.nparams) || uintptr(f) > uintptr(shared_load(&vm.stack_limit)) { return #must_tail op_new_shared(i, pc, r, d, vm, k, t, m, acc, prev) }
	callee_k := code.k
	f[0] = EMPTY
	f[F_RET] = Value(uintptr(pc))
	f[F_BASE] = Value(uintptr(r))
	f[-1] = Value(uintptr(callee_k))
	vm.new_target = callee
	return #must_tail next(i, code.start, f, d, vm, callee_k, t, m, acc, prev)
}

@(private = "file")
instance_entry :: #force_inline proc "contextless" (vm: ^VM, proto: Value) -> ^Instance_Entry { return &vm.interp.instances[(u32(proto) >> 4) * 0x9e3779b1 >> 27] }

@(private = "file")
instance_shared :: #force_no_inline proc "contextless" (vm: ^VM, fn: ^Function) -> Value {
	cache := &fn.code.instance
	if cache.fn_shape != (.Derived in fn.code.cflags ? ~fn.shape : fn.shape) { return UNDEFINED }
	proto := (^Value)(uintptr(fn.bf) + uintptr(cache.proto_offset))^
	e := instance_entry(vm, proto)
	if e.proto != proto { return UNDEFINED }
	o := (^Object)(alloc_bump(vm, uintptr(e.size)))
	if o == nil { return UNDEFINED }
	(^u64)(o)^ = e.header
	o.bf = empty_elements()
	return from_cell(o)
}

op_new_shared :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	f := r[ins_b(i) + THIS_SLOT:]
	callee := f[F_CALLEE]
	fn := (^Function)(uintptr(callee))
	code := fn.code
	if uintptr(f) > uintptr(shared_load(&vm.stack_limit)) { return #must_tail op_new_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	this := .Derived in code.cflags ? EMPTY : instance_shared(vm, fn)
	if this == UNDEFINED { return #must_tail op_new_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	for j := ins_c(i); intrinsics.expect(j < u64(code.nparams), false); j += 1 { intrinsics.volatile_store(&f[1 + j], UNDEFINED) }
	callee_k := code.k
	f[0] = this
	f[F_RET] = Value(uintptr(pc))
	f[F_BASE] = Value(uintptr(r))
	f[-1] = Value(uintptr(callee_k))
	vm.new_target = callee
	return #must_tail next(i, code.start, f, d, vm, callee_k, t, m, acc, prev)
}

@(private = "file")
super_receiver :: #force_inline proc "contextless" (vm: ^VM, code: ^Code, new_target: Value, m: u64) -> Value {
	if .Derived in code.cflags { return EMPTY }
	if u64(new_target) & m != 0 || as_cell(new_target).kind != .Function { return UNDEFINED }
	nt := (^Function)(uintptr(new_target))
	cache := &nt.code.instance
	if cache.fn_shape != ~nt.shape || (^Value)(uintptr(nt.bf) + uintptr(cache.proto_offset))^ != cache.proto { return UNDEFINED }
	o := (^Object)(alloc_bump(vm, uintptr(cache.size)))
	if o == nil { return UNDEFINED }
	(^u64)(o)^ = cache.header
	o.bf = empty_elements()
	return from_cell(o)
}

op_super_call :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	f := r[ins_b(i) + THIS_SLOT:]
	callee, new_target := f[F_CALLEE], f[0]
	if u64(callee) & m != 0 { return #must_tail op_new_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	fn := (^Function)(uintptr(callee))
	if fn.kind != .Function || .Constructor not_in fn.flags { return #must_tail op_new_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	code := fn.code
	if ins_c(i) < u64(code.nparams) || uintptr(f) > uintptr(shared_load(&vm.stack_limit)) { return #must_tail op_new_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	this := super_receiver(vm, code, new_target, m)
	if this == UNDEFINED { return #must_tail op_new_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	callee_k := code.k
	f[0] = this
	f[F_RET] = Value(uintptr(pc))
	f[F_BASE] = Value(uintptr(r))
	f[-1] = Value(uintptr(callee_k))
	vm.new_target = new_target
	return #must_tail next(i, code.start, f, d, vm, callee_k, t, m, acc, prev)
}

op_super_forward :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	argc := uintptr(frame_argc(vm, r))
	parent := obj_proto(vm, frame_callee(r))
	new_target := vm.new_target
	above := max(uintptr(frame_code(r).nregs), argc + 1)
	if parent == nil || parent.kind != .Function || .Constructor not_in parent.flags || uintptr(r[above + argc:]) > uintptr(shared_load(&vm.stack_limit)) { return #must_tail op_super_forward_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	fn := (^Function)(parent)
	code := fn.code
	this := super_receiver(vm, code, new_target, m)
	if this == UNDEFINED { return #must_tail op_super_forward_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	callee_k := code.k
	f := link_frame(r, above, i & 0xffff_0000 | Ins(Op.NewSpread), pc, from_cell(fn), callee_k)
	f[0] = this
	for j: uintptr = 1; intrinsics.expect(j <= argc, false); j += 1 { f[j] = r[j] }
	for j := argc + 1; intrinsics.expect(j <= uintptr(code.nparams), false); j += 1 { f[j] = UNDEFINED }
	r[ins_a(i) + THIS_SLOT] = this
	vm.argc = int(argc)
	return #must_tail next(i, code.start, f, d, vm, callee_k, t, m, acc, prev)
}

op_super_forward_slow :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	argc := frame_argc(vm, r)
	sync(vm, pc, r)
	parent := obj_proto(vm, frame_callee(r))
	vm.top = r[max(int(frame_code(r).nregs), argc + 1):]
	v, ok := construct_ptr(vm, parent == nil ? NULL : from_cell(parent), vm.new_target, r[1:], argc)
	if !ok { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	r[ins_a(i)] = v
	return #must_tail next(i, pc, r, d, vm, k, t, m, 0, EMPTY)
}

op_new_slow :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	f := r[ins_b(i) + THIS_SLOT:]
	sync(vm, pc, r)
	super := ins_op(i) == .SuperCall || ins_op(i) == .SuperCallSpread
	new_target := super ? f[0] : f[F_CALLEE]
	argc, ok := spread_arguments(vm, i, f)
	if ok {
		callee := f[F_CALLEE]
		if !is_constructor(callee) {
			throw_callee(vm, i, callee, "%s is not a constructor")
		} else if as_cell(callee).kind == .Function {
			vm.top = f[1 + argc:]
			f[0], ok = receiver_for(vm, (^Function)(as_object(callee)), new_target)
			if ok {
				vm.new_target = new_target
				vm.argc = argc
				code, entered := frame_enter(vm, f, argc, pc)
				if entered { return #must_tail next(i, code.start, f, d, vm, code.k, t, m, 0, EMPTY) }
			}
		} else {
			vm.top = f[1 + argc:]
			v: Value
			v, ok = construct_ptr(vm, callee, new_target, f[1:], argc)
			if heap_spent(vm) { return #must_tail op_heap_exhausted(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
			if ok {
				r[ins_a(i)] = v
				return #must_tail next(i, pc[1:], r, d, vm, k, t, m, 0, EMPTY)
			}
		}
	}
	return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0, EMPTY)
}

INSTANCE_ENTRIES :: 32
Instance_Entry :: struct { proto: Value, header: u64, size: u32 }
Instance_Cache :: struct {
	proto:        Value,
	header:       u64,
	fn_shape:     u32,
	proto_offset: i32,
	size:         u32,
}

INSTANCE_CAP_DEFAULT :: 4
INSTANCE_CAP_MAX :: 14

@(private = "file")
instance_capacity :: proc "contextless" (vm: ^VM, fn: ^Function) -> int {
	n := 0
	for o := (^Object)(fn); o != nil && o.kind == .Function; o = obj_proto(vm, o) { n += int((^Function)(o).code.ctor_inline_hint) }
	if n == 0 { return INSTANCE_CAP_DEFAULT }
	return min((n + 1) &~ 1, INSTANCE_CAP_MAX)
}

receiver_for :: proc "contextless" (vm: ^VM, fn: ^Function, new_target: Value) -> (this: Value, ok: bool) {
	if .Derived in fn.code.cflags { return EMPTY, true }
	if is_kind(new_target, .Function) {
		nt := (^Function)(as_object(new_target))
		if o := instance_shared(vm, nt); o != UNDEFINED { return o, true }
		loc := locate(vm, new_target, vm.names.prototype)
		if loc.found == .Own && is_object(loc.slot^) {
			code_load(vm, nt.code) or_return
			cap := instance_capacity(vm, nt)
			proto := loc.slot^
			shape := shape_root(vm, as_object(proto), .Object, u8(cap))
			o := new_object_shaped(vm, shape)
			nt.code.instance = {
				proto        = proto,
				header       = shape.header,
				fn_shape     = .Derived in nt.code.cflags ? ~nt.shape : nt.shape,
				proto_offset = i32(loc.offset),
				size         = u32(16 + 8 * cap),
			}
			barrier_cell(vm, nt.code)
			instance_entry(vm, proto)^ = {proto, shape.header, nt.code.instance.size}
			return from_cell(o), true
		}
	}
	proto := proto_from_ctor(vm, new_target, .Object) or_return
	return from_cell(new_object(vm, proto)), true
}

op_ctor_return :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	v := r[ins_a(i)]
	if u64(v) & m != 0 || as_cell(v).kind < .Object {
		if v != UNDEFINED || !is_object(r[ins_b(i)]) { return #must_tail op_ctor_return_error(i, pc, r, d, vm, k, t, m, acc, prev) }
		v = r[ins_b(i)]
	}
	r[ins_a(i)] = v
	return #must_tail op_return(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_ctor_return_error :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	sync(vm, pc, r)
	if r[ins_a(i)] != UNDEFINED {
		throw_type(vm, "Derived constructors may only return object or undefined")
	} else {
		throw_reference(vm, "Must call super constructor in derived class before accessing 'this' or returning from derived constructor")
	}
	return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0, EMPTY)
}

op_super_ctor :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	v := r[ins_b(i)]
	p := is_object(v) ? obj_proto(vm, as_object(v)) : nil
	r[ins_a(i)] = p == nil ? NULL : from_cell(p)
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_new_target :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	v := UNDEFINED
	#partial switch ins_op(([^]Ins)(uintptr(r[F_RET]))[-1]) {
	case .New, .NewSpread, .SuperCall, .SuperCallSpread: v = vm.new_target
	}
	r[ins_a(i)] = v
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_call_eval :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	f := r[ins_b(i) + THIS_SLOT:]
	if ins_x(i) & 2 == 0 { f[0] = UNDEFINED }
	spread := ins_x(i) & 1 != 0
	if f[F_CALLEE] != from_cell(vm.builtins.eval) {
		return #must_tail op_call_slow(i, pc, r, d, vm, k, t, m, 0, EMPTY)
	}
	sync(vm, pc, r)
	argc := int(ins_c(i))
	if spread {
		list := as_object(f[1])
		argc = int(elem_hdr(list).len)
		if argc != 0 { f[1] = list.bf[0] }
	}
	v, ok := UNDEFINED, true
	if argc != 0 { v, ok = direct_eval(vm, r, k[ins_bc(pc[0])], f[1]) }
	if !ok { return #must_tail op_unwind(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	r[ins_a(i)] = v
	return #must_tail next(i, pc[1:], r, d, vm, k, t, m, 0, EMPTY)
}

op_closure :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	parent := frame_callee(r)
	code := parent.code.inner[ins_bc(i)]
	size := size_of(Function) + 8 * uintptr(code.n_upvals)
	h := code.closure_header
	if h == 0 || size > SMALL_DIRECT_MAX { return #must_tail op_closure_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	f := (^Function)(alloc_bump(vm, size))
	if f == nil { return #must_tail op_closure_slow(i, pc, r, d, vm, k, t, m, acc, prev) }
	(^u64)(f)^ = h
	f.bf = empty_elements()
	f.code = code
	f.home = .Arrow in code.cflags ? parent.home : nil
	if size > size_of(Function) {
		up, outer := fn_upvals(f), fn_upvals(parent)
		for desc := raw_data(code.upvals); ; desc = desc[1:] {
			up[0] = (desc[0].from_parent_reg ? r : outer)[desc[0].index]
			if desc[0].last { break }
			up = up[1:]
		}
	}
	r[ins_a(i)] = from_cell(f)
	return #must_tail next(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_closure_slow :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	sync(vm, pc, r)
	parent := frame_callee(r)
	code := parent.code.inner[ins_bc(i)]
	f := new_closure(vm, code)
	up := fn_upvals(f)
	for u, j in code.upvals { up[j] = u.from_parent_reg ? r[u.index] : fn_upvals(parent)[u.index] }
	if .Arrow in code.cflags { f.home = parent.home }
	r[ins_a(i)] = from_cell(f)
	if heap_spent(vm) { return #must_tail op_heap_exhausted(i, pc, r, d, vm, k, t, m, 0, EMPTY) }
	return #must_tail next(i, pc, r, d, vm, k, t, m, 0, EMPTY)
}

new_closure :: proc "contextless" (vm: ^VM, code: ^Code) -> ^Function {
	f := (^Function)(alloc(vm, size_of(Function) + 8 * int(code.n_upvals), .Function))
	if code.closure_header == 0 { code.closure_header = closure_header(vm, code) }
	cell_set_header(f, code.closure_header)
	f.bf = empty_elements()
	f.code = code
	barrier_cell(vm, f)
	return f
}

@(private = "file")
closure_header :: proc "contextless" (vm: ^VM, code: ^Code) -> u64 {
	p := Proto.Function
	if .Generator in code.cflags {
		p = .Async in code.cflags ? .Async_Generator_Function : .Generator_Function
	} else if .Async in code.cflags { p = .Async_Function }
	flags: bit_set[Flag; u8] = {.Callable, .Exotic}
	if code.cflags & {.Generator, .Async, .Method, .Arrow, .No_Construct} == {} { flags += {.Constructor} }
	if .Class_Ctor in code.cflags { flags += {.Class_Ctor, .Constructor} }
	h := transmute(Cell)shape_root(vm, vm.protos[p], .Function, 0).header
	h.flags = flags
	return transmute(u64)h
}

call :: proc "contextless" (vm: ^VM, fn: Value, this: Value, args: ..Value) -> (Value, bool) {
	return call_ptr(vm, fn, this, raw_data(args), len(args))
}

construct :: proc "contextless" (vm: ^VM, fn: Value, new_target: Value, args: ..Value) -> (Value, bool) {
	return construct_ptr(vm, fn, new_target, raw_data(args), len(args))
}

call_ptr :: proc "contextless" (vm: ^VM, fn: Value, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	if !is_callable(fn) { return throw_type(vm, "%s is not a function", fn) }
	if native_stack_low(vm) { return throw_stack_overflow(vm) }
	#partial switch as_cell(fn).kind {
	case .Function:
		f := (^Function)(as_object(fn))
		if .Class_Ctor in f.flags { return throw_type(vm, "Class constructor %s cannot be invoked without 'new'", f.code.name) }
		return call_js(vm, f, this, args, argc)
	case .Native_Function:
		f := (^Native_Function)(as_object(fn))
		saved := vm.callee
		vm.callee = f
		res, ok = f.call(vm, this, args, argc)
		vm.callee = saved
		return
	case .Bound_Function:
		saved := vm.top
		f, _, merged, n := unbind(vm, fn, UNDEFINED, args, argc) or_return
		res, ok = call_ptr(vm, from_cell(f.target), f.this, merged, n)
		vm.top = saved
		return
	case .Proxy:
		p := (^Proxy)(as_object(fn))
		trap, target, handler := proxy_trap(vm, p, vm.names.apply) or_return
		if trap == UNDEFINED { return call_ptr(vm, from_cell(target), this, args, argc) }
		list := new_array_from(vm, args[:argc])
		return call(vm, trap, from_cell(handler), from_cell(target), this, from_cell(list))
	}
	return throw_type(vm, "%s is not a function", fn)
}

construct_ptr :: proc "contextless" (vm: ^VM, fn: Value, new_target: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	if !is_constructor(fn) { return throw_type(vm, "%s is not a constructor", fn) }
	if native_stack_low(vm) { return throw_stack_overflow(vm) }
	#partial switch as_cell(fn).kind {
	case .Function:
		f := (^Function)(as_object(fn))
		this := receiver_for(vm, f, new_target) or_return
		frame := frame_open(vm, f, EMPTY) or_return
		frame[F_RET] = Value(uintptr(&exit_code[4]))
		frame_arguments(vm, frame, f.code, this, args, argc) or_return
		vm.new_target = new_target
		res = frame_run(vm, frame, f.code.start) or_return
		return is_object(res) ? res : this, true
	case .Native_Function:
		f := (^Native_Function)(as_object(fn))
		saved, saved_target := vm.callee, vm.new_target
		vm.callee = f
		vm.new_target = new_target
		res, ok = f.construct(vm, new_target, args, argc)
		vm.callee, vm.new_target = saved, saved_target
		return
	case .Bound_Function:
		saved := vm.top
		f, target, merged, n := unbind(vm, fn, new_target, args, argc) or_return
		res, ok = construct_ptr(vm, from_cell(f.target), target, merged, n)
		vm.top = saved
		return
	case .Proxy:
		p := (^Proxy)(as_object(fn))
		trap, target, handler := proxy_trap(vm, p, vm.names.construct) or_return
		if trap == UNDEFINED { return construct_ptr(vm, from_cell(target), new_target, args, argc) }
		list := new_array_from(vm, args[:argc])
		res = call(vm, trap, from_cell(handler), from_cell(target), from_cell(list), new_target) or_return
		if !is_object(res) { return throw_type(vm, "proxy [[Construct]] must return an object") }
		return res, true
	}
	return throw_type(vm, "%s is not a constructor", fn)
}

@(private = "file")
unbind :: proc "contextless" (vm: ^VM, fn, new_target: Value, args: [^]Value, argc: int) -> (last: ^Bound_Function, target: Value, merged: [^]Value, n: int, ok: bool) {
	target = new_target
	for o := as_object(fn); o.kind == .Bound_Function; o = last.target {
		last = (^Bound_Function)(o)
		n += last.n_args
		if target == from_cell(last) { target = from_cell(last.target) }
	}
	merged = vm.top
	if n + argc > STACK_SLOTS || stack_low(vm, merged[n + argc:]) {
		throw_stack_overflow(vm)
		return
	}
	#reverse for v, j in args[:argc] { merged[n + j] = v }
	at := n
	for o := as_object(fn); o.kind == .Bound_Function; o = (^Bound_Function)(o).target {
		f := (^Bound_Function)(o)
		at -= f.n_args
		for v, j in bound_args(f)[:f.n_args] { merged[at + j] = v }
	}
	n += argc
	vm.top = merged[n:]
	return last, target, merged, n, true
}

frame_arguments :: proc "contextless" (vm: ^VM, f: [^]Value, code: ^Code, this: Value, args: [^]Value, argc: int) -> bool {
	if stack_low(vm, f[argc:]) {
		throw_stack_overflow(vm)
		return false
	}
	f[0] = this
	for j in 0 ..< argc { f[1 + j] = args[j] }
	for j in argc ..< int(code.nparams) { f[1 + j] = UNDEFINED }
	vm.argc = argc
	return true
}

call_js :: proc "contextless" (vm: ^VM, fn: ^Function, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	f := frame_open(vm, fn, EMPTY) or_return
	frame_arguments(vm, f, fn.code, this, args, argc) or_return
	return frame_run(vm, f, fn.code.start)
}
