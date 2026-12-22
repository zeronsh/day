package day

fn_materialize :: proc "contextless" (vm: ^VM, o: ^Object) {
	if .Exotic not_in o.flags { return }
	o.flags -= {.Exotic}
	#partial switch o.kind {
	case .Native_Function:
		f := (^Native_Function)(o)
		put(vm, o, vm.names.length, from_int(i32(f.length)), {.Configurable})
		put(vm, o, vm.names.name, from_cell(f.name), {.Configurable})
	case .Function:
		code := (^Function)(o).code
		put(vm, o, vm.names.length, from_int(i32(code.length)), {.Configurable})
		name := code.name
		if name == nil { name = empty_string(vm) }
		put(vm, o, vm.names.name, from_cell(name), {.Configurable})
		if .Class_Ctor in code.cflags { return }
		if .Generator in code.cflags {
			proto := vm.protos[.Async in code.cflags ? .Async_Generator : .Generator]
			put(vm, o, vm.names.prototype, from_cell(new_object(vm, proto, 0)), {.Writable})
		} else if .Constructor in o.flags {
			proto := new_object(vm, vm.protos[.Object])
			put(vm, proto, vm.names.constructor, from_cell(o), ATTR_HIDDEN)
			put(vm, o, vm.names.prototype, from_cell(proto), {.Writable})
		}
	}
}
