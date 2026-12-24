#![allow(non_camel_case_types)]

use std::ffi::{c_char, c_int, c_void};

#[repr(C)]
pub struct day_vm {
    _opaque: [u8; 0],
    _pinned: std::marker::PhantomData<(*mut u8, std::marker::PhantomPinned)>,
}

#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct day_value {
    pub bits: u64,
}

#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct day_ref {
    pub bits: u64,
}

#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct day_scope {
    pub bits: u64,
}

pub type day_type = c_int;
pub const DAY_EXCEPTION: day_type = 0;
pub const DAY_UNDEFINED: day_type = 1;
pub const DAY_NULL: day_type = 2;
pub const DAY_BOOLEAN: day_type = 3;
pub const DAY_NUMBER: day_type = 4;
pub const DAY_STRING: day_type = 5;
pub const DAY_SYMBOL: day_type = 6;
pub const DAY_BIGINT: day_type = 7;
pub const DAY_OBJECT: day_type = 8;
pub const DAY_FUNCTION: day_type = 9;

pub type day_error = c_int;
pub const DAY_ERROR: day_error = 0;
pub const DAY_TYPE_ERROR: day_error = 1;
pub const DAY_RANGE_ERROR: day_error = 2;
pub const DAY_SYNTAX_ERROR: day_error = 3;
pub const DAY_REFERENCE_ERROR: day_error = 4;

pub type day_promise_state = c_int;
pub const DAY_NOT_A_PROMISE: day_promise_state = 0;
pub const DAY_PENDING: day_promise_state = 1;
pub const DAY_FULFILLED: day_promise_state = 2;
pub const DAY_REJECTED: day_promise_state = 3;

pub const DAY_WRITABLE: c_int = 1;
pub const DAY_ENUMERABLE: c_int = 2;
pub const DAY_CONFIGURABLE: c_int = 4;

#[repr(C)]
pub struct day_arguments {
    pub data: *mut c_void,
    pub this: day_value,
    pub target: day_value,
    pub values: *const day_value,
    pub count: usize,
}

#[repr(C)]
pub struct day_class {
    pub finalize: Option<unsafe extern "C" fn(*mut c_void)>,
}

pub type day_callback = unsafe extern "C" fn(*mut day_vm, *const day_arguments) -> day_value;
pub type day_release = unsafe extern "C" fn(*mut c_void);
pub type day_console = unsafe extern "C" fn(*mut c_void, bool, *const c_char, usize);
pub type day_module_resolve = unsafe extern "C" fn(*mut day_vm, *mut c_void, *const c_char, *const c_char) -> day_value;
pub type day_module_load = unsafe extern "C" fn(*mut day_vm, *mut c_void, *const c_char, *const c_char) -> day_value;

#[cfg(miri)]
pub use crate::mock::*;

#[cfg(not(miri))]
extern "C" {
    pub fn day_new() -> *mut day_vm;
    pub fn day_new_error() -> *const c_char;
    pub fn day_free(vm: *mut day_vm);
    pub fn day_set_heap_limit(vm: *mut day_vm, bytes: usize);
    pub fn day_heap_size(vm: *mut day_vm) -> usize;
    pub fn day_collect(vm: *mut day_vm);
    pub fn day_idle(vm: *mut day_vm, microseconds: u64) -> bool;
    pub fn day_adjust_memory(vm: *mut day_vm, bytes: isize);
    pub fn day_enter(vm: *mut day_vm) -> *mut day_vm;
    pub fn day_leave(vm: *mut day_vm, outer: *mut day_vm);
    pub fn day_set_eval(vm: *mut day_vm, allowed: bool);
    pub fn day_freeze(vm: *mut day_vm) -> bool;
    pub fn day_set_stack(vm: *mut day_vm, low: *mut c_void, high: *mut c_void);
    pub fn day_set_console(vm: *mut day_vm, console: Option<day_console>, data: *mut c_void);
    pub fn day_set_modules(vm: *mut day_vm, resolve: Option<day_module_resolve>, load: Option<day_module_load>, data: *mut c_void);

    pub fn day_set_time_limit(vm: *mut day_vm, milliseconds: u64) -> bool;
    pub fn day_interrupt(vm: *mut day_vm);
    pub fn day_is_interrupt(vm: *mut day_vm, error: day_value) -> bool;

    pub fn day_open_scope(vm: *mut day_vm) -> day_scope;
    pub fn day_close_scope(vm: *mut day_vm, scope: day_scope, keep: day_value) -> day_value;
    pub fn day_hold(vm: *mut day_vm, value: day_value) -> day_ref;
    pub fn day_held(vm: *mut day_vm, held: day_ref) -> day_value;
    pub fn day_drop(vm: *mut day_vm, held: day_ref);

    pub fn day_eval(vm: *mut day_vm, name: *const c_char, source: *const c_char, length: usize) -> day_value;
    pub fn day_compile(vm: *mut day_vm, name: *const c_char, source: *const c_char, length: usize) -> day_value;
    pub fn day_eval_module(vm: *mut day_vm, name: *const c_char, source: *const c_char, length: usize) -> day_value;
    pub fn day_import(vm: *mut day_vm, specifier: *const c_char) -> day_value;
    pub fn day_call(vm: *mut day_vm, function: day_value, this: day_value, arguments: *const day_value, count: usize) -> day_value;
    pub fn day_construct(vm: *mut day_vm, constructor: day_value, arguments: *const day_value, count: usize) -> day_value;

    pub fn day_run_jobs(vm: *mut day_vm) -> bool;
    pub fn day_has_jobs(vm: *mut day_vm) -> bool;
    pub fn day_next_rejection(vm: *mut day_vm, reason: *mut day_value) -> bool;

    pub fn day_throw(vm: *mut day_vm, error: day_value) -> day_value;
    pub fn day_throw_error(vm: *mut day_vm, kind: day_error, message: *const c_char) -> day_value;
    pub fn day_take_exception(vm: *mut day_vm) -> day_value;

    pub fn day_undefined() -> day_value;
    pub fn day_null() -> day_value;
    pub fn day_boolean(value: bool) -> day_value;
    pub fn day_number(value: f64) -> day_value;
    pub fn day_bigint(vm: *mut day_vm, value: i64) -> day_value;
    pub fn day_bigint_words(vm: *mut day_vm, negative: bool, words: *const u64, count: usize) -> day_value;
    pub fn day_string(vm: *mut day_vm, utf8: *const c_char, length: usize) -> day_value;
    pub fn day_object(vm: *mut day_vm) -> day_value;
    pub fn day_array(vm: *mut day_vm, values: *const day_value, count: usize) -> day_value;
    pub fn day_global(vm: *mut day_vm) -> day_value;

    pub fn day_typeof(vm: *mut day_vm, value: day_value) -> day_type;
    pub fn day_is_array(vm: *mut day_vm, value: day_value) -> bool;
    pub fn day_equal(vm: *mut day_vm, a: day_value, b: day_value) -> bool;
    pub fn day_to_boolean(vm: *mut day_vm, value: day_value) -> bool;
    pub fn day_to_number(vm: *mut day_vm, value: day_value, number: *mut f64) -> bool;
    pub fn day_to_int64(vm: *mut day_vm, value: day_value, integer: *mut i64) -> bool;
    pub fn day_bigint_read(vm: *mut day_vm, value: day_value, negative: *mut bool, words: *mut u64, capacity: usize) -> usize;
    pub fn day_utf8(vm: *mut day_vm, string: day_value, buffer: *mut c_char, capacity: usize) -> usize;
    pub fn day_to_string(vm: *mut day_vm, value: day_value, length: *mut usize) -> *const c_char;
    pub fn day_inspect(vm: *mut day_vm, value: day_value, length: *mut usize) -> *const c_char;

    pub fn day_get(vm: *mut day_vm, object: day_value, name: *const c_char) -> day_value;
    pub fn day_get_key(vm: *mut day_vm, object: day_value, key: day_value) -> day_value;
    pub fn day_keys(vm: *mut day_vm, object: day_value) -> day_value;
    pub fn day_set(vm: *mut day_vm, object: day_value, name: *const c_char, value: day_value) -> bool;
    pub fn day_set_key(vm: *mut day_vm, object: day_value, key: day_value, value: day_value) -> bool;
    pub fn day_delete(vm: *mut day_vm, object: day_value, key: day_value) -> bool;
    pub fn day_define(vm: *mut day_vm, object: day_value, key: day_value, value: day_value, flags: c_int) -> bool;
    pub fn day_define_accessor(vm: *mut day_vm, object: day_value, key: day_value, getter: day_value, setter: day_value, flags: c_int) -> bool;

    pub fn day_function(vm: *mut day_vm, name: *const c_char, length: c_int, callback: day_callback, data: *mut c_void, release: Option<day_release>) -> day_value;
    pub fn day_constructor(vm: *mut day_vm, name: *const c_char, length: c_int, callback: day_callback, data: *mut c_void, release: Option<day_release>, prototype: day_value) -> day_value;
    pub fn day_host_object(vm: *mut day_vm, class: *const day_class, data: *mut c_void, prototype: day_value) -> day_value;
    pub fn day_host_data(vm: *mut day_vm, value: day_value, class: *const day_class) -> *mut c_void;

    pub fn day_promise(vm: *mut day_vm, resolve: *mut day_value, reject: *mut day_value) -> day_value;
    pub fn day_promise_status(vm: *mut day_vm, promise: day_value) -> day_promise_state;
    pub fn day_promise_result(vm: *mut day_vm, promise: day_value) -> day_value;

    pub fn day_array_buffer(vm: *mut day_vm, bytes: *mut c_void, length: usize, release: Option<day_release>, data: *mut c_void) -> day_value;
    pub fn day_bytes(vm: *mut day_vm, buffer: day_value, length: *mut usize) -> *mut c_void;
    pub fn day_detach(vm: *mut day_vm, buffer: day_value) -> bool;
}
