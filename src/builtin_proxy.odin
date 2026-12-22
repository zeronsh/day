package day

proxy_create :: proc "contextless" (vm: ^VM, target, handler: Value) -> (p: ^Proxy, ok: bool) {
	if !is_object(target) || !is_object(handler) {
		throw_type(vm, "Cannot create proxy with a non-object as target or handler")
		return
	}
	p = cast(^Proxy)new_object_kind(vm, .Proxy, size_of(Proxy), nil)
	p.target, p.handler = as_object(target), as_object(handler)
	p.flags += {.Exotic, .Slow_Elements} + (p.target.flags & {.Callable, .Constructor})
	if is_constructor(target) { p.flags += {.Constructor} }
	return p, true
}

proxy_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	p := proxy_create(vm, arg(args, argc, 0), arg(args, argc, 1)) or_return
	return from_cell(p), true
}

proxy_revoke :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	f := (^Native_Function)(vm.callee)
	if is_object(f.data[0]) {
		p := (^Proxy)(as_object(f.data[0]))
		f.data[0] = NULL
		p.target, p.handler = nil, nil
	}
	return UNDEFINED, true
}

proxy_revocable :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	p := proxy_create(vm, arg(args, argc, 0), arg(args, argc, 1)) or_return
	revoke := native_alloc(vm, empty_string(vm), 0, proxy_revoke)
	revoke.data[0] = from_cell(p)
	out := new_object(vm, vm.protos[.Object])
	put(vm, out, vm.names.proxy, from_cell(p))
	put(vm, out, vm.names.revoke, from_cell(revoke))
	return from_cell(out), true
}

@(private = "file")
build_proxy_ctor :: proc "contextless" (vm: ^VM, o: ^Object) {
	ctor_open(vm, o, 1)
	def_fn(vm, o, "revocable", 2, proxy_revocable)
}

init_proxy :: proc(vm: ^VM) {
	f := native_lazy(vm, (^String)(uintptr(atom(vm, "Proxy"))), 2, nil, proxy_construct, vm.protos[.Function], build_proxy_ctor)
	def_value(vm, vm.global, "Proxy", from_cell(f))
}
