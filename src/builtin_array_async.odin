package day

import "core:strings"

FROM_ASYNC_SOURCE :: `(function (asyncIterator, iterator, apply, isConstructor, toObject, lengthOf, define, requireCallable, newArray) {
"use strict";
return async function (C, items, mapper, thisArg) {
	const mapping = mapper !== undefined;
	if (mapping) requireCallable(mapper);
	let method = items[asyncIterator], source;
	if (method !== undefined && method !== null) {
		requireCallable(method);
		source = { __proto__: null, [asyncIterator]: () => apply(method, items) };
	} else {
		method = items[iterator];
		if (method !== undefined && method !== null) {
			requireCallable(method);
			source = { __proto__: null, [iterator]: () => apply(method, items) };
		}
	}
	let k = 0, result;
	if (source !== undefined) {
		result = isConstructor(C) ? new C() : newArray(0);
		for await (let value of source) {
			if (mapping) value = await apply(mapper, thisArg, value, k);
			define(result, k, value);
			k++;
		}
	} else {
		const list = toObject(items), length = lengthOf(list);
		result = isConstructor(C) ? new C(length) : newArray(length);
		for (; k < length; k++) {
			let value = await list[k];
			if (mapping) value = await apply(mapper, thisArg, value, k);
			define(result, k, value);
		}
	}
	result.length = k;
	return result;
};
})`

@(private="file")
helper_apply :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return call(vm, args[0], args[1], ..args[2:argc]) }

@(private="file")
helper_is_constructor :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return from_bool(is_constructor(args[0])), true }

@(private="file")
helper_to_object :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	o := to_object(vm, args[0]) or_return
	return from_cell(o), true
}

@(private="file")
helper_length_of :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	n := length_of(vm, as_object(args[0])) or_return
	return from_i64(n), true
}

@(private="file")
helper_define :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	create_data(vm, as_object(args[0]), index_key(vm, i64(as_num(args[1]))), args[2]) or_return
	return UNDEFINED, true
}

@(private="file")
helper_require_callable :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	require_callable(vm, args[0]) or_return
	return UNDEFINED, true
}

@(private="file")
helper_new_array :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	a := array_with_length(vm, i64(as_num(args[0]))) or_return
	return from_cell(a), true
}

@(private="file")
from_async_function :: proc "contextless" (vm: ^VM) -> (fn: Value, ok: bool) {
	if vm.builtins.array_from_async != nil { return from_cell(vm.builtins.array_from_async), true }
	context = vm.ctx
	code := compile_source(vm, "Array.fromAsync", strings.clone(FROM_ASYNC_SOURCE), {goal = .Eval}, true) or_return
	factory := call(vm, from_cell(new_closure(vm, code)), UNDEFINED) or_return
	helpers := new_array(vm, 0)
	array_push(vm, helpers, Value(vm.names.Symbol_asyncIterator))
	array_push(vm, helpers, Value(vm.names.Symbol_iterator))
	for helper in ([?]Native_Fn{helper_apply, helper_is_constructor, helper_to_object, helper_length_of, helper_define, helper_require_callable, helper_new_array}) {
		array_push(vm, helpers, from_cell(native_alloc(vm, empty_string(vm), 0, helper)))
	}
	fn = call(vm, factory, UNDEFINED, ..elements(helpers)) or_return
	vm.builtins.array_from_async = as_object(fn)
	return fn, true
}

array_from_async :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	fn := from_async_function(vm) or_return
	return call(vm, fn, UNDEFINED, this, arg(args, argc, 0), arg(args, argc, 1), arg(args, argc, 2))
}
