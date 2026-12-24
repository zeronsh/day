#include "day.h"
#include <math.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "%s:%d: %s\n", __FILE__, __LINE__, #x); _exit(1); } } while (0)
#ifndef SLACK
#define SLACK 100
#endif
#ifndef LOAD
#define LOAD 1
#endif
#ifndef BUDGET
#define BUDGET 20
#endif
#ifndef SMALL_STACKS
#define SMALL_STACKS 1
#endif
#define UNUSED __attribute__((unused))

UNUSED static day_value eval(day_vm *vm, const char *source) { return day_eval(vm, "test.js", source, strlen(source)); }

UNUSED static double eval_number(day_vm *vm, const char *source) {
	day_scope scope = day_open_scope(vm);
	double n = NAN;
	day_value v = eval(vm, source);
	if (day_typeof(vm, v) == DAY_EXCEPTION) fprintf(stderr, "%s\n", day_inspect(vm, day_take_exception(vm), NULL));
	else CHECK(day_to_number(vm, v, &n));
	day_close_scope(vm, scope, day_undefined());
	return n;
}

UNUSED static bool is_text(day_vm *vm, day_value v, const char *expected) {
	size_t length = 0;
	const char *text = day_to_string(vm, v, &length);
	if (text && strlen(expected) == length && memcmp(text, expected, length) == 0) return true;
	fprintf(stderr, "got %s, expected %s\n", text ? text : "an exception", expected);
	return false;
}

UNUSED static bool throws(day_vm *vm, day_value v, const char *expected) {
	if (day_typeof(vm, v) != DAY_EXCEPTION) { fprintf(stderr, "expected %s, nothing was thrown\n", expected); return false; }
	return is_text(vm, day_take_exception(vm), expected);
}

UNUSED static void put_global(day_vm *vm, const char *name, day_value v) { CHECK(day_set(vm, day_global(vm), name, v)); }

UNUSED static uint64_t now_ms(void) {
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return (uint64_t)t.tv_sec * 1000 + (uint64_t)t.tv_nsec / 1000000;
}

UNUSED static uint64_t now_us(void) {
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return (uint64_t)t.tv_sec * 1000000 + (uint64_t)t.tv_nsec / 1000;
}
