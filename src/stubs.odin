package day

@(private) todo :: proc "contextless" (what: string, loc := #caller_location) -> ! { panic_contextless(what, loc) }

Heap :: struct { base: uintptr, bytes: int }
heap_init :: proc(vm: ^VM) { todo("heap") }

alloc :: #force_inline proc "contextless" (vm: ^VM, size: int, kind: Kind) -> ^Cell { todo("alloc") }
gc_collect :: proc "contextless" (vm: ^VM, full: bool) { todo("gc") }

barrier :: #force_inline proc "contextless" (vm: ^VM, owner: ^Cell, v: Value) { todo("barrier") }

gc_external :: proc "contextless" (vm: ^VM, delta: int) { todo("gc_external") }

Shape_State :: struct { _: int }
EMPTY_BF: [2]Value
alloc_fast :: #force_inline proc "contextless" (vm: ^VM, size: int, kind: Kind) -> ^Cell { return nil }
shape_find :: proc "contextless" (vm: ^VM, id: Shape_Id, key: Key) -> (slot: int, attrs: Prop_Attrs, found: bool) { todo("shape_find") }
shape_add :: proc "contextless" (vm: ^VM, id: Shape_Id, key: Key, attrs: Prop_Attrs) -> (next: Shape_Id, slot: int, needs_storage: bool) { todo("shape_add") }
shape_proto :: proc "contextless" (vm: ^VM, id: Shape_Id) -> ^Object { todo("shape_proto") }
shape_for :: proc "contextless" (vm: ^VM, proto: ^Object, inline_cap: int) -> Shape_Id { todo("shape_for") }
shape_is_live :: proc "contextless" (vm: ^VM, id: Shape_Id) -> bool { todo("shape_is_live") }
slot_ptr :: #force_inline proc "contextless" (o: ^Object, slot: int) -> ^Value { cap := int(o.aux); return slot < cap ? &obj_inline(o)[slot] : ([^]Value)(uintptr(o.bf) - uintptr(16 + 8 * (slot - cap))) }
indexed_protos :: #force_inline proc "contextless" (vm: ^VM) -> bool { return true }
global_box :: proc "contextless" (vm: ^VM, key: Key) -> (box: ^Box, writable: bool) { todo("global_box") }
mark_proto_cached :: proc "contextless" (vm: ^VM, o: ^Object) { todo("mark_proto_cached") }
shapes_init :: proc(vm: ^VM) { todo("shapes") }
new_object :: proc "contextless" (vm: ^VM, proto: ^Object, inline_cap := 4) -> ^Object { todo("new_object") }

new_object_kind :: proc "contextless" (vm: ^VM, kind: Kind, size: int, proto: ^Object) -> ^Object { todo("new_object_kind") }
new_array :: proc "contextless" (vm: ^VM, len: u32, cap: u32 = 0) -> ^Object { todo("new_array") }
new_array_from :: proc "contextless" (vm: ^VM, vals: []Value) -> ^Object { todo("new_array_from") }
array_push :: proc "contextless" (vm: ^VM, a: ^Object, v: Value) { todo("array_push") }
Own_Prop :: struct { attrs: Prop_Attrs, value: Value  , found: bool }
obj_proto :: proc "contextless" (vm: ^VM, o: ^Object) -> ^Object { todo("obj_proto") }

get_prototype_of :: proc "contextless" (vm: ^VM, o: ^Object) -> (^Object, bool) { todo("get_prototype_of") }
set_prototype_of :: proc "contextless" (vm: ^VM, o: ^Object, p: ^Object) -> (changed: bool, ok: bool) { todo("set_prototype_of") }
is_extensible :: proc "contextless" (vm: ^VM, o: ^Object) -> (bool, bool) { todo("is_extensible") }
prevent_extensions :: proc "contextless" (vm: ^VM, o: ^Object) -> (done: bool, ok: bool) { todo("prevent_extensions") }
get_own :: proc "contextless" (vm: ^VM, o: ^Object, key: Key) -> (Own_Prop, bool) { todo("get_own") }

Prop_Desc :: struct { mask, attrs: Prop_Attrs, value, get, set: Value }
define_own :: proc "contextless" (vm: ^VM, o: ^Object, key: Key, d: Prop_Desc, throw: bool) -> (done: bool, ok: bool) { todo("define_own") }
has_prop :: proc "contextless" (vm: ^VM, o: ^Object, key: Key) -> (has: bool, ok: bool) { todo("has_prop") }
get :: proc "contextless" (vm: ^VM, v: Value, key: Key) -> (Value, bool) { todo("get") }
get_from :: proc "contextless" (vm: ^VM, o: ^Object, key: Key, receiver: Value) -> (Value, bool) { todo("get_from") }
set :: proc "contextless" (vm: ^VM, target: Value, key: Key, v: Value, strict := true) -> bool { todo("set") }
set_on :: proc "contextless" (vm: ^VM, o: ^Object, key: Key, v: Value, receiver: Value) -> (done: bool, ok: bool) { todo("set_on") }
delete_prop :: proc "contextless" (vm: ^VM, o: ^Object, key: Key) -> (deleted: bool, ok: bool) { todo("delete_prop") }
Keys_Filter :: enum u8 { Strings, Symbols, All }
own_keys :: proc "contextless" (vm: ^VM, o: ^Object, filter: Keys_Filter) -> (^Object , bool) { todo("own_keys") }
create_data :: proc "contextless" (vm: ^VM, o: ^Object, key: Key, v: Value) -> bool { todo("create_data") }
put :: proc "contextless" (vm: ^VM, o: ^Object, key: Key, v: Value, attrs := ATTR_DEFAULT) { todo("put") }
get_index :: proc "contextless" (vm: ^VM, v: Value, i: i64) -> (Value, bool) { todo("get_index") }
set_index :: proc "contextless" (vm: ^VM, v: Value, i: i64, x: Value) -> bool { todo("set_index") }
length_of :: proc "contextless" (vm: ^VM, o: ^Object) -> (i64, bool) { todo("length_of") }
set_length :: proc "contextless" (vm: ^VM, o: ^Object, n: i64) -> bool { todo("set_length") }


code_drop_dead_caches :: proc "contextless" (vm: ^VM, code: ^Code) { todo("code_drop_dead_caches") }
interp_drop_caches :: proc "contextless" (vm: ^VM) { todo("interp_drop_caches") }
new_error :: proc "contextless" (vm: ^VM, proto: ^Object, message: Value) -> ^Object { todo("new_error") }
error_capture_stack :: proc "contextless" (vm: ^VM, o: ^Object, skip_until: ^Object) { todo("error_capture_stack") }

throw_value :: proc "contextless" (vm: ^VM, v: Value) -> (Value, bool) { todo("throw_value") }
throw_type :: proc "contextless" (vm: ^VM, fmt: string, args: ..any) -> (Value, bool) { todo("throw_type") }
throw_range :: proc "contextless" (vm: ^VM, fmt: string, args: ..any) -> (Value, bool) { todo("throw_range") }
throw_syntax :: proc "contextless" (vm: ^VM, fmt: string, args: ..any) -> (Value, bool) { todo("throw_syntax") }
throw_reference :: proc "contextless" (vm: ^VM, fmt: string, args: ..any) -> (Value, bool) { todo("throw_reference") }
iter_open :: proc "contextless" (vm: ^VM, iterable: Value) -> (Iter, bool) { todo("iter_open") }
iter_open_with :: proc "contextless" (vm: ^VM, iterable, method: Value) -> (Iter, bool) { todo("iter_open_with") }
iter_next :: proc "contextless" (vm: ^VM, it: ^Iter) -> (v: Value, done: bool, ok: bool) { todo("iter_next") }
iter_close :: proc "contextless" (vm: ^VM, it: ^Iter, throwing: bool) -> bool { todo("iter_close") }
Iter :: struct { iter, next: Value, index: int }

Parse_Goal :: enum u8 { Script, Module, Eval, Function_Body }
Parse_Options :: struct { goal: Parse_Goal, strict, allow_new_target, allow_super_prop, allow_super_call, in_class_field: bool, private_names: []string }

parse :: proc(src: ^Source, opts: Parse_Options) -> (fn: ^Func, err: Maybe(Syntax_Error)) { todo("parse") }

compile :: proc(vm: ^VM, src: ^Source, fn: ^Func) -> (code: ^Code, err: Maybe(Syntax_Error)) { todo("compile") }
disasm :: proc(vm: ^VM, code: ^Code) { todo("disasm") }
code_pos :: proc "contextless" (code: ^Code, pc: int) -> Pos { todo("code_pos") }
direct_eval :: proc "contextless" (vm: ^VM, base: [^]Value, scope: Value, source: Value) -> (Value, bool) { todo("direct_eval") }
import_dynamic :: proc "contextless" (vm: ^VM, referrer: ^Code, specifier, options: Value) -> (Value, bool) { todo("import_dynamic") }
import_meta :: proc "contextless" (vm: ^VM, code: ^Code) -> (Value, bool) { todo("import_meta") }

array_keys :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { todo("array_keys") }
array_values :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { todo("array_values") }
array_entries :: proc "contextless" (vm: ^VM, this: Value, args: [^]Value, argc: int) -> (Value, bool) { todo("array_entries") }
