package day

// Heap cell layouts. Every GC allocation starts with an 8-byte Cell header, is 16-byte
// aligned and NEVER moves. See docs/ARCHITECTURE.md.

Kind :: enum u8 {
	Free = 0,
	// internal cells (never a JS-visible value)
	Shape, Aux, Box, Code, Prop_Table, Internal,
	// primitives
	String, Symbol, BigInt,
	// objects: kind >= .Object
	Object,          // plain object / class instance: the only kind with inline slots
	Array,
	// functions: contiguous
	Function, Native_Function, Bound_Function,
	Error, Boolean, Number, String_Object, Symbol_Object, BigInt_Object,
	Arguments, Date, RegExp, Map, Set, Weak_Map, Weak_Set, Weak_Ref, Finalization_Registry,
	Array_Buffer, Shared_Array_Buffer, Typed_Array, Data_View,
	Promise, Generator, Async_Generator, Proxy, Global, Module_Namespace,
	Iterator, // builtin iterators (array/map/set/string/regexp/iterator-helper), subkind in payload
	Host,
}

Flag :: enum u8 {
	// objects
	Non_Extensible,  // preventExtensions
	Slow_Elements,   // indexed access may NOT use bf directly (sparse, frozen, accessors, typed array, proxy, string object...)
	Callable,
	Constructor,
	Exotic,          // named property get/set must go through the exotic path (Proxy, Global, Module_Namespace, String_Object, Typed_Array, mapped Arguments, lazy function props)
	Is_Proto,        // used as a prototype by something
	Proto_Cached,    // an IC cached a lookup through this object: structural change => vm.proto_epoch += 1
	Class_Ctor,      // [[Call]] throws
}
// The same 8 bits, for strings.
STR_LATIN1 :: u8(1)  // payload is u8 code units, else u16
STR_ATOM   :: u8(2)  // interned; pointer-equal iff string-equal
STR_ROPE   :: u8(4)  // payload is (left, right)
STR_SLICE  :: u8(8)  // payload is (parent flat string, start offset in units)
STR_HASHED :: u8(16) // header.shape holds the hash
STR_NOT_INDEX :: u8(32) // known not to be a canonical array index

Cell :: struct {
	shape: u32,          // objects: Shape_Id. strings: hash. others: private use
	kind:  Kind,
	flags: bit_set[Flag; u8],
	gc:    u8,           // owned by heap.odin. bit0 = old&marked ("black"): stores need the write barrier
	aux:   u8,           // objects: inline slot capacity. others: private use
}
#assert(size_of(Cell) == 8)

GC_BLACK :: u8(1)

Shape_Id :: distinct u32 // compressed ^Shape: heap_base + id*16. 0 = none

// 16-byte header, then `cell.aux` inline Value slots (kind == .Object only).
//
// bf ("butterfly") points at element 0 of the indexed storage:
//     bf[i]        i <  hdr.len : dense element, EMPTY = hole
//     bf[-1]       Elem_Hdr{len, cap}; for arrays len IS the JS length
//     bf[-2 - j]   out-of-line named property j (slot number = inline_cap + j)
// It is never nil: objects without storage point at the static EMPTY_BF (len = cap = 0).
// It may point inside the object's own cell (array literals allocated in one piece).
Object :: struct {
	using cell: Cell,
	bf:         [^]Value,
}
#assert(size_of(Object) == 16)
Elem_Hdr :: struct { len, cap: u32 }

obj_inline :: #force_inline proc "contextless" (o: ^Object) -> [^]Value { return ([^]Value)(uintptr(o) + size_of(Object)) }
elem_hdr   :: #force_inline proc "contextless" (o: ^Object) -> ^Elem_Hdr { return (^Elem_Hdr)(uintptr(o.bf) - 8) }

// Property key: an atom (^String with STR_ATOM) or ^Symbol pointer, or TAG_INT|u32 for array
// indices 0..=2^32-2. Canonical numeric strings are ALWAYS represented as index keys.
Key :: distinct u64
key_is_index :: #force_inline proc "contextless" (k: Key) -> bool { return u64(k) >= TAG_INT }
key_index    :: #force_inline proc "contextless" (k: Key) -> u32 { return u32(k) }
key_from_index :: #force_inline proc "contextless" (i: u32) -> Key { return Key(TAG_INT | u64(i)) }
key_is_symbol :: #force_inline proc "contextless" (k: Key) -> bool { return !key_is_index(k) && (^Cell)(uintptr(k)).kind == .Symbol }

Prop_Attr :: enum u8 { Writable, Enumerable, Configurable, Accessor }
Prop_Attrs :: bit_set[Prop_Attr; u8]
ATTR_DEFAULT :: Prop_Attrs{.Writable, .Enumerable, .Configurable}
ATTR_HIDDEN  :: Prop_Attrs{.Writable, .Configurable} // builtin methods

// 16 bytes + inline payload: latin1/utf16 units, or Str_Rope, or Str_Slice.
String :: struct {
	using cell: Cell,
	len: u32,
	idx: u32, // cached array index if known (atoms), else NO_INDEX
}
NO_INDEX :: max(u32)
Str_Rope  :: struct { left, right: ^String }
Str_Slice :: struct { parent: ^String, start: u64 }
#assert(size_of(String) == 16)

Symbol :: struct { using cell: Cell, desc: Value /* string or UNDEFINED */ }

// Sign-magnitude, little-endian 64-bit limbs, no leading zero limbs. aux = 1 if negative.
BigInt :: struct { using cell: Cell, n: u32, _: u32 /* followed by n u64 limbs */ }

Box :: struct { using cell: Cell, value: Value }

// Accessor property slots hold a pointer to this (kind .Internal).
Accessor :: struct { using cell: Cell, get, set: Value }

Function :: struct {
	using obj: Object,
	code:  ^Code,
	home:  ^Object, // [[HomeObject]] for super, or nil
	// followed by code.n_upvals Values: ^Box for by-reference captures, plain value for by-value captures
}
fn_upvals :: #force_inline proc "contextless" (f: ^Function) -> [^]Value { return ([^]Value)(uintptr(f) + size_of(Function)) }

// Builtins. `this` is new.target when invoked through `construct`.
// Pointers to GC cells may be kept freely in locals: the native stack is scanned conservatively.
// NEVER keep the only reference to a cell in malloc'd / Odin-allocator memory.
Native_Fn :: #type proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool)
Native_Function :: struct {
	using obj: Object,
	call:      Native_Fn,
	construct: Native_Fn, // nil if not a constructor
	name:      ^String,
	length:    u16,
	intrinsic: Intrinsic, // interpreter fast paths key off this
	data:      [2]Value,  // closure data for builtins such as promise resolvers; read with vm.callee
}
Intrinsic :: enum u16 { None, /* extend at the end, owner: interp */ }

// Object + one primitive/payload value (Number, String_Object, Boolean, Symbol_Object, BigInt_Object, Date...)
Wrapper :: struct { using obj: Object, value: Value }
