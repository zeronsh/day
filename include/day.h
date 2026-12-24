#ifndef DAY_H
#define DAY_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct day_vm day_vm;
typedef struct day_value { uint64_t bits; } day_value;
typedef struct day_ref { uint64_t bits; } day_ref;
typedef struct day_scope { uint64_t bits; } day_scope;

typedef enum day_type {
	DAY_EXCEPTION, DAY_UNDEFINED, DAY_NULL, DAY_BOOLEAN, DAY_NUMBER, DAY_STRING, DAY_SYMBOL, DAY_BIGINT, DAY_OBJECT, DAY_FUNCTION
} day_type;
typedef enum day_error { DAY_ERROR, DAY_TYPE_ERROR, DAY_RANGE_ERROR, DAY_SYNTAX_ERROR, DAY_REFERENCE_ERROR } day_error;
typedef enum day_promise_state { DAY_NOT_A_PROMISE, DAY_PENDING, DAY_FULFILLED, DAY_REJECTED } day_promise_state;
enum { DAY_STRIP_SOURCE = 1, DAY_STRIP_LINES = 3, DAY_TRUSTED = 1, DAY_BORROWED = 2 };
enum { DAY_WRITABLE = 1, DAY_ENUMERABLE = 2, DAY_CONFIGURABLE = 4 };

typedef struct day_arguments {
	void *data;
	day_value self;
	day_value target;
	const day_value *values;
	size_t count;
} day_arguments;

typedef struct day_class { void (*finalize)(void *data); } day_class;

typedef day_value (*day_callback)(day_vm *vm, const day_arguments *arguments);
typedef void (*day_release)(void *data);
typedef void (*day_console)(void *data, bool error, const char *text, size_t length);
typedef day_value (*day_module_resolve)(day_vm *vm, void *data, const char *specifier, const char *referrer);
typedef day_value (*day_module_load)(day_vm *vm, void *data, const char *name, const char *type);

day_vm *day_new(void);
const char *day_new_error(void);
void day_free(day_vm *vm);
void day_set_heap_limit(day_vm *vm, size_t bytes);
size_t day_heap_size(day_vm *vm);
void day_collect(day_vm *vm);
bool day_idle(day_vm *vm, uint64_t microseconds);
void day_adjust_memory(day_vm *vm, ptrdiff_t bytes);
day_vm *day_enter(day_vm *vm);
void day_leave(day_vm *vm, day_vm *outer);
void day_set_eval(day_vm *vm, bool allowed);
bool day_freeze(day_vm *vm);
void day_set_stack(day_vm *vm, void *low, void *high);
void day_set_console(day_vm *vm, day_console console, void *data);
void day_set_modules(day_vm *vm, day_module_resolve resolve, day_module_load load, void *data);

bool day_set_time_limit(day_vm *vm, uint64_t milliseconds);
void day_interrupt(day_vm *vm);
bool day_is_interrupt(day_vm *vm, day_value error);

day_scope day_open_scope(day_vm *vm);
day_value day_close_scope(day_vm *vm, day_scope scope, day_value keep);
day_ref day_hold(day_vm *vm, day_value value);
day_value day_held(day_vm *vm, day_ref ref);
void day_drop(day_vm *vm, day_ref ref);

day_value day_eval(day_vm *vm, const char *name, const char *source, size_t length);
day_value day_compile(day_vm *vm, const char *name, const char *source, size_t length);
day_value day_eval_module(day_vm *vm, const char *name, const char *source, size_t length);
day_value day_import(day_vm *vm, const char *specifier);
day_value day_compile_module(day_vm *vm, const char *name, const char *source, size_t length);
day_value day_save(day_vm *vm, day_value function, unsigned flags);
day_value day_load(day_vm *vm, const void *bytes, size_t length, unsigned flags);
day_value day_call(day_vm *vm, day_value function, day_value self, const day_value *arguments, size_t count);
day_value day_construct(day_vm *vm, day_value constructor, const day_value *arguments, size_t count);

bool day_run_jobs(day_vm *vm);
bool day_has_jobs(day_vm *vm);
bool day_next_rejection(day_vm *vm, day_value *reason);

day_value day_throw(day_vm *vm, day_value error);
day_value day_throw_error(day_vm *vm, day_error kind, const char *message);
day_value day_take_exception(day_vm *vm);

day_value day_undefined(void);
day_value day_null(void);
day_value day_boolean(bool value);
day_value day_number(double value);
day_value day_bigint(day_vm *vm, int64_t value);
day_value day_bigint_words(day_vm *vm, bool negative, const uint64_t *words, size_t count);
day_value day_string(day_vm *vm, const char *utf8, size_t length);
day_value day_object(day_vm *vm);
day_value day_array(day_vm *vm, const day_value *values, size_t count);
day_value day_global(day_vm *vm);

day_type day_typeof(day_vm *vm, day_value value);
bool day_is_array(day_vm *vm, day_value value);
bool day_equal(day_vm *vm, day_value a, day_value b);
bool day_to_boolean(day_vm *vm, day_value value);
bool day_to_number(day_vm *vm, day_value value, double *number);
bool day_to_int64(day_vm *vm, day_value value, int64_t *integer);
size_t day_bigint_read(day_vm *vm, day_value value, bool *negative, uint64_t *words, size_t capacity);
size_t day_utf8(day_vm *vm, day_value string, char *buffer, size_t capacity);
const char *day_to_string(day_vm *vm, day_value value, size_t *length);
const char *day_inspect(day_vm *vm, day_value value, size_t *length);

day_value day_get(day_vm *vm, day_value object, const char *name);
day_value day_get_key(day_vm *vm, day_value object, day_value key);
day_value day_keys(day_vm *vm, day_value object);
bool day_set(day_vm *vm, day_value object, const char *name, day_value value);
bool day_set_key(day_vm *vm, day_value object, day_value key, day_value value);
bool day_delete(day_vm *vm, day_value object, day_value key);
bool day_define(day_vm *vm, day_value object, day_value key, day_value value, int flags);
bool day_define_accessor(day_vm *vm, day_value object, day_value key, day_value getter, day_value setter, int flags);

day_value day_function(day_vm *vm, const char *name, int length, day_callback callback, void *data, day_release release);
day_value day_constructor(day_vm *vm, const char *name, int length, day_callback callback, void *data, day_release release, day_value prototype);
day_value day_host_object(day_vm *vm, const day_class *type, void *data, day_value prototype);
void *day_host_data(day_vm *vm, day_value value, const day_class *type);

day_value day_promise(day_vm *vm, day_value *resolve, day_value *reject);
day_promise_state day_promise_status(day_vm *vm, day_value promise);
day_value day_promise_result(day_vm *vm, day_value promise);

day_value day_array_buffer(day_vm *vm, void *bytes, size_t length, day_release release, void *data);
void *day_bytes(day_vm *vm, day_value buffer, size_t *length);
bool day_detach(day_vm *vm, day_value buffer);

#ifdef __cplusplus
}
#endif

#endif
