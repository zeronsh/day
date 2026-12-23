package day

import "base:intrinsics"
import "base:runtime"

RESCUE_WORDS :: 40
Rescue :: struct #align (16) {
	buf:        [RESCUE_WORDS]u64,
	vm:         ^VM,
	outer:      ^Rescue,
	base, top:  [^]Value,
	pc:         [^]Ins,
	callee:     ^Object,
	new_target: Value,
	clean:      bool,
}

SPARE_BYTES :: #config(DAY_SPARE_BYTES, 256 << 10 when ODIN_OS == .Windows else 1 << 20)
SPARE_SMALL :: 4 << 10
SCRAP_BYTES :: 128 << 10
Spare :: struct { used, live: int }

Memory_State :: struct {
	system:   runtime.Allocator,
	rescue:   ^Rescue,
	poisoned: bool,
	ready:    bool,
	trying:   bool,
	spare:    Spare,
	error:    Value,
}

out_of_memory :: #force_no_inline proc "contextless" (vm: ^VM) -> ! {
	r := vm.memory.rescue
	if r == nil {
		sys_write(STDERR, "day: out of memory\n")
		sys_exit(1)
	}
	vm.memory.rescue = r.outer
	if !r.clean {
		vm.memory.poisoned = true
		vm.heap.collecting = true
	}
	_longjmp(&r.buf, 1)
}

memory_lost :: #force_no_inline proc "contextless" (what: string) -> ! {
	when EMBED { if running_vm != nil && running_vm.memory.rescue != nil { out_of_memory(running_vm) } }
	panic_contextless(what)
}

rescue_open :: #force_inline proc "contextless" (vm: ^VM, r: ^Rescue, clean: bool) {
	r.vm, r.outer, r.clean = vm, vm.memory.rescue, clean
	r.base, r.top, r.pc, r.callee, r.new_target = vm.base, vm.top, vm.pc, vm.callee, vm.new_target
	vm.memory.rescue = (^Rescue)(uintptr(r))
}

rescue_unwind :: #force_no_inline proc "contextless" (r: ^Rescue) -> ^VM {
	vm := r.vm
	deeper := vm.base != r.base
	vm.base, vm.top, vm.pc, vm.callee, vm.new_target = r.base, r.top, r.pc, r.callee, r.new_target
	if deeper && r.clean { out_of_memory(vm) }
	return vm
}

attempt :: #force_no_inline proc(vm: ^VM, body: proc(data: rawptr), data: rawptr) -> bool {
	r: Rescue = ---
	rescue_open(vm, &r, true)
	if _setjmp(&r.buf) != 0 {
		rescue_unwind(&r)
		return false
	}
	body(data)
	vm.memory.rescue = r.outer
	return true
}

memory_ready :: proc(vm: ^VM) {
	error := new_error_object(vm, vm.protos[.Range_Error])
	vm.memory.error = from_cell(error)
	put(vm, error, vm.names.message, from_cell(str_from_utf8(vm, "Out of memory")), ATTR_HIDDEN)
	vm.memory.ready = true
}

memory_refuse :: #force_no_inline proc "contextless" (vm: ^VM) {
	heap_refuse(vm)
	vm.heap.starved = true
}

memory_throw :: #force_no_inline proc "contextless" (vm: ^VM) -> (Value, bool) {
	memory_refuse(vm)
	return throw_stack_overflow(vm)
}

try_make :: proc "contextless" (vm: ^VM, $T: typeid, n: int) -> (s: []T, ok: bool) {
	context = vm.ctx
	vm.memory.trying = true
	error: runtime.Allocator_Error
	s, error = make([]T, n)
	vm.memory.trying = false
	return s, error == nil
}

try_reserve :: proc "contextless" (vm: ^VM, list: ^[dynamic]$T, n: int) -> bool {
	if n <= cap(list) { return true }
	context = vm.ctx
	vm.memory.trying = true
	runtime.reserve_dynamic_array(list, max(n, 8, cap(list) * 2))
	vm.memory.trying = false
	return n <= cap(list)
}

try_append :: proc "contextless" (vm: ^VM, list: ^[dynamic]$T, x: T) -> bool {
	if !try_reserve(vm, list, len(list) + 1) { return false }
	context = vm.ctx
	append_one(list, x)
	return true
}

make_or_throw :: proc "contextless" (vm: ^VM, $T: typeid, n: int) -> (s: []T, ok: bool) {
	s, ok = try_make(vm, T, n)
	if !ok { memory_throw(vm) }
	return
}

spare_holds :: #force_inline proc "contextless" (vm: ^VM, p: rawptr) -> bool { return uintptr(p) - uintptr(&vm_region(vm).spare) < SPARE_BYTES }

spare_take :: #force_no_inline proc "contextless" (vm: ^VM, size, align: int) -> rawptr {
	m := &vm.memory
	if m.trying && (size > SPARE_SMALL || m.spare.used > SPARE_BYTES / 2 || !m.ready) { return nil }
	base := uintptr(&vm_region(vm).spare)
	at := (base + uintptr(m.spare.used + align - 1)) &~ uintptr(align - 1)
	end := int(at - base) + size
	if !m.ready || size > SPARE_BYTES || end > SPARE_BYTES { out_of_memory(vm) }
	m.spare.used = end
	m.spare.live += 1
	if end > SPARE_BYTES / 2 { memory_refuse(vm) }
	intrinsics.mem_zero(rawptr(at), size)
	return rawptr(at)
}

spare_give :: proc "contextless" (vm: ^VM) {
	s := &vm.memory.spare
	s.live -= 1
	if s.live == 0 { s.used = 0 }
}

@(private = "file")
vm_alloc_proc :: proc(data: rawptr, mode: runtime.Allocator_Mode, size, align: int, old: rawptr, old_size: int, loc := #caller_location) -> ([]byte, runtime.Allocator_Error) {
	vm := (^VM)(data)
	#partial switch mode {
	case .Alloc, .Alloc_Non_Zeroed, .Resize, .Resize_Non_Zeroed:
		if size == 0 { return nil, nil }
		if old != nil && spare_holds(vm, old) {
			bytes, error := vm_alloc_proc(data, .Alloc, size, align, nil, 0)
			if error != nil { return nil, error }
			copy(bytes, ([^]byte)(old)[:old_size])
			spare_give(vm)
			return bytes, nil
		}
		bytes, _ := vm.memory.system.procedure(vm.memory.system.data, mode, size, align, old, old_size, loc)
		if raw_data(bytes) != nil { return bytes, nil }
		p := ([^]byte)(spare_take(vm, size, align))
		if p == nil { return nil, .Out_Of_Memory }
		if old != nil {
			copy(p[:size], ([^]byte)(old)[:old_size])
			vm.memory.system.procedure(vm.memory.system.data, .Free, 0, 0, old, old_size, loc)
		}
		return p[:size], nil
	case .Free:
		if old != nil && spare_holds(vm, old) {
			spare_give(vm)
			return nil, nil
		}
	}
	return vm.memory.system.procedure(vm.memory.system.data, mode, size, align, old, old_size, loc)
}

memory_init :: proc(vm: ^VM) {
	vm.memory.system = vm.ctx.allocator
	vm.ctx.allocator = {vm_alloc_proc, vm}
	vm.ctx.temp_allocator = vm.ctx.allocator
}
