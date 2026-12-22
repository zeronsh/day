package day

import "base:runtime"

Proto :: enum u8 { // vm.protos[...]: intrinsic prototype objects; also indexes vm.ctors
	Object, Function, Array, String, Number, Boolean, Symbol, BigInt, Error, Type_Error, Range_Error, Syntax_Error,
	Reference_Error, Eval_Error, URI_Error, Aggregate_Error, Iterator, Array_Iterator, String_Iterator, Map_Iterator,
	Set_Iterator, RegExp_String_Iterator, Iterator_Helper, Wrap_For_Iterator, Async_Iterator, Async_From_Sync_Iterator,
	Generator_Function, Generator, Async_Function, Async_Generator_Function, Async_Generator, Promise, RegExp, Date, Map, Set,
	Weak_Map, Weak_Set, Weak_Ref, Finalization_Registry, Array_Buffer, Shared_Array_Buffer, Typed_Array, Int8, Uint8, Uint8_Clamped,
	Int16, Uint16, Int32, Uint32, Float16, Float32, Float64, BigInt64, BigUint64, Data_View, Suppressed_Error, Disposable_Stack, Async_Disposable_Stack,
}


VM :: struct {
	// interpreter-hot
	stack_limit: [^]Value,
	base:        [^]Value, // synced before runtime calls
	pc:          [^]Ins,   // synced before runtime calls (points after word 0 of the current instruction)
	top:         [^]Value, // first free stack slot while native/runtime code runs
	argc:        int,      // argc of the most recent call; read by CreateArgs/CreateRest prologues only
	callee:      ^Object,  // running native function
	new_target:  Value,    // valid inside Native_Function.construct
	exception:   Value,    // EMPTY if none
	proto_epoch: u32,
	global:      ^Object,
	disp:        ^[256]rawptr, // dispatch table; per VM and writable (tiering/interrupt hook)
	stack:       []Value,
	heap:        Heap,
	atoms:       Atom_Table,
	names:       Names,
	shapes:      Shape_State,
	protos:      [Proto]^Object,
	ctors:       [Proto]^Object,
	jobs:        Job_Queue,
	interp:      Interp_State,
	builtins:    Builtin_State,
	ctx:         runtime.Context, // `context = vm.ctx` inside contextless procs that need core: libraries
	native_limit: uintptr,        // native stack address below which we throw RangeError
	host:        rawptr,
}

// Pre-interned atoms: vm.names.length etc. Extend freely; init_names fills by field name
// (a trailing underscore is stripped, `Symbol_x` fields are well-known symbols).
