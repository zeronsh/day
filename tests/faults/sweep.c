#include "inject.h"
#include "../embed/check.h"
#include <libgen.h>
#include <limits.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/wait.h>

enum { SURVIVED = 0, POISONED = 20, SILENT = 21 };

static uint64_t output;
static bool told, verbose;
static int ranges;

static void write_console(void *data, bool error, const char *text, size_t length) {
	(void)data;
	(void)error;
	if (length > 3 && memcmp(text, "ms ", 3) == 0) return;
	if (verbose) fwrite(text, 1, length, stderr);
	for (size_t i = 0; i < length; i++) output = (output ^ (unsigned char)text[i]) * 0x100000001b3u;
	for (const char *at = text; (at = memmem(at, length - (size_t)(at - text), "RangeError", 10)); at++) ranges++;
	told |= memmem(text, length, "memory", 6) || memmem(text, length, "allocation failed", 17) || memmem(text, length, "Heap limit", 10);
}

static bool is_refusal(const char *text) { return strstr(text, "memory") || strstr(text, "allocation failed") || strstr(text, "Heap limit"); }

static char *read_text(const char *path, size_t *length) {
	struct stat info;
	FILE *f = stat(path, &info) == 0 && S_ISREG(info.st_mode) ? fopen(path, "rb") : NULL;
	if (!f) return NULL;
	fseek(f, 0, SEEK_END);
	*length = (size_t)ftell(f);
	if (*length >= (size_t)1 << 40) { fclose(f); return NULL; }
	rewind(f);
	char *text = __real_malloc(*length + 1);
	CHECK(fread(text, 1, *length, f) == *length);
	text[*length] = 0;
	fclose(f);
	return text;
}

static day_value resolve(day_vm *vm, void *data, const char *specifier, const char *referrer) {
	(void)data;
	char from[PATH_MAX], path[PATH_MAX * 2], full[PATH_MAX];
	snprintf(from, sizeof from, "%s", referrer);
	snprintf(path, sizeof path, "%s/%s", *referrer ? dirname(from) : ".", specifier);
	const char *name = realpath(path, full) ? full : specifier;
	return day_string(vm, name, strlen(name));
}

static day_value load(day_vm *vm, void *data, const char *name, const char *type) {
	(void)data;
	(void)type;
	size_t length;
	char *text = read_text(name, &length);
	if (!text) return day_undefined();
	day_value v = day_string(vm, text, length);
	__real_free(text);
	return v;
}

static bool blame(day_vm *vm) {
	const char *text = day_inspect(vm, day_take_exception(vm), NULL);
	CHECK(text);
	if (verbose) fprintf(stderr, "threw %.300s\n", text);
	return is_refusal(text);
}

static day_vm *start(void) {
	day_vm *vm = day_new();
	if (!vm) return NULL;
	day_set_console(vm, write_console, NULL);
	day_set_modules(vm, resolve, load, NULL);
	return vm;
}

static day_value through_image(day_vm *vm, bool module, const char *name, const char *text, size_t length) {
	day_value function = module ? day_compile_module(vm, name, text, length) : day_compile(vm, name, text, length);
	if (day_typeof(vm, function) == DAY_EXCEPTION) return function;
	day_value image = day_save(vm, function, 0);
	size_t size;
	void *bytes = day_bytes(vm, image, &size);
	if (bytes) function = day_load(vm, bytes, size, 0);
	return bytes && day_typeof(vm, function) != DAY_EXCEPTION ? day_call(vm, function, day_undefined(), NULL, 0) : bytes ? function : image;
}

static void perform(day_vm *vm, const char *path, const char *text, size_t length) {
	day_scope scope = day_open_scope(vm);
	size_t name = strlen(path);
	bool module = name > 4 && strcmp(path + name - 4, ".mjs") == 0;
	char full[PATH_MAX];
	if (!realpath(path, full)) snprintf(full, sizeof full, "%s", path);
	day_value v = getenv("SAVED") ? through_image(vm, module, full, text, length) : module ? day_eval_module(vm, full, text, length) : day_eval(vm, full, text, length);
	if (day_typeof(vm, v) == DAY_EXCEPTION) told |= blame(vm);
	for (int i = 0; i < 50 && !day_run_jobs(vm); i++) told |= blame(vm);
	day_value reason;
	for (int i = 0; i < 1000 && day_next_rejection(vm, &reason); i++) {
		const char *said = day_inspect(vm, reason, NULL);
		told |= is_refusal(said);
	}
	if (day_promise_status(vm, v) == DAY_REJECTED) {
		const char *said = day_inspect(vm, day_promise_result(vm, v), NULL);
		told |= is_refusal(said);
	}
	day_close_scope(vm, scope, day_undefined());
}

static const char *sane =
	"{ let s = 0; const m = new Map; class A { #v; constructor(v) { this.#v = v } get v() { return this.#v } } for (let i = 0; i < 500; i++) { m.set(i % 7, new A(i)); s += [...m.values()].at(-1).v }"
	" function* g() { yield* 'abc' } s += [...g()].length + 'a-b-c'.split('-').length + /(a|b)+c/.exec('xababc').index + JSON.parse(JSON.stringify({ x: [1, 2] })).x[1] + Number(3n ** 50n % 1000n); const t = []; for (let i = 0; i < 20000; i++) t.push({ i, s: 'k' + i }); s + t.length + t.at(-1).s.length }";
static const char *plain =
	"{ let s = 0; class A { #v; constructor(v) { this.#v = v } get v() { return this.#v } } const t = []; for (let i = 0; i < 20000; i++) { t[t.length] = { i, s: 'k' + i, a: new A(i) }; s += t[i].a.v } s + t[19999].s.length }";
static double expected;

static bool number_of(day_vm *vm, const char *source, double *n) {
	day_value v = eval(vm, source);
	return day_typeof(vm, v) != DAY_EXCEPTION && day_to_number(vm, v, n);
}

static bool usable(day_vm *vm) {
	double n = 0;
	day_scope scope = day_open_scope(vm);
	bool good = false;
	for (int i = 0; i < 2 && !good; i++) {
		day_collect(vm);
		good = number_of(vm, sane, &n);
		if (good) CHECK(n == expected);
		else if (!blame(vm)) {
			CHECK(number_of(vm, plain, &n) && n == 199990006);
			good = true;
		}
	}
	day_close_scope(vm, scope, day_undefined());
	return good;
}

static void every_call_fails(day_vm *vm) {
	day_value one = day_number(1), two[2] = {one, one}, yes, no;
	double n = 0;
	int64_t i;
	size_t length;
	CHECK(day_typeof(vm, eval(vm, "1")) == DAY_EXCEPTION && blame(vm));
	CHECK(day_typeof(vm, day_eval_module(vm, "a", "1", 1)) == DAY_EXCEPTION && blame(vm));
	CHECK(day_typeof(vm, day_import(vm, "a")) == DAY_EXCEPTION && blame(vm));
	CHECK(day_typeof(vm, day_string(vm, "a", 1)) == DAY_EXCEPTION && blame(vm));
	CHECK(day_typeof(vm, day_object(vm)) == DAY_EXCEPTION && blame(vm));
	CHECK(day_typeof(vm, day_array(vm, two, 2)) == DAY_EXCEPTION && blame(vm));
	CHECK(day_typeof(vm, day_bigint(vm, 1)) == DAY_EXCEPTION && blame(vm));
	CHECK(day_typeof(vm, day_call(vm, day_global(vm), one, two, 2)) == DAY_EXCEPTION && blame(vm));
	CHECK(day_typeof(vm, day_get(vm, day_global(vm), "a")) == DAY_EXCEPTION && blame(vm));
	CHECK(day_typeof(vm, day_function(vm, "a", 0, NULL, NULL, NULL)) == DAY_EXCEPTION && blame(vm));
	CHECK(day_typeof(vm, day_promise(vm, &yes, &no)) == DAY_EXCEPTION && blame(vm));
	CHECK(day_typeof(vm, day_array_buffer(vm, NULL, 100, NULL, NULL)) == DAY_EXCEPTION && blame(vm));
	CHECK(!day_set(vm, day_global(vm), "a", one) && blame(vm));
	CHECK(!day_run_jobs(vm) && blame(vm));
	CHECK(day_to_number(vm, one, &n) == (n == 1) && !day_to_int64(vm, one, &i) && !day_to_string(vm, one, &length));
	CHECK(blame(vm) && day_inspect(vm, one, &length) != NULL);
	day_collect(vm);
}

static int finish(day_vm *vm, long blocks_before, long pages_before) {
	bool good = usable(vm);
	if (!good) every_call_fails(vm);
	day_free(vm);
	if (atomic_load(&blocks) != blocks_before || atomic_load(&pages) != pages_before) {
		fprintf(stderr, "leaked %ld blocks and %ld bytes of pages\n", atomic_load(&blocks) - blocks_before, atomic_load(&pages) - pages_before);
		return 22;
	}
	return good ? SURVIVED : POISONED;
}

static int guarded(int (*body)(void *), void *data) {
	fflush(NULL);
	pid_t child = fork();
	if (child == 0) {
		alarm(60);
		_exit(body(data));
	}
	int status;
	CHECK(waitpid(child, &status, 0) == child);
	return WIFEXITED(status) ? WEXITSTATUS(status) : 1000 + WTERMSIG(status);
}

typedef struct job { day_vm *vm; const char *path, *text; size_t length; long from, count, blocks, pages; uint64_t expected; int ranges; bool loud; } job;

static int run_file(void *data) {
	job *j = data;
	verbose = j->loud;
	output = 0;
	told = false;
	ranges = 0;
	arm(j->from, j->count);
	perform(j->vm, j->path, j->text, j->length);
	disarm();
	bool silent = output != j->expected && !told && ranges <= j->ranges, hit = atomic_load(&refused) > 0;
	int state = finish(j->vm, j->blocks, j->pages);
	return state == SURVIVED && silent && hit ? SILENT : state;
}

static int run_kept(void *data) {
	job *j = data;
	output = 0;
	told = false;
	atomic_store(&keeps_all, true);
	perform(j->vm, j->path, j->text, j->length);
	int state = finish(j->vm, j->blocks, j->pages);
	return output == j->expected && state == SURVIVED ? SURVIVED : 23;
}

static __attribute__((noinline)) void stack_ready(void) {
	volatile char stack[7 << 20];
	for (size_t i = sizeof stack; i > 0; i -= 4096) stack[i - 4096] = 0;
}

static int run_limited(void *data) {
	job *j = data;
	stack_ready();
	day_set_heap_limit(j->vm, 64 << 20);
	verbose = j->loud;
	output = 0;
	told = false;
	ranges = 0;
	long used = 0;
	FILE *f = fopen("/proc/self/statm", "r");
	CHECK(f && fscanf(f, "%ld", &used) == 1);
	fclose(f);
	struct rlimit limit;
	CHECK(getrlimit(RLIMIT_AS, &limit) == 0);
	struct rlimit tight = {(rlim_t)used * 4096 + (rlim_t)j->from, limit.rlim_max};
	CHECK(setrlimit(RLIMIT_AS, &tight) == 0);
	perform(j->vm, j->path, j->text, j->length);
	CHECK(setrlimit(RLIMIT_AS, &limit) == 0);
	bool silent = output != j->expected && !told && ranges <= j->ranges;
	int state = finish(j->vm, j->blocks, j->pages);
	return state == SURVIVED && silent && j->expected ? SILENT : state;
}

static int run_creation(void *data) {
	job *j = data;
	long blocks_before = atomic_load(&blocks), pages_before = atomic_load(&pages);
	arm(j->from, j->count);
	day_vm *vm = day_new();
	disarm();
	if (!vm) {
		CHECK(atomic_load(&refused) > 0 && atomic_load(&blocks) == blocks_before && atomic_load(&pages) == pages_before);
		return POISONED;
	}
	return finish(vm, blocks_before, pages_before);
}

static int results[4], failures;
static void note(const char *what, long from, long count, int state) {
	if (state == SURVIVED || state == POISONED || state == SILENT) { results[state == SURVIVED ? 0 : state == POISONED ? 1 : 2]++; }
	else failures++;
	if (state != SURVIVED && (state != POISONED || getenv("VERBOSE")) && !(state == SILENT && !getenv("VERBOSE")))
		printf("%s: %ld for %ld: %s %d\n", what, from, count, state == POISONED ? "poisoned" : state == SILENT ? "silent" : "FAILED", state);
}

static uint64_t state = 88172645463325252u;
static uint64_t next(uint64_t n) { state ^= state << 13; state ^= state >> 7; state ^= state << 17; return state % n; }

int main(int count, char **arguments) {
	CHECK(count > 2);
	if (getenv("SEED")) state = strtoull(getenv("SEED"), NULL, 10) * 0x9e3779b97f4a7c15u + 1;
	long budget = atol(arguments[1]) * 1000;
	static const long lengths[] = {1, 1, 2, 5, 30, 300, -1};
	uint64_t began = now_ms();
	day_vm *fresh = start();
	CHECK(fresh && number_of(fresh, sane, &expected));
	day_free(fresh);
	if (strcmp(arguments[2], "create") == 0) {
		arm(0, 0);
		day_free(day_new());
		long total = atomic_load(&taken);
		for (int k = 0; k < 7; k++) for (long n = 0; n <= total; n++) {
			if (total > 400 && n > 200 && n < total - 100 && next((uint64_t)total) > 200) continue;
			job j = {.from = n, .count = lengths[k]};
			note("create", n, lengths[k], guarded(run_creation, &j));
		}
		printf("create: %ld allocations\n", total);
	}
	for (int f = 2; f < count && strcmp(arguments[2], "create") != 0; f++) {
		size_t length;
		char *text = read_text(arguments[f], &length);
		CHECK(text);
		long blocks_before = atomic_load(&blocks), pages_before = atomic_load(&pages);
		day_vm *vm = start();
		job j = {vm, arguments[f], text, length, 0, 0, blocks_before, pages_before, 0, 0, false};
		if (getenv("AT")) {
			j.from = atol(getenv("AT"));
			j.count = getenv("COUNT") ? atol(getenv("COUNT")) : 1;
			j.loud = true;
			if (getenv("LIMITS")) return guarded(run_limited, &j);
			int status = getenv("NOFORK") ? run_file(&j) : guarded(run_file, &j);
			printf("%d\n", status);
			return status;
		}
		if (getenv("LIMITS")) {
			for (int i = 0; i < atoi(getenv("LIMITS")); i++) {
				j.from = (long)next((uint64_t)1 << (12 + next(17)));
				note(arguments[f], j.from, 0, guarded(run_limited, &j));
			}
			day_free(vm);
			__real_free(text);
			continue;
		}
		day_vm *plain = start();
		output = 0;
		ranges = 0;
		arm(0, 0);
		uint64_t at = now_ms();
		perform(plain, arguments[f], text, length);
		uint64_t took = now_ms() - at + 1, share = (uint64_t)budget / (uint64_t)(count - 2), until = now_ms() + share;
		long total = atomic_load(&taken);
		j.expected = output;
		j.ranges = ranges;
		day_free(plain);
		output = 0;
		int kept = took < 2000 && !strstr(arguments[f], "wait_") ? 23 : SURVIVED;
		for (int i = 0; i < 3 && kept == 23; i++) kept = guarded(run_kept, &j);
		note(arguments[f], -1, 0, kept);
		j.count = -1;
		for (j.from = 0; getenv("FIRST") && j.from < atol(getenv("FIRST")); j.from++) note(arguments[f], j.from, j.count, guarded(run_file, &j));
		j.count = 300;
		for (j.from = 60 + atol(getenv("HELD") ? getenv("HELD") : "99"); strstr(arguments[f], "faults/work.js") && j.from < 131; j.from += 8) note(arguments[f], j.from, j.count, guarded(run_file, &j));
		until = now_ms() + share;
		long runs = 0, most = (long)(share / took) + 1;
		if (total * 7 <= most * 4) {
			for (int k = 0; k < 7 && now_ms() < until; k++) for (long n = 0; n < total && now_ms() < until; n++, runs++) {
				j.from = n, j.count = lengths[k];
				note(arguments[f], n, lengths[k], guarded(run_file, &j));
			}
		} else for (; now_ms() < until; runs++) {
			j.from = (long)(next(3) ? next((uint64_t)total) : next(100)), j.count = lengths[next(7)];
			note(arguments[f], j.from, j.count, guarded(run_file, &j));
		}
		day_free(vm);
		__real_free(text);
		if (getenv("VERBOSE")) printf("%s: %ld allocations, %ld runs\n", arguments[f], total, runs);
	}
	printf("faults %s, %d recovered, %d poisoned, %d differed silently, %d failed in %.0f s\n", failures ? "FAILED" : "ok", results[0], results[1], results[2], failures, (double)(now_ms() - began) / 1000);
	return failures > 0;
}
