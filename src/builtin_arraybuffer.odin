package day

import "base:intrinsics"
import "base:runtime"

@(private="file") SHARED_BY_PAGES :: 1 << 20
@(private="file") shared_block_size :: proc "contextless" (max_len: int) -> uint { return uint(size_of(Shared_Block) + max(max_len, 1)) }

shared_block_new :: proc "contextless" (len, max_len: int) -> ^Shared_Block {
	size := shared_block_size(max_len)
	raw := ([^]u8)(size < SHARED_BY_PAGES ? runtime.heap_alloc(int(size)) : rawptr(pages_map(size)))
	if raw == nil { return nil }
	block := (^Shared_Block)(raw)
	block.refs, block.len, block.max_len = 1, len, max_len
	block.data = raw[size_of(Shared_Block):]
	return block
}

shared_block_retain :: proc "contextless" (block: ^Shared_Block) { intrinsics.atomic_add(&block.refs, 1) }
shared_block_release :: proc "contextless" (block: ^Shared_Block) {
	if intrinsics.atomic_sub(&block.refs, 1) != 1 { return }
	waiters_orphan(block)
	size := shared_block_size(block.max_len)
	if size < SHARED_BY_PAGES { runtime.heap_free(block) } else { pages_unmap(uintptr(block), size) }
}

@(private="file")
shared_buffer_finalize :: proc "contextless" (vm: ^VM, c: ^Cell) {
	block := (^Array_Buffer)(c).shared
	if block == nil { return }
	gc_external(vm, -(^Array_Buffer)(c).cap)
	shared_block_release(block)
}

shared_buffer_from_block :: proc "contextless" (vm: ^VM, block: ^Shared_Block, growable: bool, proto: ^Object = nil) -> ^Array_Buffer {
	b := (^Array_Buffer)(new_object_kind(vm, .Shared_Array_Buffer, size_of(Array_Buffer), proto == nil ? vm.protos[.Shared_Array_Buffer] : proto))
	b.shared = block
	b.data = block.data
	b.len = intrinsics.atomic_load(&block.len)
	b.max_len, b.cap = block.max_len, b.len
	b.bflags = growable ? {.Shared, .Resizable} : {.Shared}
	gc_external(vm, b.len)
	gc_finalizer(vm, b, shared_buffer_finalize)
	return b
}

this_buffer :: proc "contextless" (vm: ^VM, this: Value, kind: Kind, method: string) -> (b: ^Array_Buffer, ok: bool) {
	if !is_kind(this, kind) {
		throw_type(vm, "%s.prototype.%s called on incompatible receiver", kind == .Array_Buffer ? "ArrayBuffer" : "SharedArrayBuffer", method)
		return nil, false
	}
	b = (^Array_Buffer)(as_cell(this))
	if kind == .Shared_Array_Buffer { buffer_sync(vm, b) }
	return b, true
}

@(private="file")
require_attached :: proc "contextless" (vm: ^VM, b: ^Array_Buffer) -> bool {
	if .Detached not_in b.bflags { return true }
	throw_type(vm, "Cannot perform the operation on a detached ArrayBuffer")
	return false
}

@(private="file")
require_mutable :: proc "contextless" (vm: ^VM, b: ^Array_Buffer) -> bool {
	if .Immutable not_in b.bflags { return true }
	throw_type(vm, "Cannot modify an immutable ArrayBuffer")
	return false
}

@(private="file")
max_length_option :: proc "contextless" (vm: ^VM, options: Value) -> (n: int, ok: bool) {
	if !is_object(options) { return -1, true }
	v := get(vm, options, vm.names.maxByteLength) or_return
	if v == UNDEFINED { return -1, true }
	i := to_index(vm, v) or_return
	return int(i), true
}

@(private="file")
construct_buffer :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int, kind: Proto) -> (res: Value, ok: bool) {
	n := to_index(vm, arg(args, argc, 0)) or_return
	max_len := max_length_option(vm, arg(args, argc, 1)) or_return
	len := int(n)
	if max_len >= 0 && len > max_len { return throw_range(vm, "Invalid array buffer max length") }
	proto := proto_from_ctor(vm, this, kind) or_return
	if kind == .Array_Buffer {
		b := buffer_new(vm, proto, len, max_len) or_return
		return from_cell(b), true
	}
	if max(len, max_len) > MAX_BUFFER_BYTES || !heap_admits(vm, len) || !finalizers_ready(vm) { return throw_range(vm, "Array buffer allocation failed") }
	block := shared_block_new(len, max(len, max_len))
	if block == nil { return throw_range(vm, "Array buffer allocation failed") }
	return from_cell(shared_buffer_from_block(vm, block, max_len >= 0, proto)), true
}

array_buffer_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return construct_buffer(vm, this, args, argc, .Array_Buffer) }
shared_buffer_construct :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return construct_buffer(vm, this, args, argc, .Shared_Array_Buffer) }

array_buffer_is_view :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) {
	v := arg(args, argc, 0)
	return from_bool(is_kind(v, .Typed_Array) || is_kind(v, .Data_View)), true
}

@(private="file")
Buffer_Query :: enum u8 { Byte_Length, Max_Byte_Length, Resizable, Detached, Immutable }

@(private="file")
buffer_getter :: proc "contextless" ($K: Kind, $Q: Buffer_Query, $NAME: string) -> Native_Fn {
	return proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
		b := this_buffer(vm, this, K, NAME) or_return
		when Q == .Byte_Length { return from_i64(i64(b.len)), true }
		else when Q == .Max_Byte_Length { return from_i64(i64(.Resizable in b.bflags ? b.max_len : b.len)), true }
		else when Q == .Resizable { return from_bool(.Resizable in b.bflags), true }
		else when Q == .Detached { return from_bool(.Detached in b.bflags), true }
		else { return from_bool(.Immutable in b.bflags), true }
	}
}

array_buffer_resize :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	b := this_buffer(vm, this, .Array_Buffer, "resize") or_return
	if .Resizable not_in b.bflags { return throw_type(vm, "ArrayBuffer.prototype.resize called on a fixed-length buffer") }
	n := to_index(vm, arg(args, argc, 0)) or_return
	require_attached(vm, b) or_return
	if int(n) > b.max_len { return throw_range(vm, "ArrayBuffer.prototype.resize: Invalid length parameter") }
	buffer_resize(vm, b, int(n)) or_return
	return UNDEFINED, true
}

shared_buffer_grow :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	b := this_buffer(vm, this, .Shared_Array_Buffer, "grow") or_return
	if .Resizable not_in b.bflags { return throw_type(vm, "SharedArrayBuffer.prototype.grow called on a fixed-length buffer") }
	n := to_index(vm, arg(args, argc, 0)) or_return
	want := int(n)
	for {
		current := intrinsics.atomic_load(&b.shared.len)
		if want > b.max_len || want < current { return throw_range(vm, "SharedArrayBuffer.prototype.grow: Invalid length parameter") }
		if !heap_admits(vm, want - b.cap) { return throw_range(vm, "Array buffer allocation failed") }
		if _, swapped := intrinsics.atomic_compare_exchange_strong(&b.shared.len, current, want); swapped { break }
	}
	buffer_sync(vm, b)
	return UNDEFINED, true
}

buffer_bounds :: proc "contextless" (vm: ^VM, args: [^]Value, argc: int, len: int) -> (first, final: int, ok: bool) {
	from := relative_index(vm, arg(args, argc, 0), i64(len), 0) or_return
	to := relative_index(vm, arg(args, argc, 1), i64(len), i64(len)) or_return
	return int(from), int(to), true
}

@(private="file")
slice_buffer :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int, kind: Kind) -> (res: Value, ok: bool) {
	b := this_buffer(vm, this, kind, "slice") or_return
	require_attached(vm, b) or_return
	first, final := buffer_bounds(vm, args, argc, b.len) or_return
	n := max(final - first, 0)
	default_ctor := vm.ctors[kind == .Array_Buffer ? .Array_Buffer : .Shared_Array_Buffer]
	ctor := species_constructor(vm, b, default_ctor) or_return
	out: ^Array_Buffer
	if ctor == default_ctor && kind == .Array_Buffer {
		out = buffer_new(vm, vm.protos[.Array_Buffer], n, zeroed = final > b.len) or_return
	} else {
		v := construct(vm, from_cell(ctor), from_cell(ctor), from_i64(i64(n))) or_return
		out = this_buffer(vm, v, kind, "slice") or_return
		require_attached(vm, out) or_return
		require_mutable(vm, out) or_return
		if out == b || (kind == .Shared_Array_Buffer && out.shared == b.shared) { return throw_type(vm, "ArrayBuffer subclass returned this from species constructor") }
		if out.len < n { return throw_type(vm, "Species constructor returned a too small ArrayBuffer") }
	}
	require_attached(vm, b) or_return
	if first < b.len { intrinsics.mem_copy(out.data, b.data[first:], min(n, b.len - first)) }
	return from_cell(out), true
}

array_buffer_slice :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return slice_buffer(vm, this, args, argc, .Array_Buffer) }
shared_buffer_slice :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return slice_buffer(vm, this, args, argc, .Shared_Array_Buffer) }

array_buffer_slice_to_immutable :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (res: Value, ok: bool) {
	b := this_buffer(vm, this, .Array_Buffer, "sliceToImmutable") or_return
	require_attached(vm, b) or_return
	first, final := buffer_bounds(vm, args, argc, b.len) or_return
	n := max(final - first, 0)
	require_attached(vm, b) or_return
	if b.len < final { return throw_range(vm, "ArrayBuffer was resized during sliceToImmutable") }
	out := buffer_new(vm, vm.protos[.Array_Buffer], n, zeroed = false) or_return
	intrinsics.mem_copy_non_overlapping(out.data, b.data[first:], n)
	out.bflags += {.Immutable}
	return from_cell(out), true
}

@(private="file")
Transfer_Mode :: enum u8 { Preserve, Fixed, Immutable }

buffer_steal :: proc "contextless" (vm: ^VM, b: ^Array_Buffer, len: int) -> ^Array_Buffer {
	out := buffer_new_empty(vm, vm.protos[.Array_Buffer])
	out.data, out.store = b.data, b.store
	out.len, out.cap, out.max_len = len, b.cap, len
	barrier(vm, out, from_cell(out.store))
	if len < b.len { intrinsics.mem_zero(out.data[len:], b.len - len) }
	return out
}

@(private="file")
transfer :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int, mode: Transfer_Mode, method: string) -> (res: Value, ok: bool) {
	b := this_buffer(vm, this, .Array_Buffer, method) or_return
	len := b.len
	if v := arg(args, argc, 0); v != UNDEFINED { len = int(to_index(vm, v) or_return) }
	require_attached(vm, b) or_return
	require_mutable(vm, b) or_return
	keep := mode == .Preserve && .Resizable in b.bflags
	if len > MAX_BUFFER_BYTES || (keep && len > b.max_len) { return throw_range(vm, "Array buffer allocation failed") }
	out: ^Array_Buffer
	if len <= b.cap && len >= b.cap / 2 {
		out = buffer_steal(vm, b, len)
	} else {
		out = buffer_new(vm, vm.protos[.Array_Buffer], len, -1, false) or_return
		kept := min(len, b.len)
		intrinsics.mem_copy_non_overlapping(out.data, b.data, kept)
		intrinsics.mem_zero(out.data[kept:], len - kept)
	}
	if keep {
		out.max_len = b.max_len
		out.bflags += {.Resizable}
	}
	if mode == .Immutable { out.bflags += {.Immutable} }
	buffer_detach(vm, b)
	return from_cell(out), true
}

array_buffer_transfer :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return transfer(vm, this, args, argc, .Preserve, "transfer") }
array_buffer_transfer_fixed :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return transfer(vm, this, args, argc, .Fixed, "transferToFixedLength") }
array_buffer_transfer_immutable :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { return transfer(vm, this, args, argc, .Immutable, "transferToImmutable") }

@(private = "file")
build_array_buffer_ctor :: proc "contextless" (vm: ^VM, o: ^Object) {
	ctor_open(vm, o, 2)
	def_fn(vm, o, "isView", 1, array_buffer_is_view)
	def_species(vm, o)
}

@(private = "file")
build_array_buffer_proto :: proc "contextless" (vm: ^VM, o: ^Object) {
	proto_open(vm, o, 12)
	def_getter(vm, o, "byteLength", buffer_getter(.Array_Buffer, .Byte_Length, "byteLength"))
	def_getter(vm, o, "maxByteLength", buffer_getter(.Array_Buffer, .Max_Byte_Length, "maxByteLength"))
	def_getter(vm, o, "resizable", buffer_getter(.Array_Buffer, .Resizable, "resizable"))
	def_getter(vm, o, "detached", buffer_getter(.Array_Buffer, .Detached, "detached"))
	def_getter(vm, o, "immutable", buffer_getter(.Array_Buffer, .Immutable, "immutable"))
	def_fn(vm, o, "slice", 2, array_buffer_slice)
	def_fn(vm, o, "resize", 1, array_buffer_resize)
	def_fn(vm, o, "transfer", 0, array_buffer_transfer)
	def_fn(vm, o, "transferToFixedLength", 0, array_buffer_transfer_fixed)
	def_fn(vm, o, "transferToImmutable", 0, array_buffer_transfer_immutable)
	def_fn(vm, o, "sliceToImmutable", 2, array_buffer_slice_to_immutable)
	def_tag(vm, o, "ArrayBuffer")
}

@(private = "file")
build_shared_buffer_ctor :: proc "contextless" (vm: ^VM, o: ^Object) {
	ctor_open(vm, o, 1)
	def_species(vm, o)
}

@(private = "file")
build_shared_buffer_proto :: proc "contextless" (vm: ^VM, o: ^Object) {
	proto_open(vm, o, 6)
	def_getter(vm, o, "byteLength", buffer_getter(.Shared_Array_Buffer, .Byte_Length, "byteLength"))
	def_getter(vm, o, "maxByteLength", buffer_getter(.Shared_Array_Buffer, .Max_Byte_Length, "maxByteLength"))
	def_getter(vm, o, "growable", buffer_getter(.Shared_Array_Buffer, .Resizable, "growable"))
	def_fn(vm, o, "slice", 2, shared_buffer_slice)
	def_fn(vm, o, "grow", 1, shared_buffer_grow)
	def_tag(vm, o, "SharedArrayBuffer")
}

init_array_buffer :: proc(vm: ^VM) {
	gc_hooks(vm, .Array_Buffer, {trace = buffer_trace})
	gc_hooks(vm, .Shared_Array_Buffer, {trace = buffer_trace})
	gc_hooks(vm, .Typed_Array, {trace = view_trace})
	gc_hooks(vm, .Data_View, {trace = view_trace})
	object_lazy(vm, vm.protos[.Object], build_array_buffer_proto, .Array_Buffer)
	ctor_global(vm, .Array_Buffer, "ArrayBuffer", 1, nil, array_buffer_construct, build_array_buffer_ctor)
	object_lazy(vm, vm.protos[.Object], build_shared_buffer_proto, .Shared_Array_Buffer)
	ctor_global(vm, .Shared_Array_Buffer, "SharedArrayBuffer", 1, nil, shared_buffer_construct, build_shared_buffer_ctor)
}
