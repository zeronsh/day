#include "check.h"
#include <stdatomic.h>

static atomic_long delay;
static atomic_int asked, sent;
static day_vm *target;

static uint64_t now_ns(void) {
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return (uint64_t)t.tv_sec * 1000000000 + (uint64_t)t.tv_nsec;
}

static void *interrupter(void *data) {
	(void)data;
	for (int round = 1;; round++) {
		while (atomic_load(&asked) < round) usleep(20);
		long wait = atomic_load(&delay);
		if (wait < 0) return NULL;
		uint64_t until = now_ns() + (uint64_t)wait;
		while (now_ns() < until) if (until - now_ns() > 200000) usleep(50);
		day_interrupt(target);
		atomic_store(&sent, round);
	}
}

static uint64_t state;
static uint64_t next(void) { state ^= state << 13; state ^= state >> 7; return state ^= state << 17; }

static char *read_text(const char *path, size_t *length) {
	FILE *f = fopen(path, "rb");
	CHECK(f && fseek(f, 0, SEEK_END) == 0);
	*length = (size_t)ftell(f);
	rewind(f);
	char *text = malloc(*length + 1);
	CHECK(fread(text, 1, *length, f) == *length);
	fclose(f);
	return text;
}

static bool settle(day_vm *vm, bool done, bool *stopped) {
	if (done) return true;
	if (day_is_interrupt(vm, day_take_exception(vm))) *stopped = true;
	return false;
}

static bool perform(day_vm *vm, const char *path, const char *text, size_t length) {
	day_scope scope = day_open_scope(vm);
	size_t name = strlen(path);
	bool module = name > 4 && strcmp(path + name - 4, ".mjs") == 0, stopped = false;
	day_value v = module ? day_eval_module(vm, path, text, length) : day_eval(vm, path, text, length);
	settle(vm, day_typeof(vm, v) != DAY_EXCEPTION, &stopped);
	for (int i = 0; i < 50 && !settle(vm, day_run_jobs(vm), &stopped); i++) {}
	day_value reason;
	while (day_next_rejection(vm, &reason)) {}
	day_close_scope(vm, scope, day_undefined());
	return stopped;
}

static const char *sane =
	"{ let s = 0; const m = new Map; class A { #v; constructor(v) { this.#v = v } get v() { return this.#v } } for (let i = 0; i < 500; i++) { m.set(i % 7, new A(i)); s += [...m.values()].at(-1).v }"
	" function* g() { yield* [1, 2, 3] } s += [...g()].length + 'a-b-c'.split('-').length + /(a|b)+c/.exec('xababc').index + JSON.parse(JSON.stringify({ x: [1, 2] })).x[1] + Number(3n ** 50n % 1000n); s }";

int main(int count, char **arguments) {
	CHECK(count > 3);
	state = strtoull(arguments[1], NULL, 10) * 0x9e3779b97f4a7c15u + 1;
	int rounds = atoi(arguments[2]), cuts = 0, runs = 0;
	uint64_t budget = now_ms() + 40000;
	pthread_t thread;
	CHECK(pthread_create(&thread, NULL, interrupter, NULL) == 0);
	day_vm *fresh = day_new();
	double expected = eval_number(fresh, sane);
	day_free(fresh);
	for (int f = 3; f < count && now_ms() < budget; f++) {
		size_t length;
		char *text = read_text(arguments[f], &length);
		if (getenv("VERBOSE")) fprintf(stderr, "%s\n", arguments[f]);
		target = day_new();
		CHECK(day_set_time_limit(target, 2000));
		uint64_t began = now_ns();
		perform(target, arguments[f], text, length);
		uint64_t took = now_ns() - began + 1;
		for (int i = 0; i < rounds && now_ms() < budget; i++) {
			if (next() % 3 == 0) {
				day_free(target);
				target = day_new();
				CHECK(day_set_time_limit(target, 2000));
			}
			atomic_store(&delay, (long)(next() % took));
			int round = atomic_fetch_add(&asked, 1) + 1;
			cuts += perform(target, arguments[f], text, length);
			runs++;
			while (atomic_load(&sent) < round) usleep(20);
			day_eval(target, "clear", "0", 1);
			day_take_exception(target);
			CHECK(day_set_time_limit(target, 0));
			day_collect(target);
			day_value v = eval(target, sane);
			if (day_typeof(target, v) == DAY_EXCEPTION) CHECK(!day_is_interrupt(target, day_take_exception(target)));
			CHECK(day_set_time_limit(target, 2000));
		}
		CHECK(day_set_time_limit(target, 0));
		day_free(target);
		free(text);
	}
	atomic_store(&delay, -1);
	atomic_fetch_add(&asked, 1);
	pthread_join(thread, NULL);
	CHECK(runs > 0 && !isnan(expected));
	printf("storm ok, %d of %d runs stopped\n", cuts, runs);
	return 0;
}
