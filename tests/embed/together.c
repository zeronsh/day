#include "check.h"
#include <sched.h>
#include <stdatomic.h>

enum { WORKERS = 6, SEATS = 4, ROUNDS = 1500 };

static const char *const program =
	"function mixed(n) { const m = new Map; for (let i = 0; i < n; i++) m.set('k' + i % 31, [i, i / 2, { i }]);\n"
	"  let s = 0; for (const [k, v] of m) s += v[2].i + k.length; return s }\n"
	"const words = 'one two three four five six seven'.split(' ');\n"
	"mixed(300) + words.map(w => w.replace(/[aeiou]+/g, '')).join('').length + [...words].sort().join().length\n"
	"  + words.filter(w => /^(t|f)(.*)(e|r)$/.test(w)).length + JSON.stringify(words).length + Number(3n ** 90n % 1000003n)";

typedef struct seat {
	pthread_mutex_t lock;
	day_vm *vm;
	_Atomic uint32_t asked, struck;
} seat;
static seat seats[SEATS];
static _Atomic uint32_t ended, finished, stopped, late, timed;
static double expected, expected_short;
static const void *image;
static size_t length;

static unsigned next(unsigned *random) { return (*random = *random * 1103515245 + 12345) >> 16; }

static double loaded(day_vm *vm) {
	day_scope scope = day_open_scope(vm);
	double n = NAN;
	day_value v = day_call(vm, day_load(vm, image, length, DAY_BORROWED), day_undefined(), NULL, 0);
	CHECK(day_typeof(vm, v) == DAY_NUMBER && day_to_number(vm, v, &n));
	day_close_scope(vm, scope, day_undefined());
	return n;
}

static bool cut(day_vm *vm, day_value v) {
	if (day_typeof(vm, v) != DAY_EXCEPTION) return false;
	CHECK(day_is_interrupt(vm, day_take_exception(vm)));
	return true;
}

static bool runs_to_a_cut(day_vm *vm, const char *source, bool inside, double wanted) {
	day_vm *outer = inside ? day_enter(vm) : NULL;
	day_value v = eval(vm, source);
	bool was_cut = cut(vm, v);
	CHECK(was_cut || day_equal(vm, v, day_number(wanted)));
	if (inside) day_leave(vm, outer);
	return was_cut;
}

static day_value ask(UNUSED day_vm *vm, const day_arguments *a) {
	atomic_fetch_add(&((seat *)a->data)->asked, 1);
	return day_undefined();
}

static void *striker(void *data) {
	seat *s = data;
	unsigned random = 7;
	for (uint32_t struck = 0; !atomic_load(&ended);) {
		if (atomic_load(&s->asked) == struck) { sched_yield(); continue; }
		for (volatile unsigned n = next(&random) & 8191; n; n--) {}
		day_interrupt(s->vm);
		atomic_store(&s->struck, ++struck);
	}
	return NULL;
}

static void endless(seat *s, unsigned way, bool inside) {
	static const char *const source[] = {
		"ask(); for (;;);", "ask(); for (;;) ((a, b) => a + b)(1, 2)", "ask(); for (;;) [3, 1, 2].sort()",
		"ask(); /^(a+)+\\1$/.test('a'.repeat(60) + 'b')", "ask(); Atomics.wait(new Int32Array(new SharedArrayBuffer(8)), 0, 0)",
	};
	bool in_time = way % 3 == 0;
	CHECK(day_set_time_limit(s->vm, in_time ? 1 + way % 4 : way % 3 == 1 ? 3600000 : 0));
	CHECK(runs_to_a_cut(s->vm, source[way % 5] + (in_time ? 7 : 0), inside, 0));
	CHECK(day_set_time_limit(s->vm, 0));
	atomic_fetch_add(in_time ? &timed : &stopped, 1);
}

static void short_run(seat *s, bool inside) {
	bool was_cut = runs_to_a_cut(s->vm, "ask(); mixed(20)", inside, expected_short);
	while (atomic_load(&s->struck) != atomic_load(&s->asked)) sched_yield();
	CHECK(was_cut || cut(s->vm, eval(s->vm, "1")));
	atomic_fetch_add(was_cut ? &late : &finished, 1);
}

static void *worker(void *data) {
	unsigned random = (unsigned)(size_t)data + 1;
	for (int i = 0; i < ROUNDS / LOAD; i++) {
		seat *s = &seats[next(&random) % SEATS];
		pthread_mutex_lock(&s->lock);
		if (!s->vm) {
			s->vm = day_new();
			put_global(s->vm, "ask", day_function(s->vm, "ask", 0, ask, s, NULL));
			CHECK(loaded(s->vm) == expected);
		}
		day_vm *vm = s->vm;
		unsigned what = next(&random);
		day_scope scope = day_open_scope(vm);
		if (what % 5 < 2) endless(s, what / 10, what % 2);
		else short_run(s, what % 2);
		CHECK(eval_number(vm, "mixed(20)") == expected_short);
		day_close_scope(vm, scope, day_undefined());
		if (what % 7 == 0) {
			s->vm = NULL;
			day_free(vm);
		}
		pthread_mutex_unlock(&s->lock);
	}
	return NULL;
}

static void prepare(void) {
	day_vm *vm = day_new();
	day_value function = day_compile(vm, "together.js", program, strlen(program)), saved = day_save(vm, function, 0);
	const void *bytes = day_bytes(vm, saved, &length);
	CHECK(bytes);
	void *own = malloc(length);
	memcpy(own, bytes, length);
	image = own;
	expected = loaded(vm);
	expected_short = eval_number(vm, "mixed(20)");
	day_free(vm);
}

int main(int count, char **words) {
	int turns = count > 1 ? atoi(words[1]) : 1;
	prepare();
	pthread_t strikers[SEATS], workers[WORKERS];
	for (int i = 0; i < SEATS; i++) {
		CHECK(pthread_mutex_init(&seats[i].lock, NULL) == 0);
		CHECK(pthread_create(strikers + i, NULL, striker, seats + i) == 0);
	}
	for (int turn = 0; turn < turns; turn++) {
		for (int i = 0; i < WORKERS; i++) CHECK(pthread_create(workers + i, NULL, worker, (void *)(size_t)(turn * WORKERS + i)) == 0);
		for (int i = 0; i < WORKERS; i++) pthread_join(workers[i], NULL);
	}
	atomic_store(&ended, 1);
	for (int i = 0; i < SEATS; i++) {
		pthread_join(strikers[i], NULL);
		if (seats[i].vm) day_free(seats[i].vm);
	}
	free((void *)image);
	if (count > 1) printf("%u stopped, %u in time, %u cut in a run, %u after it\n", stopped, timed, late, finished);
	puts("together ok");
	return 0;
}
