package day

Module_State :: struct { roots: ^Object }

Module :: struct { info: ^Module_Info }

module_root :: proc "contextless" (vm: ^VM, v: Value) {
	if vm.modules.roots == nil { vm.modules.roots = new_array(vm, 0) }
	array_push(vm, vm.modules.roots, v)
}
