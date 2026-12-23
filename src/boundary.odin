package day

import "base:runtime"

BOUNDARY :: #config(DAY_BOUNDARY, false)

when BOUNDARY {
	@(private = "file", rodata) middle := [HANDLERS]Op_Handler{0 ..< HANDLERS = op_middle}

	@(private = "file")
	broken :: proc "contextless" (what: string) -> ! {
		context = runtime.default_context()
		panic(what)
	}

	@(private = "file")
	op_middle :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
		broken("an instruction dispatches before it is done")
	}

	op_boundary :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
		op := ins_op(i)
		k := k
		if op != .Exit && op != .IterResult {
			if k != ([^]Value)(uintptr(r[-1])) { broken("the constants are not those of the frame") }
			k = ([^]Value)(uintptr(r[-1]))
		}
		vm.pc, vm.base, vm.top = nil, nil, raw_data(vm.stack)
		return #must_tail handler(vm.disp, u16(i) & (HANDLERS - 1))(i, pc, r, &middle, vm, k, TAG_INT, NOT_CELL, transmute(f64)u64(0x7ff8_dead_beef_0001), Value(0x7ff8_dead_beef_0002))
	}
}
