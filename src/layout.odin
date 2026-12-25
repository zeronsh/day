package day

Kind :: enum u8 {
	Free = 0,

	Shape, Aux, Box, Code, Prop_Table, Internal, Bytes, Sparse, Retired_Table,

	String, Symbol, BigInt,

	Object,
	Array,

	Function, Native_Function, Bound_Function,
	Error, Boolean, Number, String_Object, Symbol_Object, BigInt_Object,
	Arguments, Date, RegExp, Map, Set, Weak_Map, Weak_Set, Weak_Ref, Finalization_Registry,
	Array_Buffer, Shared_Array_Buffer, Typed_Array, Data_View,
	Promise, Generator, Async_Generator, Proxy, Global, Module_Namespace,
	Iterator, Disposable_Stack, Raw_JSON,
	Host,
}

Flag :: enum u8 {
	Slow_Elements,
	Class_Ctor,
	Non_Extensible,
	Callable,
	Constructor,
	Exotic,
	Is_Proto,
	Proto_Cached,
}

STR_LATIN1 :: u8(1)
STR_ATOM   :: u8(2)
STR_ROPE   :: u8(4)
STR_SLICE  :: u8(8)
STR_HASHED :: u8(16)
STR_NOT_INDEX :: u8(32)

Cell :: struct {
	shape: u32,
	kind:  Kind,
	flags: bit_set[Flag; u8],
	gc:    u8,
	aux:   u8,
}
#assert(size_of(Cell) == 8)

GC_BLACK :: u8(1)
GC_CARDED :: u8(4)
GC_CELLS :: u8(8)
GC_PENDING :: u8(16)

Shape_Id :: distinct u32

Object :: struct {
	using cell: Cell,
	bf:         [^]Value,
}
#assert(size_of(Object) == 16)
Elem_Hdr :: struct { len, cap: u32 }

obj_inline :: #force_inline proc "contextless" (o: ^Object) -> [^]Value { return ([^]Value)(uintptr(o) + size_of(Object)) }
elem_hdr   :: #force_inline proc "contextless" (o: ^Object) -> ^Elem_Hdr { return (^Elem_Hdr)(uintptr(o.bf) - 8) }

Key :: distinct u64
key_is_index :: #force_inline proc "contextless" (k: Key) -> bool { return u64(k) >= TAG_INT }
key_index    :: #force_inline proc "contextless" (k: Key) -> u32 { return u32(k) }
key_from_index :: #force_inline proc "contextless" (i: u32) -> Key { return Key(TAG_INT | u64(i)) }
PRIVATE_SYMBOL :: u8(2)
key_is_private :: #force_inline proc "contextless" (k: Key) -> bool { return key_is_symbol(k) && (^Cell)(uintptr(k)).aux == PRIVATE_SYMBOL }
key_is_symbol :: #force_inline proc "contextless" (k: Key) -> bool { return !key_is_index(k) && (^Cell)(uintptr(k)).kind == .Symbol }

Prop_Attr :: enum u8 { Writable, Enumerable, Configurable, Accessor }
Prop_Attrs :: bit_set[Prop_Attr; u8]
ATTR_DEFAULT :: Prop_Attrs{.Writable, .Enumerable, .Configurable}
ATTR_HIDDEN  :: Prop_Attrs{.Writable, .Configurable}

String :: struct {
	using cell: Cell,
	len: u32,
	idx: u32,
}
NO_INDEX :: max(u32)
Str_Rope  :: struct { left, right: ^String }
Str_Slice :: struct { parent: ^String, start: u64 }
#assert(size_of(String) == 16)

Symbol :: struct { using cell: Cell, desc: Value  }

BigInt :: struct { using cell: Cell, n: u32, _: u32  }

Box :: struct { using cell: Cell, value: Value }

Accessor :: struct { using cell: Cell, get, set: Value }

Function :: struct {
	using obj: Object,
	code:  ^Code,
	home:  ^Object,

}
fn_upvals :: #force_inline proc "contextless" (f: ^Function) -> [^]Value { return ([^]Value)(uintptr(f) + size_of(Function)) }

Native_Fn :: #type proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool)
Native_Function :: struct {
	using obj: Object,
	call:      Native_Fn,
	construct: Native_Fn,
	name:      ^String,
	length:    u16,
	intrinsic: Intrinsic,
	data:      [2]Value,
}
Intrinsic :: enum u16 {
	None, Generator_Next, Fn_Call, Fn_Apply,
	Math_Abs, Math_Ceil, Math_Floor, Math_Round, Math_Trunc, Math_Sqrt, Math_Sign, Math_Fround,
	Math_Min, Math_Max, Math_Imul, Math_Clz32,
	Array_Push, Array_Pop, Array_Is_Array, Char_Code_At, Code_Point_At, Char_At, From_Char_Code,
	Regexp_Exec, Regexp_Test, String_Match,
	Map_Get, Map_Has, Map_Set, Map_Delete, Set_Has, Set_Add, Set_Delete, Weak_Map_Get, Weak_Map_Has, Weak_Set_Has,
	Array_For_Each, Array_Map, Array_Filter, Array_Some, Array_Every, Array_Find, Array_Find_Index, Array_Reduce,
	Loop_For_Each, Loop_Map, Loop_Filter, Loop_Some, Loop_Every, Loop_Find, Loop_Find_Index, Loop_Reduce,
}

Wrapper :: struct { using obj: Object, value: Value }

Proxy :: struct { using obj: Object, target, handler: ^Object }

Bound_Function :: struct { using obj: Object, target: ^Object, this: Value, name: ^String, length: Value, n_args: int }
bound_args :: #force_inline proc "contextless" (f: ^Bound_Function) -> [^]Value { return ([^]Value)(uintptr(f) + size_of(Bound_Function)) }

Iterator_Kind :: enum u8 {
	Array_Keys, Array_Values, Array_Entries,
	Map_Keys, Map_Values, Map_Entries, Set_Values, Set_Entries,
	String, RegExp_String,
	Async_From_Sync, Wrap, Helper_Map, Helper_Filter, Helper_Take, Helper_Drop, Helper_Flat_Map, Helper_Concat, Helper_Zip, Helper_Chunks, Helper_Windows, Helper_Windows_Partial,
}
Builtin_Iterator :: struct {
	using obj: Object,
	sub:   Iterator_Kind,
	state: u8,
	index: i64,
	a, b, c: Value,
}

Arguments :: struct { using obj: Object, n_mapped: int }
arguments_boxes :: #force_inline proc "contextless" (a: ^Arguments) -> [^]^Box { return ([^]^Box)(uintptr(a) + size_of(Arguments)) }

Gen_State :: enum u8 { Start, Suspended, Running, Draining, Done }
Gen_Wait :: enum u8 { None, Hold, Await, Yield, Return, Drain, Returned, Thrown, Handed }
Gen_Resume :: enum u8 { Next, Throw, Return }
Generator :: struct {
	using obj: Object,
	pc:        [^]Ins,
	callee:    ^Function,
	n_regs:    u32,
	state:     Gen_State,
	wait:      Gen_Wait,
	raw:       bool,
	next:      ^Cell,
	owner:     ^Cell,
}
gen_regs :: #force_inline proc "contextless" (g: ^Generator) -> [^]Value { return ([^]Value)(uintptr(g) + size_of(Generator)) }

Gen_Request :: struct { using cell: Cell, next: ^Gen_Request, value: Value, promise: ^Promise }
#assert(size_of(Gen_Request) == 32)

Promise_State :: enum u8 { Pending, Fulfilled, Rejected }
Promise :: struct {
	using obj: Object,
	value:     Value,
	state:     Promise_State,
	handled:   bool,
}
#assert(size_of(Promise) == 32)

Capability :: struct { using cell: Cell, promise, resolve, reject: Value }
#assert(size_of(Capability) == 32)

Reaction_Fn :: #type proc "contextless" (vm: ^VM, r: ^Reaction, v: Value, rejected: bool) -> bool
Reaction :: struct { using cell: Cell, next: ^Cell, target: ^Cell, fn: Reaction_Fn, a, b: Value }
#assert(size_of(Reaction) == 48)
