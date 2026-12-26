#include "check.h"
#ifdef __linux__
#include <sys/resource.h>
#endif
#ifndef _WIN32
#include <sys/mman.h>
#endif
#include <fenv.h>

static const char *arithmetic = "1 / 3 + Math.sqrt(2) + 0.1 * 0.2";
static double exact;
static bool upward;
static day_value calculate(day_vm *vm, const day_arguments *a) {
	(void)a;
	if (upward) fesetround(FE_UPWARD);
	int mode = fegetround();
	day_value v = eval(vm, arithmetic);
	CHECK(fegetround() == mode);
	return v;
}
static void rounding(void) {
	day_vm *vm = day_new();
	exact = eval_number(vm, arithmetic);
	put_global(vm, "calculate", day_function(vm, "", 0, calculate, NULL, NULL));
	fesetround(FE_UPWARD);
	CHECK(eval_number(vm, "calculate()") == exact && fegetround() == FE_UPWARD);
	fesetround(FE_TONEAREST);
	upward = true;
	CHECK(eval_number(vm, "calculate()") == exact && fegetround() == FE_UPWARD);
	fesetround(FE_TONEAREST);
	CHECK(eval_number(vm, "calculate(); 1 / 3 + Math.sqrt(2) + 0.1 * 0.2") == exact);
	fesetround(FE_TONEAREST);
	day_free(vm);
}

static day_vm *first, *second;
static uintptr_t deepest;
static day_value enter_second(day_vm *vm, const day_arguments *a) {
	(void)vm; (void)a;
	return day_number(eval_number(second, "typeof enterFirst === 'function' ? enterFirst() : 1"));
}
static day_value note_depth(day_vm *vm, const day_arguments *a) {
	char here;
	(void)vm; (void)a;
	if ((uintptr_t)&here < deepest) deepest = (uintptr_t)&here;
	return day_undefined();
}
static const char *dive =
	"enterSecond(); try { let keep = []; for (;;) keep.push(new Array(10000).fill(1)) } catch (e) { if (!(e instanceof RangeError)) throw e } enterSecond();"
	"try { (function f() { noteDepth(); JSON.stringify({ toJSON: f }) })() } catch (e) { e instanceof RangeError ? 6 : 0 }";

__attribute__((noinline)) static void bounds(char *top) {
	char *low = top - (1 << 20);
	deepest = UINTPTR_MAX;
	first = day_new();
	second = day_new();
	day_set_heap_limit(first, 16 << 20);
	day_set_stack(first, low, top);
	day_set_stack(second, low, top);
	put_global(first, "enterSecond", day_function(first, "", 0, enter_second, NULL, NULL));
	put_global(first, "noteDepth", day_function(first, "", 0, note_depth, NULL, NULL));
	CHECK(eval_number(first, dive) == 6);
	CHECK(deepest > (uintptr_t)low && deepest < (uintptr_t)low + (900 << 10));
	day_free(first);
	day_free(second);
}

__attribute__((noinline)) static void told_before(char *top) {
	static char elsewhere[1 << 16];
	char *low = top - (1 << 20);
	day_set_stack(NULL, elsewhere, elsewhere + sizeof elsewhere);
	CHECK(!day_new() && strstr(day_new_error(), "stack"));
	day_set_stack(NULL, top, low);
	CHECK(!day_new() && strstr(day_new_error(), "stack"));
	day_set_stack(NULL, low, NULL);
	first = day_new();
	CHECK(first);
	day_free(first);
	day_set_stack(NULL, low, top);
	first = day_new();
	CHECK(first);
	put_global(first, "noteDepth", day_function(first, "", 0, note_depth, NULL, NULL));
	deepest = UINTPTR_MAX;
	CHECK(eval_number(first, "try { (function f() { noteDepth(); JSON.stringify({ toJSON: f }) })() } catch (e) { e instanceof RangeError ? 6 : 0 }") == 6);
	CHECK(deepest > (uintptr_t)low && deepest < (uintptr_t)low + (900 << 10));
	day_set_stack(NULL, NULL, NULL);
	second = day_new();
	CHECK(second && eval_number(first, "6 * 7") == 42 && eval_number(second, "6 * 7") == 42);
	day_free(first);
	day_free(second);
}

static day_value enter_first(day_vm *vm, const day_arguments *a) {
	(void)vm; (void)a;
	uint64_t began = now_ms();
	CHECK(day_set_time_limit(first, 50));
	day_value v = eval(first, "{ const x = 7n ** 9000000n; x * x % 1000003n }");
	CHECK(day_typeof(first, v) == DAY_EXCEPTION && day_is_interrupt(first, day_take_exception(first)));
	CHECK(now_ms() - began < 150 + SLACK);
	return day_number(2);
}
static void crossed(void) {
	first = day_new();
	second = day_new();
	put_global(first, "enterSecond", day_function(first, "", 0, enter_second, NULL, NULL));
	put_global(second, "enterFirst", day_function(second, "", 0, enter_first, NULL, NULL));
	day_value v = eval(first, "enterSecond()");
	CHECK(day_typeof(first, v) == DAY_EXCEPTION && day_is_interrupt(first, day_take_exception(first)));
	CHECK(eval_number(second, "1 + 1") == 2);
	day_free(second);
	CHECK(day_set_time_limit(first, 0) && eval_number(first, "2 + 1") == 3);
	day_free(first);
}

static uint64_t renewed;
static day_value patient(day_vm *vm, const day_arguments *a) {
	day_value v = day_call(vm, a->values[0], day_undefined(), NULL, 0);
	CHECK(day_typeof(vm, v) == DAY_EXCEPTION && day_is_interrupt(vm, day_take_exception(vm)));
	CHECK(day_set_time_limit(vm, renewed));
	return a->count > 1 ? day_throw_error(vm, DAY_ERROR, "gave up") : day_undefined();
}
static void renewal(void) {
	day_vm *vm = day_new();
	put_global(vm, "patient", day_function(vm, "", 0, patient, NULL, NULL));
	for (int i = 0; i < 2; i++) {
		renewed = i ? 600000 : 0;
		CHECK(day_set_time_limit(vm, BUDGET));
		CHECK(eval_number(vm, "{ patient(() => { for (;;); }); let n = 0; for (let i = 0; i < 1000; i++) n++; try { throw 1 } catch { n += 5 } n }") == 1005);
		CHECK(day_set_time_limit(vm, BUDGET));
		CHECK(eval_number(vm, "try { patient(() => { for (;;); }, 1) } catch (e) { e.message === 'gave up' ? 3 : 0 }") == 3);
		CHECK(eval_number(vm, "try { throw 1 } catch { 4 }") == 4);
		eval(vm, "Promise.resolve().then(() => { globalThis.ran = 1 })");
		CHECK(day_run_jobs(vm) && eval_number(vm, "ran") == 1);
	}
	day_free(vm);
}

static int loads;
static day_value resolve(day_vm *vm, void *data, const char *specifier, const char *referrer) {
	(void)data; (void)referrer;
	if (strcmp(specifier, "unset") == 0) day_set_modules(vm, NULL, NULL, NULL);
	return day_string(vm, specifier, strlen(specifier));
}
static day_value load(day_vm *vm, void *data, const char *name, const char *type) {
	(void)data; (void)type;
	const char *text = "globalThis.runs = (globalThis.runs || 0) + 1; export const value = {}";
	if (strcmp(name, "endless") == 0) return day_import(vm, name);
	if (loads++ == 0) {
		day_import(vm, strcmp(name, "leaf") == 0 ? "main" : name);
		CHECK(day_run_jobs(vm));
	}
	return day_string(vm, text, strlen(text));
}
static void loaders(void) {
	char top;
	day_vm *vm = day_new();
	if (SMALL_STACKS && LOAD > 1) day_set_stack(vm, &top - (1 << 20), &top);
	day_set_modules(vm, resolve, load, NULL);
	day_value v = day_import(vm, "endless");
	CHECK(day_typeof(vm, v) == DAY_EXCEPTION && is_text(vm, day_get(vm, day_take_exception(vm), "name"), "RangeError"));
	loads = 0;
	v = day_import(vm, "twice");
	CHECK(day_run_jobs(vm) && day_promise_status(vm, v) == DAY_FULFILLED && eval_number(vm, "runs") == 1);
	loads = 0;
	const char *main = "import { value } from 'leaf'; import { value as same } from 'leaf'; globalThis.runs += value === same ? 10 : 100";
	v = day_eval_module(vm, "main", main, strlen(main));
	CHECK(day_run_jobs(vm) && day_promise_status(vm, v) == DAY_FULFILLED && eval_number(vm, "runs") == 12);
	v = day_import(vm, "unset");
	CHECK(day_typeof(vm, v) == DAY_EXCEPTION && is_text(vm, day_get(vm, day_take_exception(vm), "name"), "TypeError"));
	day_free(vm);
}

static void discarded(void) {
	enum { SIZE = 1 << 20 };
	day_vm *vm = day_new();
	char *text = malloc(SIZE);
	memset(text, ' ', SIZE);
	memcpy(text, "function a() {} export const = 1;", 33);
	day_set_heap_limit(vm, 24 << 20);
	for (int i = 0; i < 40; i++) {
		day_scope scope = day_open_scope(vm);
		day_value v = day_eval_module(vm, "bad", text, SIZE);
		CHECK(day_typeof(vm, v) == DAY_EXCEPTION && is_text(vm, day_get(vm, day_take_exception(vm), "name"), "SyntaxError"));
		day_close_scope(vm, scope, day_undefined());
	}
	free(text);
	day_free(vm);
}

static void narrowed(void) {
#ifdef __linux__
	if (LOAD > 1) return;
	struct rlimit usual, tight;
	CHECK(getrlimit(RLIMIT_AS, &usual) == 0);
	tight = (struct rlimit){(rlim_t)8 << 30, usual.rlim_max};
	const char *work = "/^(?:a|b|(c))*$/.exec('a'.repeat(300000) + 'b')[0].length + (0, eval)('var x = [' + Array(60000).fill('1 + 2').join() + ']; x.length')";
	for (int wide = 0; wide < 2; wide++) {
		day_vm *vms[3];
		for (int i = 0; i < 3; i++) {
			CHECK(setrlimit(RLIMIT_AS, (i + wide) % 2 ? &usual : &tight) == 0);
			vms[i] = day_new();
			CHECK(vms[i]);
			for (int j = 0; j <= i; j++) CHECK(eval_number(vms[j], work) == 360001);
			day_collect(vms[i]);
		}
		for (int i = 0; i < 3; i++) {
			CHECK(eval_number(vms[2 - i], work) == 360001);
			day_free(vms[2 - i]);
		}
	}
	CHECK(setrlimit(RLIMIT_AS, &usual) == 0);
#endif
}

enum { PAINTED = 24 << 10, OWN = 1 << 10, SHALLOW = 8 << 10, QUESTIONS = 12 };
static void ask(day_vm *vm, const day_value *v, int question) {
	static const day_class none;
	double number;
	switch (question) {
		case 0: CHECK(day_typeof(vm, v[0]) == DAY_NUMBER); break;
		case 1: CHECK(day_is_array(vm, v[1])); break;
		case 2: CHECK(day_to_boolean(vm, v[0])); break;
		case 3: CHECK(!day_is_interrupt(vm, v[1])); break;
		case 4: CHECK(day_host_data(vm, v[1], &none) == NULL); break;
		case 5: CHECK(day_promise_status(vm, v[2]) == DAY_FULFILLED); break;
		case 6: CHECK(day_typeof(vm, day_promise_result(vm, v[2])) == DAY_NUMBER); break;
		case 7: CHECK(day_to_number(vm, v[0], &number) && number == 7); break;
		case 8: CHECK(day_set_time_limit(vm, 0)); break;
		case 9: CHECK(day_heap_size(vm) > 0); break;
		case 10: CHECK(!day_has_jobs(vm)); break;
		case 11: day_close_scope(vm, day_open_scope(vm), day_undefined()); break;
	}
}
__attribute__((noinline)) static long stack_asked(day_vm *vm, const day_value *v, int question) {
	volatile unsigned char *top = __builtin_frame_address(0);
	for (long i = OWN; i < PAINTED; i++) top[-i] = 0xa5;
	ask(vm, v, question);
	long used = PAINTED - 1;
	while (used >= OWN && top[-used] == 0xa5) used--;
	return used;
}
static void shallow(void) {
	day_vm *vm = day_new();
	day_value v[] = {day_number(7), eval(vm, "[1]"), eval(vm, "Promise.resolve(5)")};
	for (int i = 0; i < 2 * QUESTIONS; i++) {
		long used = stack_asked(vm, v, i % QUESTIONS);
		if (used >= SHALLOW) fprintf(stderr, "question %d uses %ld bytes of stack\n", i % QUESTIONS, used);
		CHECK(i < QUESTIONS || used < SHALLOW);
	}
	day_free(vm);
}

#ifndef _WIN32
enum { FOREIGN = 1 << 20, WORK = 2000 };
static char *foreign_low;
static int visits;
static const char *work = "{ const t = []; for (let i = 0; i < 2000; i++) t.push({ i }); t.length }";
static void visit(int sent) {
	char here;
	(void)sent;
	CHECK(&here > foreign_low && &here < foreign_low + FOREIGN);
	day_set_stack(NULL, NULL, NULL);
	CHECK(!day_new() && strstr(day_new_error(), "does not know"));
	day_set_stack(NULL, &here - (16 << 10), foreign_low + FOREIGN);
	CHECK(!day_new() && strstr(day_new_error(), "too little"));
	day_set_stack(NULL, foreign_low, foreign_low + FOREIGN);
	day_vm *vm = day_new();
	CHECK(vm && eval_number(vm, work) == WORK);
	day_collect(vm);
	CHECK(eval_number(vm, "try { (function f() { f() })() } catch (e) { e instanceof RangeError ? 6 : 0 }") == 6);
	day_free(vm);
	visits++;
}
static day_value visit_elsewhere(day_vm *vm, const day_arguments *a) {
	(void)a;
	CHECK(raise(SIGUSR1) == 0);
	day_vm *other = day_new();
	CHECK(other);
	put_global(other, "back", day_function(other, "", 0, enter_second, NULL, NULL));
	second = vm;
	CHECK(eval_number(other, work) == WORK && eval_number(other, "back()") == 1);
	day_free(other);
	return eval(vm, work);
}
static void elsewhere(char *top) {
	foreign_low = mmap(NULL, FOREIGN, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
	CHECK(foreign_low != MAP_FAILED);
	stack_t foreign = {.ss_sp = foreign_low, .ss_size = FOREIGN}, usual;
	struct sigaction action = {.sa_handler = visit, .sa_flags = SA_ONSTACK}, before;
	CHECK(sigaltstack(&foreign, &usual) == 0 && sigaction(SIGUSR1, &action, &before) == 0);
	CHECK(raise(SIGUSR1) == 0);
	CHECK(!day_new() && strstr(day_new_error(), "does not know"));
	for (int own = 0; own < 2; own++) {
		day_set_stack(NULL, NULL, NULL);
		day_vm *vm = day_new();
		CHECK(vm);
		if (own) day_set_stack(vm, top - (1 << 20), top);
		put_global(vm, "visit", day_function(vm, "", 0, visit_elsewhere, NULL, NULL));
		CHECK(eval_number(vm, "visit() + visit()") == 2 * WORK);
		day_set_stack(NULL, NULL, NULL);
		CHECK(eval_number(vm, work) == WORK);
		day_free(vm);
	}
	CHECK(visits == 5);
	if (usual.ss_flags & SS_DISABLE) usual.ss_size = FOREIGN;
	CHECK(sigaltstack(&usual, NULL) == 0 && sigaction(SIGUSR1, &before, NULL) == 0 && munmap(foreign_low, FOREIGN) == 0);
}
#endif

static void bounded(void) {
	char top;
	if (SMALL_STACKS) {
		bounds(&top);
		told_before(&top);
#ifndef _WIN32
		elsewhere(&top);
#endif
	}
}

int main(int count, char **arguments) {
	void (*tests[])(void) = {rounding, bounded, crossed, renewal, loaders, discarded, narrowed, shallow};
	int total = sizeof tests / sizeof *tests;
	for (int i = 0; i < total; i++) if (count < 2 || atoi(arguments[1]) == i) tests[i]();
	puts("nested ok");
	return 0;
}
