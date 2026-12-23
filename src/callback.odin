package day

Callback_Kind :: enum u8 { Script, Native, Other }

Callback :: struct {
	kind:    Callback_Kind,
	argc:    int,
	nparams: int,
	frame:   [^]Value,
	ins:     [^]Ins,
	k:       [^]Value,
	native:  ^Native_Function,
	fn:      Value,
	this:    Value,
	base:    [^]Value,
	pc:      [^]Ins,
	top:     [^]Value,
	outer:   [^]Value,
	callee:  ^Object,
}

callback_init :: proc "contextless" (vm: ^VM, cb: ^Callback, fn, this: Value, argc: int) -> (ok: bool) {
	cb.fn, cb.this, cb.argc, cb.nparams = fn, this, argc, argc
	cb.base, cb.pc, cb.outer, cb.callee = vm.base, vm.pc, vm.top, vm.callee
	cb.kind = .Other
	o := as_object(fn)
	if o.kind == .Function && .Class_Ctor not_in o.flags {
		f := (^Function)(o)
		cb.kind = .Script
		cb.nparams = max(argc, int(f.code.nparams))
		if !code_load(vm, f.code) { vm.exception = EMPTY }
		cb.frame = frame_open(vm, f, EMPTY) or_return
		cb.ins, cb.k = f.code.start, f.code.k
	} else {
		if o.kind == .Native_Function {
			cb.kind = .Native
			cb.native = (^Native_Function)(o)
		}
		cb.frame = vm.top
	}
	cb.top = cb.frame[1 + cb.nparams:]
	if stack_low(vm, cb.top) || native_stack_low(vm) {
		throw_stack_overflow(vm)
		return false
	}
	for i in 1 ..= cb.nparams { cb.frame[i] = UNDEFINED }
	vm.top = cb.top
	return true
}

callback_end :: #force_inline proc "contextless" (vm: ^VM, cb: ^Callback) { vm.top = cb.outer }

@(no_sanitize_address)
callback_run :: #force_inline proc "contextless" (vm: ^VM, cb: ^Callback) -> (Value, bool) {
	if heap_spent(vm) { return throw_stack_overflow(vm) }
	if cb.kind != .Script { return callback_run_other(vm, cb) }
	f := cb.frame
	f[F_CALLEE] = cb.fn
	f[0] = cb.this
	for i in cb.argc + 1 ..= cb.nparams { f[i] = UNDEFINED }
	vm.argc = cb.argc
	v := next(0, cb.ins, f, vm.disp, vm, cb.k, TAG_INT, NOT_CELL, 0, EMPTY)
	vm.base, vm.pc, vm.top = cb.base, cb.pc, cb.top
	return v, v != EXC
}

callback_run_other :: #force_no_inline proc "contextless" (vm: ^VM, cb: ^Callback) -> (v: Value, ok: bool) {
	if cb.kind == .Native {
		vm.callee = cb.native
		v, ok = cb.native.call(vm, cb.this, cb.frame[1:], cb.argc)
		vm.callee = cb.callee
	} else {
		v, ok = call_ptr(vm, cb.fn, cb.this, cb.frame[1:], cb.argc)
	}
	vm.top = cb.top
	return
}

callback_element :: #force_inline proc "contextless" (vm: ^VM, cb: ^Callback, v: Value, i: i64, o: ^Object) -> (Value, bool) {
	cb.frame[1], cb.frame[2], cb.frame[3] = v, from_i64(i), from_cell(o)
	return callback_run(vm, cb)
}

callback_pair :: #force_inline proc "contextless" (vm: ^VM, cb: ^Callback, a, b: Value) -> (Value, bool) {
	cb.frame[1], cb.frame[2] = a, b
	return callback_run(vm, cb)
}

@(no_sanitize_address)
call_pair :: #force_inline proc "contextless" (vm: ^VM, fn, a, b: Value) -> (Value, bool) {
	o := as_object(fn)
	f := vm.top[ENTRY_SLOTS:]
	if o.kind != .Function || .Class_Ctor in o.flags || uintptr(f[3:]) > uintptr(shared_load(&vm.stack_limit)) || native_stack_low(vm) { return call(vm, fn, UNDEFINED, a, b) }
	code := (^Function)(o).code
	n := int(code.nparams)
	if uintptr(f[n + 1:]) > uintptr(shared_load(&vm.stack_limit)) { return call(vm, fn, UNDEFINED, a, b) }
	base, pc, top := vm.base, vm.pc, vm.top
	f[F_LINK_BASE] = Value(uintptr(base))
	f[F_LINK_PC] = Value(uintptr(pc))
	f[F_OWNER] = EMPTY
	f[F_CALLEE] = fn
	f[F_RET] = Value(uintptr(&exit_code[1]))
	f[F_BASE] = Value(uintptr(&f[F_CALLEE]))
	f[-1] = Value(uintptr(code.k))
	f[0], f[1], f[2] = UNDEFINED, a, b
	for j in 3 ..= n { f[j] = UNDEFINED }
	vm.argc = 2
	v := next(0, code.start, f, vm.disp, vm, code.k, TAG_INT, NOT_CELL, 0, EMPTY)
	vm.base, vm.pc, vm.top = base, pc, top
	return v, v != EXC
}
