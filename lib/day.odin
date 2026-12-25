package libday

import "base:runtime"
import day "../src"

VM :: day.VM
Value :: day.Value
Handle :: day.Handle
FAILED :: day.FAILED

Type :: enum i32 { Exception, Undefined, Null, Boolean, Number, String, Symbol, Bigint, Object, Function }
Error_Kind :: enum i32 { Error, Type, Range, Syntax, Reference }
Promise_Status :: enum i32 { Not_A_Promise, Pending, Fulfilled, Rejected }

when !day.EMBED { #panic("build the library with -define:DAY_EMBED=true") }

quiet :: proc "c" (data: rawptr, error: bool, text: [^]u8, length: uint) {}

attributes :: proc "contextless" (flags: i32) -> day.Prop_Attrs { return transmute(day.Prop_Attrs)(u8(flags) & 7) }

store_size :: proc "contextless" (at: ^uint, n: int) { if at != nil { at^ = uint(n) } }

admit :: proc "contextless" (vm: ^VM, bytes: uint) -> bool {
	if bytes > uint(max(i32)) {
		day.throw_range(vm, "Invalid string length")
		return false
	}
	return day.heap_ok(vm) && day.heap_require(vm, int(bytes))
}

text_of :: proc "contextless" (vm: ^VM, text: string, size: ^uint) -> cstring {
	if !day.heap_require(vm, len(text)) {
		day.handle_fail(vm)
		return nil
	}
	cell, bytes := day.bytes_new(vm, len(text) + 1, false)
	day.copy_bytes(bytes, raw_data(text), len(text))
	bytes[len(text)] = 0
	if day.handle_result(vm, day.from_cell(cell)) == FAILED { return nil }
	store_size(size, len(text))
	return cstring(bytes)
}

own_text :: proc(vm: ^VM, name: cstring, source: [^]u8, length: uint) -> (label, text: string, ok: bool) {
	label = name == nil ? "<anonymous>" : string(name)
	block := day.make_or_throw(vm, u8, int(length) + len(label)) or_return
	copy(block, source[:length])
	copy(block[length:], label)
	return string(block[length:]), string(block[:length]), true
}

NO_TEXT :: "RangeError: Out of memory"
no_text :: proc "contextless" (size: ^uint) -> cstring {
	store_size(size, len(NO_TEXT))
	return NO_TEXT
}

name_of :: proc "contextless" (vm: ^VM, name: cstring) -> (key: day.Key, ok: bool) {
	text := string(name)
	if len(text) > day.HOST_TEXT_CHECKED { admit(vm, uint(len(text))) or_return }
	return day.atom(vm, text), true
}

arguments_open :: proc "contextless" (vm: ^VM, from: [^]Handle, count: uint) -> (args: [^]Value, ok: bool) {
	args = vm.top
	if count > day.STACK_SLOTS || day.stack_low(vm, args[count:]) {
		day.throw_stack_overflow(vm)
		return nil, false
	}
	for i in 0 ..< count {
		v, valid := day.handle_get(vm, from[i])
		if !valid { return nil, false }
		args[i] = v
	}
	vm.top = args[count:]
	return args, true
}

refused :: proc "contextless" (vm: ^VM) -> Handle { return vm.exception == day.EMPTY ? FAILED : day.handle_fail(vm) }

compile :: proc(vm: ^VM, name: cstring, source: [^]u8, length: uint) -> (fn: Value, ok: bool) {
	admit(vm, length) or_return
	label, text := own_text(vm, name, source, length) or_return
	code := day.compile_source(vm, label, text, {goal = .Script}, true) or_return
	return day.from_cell(day.new_closure(vm, code)), true
}

prototype_of :: proc "contextless" (vm: ^VM, h: Handle) -> (proto: ^day.Object, ok: bool) {
	v := day.handle_get(vm, h) or_return
	if day.is_object(v) { return day.as_object(v), true }
	return v == day.NULL ? nil : day.new_object(vm, vm.protos[.Object]), true
}

key_of :: proc "contextless" (vm: ^VM, h: Handle) -> (key: day.Key, ok: bool) {
	v := day.handle_get(vm, h) or_return
	return day.to_key(vm, v)
}

define :: proc "contextless" (vm: ^VM, object, key: Handle, d: day.Prop_Desc) -> bool {
	o, valid := day.handle_get(vm, object)
	if !valid { return false }
	if !day.is_object(o) { day.throw_type(vm, "Cannot define a property on %s", o); return day.handle_check(vm, false) }
	k, ok := key_of(vm, key)
	if ok { _, ok = day.define_own(vm, day.as_object(o), k, d, true) }
	if !ok && vm.exception == day.EMPTY { return false }
	return day.handle_check(vm, ok)
}

@(export, link_name = "day_new")
new_vm :: proc "c" () -> ^VM {
	context = runtime.default_context()
	vm := day.vm_create()
	if vm != nil { vm.embed.console = quiet }
	return vm
}

@(export, link_name = "day_new_error")
new_vm_error :: proc "c" () -> cstring { return "a VM could not be created" }

@(export, link_name = "day_free")
free_vm :: proc "c" (vm: ^VM) { if vm != nil { day.vm_destroy(vm) } }

@(export, link_name = "day_set_heap_limit")
set_heap_limit :: proc "c" (vm: ^VM, bytes: uint) { day.heap_set_limit(vm, int(min(bytes, uint(max(int))))) }

@(export, link_name = "day_heap_size")
heap_size :: proc "c" (vm: ^VM) -> uint { return uint(vm.heap.live + vm.heap.external + vm.heap.young) }

@(export, link_name = "day_collect")
collect :: proc "c" (vm: ^VM) {
	_, alive := day.enter(vm)
	if !alive { return }
	day.gc_collect(vm, true)
	day.heap_trim(vm)
}

@(export, link_name = "day_idle")
idle :: proc "c" (vm: ^VM, microseconds: u64) -> bool {
	day.enter(vm)
	return day.gc_idle(vm, i64(min(microseconds, u64(max(i64)) / 4e3)) * 1000)
}

@(export, link_name = "day_adjust_memory")
adjust_memory :: proc "c" (vm: ^VM, bytes: int) { day.gc_external(vm, max(bytes, -vm.heap.external)) }

@(export, link_name = "day_enter")
enter :: proc "c" (vm: ^VM) -> ^VM { return day.host_enter(vm) }

@(export, link_name = "day_leave")
leave :: proc "c" (vm, outer: ^VM) { day.host_leave(vm, outer) }

@(export, link_name = "day_set_eval")
set_eval :: proc "c" (vm: ^VM, allowed: u32) { vm.builtins.eval_denied = u8(allowed) == 0 }

@(export, link_name = "day_freeze")
freeze :: proc "c" (vm: ^VM) -> bool {
	r: day.Host_Rescue = ---
	alive := day.begin(vm, &r, day._setjmp(day.host_open(vm, &r)))
	if !alive { return false }
	return day.handle_check(vm, day.intrinsics_freeze(vm))
}

@(export, link_name = "day_set_stack")
set_stack :: proc "c" (vm: ^VM, low, high: rawptr) {
	if vm.embed.depth != 0 { day.misuse("the stack was changed while the VM was running") }
	vm.embed.stack = {uintptr(low), uintptr(high)}
}

@(export, link_name = "day_set_console")
set_console :: proc "c" (vm: ^VM, console: day.Host_Console, data: rawptr) { vm.embed.console, vm.embed.console_data = console == nil ? quiet : console, data }

@(export, link_name = "day_set_modules")
set_modules :: proc "c" (vm: ^VM, resolve: day.Host_Resolve, load: day.Host_Load, data: rawptr) { day.host_loader_set(vm, resolve, load, data) }

@(export, link_name = "day_set_time_limit")
set_time_limit :: proc "c" (vm: ^VM, milliseconds: u64) -> bool { return day.time_limit_set(vm, i64(min(milliseconds, u64(max(i64)) / 1e6)) * 1e6) }

@(export, link_name = "day_interrupt")
interrupt :: proc "c" (vm: ^VM) { day.interrupt(vm) }

@(export, link_name = "day_is_interrupt")
is_interrupt :: proc "c" (vm: ^VM, error: Handle) -> bool {
	v, ok := day.handle_get(vm, error)
	return ok && day.is_cell(v) && v == vm.embed.stopped
}

@(export, link_name = "day_open_scope")
open_scope :: proc "c" (vm: ^VM) -> day.Handle_Scope { return day.scope_open(vm) }

@(export, link_name = "day_close_scope")
close_scope :: proc "c" (vm: ^VM, scope: day.Handle_Scope, keep: Handle) -> Handle {
	v, _ := day.handle_get(vm, keep)
	return day.scope_close(vm, scope, v)
}

@(export, link_name = "day_hold")
hold :: proc "c" (vm: ^VM, value: Handle) -> Handle {
	v, _ := day.handle_get(vm, value)
	return day.ref_new(vm, v)
}

@(export, link_name = "day_held")
held :: proc "c" (vm: ^VM, ref: Handle) -> Handle { return day.handle_new(vm, day.ref_get(vm, ref)) }

@(export, link_name = "day_drop")
drop :: proc "c" (vm: ^VM, ref: Handle) { day.ref_drop(vm, ref) }

@(export, link_name = "day_eval")
eval :: proc "c" (vm: ^VM, name: cstring, source: [^]u8, length: uint) -> Handle {
	r: day.Host_Rescue = ---
	alive := day.begin(vm, &r, day._setjmp(day.host_open(vm, &r)))
	if !alive { return FAILED }
	context = vm.ctx
	fn, ok := compile(vm, name, source, length)
	if !ok { return day.handle_fail(vm) }
	return day.handle_result(vm, day.call(vm, fn, day.UNDEFINED))
}

@(export, link_name = "day_compile")
compile_script :: proc "c" (vm: ^VM, name: cstring, source: [^]u8, length: uint) -> Handle {
	r: day.Host_Rescue = ---
	alive := day.begin(vm, &r, day._setjmp(day.host_open(vm, &r)))
	if !alive { return FAILED }
	context = vm.ctx
	return day.handle_result(vm, compile(vm, name, source, length))
}

@(export, link_name = "day_eval_module")
eval_module :: proc "c" (vm: ^VM, name: cstring, source: [^]u8, length: uint) -> Handle {
	r: day.Host_Rescue = ---
	alive := day.begin(vm, &r, day._setjmp(day.host_open(vm, &r)))
	if !alive { return FAILED }
	context = vm.ctx
	if !admit(vm, length) { return day.handle_fail(vm) }
	label, text, copied := own_text(vm, name, source, length)
	if !copied { return day.handle_fail(vm) }
	m, ok := day.module_from_source(vm, label, text)
	if !ok { return day.handle_fail(vm) }
	promise: ^day.Promise
	promise, ok = day.module_import(vm, m)
	return day.handle_result(vm, day.from_cell(promise), ok)
}

@(export, link_name = "day_compile_module")
compile_module :: proc "c" (vm: ^VM, name: cstring, source: [^]u8, length: uint) -> Handle {
	r: day.Host_Rescue = ---
	alive := day.begin(vm, &r, day._setjmp(day.host_open(vm, &r)))
	if !alive { return FAILED }
	context = vm.ctx
	if !admit(vm, length) { return day.handle_fail(vm) }
	label, text, copied := own_text(vm, name, source, length)
	if !copied { return day.handle_fail(vm) }
	m, ok := day.module_from_source(vm, label, text)
	if !ok { return day.handle_fail(vm) }
	return day.handle_result(vm, day.module_function(vm, m))
}

@(export, link_name = "day_save")
save :: proc "c" (vm: ^VM, function: Handle, flags: u32) -> Handle {
	r: day.Host_Rescue = ---
	alive := day.begin(vm, &r, day._setjmp(day.host_open(vm, &r)))
	if !alive { return FAILED }
	context = vm.ctx
	fn, valid := day.handle_get(vm, function)
	if !valid { return FAILED }
	image, ok := day.image_save(vm, fn, transmute(bit_set[day.Image_Strip; u8])u8(flags & 3))
	if !ok { return day.handle_fail(vm) }
	defer delete(image)
	b, made := day.buffer_new(vm, vm.protos[.Array_Buffer], len(image), -1, false)
	if made { copy(b.data[:len(image)], image) }
	return day.handle_result(vm, day.from_cell(b), made)
}

@(export, link_name = "day_load")
load :: proc "c" (vm: ^VM, bytes: [^]u8, length: uint, flags: u32) -> Handle {
	r: day.Host_Rescue = ---
	alive := day.begin(vm, &r, day._setjmp(day.host_open(vm, &r)))
	if !alive { return FAILED }
	context = vm.ctx
	if !admit(vm, 0) { return day.handle_fail(vm) }
	fn, m, ok := day.image_load(vm, string(bytes[:min(length, uint(max(i32)))]), transmute(bit_set[day.Image_Load; u8])u8(flags & 3))
	if !ok { return day.handle_fail(vm) }
	return day.handle_result(vm, m != nil ? day.module_function(vm, m) : day.from_cell(fn))
}

@(export, link_name = "day_import")
import_module :: proc "c" (vm: ^VM, specifier: cstring) -> Handle {
	r: day.Host_Rescue = ---
	alive := day.begin(vm, &r, day._setjmp(day.host_open(vm, &r)))
	if !alive { return FAILED }
	context = vm.ctx
	m, ok := day.module_fetch(vm, string(specifier), "", "")
	if !ok { return day.handle_fail(vm) }
	promise: ^day.Promise
	promise, ok = day.module_import(vm, m)
	return day.handle_result(vm, day.from_cell(promise), ok)
}

@(export, link_name = "day_call")
call :: proc "c" (vm: ^VM, function, self: Handle, arguments: [^]Handle, count: uint) -> Handle {
	r: day.Host_Rescue = ---
	alive := day.begin(vm, &r, day._setjmp(day.host_open(vm, &r)))
	if !alive { return FAILED }
	fn, ok := day.handle_get(vm, function)
	this, valid := day.handle_get(vm, self)
	if !ok || !valid { return FAILED }
	top := vm.top
	defer vm.top = top
	args, opened := arguments_open(vm, arguments, count)
	if !opened { return refused(vm) }
	return day.handle_result(vm, day.call_ptr(vm, fn, this, args, int(count)))
}

@(export, link_name = "day_construct")
construct :: proc "c" (vm: ^VM, constructor: Handle, arguments: [^]Handle, count: uint) -> Handle {
	r: day.Host_Rescue = ---
	alive := day.begin(vm, &r, day._setjmp(day.host_open(vm, &r)))
	if !alive { return FAILED }
	fn, ok := day.handle_get(vm, constructor)
	if !ok { return FAILED }
	top := vm.top
	defer vm.top = top
	args, opened := arguments_open(vm, arguments, count)
	if !opened { return refused(vm) }
	return day.handle_result(vm, day.construct_ptr(vm, fn, fn, args, int(count)))
}

@(export, link_name = "day_run_jobs")
run_jobs :: proc "c" (vm: ^VM) -> bool {
	r: day.Host_Rescue = ---
	alive := day.begin(vm, &r, day._setjmp(day.host_open(vm, &r)))
	if !alive { return false }
	if vm.builtins.waits.pending != nil { day.atomics_poll(vm, {}, true) }
	return day.handle_check(vm, day.run_jobs(vm))
}

@(export, link_name = "day_has_jobs")
has_jobs :: proc "c" (vm: ^VM) -> bool { return vm.jobs.head != vm.jobs.tail || vm.builtins.waits.pending != nil }

@(export, link_name = "day_next_rejection")
next_rejection :: proc "c" (vm: ^VM, reason: ^Handle) -> bool {
	v, found := day.unhandled_rejection(vm)
	if found && reason != nil { reason^ = day.handle_new(vm, v) }
	return found
}

@(export, link_name = "day_throw")
throw :: proc "c" (vm: ^VM, error: Handle) -> Handle {
	v, ok := day.handle_get(vm, error)
	if ok { vm.embed.pending = v }
	return FAILED
}

@(export, link_name = "day_throw_error")
throw_error :: proc "c" (vm: ^VM, kind: Error_Kind, message: cstring) -> Handle {
	_, alive := day.enter(vm)
	if !alive { return FAILED }
	proto := day.Proto.Error
	switch kind {
	case .Error:
	case .Type: proto = .Type_Error
	case .Range: proto = .Range_Error
	case .Syntax: proto = .Syntax_Error
	case .Reference: proto = .Reference_Error
	}
	if len(message) > day.HOST_TEXT_CHECKED && !admit(vm, uint(len(message))) { return day.handle_fail(vm) }
	text := day.from_cell(day.str_from_utf8(vm, string(message)))
	day.throw_value(vm, day.from_cell(day.new_error(vm, vm.protos[proto], text)))
	return day.handle_fail(vm)
}

@(export, link_name = "day_take_exception")
take_exception :: proc "c" (vm: ^VM) -> Handle {
	v := vm.embed.pending
	vm.embed.pending = day.EMPTY
	return v == day.EMPTY ? Handle(day.UNDEFINED) : day.handle_new(vm, v)
}

@(export, link_name = "day_undefined")
undefined_value :: proc "c" () -> Handle { return Handle(day.UNDEFINED) }
@(export, link_name = "day_null")
null_value :: proc "c" () -> Handle { return Handle(day.NULL) }
@(export, link_name = "day_boolean")
boolean :: proc "c" (value: u32) -> Handle { return Handle(day.from_bool(u8(value) != 0)) }
@(export, link_name = "day_number")
number :: proc "c" (value: f64) -> Handle { return Handle(day.from_f64(value)) }

@(export, link_name = "day_bigint")
bigint :: proc "c" (vm: ^VM, value: i64) -> Handle {
	_, alive := day.enter(vm)
	if !alive { return FAILED }
	return day.handle_result(vm, day.from_cell(day.big_from_i64(vm, value)))
}

@(export, link_name = "day_bigint_words")
bigint_words :: proc "c" (vm: ^VM, negative: u32, words: [^]u64, count: uint) -> Handle {
	_, alive := day.enter(vm)
	if !alive { return FAILED }
	if count > uint(vm.heap.big_bits / 64) {
		day.throw_range(vm, "Maximum BigInt size exceeded")
		return day.handle_fail(vm)
	}
	if !day.big_room(vm, int(count)) {
		day.throw_stack_overflow(vm)
		return day.handle_fail(vm)
	}
	b := day.big_alloc(vm, int(count), u8(negative) != 0)
	for i in 0 ..< count { day.big_limbs(b)[i] = words[i] }
	return day.handle_result(vm, day.from_cell(day.big_trim(b)))
}

@(export, link_name = "day_bigint_read")
bigint_read :: proc "c" (vm: ^VM, value: Handle, negative: ^bool, words: [^]u64, capacity: uint) -> uint {
	v, ok := day.handle_get(vm, value)
	if !ok || !day.is_bigint(v) { return max(uint) }
	b := day.as_bigint(v)
	if negative != nil { negative^ = day.big_is_neg(b) }
	for i in 0 ..< min(uint(b.n), capacity) { words[i] = day.big_limbs(b)[i] }
	return uint(b.n)
}

@(export, link_name = "day_string")
string_value :: proc "c" (vm: ^VM, utf8: [^]u8, length: uint) -> Handle {
	_, alive := day.enter(vm)
	if !alive { return FAILED }
	if !admit(vm, length) { return day.handle_fail(vm) }
	s := day.str_from_utf8(vm, string(utf8[:length]))
	if int(s.len) > vm.heap.str_max {
		day.throw_range(vm, "Invalid string length")
		return day.handle_fail(vm)
	}
	return day.handle_result(vm, day.from_cell(s))
}

@(export, link_name = "day_object")
object :: proc "c" (vm: ^VM) -> Handle {
	_, alive := day.enter(vm)
	if !alive { return FAILED }
	return day.handle_result(vm, day.from_cell(day.new_object(vm, vm.protos[.Object])))
}

@(export, link_name = "day_array")
array :: proc "c" (vm: ^VM, values: [^]Handle, count: uint) -> Handle {
	_, alive := day.enter(vm)
	if !alive { return FAILED }
	list := day.new_array(vm, 0)
	if count > uint(max(i32)) || !day.elems_reserve(vm, list, int(count), true) {
		day.heap_refuse(vm)
		day.throw_stack_overflow(vm)
		return day.handle_fail(vm)
	}
	for i in 0 ..< count {
		v, ok := day.handle_get(vm, values[i])
		if !ok { return FAILED }
		day.array_push(vm, list, v)
	}
	return day.handle_result(vm, day.from_cell(list))
}

@(export, link_name = "day_global")
global :: proc "c" (vm: ^VM) -> Handle { return day.handle_new(vm, day.from_cell(vm.global)) }

@(export, link_name = "day_typeof")
type_of :: proc "c" (vm: ^VM, value: Handle) -> Type {
	v, ok := day.handle_get(vm, value)
	switch {
	case !ok: return .Exception
	case v == day.UNDEFINED: return .Undefined
	case v == day.NULL: return .Null
	case day.is_bool(v): return .Boolean
	case day.is_number(v): return .Number
	case day.is_string(v): return .String
	case day.is_symbol(v): return .Symbol
	case day.is_bigint(v): return .Bigint
	case day.is_callable(v): return .Function
	}
	return .Object
}

@(export, link_name = "day_is_array")
is_array :: proc "c" (vm: ^VM, value: Handle) -> bool {
	v, ok := day.handle_get(vm, value)
	return ok && day.is_kind(v, .Array)
}

@(export, link_name = "day_equal")
equal :: proc "c" (vm: ^VM, a, b: Handle) -> bool {
	_, alive := day.enter(vm)
	if !alive { return false }
	x, x_ok := day.handle_get(vm, a)
	y, y_ok := day.handle_get(vm, b)
	return x_ok && y_ok && day.strict_eq(vm, x, y)
}

@(export, link_name = "day_to_boolean")
to_boolean :: proc "c" (vm: ^VM, value: Handle) -> bool {
	v, ok := day.handle_get(vm, value)
	return ok && day.to_bool(v)
}

@(export, link_name = "day_to_number")
to_number :: proc "c" (vm: ^VM, value: Handle, number: ^f64) -> bool {
	if v := day.Value(value); day.is_number(v) && !vm.embed.stopping && !day.heap_spent(vm) {
		number^ = day.as_num(v)
		return true
	}
	r: day.Host_Rescue = ---
	alive := day.begin(vm, &r, day._setjmp(day.host_open(vm, &r)))
	if !alive { return false }
	v, ok := day.handle_get(vm, value)
	if !ok { return false }
	n: f64
	n, ok = day.to_number(vm, v)
	if ok { number^ = n }
	return day.handle_check(vm, ok)
}

@(export, link_name = "day_to_int64")
to_int64 :: proc "c" (vm: ^VM, value: Handle, integer: ^i64) -> bool {
	r: day.Host_Rescue = ---
	alive := day.begin(vm, &r, day._setjmp(day.host_open(vm, &r)))
	if !alive { return false }
	v, ok := day.handle_get(vm, value)
	if !ok { return false }
	if day.is_bigint(v) {
		integer^ = i64(day.big_to_u64(day.as_bigint(v)))
		return true
	}
	n: f64
	n, ok = day.to_integer(vm, v)
	if ok { integer^ = n >= 9223372036854775808.0 ? max(i64) : n <= -9223372036854775808.0 ? min(i64) : i64(n) }
	return day.handle_check(vm, ok)
}

@(export, link_name = "day_to_string")
to_string :: proc "c" (vm: ^VM, value: Handle, length: ^uint) -> cstring {
	r: day.Host_Rescue = ---
	alive := day.begin(vm, &r, day._setjmp(day.host_open(vm, &r)))
	if !alive { return nil }
	context = vm.ctx
	v, ok := day.handle_get(vm, value)
	if !ok { return nil }
	s, converted := day.to_str(vm, v)
	if !converted { day.handle_fail(vm); return nil }
	text, copied := day.source_text(vm, s)
	if !copied { day.handle_fail(vm); return nil }
	defer delete(text)
	return text_of(vm, text, length)
}

@(export, link_name = "day_utf8")
utf8 :: proc "c" (vm: ^VM, text: Handle, buffer: [^]u8, capacity: uint) -> uint {
	_, alive := day.enter(vm)
	if !alive { return max(uint) }
	v, ok := day.handle_get(vm, text)
	if !ok || !day.is_string(v) { return max(uint) }
	view := day.str_view(vm, day.as_string(v))
	length := uint(day.view_utf8_len(view))
	if length <= capacity && length > 0 { day.view_utf8_fill(view, buffer) }
	return length
}

@(export, link_name = "day_inspect")
inspect :: proc "c" (vm: ^VM, value: Handle, length: ^uint) -> cstring {
	r: day.Host_Rescue = ---
	alive := day.begin(vm, &r, day._setjmp(day.host_open(vm, &r)))
	if !alive { return no_text(length) }
	context = vm.ctx
	v, ok := day.handle_get(vm, value)
	if !ok { v = vm.embed.pending == day.EMPTY ? day.UNDEFINED : vm.embed.pending }
	pending := vm.embed.pending
	text, shown := day.inspect(vm, v)
	defer delete(text)
	if shown && day.heap_admits(vm, len(text)) && day.handles_ready(vm) {
		cell, bytes := day.bytes_new(vm, len(text) + 1, false)
		day.copy_bytes(bytes, raw_data(text), len(text))
		bytes[len(text)] = 0
		day.handle_new(vm, day.from_cell(cell))
		store_size(length, len(text))
		return cstring(bytes)
	}
	vm.embed.pending = pending
	return no_text(length)
}

@(export, link_name = "day_get")
get :: proc "c" (vm: ^VM, object: Handle, name: cstring) -> Handle {
	r: day.Host_Rescue = ---
	alive := day.begin(vm, &r, day._setjmp(day.host_open(vm, &r)))
	if !alive { return FAILED }
	o, ok := day.handle_get(vm, object)
	if !ok { return FAILED }
	k, named := name_of(vm, name)
	if !named { return day.handle_fail(vm) }
	return day.handle_result(vm, day.get(vm, o, k))
}

@(export, link_name = "day_get_key")
get_key :: proc "c" (vm: ^VM, object, key: Handle) -> Handle {
	r: day.Host_Rescue = ---
	alive := day.begin(vm, &r, day._setjmp(day.host_open(vm, &r)))
	if !alive { return FAILED }
	o, ok := day.handle_get(vm, object)
	if !ok { return FAILED }
	k, converted := key_of(vm, key)
	if !converted { return refused(vm) }
	return day.handle_result(vm, day.get(vm, o, k))
}

@(export, link_name = "day_keys")
keys :: proc "c" (vm: ^VM, object: Handle) -> Handle {
	r: day.Host_Rescue = ---
	alive := day.begin(vm, &r, day._setjmp(day.host_open(vm, &r)))
	if !alive { return FAILED }
	v, ok := day.handle_get(vm, object)
	if !ok { return FAILED }
	o: ^day.Object
	o, ok = day.to_object(vm, v)
	if ok { o, ok = day.enumerable_own(vm, o, .Keys) }
	return day.handle_result(vm, day.from_cell(o), ok)
}

@(export, link_name = "day_set")
set :: proc "c" (vm: ^VM, object: Handle, name: cstring, value: Handle) -> bool {
	r: day.Host_Rescue = ---
	alive := day.begin(vm, &r, day._setjmp(day.host_open(vm, &r)))
	if !alive { return false }
	o, ok := day.handle_get(vm, object)
	v, valid := day.handle_get(vm, value)
	if !ok || !valid { return false }
	k, named := name_of(vm, name)
	return day.handle_check(vm, named && day.set(vm, o, k, v))
}

@(export, link_name = "day_set_key")
set_key :: proc "c" (vm: ^VM, object, key, value: Handle) -> bool {
	r: day.Host_Rescue = ---
	alive := day.begin(vm, &r, day._setjmp(day.host_open(vm, &r)))
	if !alive { return false }
	o, ok := day.handle_get(vm, object)
	v, valid := day.handle_get(vm, value)
	if !ok || !valid { return false }
	k, converted := key_of(vm, key)
	if !converted { refused(vm); return false }
	return day.handle_check(vm, day.set(vm, o, k, v))
}

@(export, link_name = "day_delete")
delete_key :: proc "c" (vm: ^VM, object, key: Handle) -> bool {
	r: day.Host_Rescue = ---
	alive := day.begin(vm, &r, day._setjmp(day.host_open(vm, &r)))
	if !alive { return false }
	v, ok := day.handle_get(vm, object)
	if !ok { return false }
	o: ^day.Object
	k: day.Key
	deleted: bool
	o, ok = day.to_object(vm, v)
	if ok { k, ok = key_of(vm, key) }
	if !ok && vm.exception == day.EMPTY { return false }
	if ok { deleted, ok = day.delete_prop(vm, o, k) }
	if ok && !deleted {
		day.throw_type(vm, "Cannot delete property %s of %s", day.key_to_value(vm, k), v)
		ok = false
	}
	return day.handle_check(vm, ok)
}

@(export, link_name = "day_define")
define_value :: proc "c" (vm: ^VM, object, key, value: Handle, flags: i32) -> bool {
	r: day.Host_Rescue = ---
	alive := day.begin(vm, &r, day._setjmp(day.host_open(vm, &r)))
	if !alive { return false }
	v, ok := day.handle_get(vm, value)
	return ok && define(vm, object, key, {mask = day.ATTR_DEFAULT, attrs = attributes(flags), value = v, get = day.EMPTY, set = day.EMPTY})
}

@(export, link_name = "day_define_accessor")
define_accessor :: proc "c" (vm: ^VM, object, key, getter, setter: Handle, flags: i32) -> bool {
	r: day.Host_Rescue = ---
	alive := day.begin(vm, &r, day._setjmp(day.host_open(vm, &r)))
	if !alive { return false }
	get, get_ok := day.handle_get(vm, getter)
	set, set_ok := day.handle_get(vm, setter)
	if !get_ok || !set_ok { return false }
	for f in ([?]Value{get, set}) {
		if f == day.UNDEFINED || day.is_callable(f) { continue }
		day.throw_type(vm, "Accessor %s is not a function", f)
		return day.handle_check(vm, false)
	}
	return define(vm, object, key, {mask = {.Enumerable, .Configurable}, attrs = attributes(flags) - {.Writable}, value = day.EMPTY, get = get, set = set})
}

@(export, link_name = "day_function")
function :: proc "c" (vm: ^VM, name: cstring, length: i32, callback: day.Host_Callback, data: rawptr, release: day.Host_Release) -> Handle {
	_, alive := day.enter(vm)
	if !alive || !day.host_ready(vm, 1) { return FAILED }
	return day.handle_new(vm, day.from_cell(day.host_function_new(vm, string(name), int(length), callback, data, release)))
}

@(export, link_name = "day_constructor")
constructor :: proc "c" (vm: ^VM, name: cstring, length: i32, callback: day.Host_Callback, data: rawptr, release: day.Host_Release, prototype: Handle) -> Handle {
	_, alive := day.enter(vm)
	if !alive || !day.host_ready(vm, 1) { return FAILED }
	proto, ok := prototype_of(vm, prototype)
	if !ok { return FAILED }
	f := day.host_function_new(vm, string(name), int(length), callback, data, release)
	day.host_constructor_init(vm, f, proto == nil ? day.new_object(vm, nil) : proto)
	return day.handle_new(vm, day.from_cell(f))
}

@(export, link_name = "day_host_object")
host_object :: proc "c" (vm: ^VM, type: ^day.Host_Class, data: rawptr, prototype: Handle) -> Handle {
	_, alive := day.enter(vm)
	if !alive || !day.host_ready(vm, 1) { return FAILED }
	p, ok := day.handle_get(vm, prototype)
	if !ok { return FAILED }
	proto := day.is_object(p) ? day.as_object(p) : p == day.NULL ? nil : vm.protos[.Object]
	return day.handle_new(vm, day.from_cell(day.host_object_new(vm, type, data, proto)))
}

@(export, link_name = "day_host_data")
host_data :: proc "c" (vm: ^VM, value: Handle, type: ^day.Host_Class) -> rawptr {
	v, ok := day.handle_get(vm, value)
	if !ok || !day.is_kind(v, .Host) { return nil }
	o := (^day.Host_Object)(day.as_cell(v))
	return o.class == type ? o.data : nil
}

@(export, link_name = "day_promise")
promise :: proc "c" (vm: ^VM, resolve, reject: ^Handle) -> Handle {
	_, alive := day.enter(vm)
	if !alive || !day.host_ready(vm, 3) { return FAILED }
	p := day.promise_new(vm)
	yes, no := day.new_resolvers(vm, p)
	if resolve != nil { resolve^ = day.handle_new(vm, day.from_cell(yes)) }
	if reject != nil { reject^ = day.handle_new(vm, day.from_cell(no)) }
	return day.handle_new(vm, day.from_cell(p))
}

@(export, link_name = "day_promise_status")
promise_status :: proc "c" (vm: ^VM, promise: Handle) -> Promise_Status {
	v, ok := day.handle_get(vm, promise)
	if !ok || !day.is_kind(v, .Promise) { return .Not_A_Promise }
	return Promise_Status(int((^day.Promise)(day.as_cell(v)).state) + 1)
}

@(export, link_name = "day_promise_result")
promise_result :: proc "c" (vm: ^VM, promise: Handle) -> Handle {
	v, ok := day.handle_get(vm, promise)
	if !ok || !day.is_kind(v, .Promise) { return Handle(day.UNDEFINED) }
	p := (^day.Promise)(day.as_cell(v))
	if p.state == .Pending { return Handle(day.UNDEFINED) }
	p.handled = true
	return day.handle_new(vm, p.value)
}

@(export, link_name = "day_array_buffer")
array_buffer :: proc "c" (vm: ^VM, bytes: [^]u8, length: uint, release: day.Host_Release, data: rawptr) -> Handle {
	_, alive := day.enter(vm)
	if !alive || !day.host_ready(vm, 1) { return FAILED }
	if length > day.MAX_BUFFER_BYTES {
		day.throw_range(vm, "Array buffer allocation failed")
		return day.handle_fail(vm)
	}
	if bytes == nil {
		b, ok := day.buffer_new(vm, vm.protos[.Array_Buffer], int(length))
		return day.handle_result(vm, day.from_cell(b), ok)
	}
	if uintptr(bytes) & 7 != 0 {
		day.throw_range(vm, "Array buffer memory must be aligned to 8 bytes")
		return day.handle_fail(vm)
	}
	return day.handle_new(vm, day.from_cell(day.host_buffer_new(vm, bytes, int(length), release, data)))
}

@(export, link_name = "day_bytes")
bytes :: proc "c" (vm: ^VM, buffer: Handle, length: ^uint) -> rawptr {
	store_size(length, 0)
	_, alive := day.enter(vm)
	if !alive { return nil }
	v, ok := day.handle_get(vm, buffer)
	if !ok || !day.is_cell(v) { return nil }
	#partial switch day.cell_kind(v) {
	case .Array_Buffer, .Shared_Array_Buffer:
		b := (^day.Array_Buffer)(day.as_cell(v))
		day.buffer_sync(vm, b)
		store_size(length, b.len)
		return b.data
	case .Typed_Array, .Data_View:
		t := (^day.Typed_Array)(day.as_cell(v))
		if t.buffer != nil { day.buffer_sync(vm, t.buffer) }
		store_size(length, t.len << t.shift)
		return t.data
	}
	return nil
}

@(export, link_name = "day_detach")
detach :: proc "c" (vm: ^VM, buffer: Handle) -> bool {
	_, alive := day.enter(vm)
	if !alive { return false }
	v, ok := day.handle_get(vm, buffer)
	if !ok { return false }
	if !day.is_kind(v, .Array_Buffer) || .Immutable in (^day.Array_Buffer)(day.as_cell(v)).bflags {
		day.throw_type(vm, "%s is not a detachable ArrayBuffer", v)
		return day.handle_check(vm, false)
	}
	b := (^day.Array_Buffer)(day.as_cell(v))
	if .Detached in b.bflags {
		day.throw_type(vm, "The ArrayBuffer is already detached, its memory may belong to another one")
		return day.handle_check(vm, false)
	}
	day.buffer_detach(vm, b)
	return true
}

when #config(DAY_HOST_STATS, false) {
	@(export, link_name = "host_gc_stats")
	host_gc_stats :: proc "c" (vm: ^VM, count, total, longest: ^u64) {
		s := &vm.heap.stats
		count^, total^, longest^ = u64(s.minor + s.major), u64(s.total_ns), u64(s.max_ns)
	}
}
