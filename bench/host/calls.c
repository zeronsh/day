#include "day.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

enum { TURNS = 20000, IN_SCOPE = 100, GROUPS = TURNS / IN_SCOPE };

static day_vm *vm;
static double sink;
static char plain[4096], wide[6000];
static const char mixed[] = "gr\xc3\xb6\xc3\x9f" "e \xe2\x82\xac \xe6\x97\xa5\xe6\x9c\xac";

static double now(void) {
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return (double)t.tv_sec * 1e9 + (double)t.tv_nsec;
}

static void finalize(void *data) { sink += data != NULL; }
static const day_class class = {finalize};

static day_value nothing(day_vm *c, const day_arguments *a) { return day_undefined(); }
static day_value add(day_vm *c, const day_arguments *a) {
	double x = 0, y = 0;
	day_to_number(c, a->values[0], &x);
	day_to_number(c, a->values[1], &y);
	return day_number(x + y);
}
static day_value text(day_vm *c, const day_arguments *a) {
	size_t length;
	const char *kept = day_to_string(c, a->values[0], &length);
	return day_string(c, kept, length);
}
static day_value back(day_vm *c, const day_arguments *a) { return day_call(c, a->values[0], day_undefined(), a->values + 1, 1); }
static day_value refuse(day_vm *c, const day_arguments *a) { return day_throw_error(c, DAY_TYPE_ERROR, "no"); }
static day_value point(day_vm *c, const day_arguments *a) {
	day_value o = day_object(c);
	day_set(c, o, "x", a->values[0]);
	day_set(c, o, "y", a->values[1]);
	return o;
}
static day_value construct(day_vm *c, const day_arguments *a) { return day_host_object(c, &class, &sink, a->target); }
static day_value unwrap(day_vm *c, const day_arguments *a) { return day_number(day_host_data(c, a->values[0], &class) != NULL); }

static day_value run(const char *source) {
	day_value v = day_eval(vm, "calls", source, strlen(source));
	if (day_typeof(vm, v) != DAY_EXCEPTION) return v;
	fprintf(stderr, "%s: %s\n", source, day_inspect(vm, day_take_exception(vm), NULL));
	exit(1);
}

#define CASE(name, source, ...)                                                       \
	static void case_##name(void) {                                                     \
		day_value it = run(source), none = day_undefined(), one[8] = {day_number(1), day_number(2), it, it, it, it, it, it}; \
		size_t length = 0;                                                                \
		(void)none, (void)one, (void)length;                                              \
		for (int group = 0; group < GROUPS; group++) {                                    \
			day_scope scope = day_open_scope(vm);                                           \
			for (int i = 0; i < IN_SCOPE; i++) { __VA_ARGS__; }                              \
			day_run_jobs(vm);                                                               \
			day_close_scope(vm, scope, none);                                               \
		}                                                                                 \
	}
#define SCRIPT(name, body)                                                            \
	static void case_##name(void) {                                                     \
		day_value it = run("(() => { let v; for (let i = 0; i < 20000; i++) { " body " } })"); \
		if (day_typeof(vm, day_call(vm, it, day_undefined(), NULL, 0)) == DAY_EXCEPTION) exit(1); \
	}
#include "calls.h"
#undef CASE
#undef SCRIPT

typedef struct measured { const char *name; void (*body)(void); } measured;
#define CASE(name, ...) {#name, case_##name},
#define SCRIPT(name, body) {#name, case_##name},
static const measured all[] = {
#include "calls.h"
};

static void bind(const char *name, day_callback callback) { day_set(vm, day_global(vm), name, day_function(vm, name, 0, callback, NULL, NULL)); }

int main(int count, char **arguments) {
	int rounds = count > 1 ? atoi(arguments[1]) : 5;
	memset(plain, 'x', sizeof plain);
	for (size_t i = 0; i < sizeof wide; i += 3) memcpy(wide + i, "\xe6\x97\xa5", 3);
	vm = day_new();
	day_scope scope = day_open_scope(vm);
	bind("nothing", nothing), bind("add", add), bind("text", text), bind("back", back), bind("refuse", refuse), bind("point", point), bind("unwrap", unwrap);
	day_set(vm, day_global(vm), "Host", day_constructor(vm, "Host", 0, construct, NULL, NULL, day_object(vm)));
	if (getenv("ENTERED")) day_enter(vm);
	for (size_t k = 0; k < sizeof all / sizeof *all; k++) {
		if (count > 2 && !strstr(all[k].name, arguments[2])) continue;
		double best = 1e18;
		for (int round = 0; round < rounds; round++) {
			day_scope inner = day_open_scope(vm);
			double from = now();
			all[k].body();
			double took = now() - from;
			if (took < best) best = took;
			day_close_scope(vm, inner, day_undefined());
		}
		printf("%-20s %10.2f\n", all[k].name, best / TURNS);
	}
	day_close_scope(vm, scope, day_undefined());
	return sink == 0.5;
}
