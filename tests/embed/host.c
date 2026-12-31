#include "day.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifndef BUDGET
#define BUDGET 200
#endif

typedef struct counter { double total; } counter;
static void counter_free(void *data) { free(data); }
static const day_class counter_class = {counter_free};

static day_value counter_new(day_vm *vm, const day_arguments *arguments) {
	counter *c = calloc(1, sizeof *c);
	return day_host_object(vm, &counter_class, c, day_get(vm, arguments->target, "prototype"));
}

static day_value counter_add(day_vm *vm, const day_arguments *arguments) {
	counter *c = day_host_data(vm, arguments->self, &counter_class);
	double n;
	if (!c) return day_throw_error(vm, DAY_TYPE_ERROR, "not a Counter");
	if (arguments->count == 0 || !day_to_number(vm, arguments->values[0], &n)) return day_throw_error(vm, DAY_TYPE_ERROR, "add needs a number");
	return day_number(c->total += n);
}

static day_value print(day_vm *vm, const day_arguments *arguments) {
	for (size_t i = 0; i < arguments->count; i++) {
		const char *text = day_to_string(vm, arguments->values[i], NULL);
		if (!text) return day_throw(vm, day_take_exception(vm));
		printf("%s%s", i ? " " : "", text);
	}
	putchar('\n');
	return day_undefined();
}

static int report(day_vm *vm) {
	day_value error = day_take_exception(vm);
	printf("uncaught %s\n", day_inspect(vm, error, NULL));
	return 1;
}

static int run(day_vm *vm, const char *name, const char *source) {
	day_scope scope = day_open_scope(vm);
	day_value reason;
	int failed = 0;
	if (day_typeof(vm, day_eval(vm, name, source, strlen(source))) == DAY_EXCEPTION) failed = report(vm);
	while (!day_run_jobs(vm)) failed = report(vm);
	while (day_next_rejection(vm, &reason)) {
		printf("unhandled rejection: %s\n", day_inspect(vm, reason, NULL));
		failed = 1;
	}
	day_close_scope(vm, scope, day_undefined());
	return failed;
}

int main(void) {
	day_vm *vm = day_new();
	if (!vm) return 1;
	day_scope scope = day_open_scope(vm);
	day_value global = day_global(vm), prototype = day_object(vm);
	day_set(vm, prototype, "add", day_function(vm, "add", 1, counter_add, NULL, NULL));
	day_set(vm, global, "Counter", day_constructor(vm, "Counter", 0, counter_new, NULL, NULL, prototype));
	day_set(vm, global, "print", day_function(vm, "print", 0, print, NULL, NULL));
	day_close_scope(vm, scope, day_undefined());
	day_set_heap_limit(vm, 16 << 20);
	if (!day_set_time_limit(vm, BUDGET)) { puts("no time limit"); return 1; }

	int failures = 0;
	failures += run(vm, "counter.js", "const c = new Counter; for (let i = 1; i <= 100; i++) c.add(i); print('total', c.add(0))");
	failures += run(vm, "subclass.js", "class Loud extends Counter { add(n) { return super.add(n) + '!' } } print(new Loud().add(3), new Loud() instanceof Counter)");
	failures += run(vm, "async.js", "(async () => { await null; print('later') })(); print('now')");
	failures += run(vm, "wrong.js", "function use(c) { return c.add('five'.length, c.add.call({}, 1)) }\nuse(new Counter)");
	failures += run(vm, "lost.js", "Promise.reject(new Error('nobody caught this'))");
	failures += run(vm, "endless.js", "try { for (;;); } catch { print('never') }");
	failures += run(vm, "greedy.js", "{ let keep = [], more = new Array(9999).fill(0); for (;;) keep.push(...more) }");
	failures += run(vm, "after.js", "print('still here')");
	day_free(vm);
	return failures == 4 ? 0 : 1;
}
