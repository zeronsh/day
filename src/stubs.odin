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

Atom_Table :: struct { _: int }
Names :: struct { length, prototype, constructor, name, message: Key }
atoms_init :: proc(vm: ^VM) { todo("atoms") }
str_from_utf8 :: proc "contextless" (vm: ^VM, s: string) -> ^String { todo("str_from_utf8") }
str_from_latin1 :: proc "contextless" (vm: ^VM, s: []u8) -> ^String { todo("str_from_latin1") }
str_from_utf16 :: proc "contextless" (vm: ^VM, s: []u16) -> ^String { todo("str_from_utf16") }
str_new_latin1 :: proc "contextless" (vm: ^VM, n: int) -> (^String, [^]u8) { todo("str_new_latin1") }
str_new_utf16 :: proc "contextless" (vm: ^VM, n: int) -> (^String, [^]u16) { todo("str_new_utf16") }
str_char :: proc "contextless" (vm: ^VM, unit: u16) -> ^String { todo("str_char") }
str_concat :: proc "contextless" (vm: ^VM, a, b: ^String) -> (^String, bool) { todo("str_concat") }
str_slice :: proc "contextless" (vm: ^VM, s: ^String, start, end: int) -> ^String { todo("str_slice") }
Str_View :: struct { len: int, l1: [^]u8, u16s: [^]u16 }
str_view :: proc "contextless" (vm: ^VM, s: ^String) -> Str_View { todo("str_view") }
str_at :: proc "contextless" (vm: ^VM, s: ^String, i: int) -> u16 { todo("str_at") }
str_eq :: proc "contextless" (vm: ^VM, a, b: ^String) -> bool { todo("str_eq") }
str_cmp :: proc "contextless" (vm: ^VM, a, b: ^String) -> int { todo("str_cmp") }
str_to_utf8 :: proc(vm: ^VM, s: ^String, allocator := context.allocator) -> string { todo("str_to_utf8") }
atom :: proc "contextless" (vm: ^VM, s: string) -> Key { todo("atom") }
key_from_str :: proc "contextless" (vm: ^VM, s: ^String) -> Key { todo("key_from_str") }
key_to_value :: proc "contextless" (vm: ^VM, k: Key) -> Value { todo("key_to_value") }
new_symbol :: proc "contextless" (vm: ^VM, desc: Value) -> ^Symbol { todo("new_symbol") }
Str_Builder :: struct { _: [6]u64 }
sb_init :: proc "contextless" (vm: ^VM, sb: ^Str_Builder, cap := 0) { todo("sb_init") }
sb_unit :: proc "contextless" (sb: ^Str_Builder, u: u16) { todo("sb_unit") }
sb_str :: proc "contextless" (sb: ^Str_Builder, s: ^String) { todo("sb_str") }
sb_ascii :: proc "contextless" (sb: ^Str_Builder, s: string) { todo("sb_ascii") }
sb_finish :: proc "contextless" (sb: ^Str_Builder) -> (^String, bool) { todo("sb_finish") }

num_to_str :: proc "contextless" (vm: ^VM, f: f64, radix := 10) -> ^String { todo("num_to_str") }
str_to_num :: proc "contextless" (vm: ^VM, s: ^String) -> f64 { todo("str_to_num") }
parse_f64 :: proc "contextless" (s: string) -> (v: f64, consumed: int) { todo("parse_f64") }
to_bool :: proc "contextless" (v: Value) -> bool { todo("to_bool") }
to_number :: proc "contextless" (vm: ^VM, v: Value) -> (f64, bool) { todo("to_number") }
to_numeric :: proc "contextless" (vm: ^VM, v: Value) -> (Value, bool) { todo("to_numeric") }
to_int32 :: proc "contextless" (vm: ^VM, v: Value) -> (i32, bool) { todo("to_int32") }
to_integer :: proc "contextless" (vm: ^VM, v: Value) -> (f64, bool) { todo("to_integer") }
to_length :: proc "contextless" (vm: ^VM, v: Value) -> (i64, bool) { todo("to_length") }
to_index :: proc "contextless" (vm: ^VM, v: Value) -> (i64, bool) { todo("to_index") }
to_str :: proc "contextless" (vm: ^VM, v: Value) -> (^String, bool) { todo("to_str") }
to_object :: proc "contextless" (vm: ^VM, v: Value) -> (^Object, bool) { todo("to_object") }
Hint :: enum u8 { Default, Number, String }
to_primitive :: proc "contextless" (vm: ^VM, v: Value, hint := Hint.Default) -> (Value, bool) { todo("to_primitive") }
to_key :: proc "contextless" (vm: ^VM, v: Value) -> (Key, bool) { todo("to_key") }
strict_eq :: proc "contextless" (vm: ^VM, a, b: Value) -> bool { todo("strict_eq") }
loose_eq :: proc "contextless" (vm: ^VM, a, b: Value) -> (bool, bool) { todo("loose_eq") }
same_value :: proc "contextless" (vm: ^VM, a, b: Value) -> bool { todo("same_value") }
same_value_zero :: proc "contextless" (vm: ^VM, a, b: Value) -> bool { todo("same_value_zero") }
type_of :: proc "contextless" (vm: ^VM, v: Value) -> ^String { todo("type_of") }

Big_Op :: enum u8 { Add, Sub, Mul, Div, Mod, Exp, And, Or, Xor, Shl, Shr }
big_binary :: proc "contextless" (vm: ^VM, op: Big_Op, a, b: ^BigInt) -> (^BigInt, bool) { todo("big_binary") }
big_neg :: proc "contextless" (vm: ^VM, a: ^BigInt) -> ^BigInt { todo("big_neg") }
big_not :: proc "contextless" (vm: ^VM, a: ^BigInt) -> ^BigInt { todo("big_not") }
big_cmp :: proc "contextless" (a, b: ^BigInt) -> int { todo("big_cmp") }
big_cmp_f64 :: proc "contextless" (a: ^BigInt, f: f64) -> (order: int, unordered: bool) { todo("big_cmp_f64") }
big_from_f64 :: proc "contextless" (vm: ^VM, f: f64) -> ^BigInt { todo("big_from_f64") }
big_from_i64 :: proc "contextless" (vm: ^VM, i: i64) -> ^BigInt { todo("big_from_i64") }
big_from_u64 :: proc "contextless" (vm: ^VM, i: u64) -> ^BigInt { todo("big_from_u64") }
big_to_u64 :: proc "contextless" (a: ^BigInt) -> u64 { todo("big_to_u64") }
big_to_f64 :: proc "contextless" (a: ^BigInt) -> f64 { todo("big_to_f64") }
big_parse :: proc "contextless" (vm: ^VM, s: string, radix := 0 ) -> (^BigInt, bool) { todo("big_parse") }
big_to_str :: proc "contextless" (vm: ^VM, a: ^BigInt, radix := 10) -> ^String { todo("big_to_str") }

Interp_State :: struct { _: int }
interp_init :: proc(vm: ^VM) { todo("interp") }

call :: proc "contextless" (vm: ^VM, fn: Value, this: Value, args: ..Value) -> (Value, bool) { todo("call") }
construct :: proc "contextless" (vm: ^VM, fn: Value, new_target: Value, args: ..Value) -> (Value, bool) { todo("construct") }
new_closure :: proc "contextless" (vm: ^VM, code: ^Code) -> ^Function { todo("new_closure") }
is_constructor :: proc "contextless" (v: Value) -> bool { todo("is_constructor") }

throw_value :: proc "contextless" (vm: ^VM, v: Value) -> (Value, bool) { todo("throw_value") }
throw_type :: proc "contextless" (vm: ^VM, fmt: string, args: ..any) -> (Value, bool) { todo("throw_type") }
throw_range :: proc "contextless" (vm: ^VM, fmt: string, args: ..any) -> (Value, bool) { todo("throw_range") }
throw_syntax :: proc "contextless" (vm: ^VM, fmt: string, args: ..any) -> (Value, bool) { todo("throw_syntax") }
throw_reference :: proc "contextless" (vm: ^VM, fmt: string, args: ..any) -> (Value, bool) { todo("throw_reference") }
iter_open :: proc "contextless" (vm: ^VM, iterable: Value) -> (Iter, bool) { todo("iter_open") }
iter_next :: proc "contextless" (vm: ^VM, it: ^Iter) -> (v: Value, done: bool, ok: bool) { todo("iter_next") }
iter_close :: proc "contextless" (vm: ^VM, it: ^Iter, throwing: bool) -> bool { todo("iter_close") }
Iter :: struct { iter, next: Value, index: int }

Builtin_State :: struct { _: int }
Job_Queue :: struct { _: int }
realm_init :: proc(vm: ^VM) { todo("realm") }
def_fn :: proc "contextless" (vm: ^VM, o: ^Object, name: string, length: int, fn: Native_Fn, intrinsic := Intrinsic.None) -> ^Native_Function { todo("def_fn") }
def_getter :: proc "contextless" (vm: ^VM, o: ^Object, name: string, get: Native_Fn, set: Native_Fn = nil) { todo("def_getter") }
def_ctor :: proc "contextless" (vm: ^VM, p: Proto, name: string, length: int, call_fn, construct_fn: Native_Fn, proto: ^Object) -> ^Native_Function { todo("def_ctor") }
new_native :: proc "contextless" (vm: ^VM, name: Key, length: int, fn: Native_Fn) -> ^Native_Function { todo("new_native") }
proto_from_ctor :: proc "contextless" (vm: ^VM, new_target: Value, fallback: Proto) -> (^Object, bool) { todo("proto_from_ctor") }
arg :: #force_inline proc "contextless" (args: [^]Value, argc, i: int) -> Value { return i < argc ? args[i] : UNDEFINED }
enqueue_job :: proc "contextless" (vm: ^VM, fn: Native_Fn, args: ..Value) { todo("enqueue_job") }
run_jobs :: proc "contextless" (vm: ^VM) -> bool { todo("run_jobs") }

Parse_Goal :: enum u8 { Script, Module, Eval, Function_Body }
Parse_Options :: struct { goal: Parse_Goal, strict, allow_new_target, allow_super_prop, allow_super_call, in_class_field: bool, private_names: []string }

parse :: proc(src: ^Source, opts: Parse_Options) -> (fn: ^Func, err: Maybe(Syntax_Error)) { todo("parse") }

compile :: proc(vm: ^VM, src: ^Source, fn: ^Func) -> (code: ^Code, err: Maybe(Syntax_Error)) { todo("compile") }
disasm :: proc(vm: ^VM, code: ^Code) { todo("disasm") }
