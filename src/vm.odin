package day

import "base:runtime"

Proto :: enum u8 {
	Object, Function, Array, String, Number, Boolean, Symbol, BigInt, Error, Type_Error, Range_Error, Syntax_Error,
	Reference_Error, Eval_Error, URI_Error, Aggregate_Error, Iterator, Array_Iterator, String_Iterator, Map_Iterator,
	Set_Iterator, RegExp_String_Iterator, Iterator_Helper, Wrap_For_Iterator, Async_Iterator, Async_From_Sync_Iterator,
	Generator_Function, Generator, Async_Function, Async_Generator_Function, Async_Generator, Promise, RegExp, Date, Map, Set,
	Weak_Map, Weak_Set, Weak_Ref, Finalization_Registry, Array_Buffer, Shared_Array_Buffer, Typed_Array, Int8, Uint8, Uint8_Clamped,
	Int16, Uint16, Int32, Uint32, Float16, Float32, Float64, BigInt64, BigUint64, Data_View, Suppressed_Error, Disposable_Stack, Async_Disposable_Stack,
}

VM :: struct {
	stack_limit: [^]Value,
	base:        [^]Value,
	pc:          [^]Ins,
	top:         [^]Value,
	argc:        int,
	callee:      ^Object,
	new_target:  Value,
	exception:   Value,
	proto_epoch: u32,
	global:      ^Object,
	disp:        ^[256]Op_Handler,
	stack:       []Value,
	heap:        Heap,
	atoms:       Atom_Table,
	names:       Names,
	shapes:      Shape_State,
	protos:      [Proto]^Object,
	ctors:       [Proto]^Object,
	jobs:        Job_Queue,
	modules:     Module_State,
	interp:      Interp_State,
	builtins:    Builtin_State,
	regexp:      Re_Context,
	compiler:    Compile_Cache,
	ctx:         runtime.Context,
	native_limit: uintptr,
	host:        rawptr,
	zone:        Zone_Cache,
	memory:      Memory_State,
	embed:       Embed,
}
