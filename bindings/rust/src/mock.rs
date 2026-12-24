use crate::raw::*;
use std::cell::RefCell;
use std::ffi::{c_char, c_int, c_void, CStr};

#[derive(Clone)]
enum Cell {
    Undefined,
    Null,
    Boolean(bool),
    Number(f64),
    Exception,
    Text(Vec<u8>),
    Wide(bool, [u64; 2]),
    Object(usize),
}

#[derive(Default)]
struct Object {
    properties: Vec<(Vec<u8>, Cell)>,
    function: Option<Function>,
    host: Option<(*const day_class, *mut c_void)>,
    promise: Option<(day_promise_state, Cell)>,
    settles: Option<(usize, bool)>,
    list: bool,
    bytes: Option<(*mut c_void, usize, Option<day_release>, *mut c_void, Vec<u64>)>,
}

#[derive(Clone, Copy)]
struct Function {
    callback: day_callback,
    data: *mut c_void,
    release: Option<day_release>,
    prototype: Option<usize>,
}

#[derive(Default)]
struct State {
    handles: Vec<Cell>,
    refs: Vec<Option<Cell>>,
    objects: Vec<Object>,
    pending: Option<Cell>,
    depth: usize,
}

type Vm = RefCell<State>;

const CONSTANTS: u64 = 8;
const HANDLES: u64 = 1 << 32;
const NUMBERS: u64 = 1 << 63;

unsafe fn state<'a>(vm: *mut day_vm) -> &'a Vm {
    unsafe { &*vm.cast::<Vm>() }
}

fn give(vm: &Vm, cell: Cell) -> day_value {
    let bits = match cell {
        Cell::Undefined => 1,
        Cell::Null => 2,
        Cell::Boolean(value) => 3 + u64::from(value),
        Cell::Exception => 5,
        Cell::Number(value) => NUMBERS | value.to_bits() >> 1,
        cell => {
            let mut state = vm.borrow_mut();
            state.handles.push(cell);
            HANDLES + state.handles.len() as u64 - 1
        }
    };
    day_value { bits }
}

fn take(vm: &Vm, value: day_value) -> Cell {
    match value.bits {
        0 | 1 => Cell::Undefined,
        2 => Cell::Null,
        3 | 4 => Cell::Boolean(value.bits == 4),
        5 => Cell::Exception,
        bits if bits & NUMBERS != 0 => Cell::Number(f64::from_bits(bits << 1)),
        bits => {
            assert!(bits >= CONSTANTS);
            vm.borrow().handles[(bits - HANDLES) as usize].clone()
        }
    }
}

fn object(vm: &Vm, object: Object) -> Cell {
    let mut state = vm.borrow_mut();
    state.objects.push(object);
    Cell::Object(state.objects.len() - 1)
}

fn index(vm: &Vm, value: day_value) -> Option<usize> {
    match take(vm, value) {
        Cell::Object(at) => Some(at),
        _ => None,
    }
}

fn name(vm: &Vm, key: day_value) -> Vec<u8> {
    match take(vm, key) {
        Cell::Text(text) => text,
        Cell::Number(number) => number.to_string().into_bytes(),
        _ => b"?".to_vec(),
    }
}

fn throw(vm: &Vm, kind: &str, message: &str) -> day_value {
    let properties = [("name", kind), ("message", message)].map(|(key, text)| (key.into(), Cell::Text(text.into())));
    let error = object(vm, Object { properties: properties.into(), ..Object::default() });
    vm.borrow_mut().pending = Some(error);
    day_value { bits: 5 }
}

fn read(vm: &Vm, value: day_value, key: &[u8]) -> Option<Cell> {
    let at = index(vm, value)?;
    let state = vm.borrow();
    let found = state.objects[at].properties.iter().find(|property| property.0 == key);
    Some(found.map_or(Cell::Undefined, |property| property.1.clone()))
}

fn write(vm: &Vm, value: day_value, key: Vec<u8>, item: day_value) -> bool {
    let (Some(at), item) = (index(vm, value), take(vm, item)) else {
        throw(vm, "TypeError", "not an object");
        return false;
    };
    let mut state = vm.borrow_mut();
    let properties = &mut state.objects[at].properties;
    match properties.iter_mut().find(|property| property.0 == key) {
        Some(property) => property.1 = item,
        None => properties.push((key, item)),
    }
    true
}

pub unsafe fn day_new() -> *mut day_vm {
    let vm = Vm::default();
    object(&vm, Object::default());
    Box::into_raw(Box::new(vm)).cast()
}

pub unsafe fn day_new_error() -> *const c_char {
    c"a VM could not be created".as_ptr()
}

pub unsafe fn day_free(vm: *mut day_vm) {
    let vm = unsafe { Box::from_raw(vm.cast::<Vm>()) };
    assert_eq!(vm.borrow().depth, 0);
    let objects = std::mem::take(&mut vm.borrow_mut().objects);
    for object in objects {
        unsafe {
            if let Some((class, data)) = object.host {
                if let Some(finalize) = (*class).finalize {
                    finalize(data);
                }
            }
            if let Some(Function { data, release: Some(release), .. }) = object.function {
                release(data);
            }
            if let Some((_, _, Some(release), data, _)) = object.bytes {
                release(data);
            }
        }
    }
}

pub unsafe fn day_set_heap_limit(_: *mut day_vm, _: usize) {}
pub unsafe fn day_heap_size(_: *mut day_vm) -> usize {
    0
}
pub unsafe fn day_collect(_: *mut day_vm) {}
pub unsafe fn day_idle(_: *mut day_vm, _: u64) -> bool {
    false
}
pub unsafe fn day_adjust_memory(_: *mut day_vm, _: isize) {}
pub unsafe fn day_set_eval(_: *mut day_vm, _: bool) {}
pub unsafe fn day_freeze(_: *mut day_vm) -> bool {
    true
}
pub unsafe fn day_set_time_limit(_: *mut day_vm, _: u64) -> bool {
    true
}
pub unsafe fn day_interrupt(_: *mut day_vm) {}
pub unsafe fn day_is_interrupt(_: *mut day_vm, _: day_value) -> bool {
    false
}
pub unsafe fn day_set_console(_: *mut day_vm, _: Option<day_console>, _: *mut c_void) {}
pub unsafe fn day_set_modules(_: *mut day_vm, _: Option<day_module_resolve>, _: Option<day_module_load>, _: *mut c_void) {}

pub unsafe fn day_enter(vm: *mut day_vm) -> *mut day_vm {
    unsafe { state(vm) }.borrow_mut().depth += 1;
    std::ptr::null_mut()
}

pub unsafe fn day_leave(vm: *mut day_vm, _: *mut day_vm) {
    unsafe { state(vm) }.borrow_mut().depth -= 1;
}

pub unsafe fn day_open_scope(vm: *mut day_vm) -> day_scope {
    day_scope { bits: unsafe { state(vm) }.borrow().handles.len() as u64 }
}

pub unsafe fn day_close_scope(vm: *mut day_vm, scope: day_scope, keep: day_value) -> day_value {
    let vm = unsafe { state(vm) };
    let kept = take(vm, keep);
    vm.borrow_mut().handles.truncate(scope.bits as usize);
    give(vm, kept)
}

pub unsafe fn day_hold(vm: *mut day_vm, value: day_value) -> day_ref {
    let vm = unsafe { state(vm) };
    let cell = take(vm, value);
    let mut state = vm.borrow_mut();
    state.refs.push(Some(cell));
    day_ref { bits: state.refs.len() as u64 }
}

pub unsafe fn day_held(vm: *mut day_vm, held: day_ref) -> day_value {
    let vm = unsafe { state(vm) };
    let cell = vm.borrow().refs[held.bits as usize - 1].clone();
    give(vm, cell.unwrap())
}

pub unsafe fn day_drop(vm: *mut day_vm, held: day_ref) {
    assert!(unsafe { state(vm) }.borrow_mut().refs[held.bits as usize - 1].take().is_some());
}

pub unsafe fn day_eval(vm: *mut day_vm, _: *const c_char, source: *const c_char, length: usize) -> day_value {
    let vm = unsafe { state(vm) };
    let source = unsafe { std::slice::from_raw_parts(source.cast::<u8>(), length) };
    match std::str::from_utf8(source).ok().and_then(|text| text.trim().parse().ok()) {
        Some(number) => give(vm, Cell::Number(number)),
        None => throw(vm, "SyntaxError", "the mock only reads numbers"),
    }
}

pub unsafe fn day_compile(vm: *mut day_vm, name: *const c_char, source: *const c_char, length: usize) -> day_value {
    unsafe { day_eval(vm, name, source, length) }
}
pub unsafe fn day_eval_module(vm: *mut day_vm, name: *const c_char, source: *const c_char, length: usize) -> day_value {
    unsafe { day_eval(vm, name, source, length) }
}
pub unsafe fn day_import(vm: *mut day_vm, _: *const c_char) -> day_value {
    throw(unsafe { state(vm) }, "TypeError", "the mock has no modules")
}

unsafe fn invoke(vm: *mut day_vm, function: day_value, this: day_value, target: day_value, arguments: *const day_value, count: usize) -> day_value {
    let shared = unsafe { state(vm) };
    let Some(at) = index(shared, function) else { return throw(shared, "TypeError", "not a function") };
    let settles = shared.borrow().objects[at].settles;
    if let Some((promise, fulfilled)) = settles {
        let value = if count > 0 { take(shared, unsafe { *arguments }) } else { Cell::Undefined };
        let mut state = shared.borrow_mut();
        let slot = &mut state.objects[promise].promise;
        if matches!(slot, Some((DAY_PENDING, _))) {
            *slot = Some((if fulfilled { DAY_FULFILLED } else { DAY_REJECTED }, value));
        }
        return day_value { bits: 1 };
    }
    let Some(function) = shared.borrow().objects[at].function else { return throw(shared, "TypeError", "not a function") };
    let floor = shared.borrow().handles.len();
    let arguments = day_arguments { data: function.data, this, target, values: arguments, count };
    let result = unsafe { (function.callback)(vm, &arguments) };
    let result = take(shared, result);
    shared.borrow_mut().handles.truncate(floor);
    give(shared, result)
}

pub unsafe fn day_call(vm: *mut day_vm, function: day_value, this: day_value, arguments: *const day_value, count: usize) -> day_value {
    unsafe { invoke(vm, function, this, day_value { bits: 1 }, arguments, count) }
}

pub unsafe fn day_construct(vm: *mut day_vm, constructor: day_value, arguments: *const day_value, count: usize) -> day_value {
    unsafe { invoke(vm, constructor, day_value { bits: 1 }, constructor, arguments, count) }
}

pub unsafe fn day_run_jobs(_: *mut day_vm) -> bool {
    true
}
pub unsafe fn day_has_jobs(_: *mut day_vm) -> bool {
    false
}
pub unsafe fn day_next_rejection(_: *mut day_vm, _: *mut day_value) -> bool {
    false
}

pub unsafe fn day_throw(vm: *mut day_vm, error: day_value) -> day_value {
    let vm = unsafe { state(vm) };
    let error = take(vm, error);
    vm.borrow_mut().pending = Some(error);
    day_value { bits: 5 }
}

pub unsafe fn day_throw_error(vm: *mut day_vm, kind: day_error, message: *const c_char) -> day_value {
    let kind = ["Error", "TypeError", "RangeError", "SyntaxError", "ReferenceError"][kind as usize];
    throw(unsafe { state(vm) }, kind, &unsafe { CStr::from_ptr(message) }.to_string_lossy())
}

pub unsafe fn day_take_exception(vm: *mut day_vm) -> day_value {
    let vm = unsafe { state(vm) };
    let pending = vm.borrow_mut().pending.take();
    give(vm, pending.unwrap_or(Cell::Undefined))
}

pub unsafe fn day_undefined() -> day_value {
    day_value { bits: 1 }
}
pub unsafe fn day_null() -> day_value {
    day_value { bits: 2 }
}
pub unsafe fn day_boolean(value: bool) -> day_value {
    day_value { bits: 3 + u64::from(value) }
}
pub unsafe fn day_number(value: f64) -> day_value {
    day_value { bits: NUMBERS | value.to_bits() >> 1 }
}

pub unsafe fn day_bigint_words(vm: *mut day_vm, negative: bool, words: *const u64, count: usize) -> day_value {
    let words = unsafe { std::slice::from_raw_parts(words, count) };
    give(unsafe { state(vm) }, Cell::Wide(negative, [words[0], words[1]]))
}

pub unsafe fn day_string(vm: *mut day_vm, utf8: *const c_char, length: usize) -> day_value {
    give(unsafe { state(vm) }, Cell::Text(unsafe { std::slice::from_raw_parts(utf8.cast(), length) }.to_vec()))
}

pub unsafe fn day_object(vm: *mut day_vm) -> day_value {
    let vm = unsafe { state(vm) };
    let made = object(vm, Object::default());
    give(vm, made)
}

pub unsafe fn day_array(vm: *mut day_vm, values: *const day_value, count: usize) -> day_value {
    let vm = unsafe { state(vm) };
    let values = if count == 0 { &[] } else { unsafe { std::slice::from_raw_parts(values, count) } };
    let properties = values.iter().enumerate().map(|(at, value)| (at.to_string().into_bytes(), take(vm, *value))).collect();
    let made = object(vm, Object { properties, list: true, ..Object::default() });
    give(vm, made)
}

pub unsafe fn day_global(vm: *mut day_vm) -> day_value {
    give(unsafe { state(vm) }, Cell::Object(0))
}

pub unsafe fn day_typeof(vm: *mut day_vm, value: day_value) -> day_type {
    let vm = unsafe { state(vm) };
    match take(vm, value) {
        Cell::Undefined => DAY_UNDEFINED,
        Cell::Null => DAY_NULL,
        Cell::Boolean(_) => DAY_BOOLEAN,
        Cell::Number(_) => DAY_NUMBER,
        Cell::Exception => DAY_EXCEPTION,
        Cell::Text(_) => DAY_STRING,
        Cell::Wide(..) => DAY_BIGINT,
        Cell::Object(at) => {
            let state = vm.borrow();
            if state.objects[at].function.is_some() || state.objects[at].settles.is_some() { DAY_FUNCTION } else { DAY_OBJECT }
        }
    }
}

pub unsafe fn day_is_array(vm: *mut day_vm, value: day_value) -> bool {
    let vm = unsafe { state(vm) };
    index(vm, value).is_some_and(|at| vm.borrow().objects[at].list)
}

pub unsafe fn day_equal(vm: *mut day_vm, a: day_value, b: day_value) -> bool {
    let vm = unsafe { state(vm) };
    match (take(vm, a), take(vm, b)) {
        (Cell::Object(a), Cell::Object(b)) => a == b,
        (Cell::Text(a), Cell::Text(b)) => a == b,
        (Cell::Number(a), Cell::Number(b)) => a == b,
        _ => a == b,
    }
}

pub unsafe fn day_to_boolean(_: *mut day_vm, value: day_value) -> bool {
    !matches!(value.bits, 1..=3)
}

pub unsafe fn day_to_number(vm: *mut day_vm, value: day_value, number: *mut f64) -> bool {
    let vm = unsafe { state(vm) };
    let Cell::Number(found) = take(vm, value) else {
        throw(vm, "TypeError", "not a number");
        return false;
    };
    unsafe { *number = found };
    true
}

pub unsafe fn day_bigint_read(vm: *mut day_vm, value: day_value, negative: *mut bool, words: *mut u64, capacity: usize) -> usize {
    let Cell::Wide(sign, found) = take(unsafe { state(vm) }, value) else { return usize::MAX };
    unsafe {
        *negative = sign;
        std::ptr::copy_nonoverlapping(found.as_ptr(), words, capacity.min(2));
    }
    2
}

pub unsafe fn day_utf8(vm: *mut day_vm, string: day_value, buffer: *mut c_char, capacity: usize) -> usize {
    let Cell::Text(text) = take(unsafe { state(vm) }, string) else { return usize::MAX };
    if text.len() <= capacity {
        unsafe { std::ptr::copy_nonoverlapping(text.as_ptr(), buffer.cast(), text.len()) };
    }
    text.len()
}

pub unsafe fn day_to_string(vm: *mut day_vm, value: day_value, length: *mut usize) -> *const c_char {
    unsafe { day_inspect(vm, value, length) }
}

pub unsafe fn day_inspect(_: *mut day_vm, _: day_value, length: *mut usize) -> *const c_char {
    unsafe { *length = 4 };
    c"mock".as_ptr()
}

pub unsafe fn day_get(vm: *mut day_vm, object: day_value, name: *const c_char) -> day_value {
    let vm = unsafe { state(vm) };
    let name = unsafe { CStr::from_ptr(name) }.to_bytes();
    let list = index(vm, object).filter(|at| name == b"length" && vm.borrow().objects[*at].list);
    let found = match list {
        Some(at) => Some(Cell::Number(vm.borrow().objects[at].properties.len() as f64)),
        None => read(vm, object, name),
    };
    found.map_or_else(|| throw(vm, "TypeError", "not an object"), |cell| give(vm, cell))
}

pub unsafe fn day_get_key(vm: *mut day_vm, object: day_value, key: day_value) -> day_value {
    let vm = unsafe { state(vm) };
    read(vm, object, &name(vm, key)).map_or_else(|| throw(vm, "TypeError", "not an object"), |cell| give(vm, cell))
}

pub unsafe fn day_keys(vm: *mut day_vm, value: day_value) -> day_value {
    let shared = unsafe { state(vm) };
    let Some(at) = index(shared, value) else { return throw(shared, "TypeError", "not an object") };
    let keys: Vec<Vec<u8>> = shared.borrow().objects[at].properties.iter().map(|property| property.0.clone()).collect();
    let properties = keys.into_iter().enumerate().map(|(at, key)| (at.to_string().into_bytes(), Cell::Text(key))).collect();
    let made = object(shared, Object { properties, list: true, ..Object::default() });
    give(shared, made)
}

pub unsafe fn day_set(vm: *mut day_vm, object: day_value, name: *const c_char, value: day_value) -> bool {
    write(unsafe { state(vm) }, object, unsafe { CStr::from_ptr(name) }.to_bytes().to_vec(), value)
}

pub unsafe fn day_set_key(vm: *mut day_vm, object: day_value, key: day_value, value: day_value) -> bool {
    let vm = unsafe { state(vm) };
    write(vm, object, name(vm, key), value)
}

pub unsafe fn day_delete(vm: *mut day_vm, object: day_value, key: day_value) -> bool {
    let vm = unsafe { state(vm) };
    let key = name(vm, key);
    if let Some(at) = index(vm, object) {
        vm.borrow_mut().objects[at].properties.retain(|property| property.0 != key);
    }
    true
}

pub unsafe fn day_define(vm: *mut day_vm, object: day_value, key: day_value, value: day_value, _: c_int) -> bool {
    unsafe { day_set_key(vm, object, key, value) }
}

pub unsafe fn day_define_accessor(vm: *mut day_vm, object: day_value, key: day_value, getter: day_value, _: day_value, _: c_int) -> bool {
    unsafe { day_set_key(vm, object, key, getter) }
}

pub unsafe fn day_function(vm: *mut day_vm, _: *const c_char, _: c_int, callback: day_callback, data: *mut c_void, release: Option<day_release>) -> day_value {
    let vm = unsafe { state(vm) };
    let function = Some(Function { callback, data, release, prototype: None });
    let made = object(vm, Object { function, ..Object::default() });
    give(vm, made)
}

pub unsafe fn day_constructor(vm: *mut day_vm, name: *const c_char, length: c_int, callback: day_callback, data: *mut c_void, release: Option<day_release>, prototype: day_value) -> day_value {
    unsafe {
        let made = day_function(vm, name, length, callback, data, release);
        day_set(vm, made, c"prototype".as_ptr(), prototype);
        let shared = state(vm);
        if let (Some(at), Some(prototype)) = (index(shared, made), index(shared, prototype)) {
            if let Some(function) = &mut shared.borrow_mut().objects[at].function {
                function.prototype = Some(prototype);
            }
        }
        made
    }
}

pub unsafe fn day_host_object(vm: *mut day_vm, class: *const day_class, data: *mut c_void, prototype: day_value) -> day_value {
    let shared = unsafe { state(vm) };
    let inherited = index(shared, prototype).map(|at| shared.borrow().objects[at].properties.clone());
    let made = object(shared, Object { host: Some((class, data)), properties: inherited.unwrap_or_default(), ..Object::default() });
    give(shared, made)
}

pub unsafe fn day_host_data(vm: *mut day_vm, value: day_value, class: *const day_class) -> *mut c_void {
    let vm = unsafe { state(vm) };
    let host = index(vm, value).and_then(|at| vm.borrow().objects[at].host);
    host.filter(|host| host.0 == class).map_or(std::ptr::null_mut(), |host| host.1)
}

pub unsafe fn day_promise(vm: *mut day_vm, resolve: *mut day_value, reject: *mut day_value) -> day_value {
    let vm = unsafe { state(vm) };
    let promise = object(vm, Object { promise: Some((DAY_PENDING, Cell::Undefined)), ..Object::default() });
    let Cell::Object(at) = promise else { unreachable!() };
    for (slot, fulfilled) in [(resolve, true), (reject, false)] {
        let made = object(vm, Object { settles: Some((at, fulfilled)), ..Object::default() });
        unsafe { *slot = give(vm, made) };
    }
    give(vm, promise)
}

fn promise(vm: &Vm, value: day_value) -> Option<(day_promise_state, Cell)> {
    index(vm, value).and_then(|at| vm.borrow().objects[at].promise.clone())
}

pub unsafe fn day_promise_status(vm: *mut day_vm, value: day_value) -> day_promise_state {
    promise(unsafe { state(vm) }, value).map_or(DAY_NOT_A_PROMISE, |promise| promise.0)
}

pub unsafe fn day_promise_result(vm: *mut day_vm, value: day_value) -> day_value {
    let vm = unsafe { state(vm) };
    promise(vm, value).map_or(day_value { bits: 1 }, |promise| give(vm, promise.1))
}

pub unsafe fn day_array_buffer(vm: *mut day_vm, bytes: *mut c_void, length: usize, release: Option<day_release>, data: *mut c_void) -> day_value {
    let vm = unsafe { state(vm) };
    let mut own = vec![0u64; if bytes.is_null() { length.div_ceil(8) } else { 0 }];
    let at = if bytes.is_null() { own.as_mut_ptr().cast() } else { bytes };
    let properties = vec![(b"byteLength".to_vec(), Cell::Number(length as f64))];
    let made = object(vm, Object { bytes: Some((at, length, release, data, own)), properties, ..Object::default() });
    give(vm, made)
}

pub unsafe fn day_bytes(vm: *mut day_vm, buffer: day_value, length: *mut usize) -> *mut c_void {
    let vm = unsafe { state(vm) };
    let found = index(vm, buffer).and_then(|at| vm.borrow().objects[at].bytes.as_ref().map(|bytes| (bytes.0, bytes.1)));
    let (at, size) = found.unwrap_or((std::ptr::null_mut(), 0));
    unsafe { *length = size };
    at
}

pub unsafe fn day_detach(_: *mut day_vm, _: day_value) -> bool {
    true
}
