#include "check.h"
#include <fenv.h>

static const char *work =
	"{ const seen = new Map; let text = ''; for (let i = 0; i < 3000 / load; i++) { seen.set('k' + i % 97, { i, a: [i, i / 2] }); text += i.toString(36) }"
	"  class P { #x = 1; get x() { return this.#x } }; let s = 0; for (const [k, v] of seen) s += v.i + new P().x;"
	"  s += text.replace(/[a-z]+/g, '').length + JSON.stringify([...seen.values()]).length + Number(2n ** 40n % 1000007n); s }";

static double expected;

static double once(void) {
	day_vm *vm = day_new();
	CHECK(vm);
	put_global(vm, "load", day_number(LOAD));
	double n = 0;
	for (int i = 0; i < 5; i++) n = eval_number(vm, work);
	day_free(vm);
	return n;
}

static void *independent(void *data) {
	(void)data;
	for (int i = 0; i < 3; i++) CHECK(once() == expected);
	return NULL;
}

static void *borrowed(void *data) {
	day_vm *vm = data;
	CHECK(eval_number(vm, "count = count + 1; (function deep(n) { return n ? deep(n - 1) : 0 })(100)") == 0);
	CHECK(eval_number(vm, "try { (function f() { f() })() } catch (e) { e instanceof RangeError ? 5 : 0 }") == 5);
	if (LOAD == 1) CHECK(eval_number(vm, "try { let a = []; for (let i = 0; i < 2e6; i++) a = [a]; a.flat(Infinity); 0 } catch (e) { e instanceof RangeError ? 6 : 0 }") == 6);
	day_collect(vm);
	return NULL;
}

static void on_thread(void *(*entry)(void *), void *data, size_t stack) {
	pthread_t thread;
	pthread_attr_t attributes;
	pthread_attr_init(&attributes);
	if (stack) CHECK(pthread_attr_setstacksize(&attributes, stack) == 0);
	CHECK(pthread_create(&thread, &attributes, entry, data) == 0);
	pthread_join(thread, NULL);
	pthread_attr_destroy(&attributes);
}

static day_value rounding(day_vm *vm, const day_arguments *a) {
	(void)vm; (void)a;
	return day_number(fegetround() == FE_UPWARD ? 1 : 0);
}
static day_value change_rounding(day_vm *vm, const day_arguments *a) {
	(void)vm; (void)a;
	fesetround(FE_DOWNWARD);
	return day_undefined();
}

static void floating_point(void) {
	day_vm *vm = day_new();
	const char *source = "1 / 3 + Math.sqrt(2) + 0.1 * 0.2";
	double exact = eval_number(vm, source);
	put_global(vm, "rounding", day_function(vm, "", 0, rounding, NULL, NULL));
	put_global(vm, "change", day_function(vm, "", 0, change_rounding, NULL, NULL));
	fesetround(FE_UPWARD);
	CHECK(eval_number(vm, source) == exact && fegetround() == FE_UPWARD);
	CHECK(eval_number(vm, "rounding()") == 1 && fegetround() == FE_UPWARD);
	CHECK(eval_number(vm, "change(); 1 / 3 + Math.sqrt(2) + 0.1 * 0.2") == exact && fegetround() == FE_DOWNWARD);
	fesetround(FE_TONEAREST);
	day_free(vm);
}

static day_vm *inner;
static day_value nested(day_vm *vm, const day_arguments *a) {
	(void)a;
	CHECK(eval_number(inner, "let kept = 'inner'; 2 ** 5") == 32);
	return day_number(eval_number(vm, "10") + 1);
}

#ifdef _WIN32
static void remember_signals(void) {}
static void signals_untouched(void) {}
#else
static struct sigaction before[32];
static void remember_signals(void) { for (int i = 1; i < 32; i++) sigaction(i, NULL, before + i); }
static void signals_untouched(void) {
	struct sigaction after;
	for (int i = 1; i < 32; i++) {
		if (sigaction(i, NULL, &after) != 0) continue;
		CHECK(after.sa_handler == before[i].sa_handler);
	}
}
#endif

#ifdef __linux__
#include <errno.h>
extern void *dlsym(void *, const char *);
static _Thread_local int refusals;
int pthread_getattr_np(pthread_t thread, pthread_attr_t *into) {
	if (refusals) { refusals--; return ENOMEM; }
	void *const next = (void *)-1l;
	int (*own)(pthread_t, pthread_attr_t *) = (int (*)(pthread_t, pthread_attr_t *))dlsym(next, "pthread_getattr_np");
	return own(thread, into);
}
static void *without_memory(void *data) {
	refusals = 9;
	CHECK(!day_new() || refusals == 9);
	refusals = 0;
	CHECK(once() == expected);
	return data;
}
#endif

int main(void) {
	remember_signals();
	expected = once();
	pthread_t threads[8];
	for (int i = 0; i < 8; i++) CHECK(pthread_create(threads + i, NULL, independent, NULL) == 0);
	for (int i = 0; i < 8; i++) pthread_join(threads[i], NULL);

#ifdef __linux__
	on_thread(without_memory, NULL, 0);
#endif
	day_vm *vm = day_new();
	eval(vm, "var count = 0");
	size_t sizes[] = {0, 512 << 10, 8 << 20, 256 << 10, 64 << 20};
	for (int i = 0; i < 10; i++) on_thread(borrowed, vm, SMALL_STACKS ? sizes[i % 5] : 64 << 20);
	borrowed(vm);
	CHECK(eval_number(vm, "count") == 11);
	inner = day_new();
	put_global(vm, "nested", day_function(vm, "nested", 0, nested, NULL, NULL));
	CHECK(eval_number(vm, "nested()") == 11);
	day_free(inner);
	day_free(vm);

	floating_point();
	signals_untouched();
	puts("threads ok");
	return 0;
}
