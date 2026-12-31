#ifdef __linux__
#define _GNU_SOURCE
#endif
#include "check.h"
#include <sched.h>
#include <stdatomic.h>
#ifdef _WIN32
#define NO_THREADS_AFTER_FORK
#else
#include <sys/time.h>
#include <sys/wait.h>
#endif
#ifdef __linux__
#include <errno.h>
#include <linux/filter.h>
#include <linux/seccomp.h>
#include <signal.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <sys/syscall.h>
#include <ucontext.h>
#endif

static const char *endless[] = {
	"for (;;);",
	"while (true) {}",
	"do {} while (1)",
	"let i = 0; for (;;) i++",
	"let i = 0; for (;;) { i += 1.5; if (i > 1e6) i = 0 }",
	"var g = 0; while (g < 1) g += 0",
	"const o = {n: 0}; for (;;) o.n = o.n + 1 | 0",
	"const f = x => x + 1; let n = 0; for (;;) n = f(n) & 1023",
	"const f = n => n ? f(n - 1) : 0; for (;;) f(50)",
	"class A { m() { return 1 } } const a = new A; for (;;) a.m()",
	"for (;;) try { throw 1 } catch {}",
	"for (;;) try { for (;;); } catch {} finally { continue }",
	"function f() { try { for (;;); } finally { return 1 } } for (;;) f()",
	"function f() { for (;;) { try { return 1 } finally { continue } } } f()",
	"label: for (;;) { for (const x of [1, 2, 3]) continue label }",
	"for (const x of { [Symbol.iterator]() { return { next() { return { value: 1, done: false } } } } });",
	"for (const x of { [Symbol.iterator]() { return { next() { return { value: 1, done: false } }, return() { for (;;); } } } }) for (;;);",
	"for (const x of (function* () { for (;;) yield 1 })());",
	"for (const x of (function* () { for (;;) try { yield 1 } finally { continue } })());",
	"[...(function* () { for (;;) yield })()]",
	"new Set((function* () { for (;;) yield 1 })())",
	"Array.from({ length: 1e9 }, () => 1)",
	"[1, 2, 3].sort(() => { for (;;); })",
	"const a = []; for (;;) { a.push(1); if (a.length > 1000) a.length = 0 }",
	"for (;;) [3, 1, 2].map(x => x * 2).filter(x => x > 2)",
	"let s = ''; for (;;) { s += 'x'; if (s.length > 1000) s = '' }",
	"for (;;) JSON.parse('[1, 2, {\"a\": 3}]')",
	"new Proxy({}, { get() { for (;;); } }).x",
	"`${{ toString() { for (;;); } }}`",
	"({ get x() { for (;;); } }).x",
	"eval('for (;;);')",
	"new Function('for (;;);')()",
	"/^(a+)+\\1$/.test('a'.repeat(60) + 'b')",
	"/(x+x+)+\\1y/.exec('x'.repeat(100))",
	"'x'.repeat(60).replace(/(x+)+\\1y/g, '')",
	"for (;;) /a+b/.test('aaab')",
	"/^(a|a?)+\\1$/.test('a'.repeat(60) + 'b')",
	"/((a|b)*)\\1[^ab]/.test('ab'.repeat(1 << 18))",
	"/a[^b]*?b\\1()/.test('a'.repeat(1 << 21))",
	"/a[^\\u0101]*\\u0101\\1()/.test('a\\u0100'.repeat(1 << 20))",
	"/^(?=(a+)+\\1[^a])/.test('a'.repeat(60))",
	"/(?:(a)|b)*\\1[^ab]/.test('ab'.repeat(1 << 18))",
	"/(?:(ab)|c)*\\1[^ab]/.test('ab'.repeat(1 << 18))",
	"/(\\u{61}|.)*?\\1\\1[^\\u0100]/u.test('\\u0100'.repeat(100000))",
	"Atomics.wait(new Int32Array(new SharedArrayBuffer(8)), 0, 0)",
	"for (;;) Atomics.wait(new Int32Array(new SharedArrayBuffer(8)), 0, 0, 1)",
	"let n = 0n; for (;;) n = n + 1n & 255n",
	"for (;;) BigInt('9'.repeat(300)).toString()",
	"for (;;) new Array(100).fill(0)",
	"for (;;) ({}).toString()",
	"for (;;) { using x = { [Symbol.dispose]() {} } }",
	"hostCall(() => { for (;;); })",
	"for (;;) hostCall(() => 1)",
	"hostCall(() => { try { hostCall(() => { for (;;); }) } catch {} for (;;); })",
	"hostSwallow(() => { for (;;); }); for (;;);",
	"Array.prototype.indexOf.call({ length: 2 ** 53 - 1 }, 1)",
	"Array.prototype.includes.call({ length: 2 ** 53 - 1 }, 1)",
	"Array.prototype.lastIndexOf.call({ length: 2 ** 53 - 1 }, 1)",
	"Array.prototype.forEach.call({ length: 2 ** 53 - 1 }, () => 1)",
	"Array.prototype.every.call({ length: 2 ** 53 - 1 }, () => 1)",
	"Array.prototype.reduce.call({ length: 2 ** 53 - 1, 0: 1 }, () => 1)",
	"Array.prototype.fill.call({ length: 2 ** 53 - 1, set 0(v) {} }, 1)",
	"Array.prototype.reverse.call({ length: 2 ** 53 - 1 })",
	"Array.prototype.copyWithin.call({ length: 2 ** 53 - 1 }, 0, 1)",
	"Array.prototype.shift.call({ length: 2 ** 53 - 1 })",
	"Array.prototype.unshift.call({ length: 2 ** 53 - 2 }, 1)",
	"Array.prototype.splice.call({ length: 2 ** 53 - 1 }, 0, 1)",
	"Array.prototype.join.call({ length: 2 ** 53 - 1 }, '')",
	"Array.prototype.sort.call({ length: 2 ** 53 - 1 })",
	"Array.prototype.flat.call({ length: 2 ** 53 - 1 })",
	"Array.prototype.concat.call([], { length: 2 ** 53 - 1, [Symbol.isConcatSpreadable]: true })",
	"Array.prototype.find.call({ length: 2 ** 53 - 1 }, () => 0)",
	"Array.prototype.findLast.call({ length: 2 ** 53 - 1 }, () => 0)",
	"try { new Array(2 ** 32 - 1).fill(1) } catch (e) { if (!(e instanceof RangeError)) throw e } for (;;);",
	"JSON.stringify({ get a() { for (;;); } })",
	"Object.groupBy((function* () { for (;;) yield 1 })(), x => x)",
	"Iterator.from({ next() { return { done: false } } }).toArray()",
	"Iterator.from({ next() { return { done: false } } }).filter(() => false).next()",
	"(2n ** 4000000n).toString()",
	"3n ** 30000000n",
	"BigInt('9'.repeat(5000000))",
	"const x = 7n ** 3000000n, y = 3n ** 1000000n; for (;;) x / y",
	"const x = 7n ** 3000000n; for (;;) x % (x >> 4000000n)",
};
enum { ENDLESS = sizeof endless / sizeof *endless };

typedef struct stopper { day_vm *vm; int delay; } stopper;
static void *stop(void *data) {
	stopper *s = data;
	usleep(s->delay * 1000);
	day_interrupt(s->vm);
	return NULL;
}

static day_value host_call(day_vm *vm, const day_arguments *a) { return day_call(vm, a->values[0], day_undefined(), NULL, 0); }
static day_value host_swallow(day_vm *vm, const day_arguments *a) {
	if (day_typeof(vm, day_call(vm, a->values[0], day_undefined(), NULL, 0)) == DAY_EXCEPTION) CHECK(day_is_interrupt(vm, day_take_exception(vm)));
	return day_undefined();
}

static day_vm *prepared(void) {
	day_vm *vm = day_new();
	put_global(vm, "hostCall", day_function(vm, "hostCall", 1, host_call, NULL, NULL));
	put_global(vm, "hostSwallow", day_function(vm, "hostSwallow", 1, host_swallow, NULL, NULL));
	return vm;
}

static bool stopped(day_vm *vm, day_value v, const char *message, const char *what, uint64_t began, uint64_t delay) {
	uint64_t took = now_ms() - began;
	CHECK(day_set_time_limit(vm, 0));
	if (day_typeof(vm, v) != DAY_EXCEPTION) { fprintf(stderr, "finished: %s\n", what); _exit(1); }
	day_value error = day_take_exception(vm);
	if (!day_is_interrupt(vm, error) || !is_text(vm, error, message)) { fprintf(stderr, "%s: %s\n", what, day_inspect(vm, error, NULL)); _exit(1); }
	CHECK(eval_number(vm, "{ let total = 0; for (let i = 0; i < 1000; i++) total += i; total + (/^(a+)+$/.test('aaa') ? 1 : 0) }") == 499501);
	if (took > delay + SLACK) fprintf(stderr, "%llu ms: %s\n", (unsigned long long)took, what);
	return took <= delay + SLACK;
}

static void run(int from, int step) {
	day_vm *vm = prepared();
	for (int i = from; i < ENDLESS; i += step) {
		char source[512];
		snprintf(source, sizeof source, "{ %s }", endless[i]);
		if (getenv("VERBOSE")) fprintf(stderr, "%s\n", source);
		day_scope scope = day_open_scope(vm);
		bool prompt = false;
		for (int attempt = 0; attempt < 3 && !prompt; attempt++) {
			CHECK(day_set_time_limit(vm, 20));
			uint64_t began = now_ms();
			prompt = stopped(vm, eval(vm, source), "Error: Time limit exceeded", source, began, 20);
		}
		CHECK(prompt);
		prompt = false;
		for (int attempt = 0; attempt < 3 && !prompt; attempt++) {
			stopper s = {vm, 20};
			pthread_t thread;
			CHECK(pthread_create(&thread, NULL, stop, &s) == 0);
			uint64_t began = now_ms();
			prompt = stopped(vm, eval(vm, source), "Error: Interrupted", source, began, 20);
			pthread_join(thread, NULL);
		}
		CHECK(prompt);
		day_close_scope(vm, scope, day_undefined());
	}
	day_free(vm);
}

static void sticky(void) {
	day_vm *vm = prepared();
	day_interrupt(vm);
	CHECK(throws(vm, eval(vm, "1"), "Error: Interrupted"));
	CHECK(eval_number(vm, "2") == 2);
	CHECK(day_set_time_limit(vm, BUDGET));
	usleep((BUDGET + 10) * 1000);
	for (int i = 0; i < 200 / LOAD; i++) CHECK(eval_number(vm, "3") == 3);
	day_interrupt(vm);
	day_free(vm);
}

static void jobs(void) {
	day_vm *vm = prepared();
	eval(vm, "globalThis.after = 0; Promise.resolve().then(() => { for (;;); }); Promise.resolve().then(() => { after = 1 })");
	CHECK(day_set_time_limit(vm, BUDGET) && !day_run_jobs(vm) && day_is_interrupt(vm, day_take_exception(vm)));
	CHECK(day_run_jobs(vm) && eval_number(vm, "after") == 1);
	eval(vm, "globalThis.spin = () => Promise.resolve().then(spin); spin()");
	CHECK(!day_run_jobs(vm) && day_is_interrupt(vm, day_take_exception(vm)));
	eval(vm, "spin = 0");
	while (!day_run_jobs(vm)) day_take_exception(vm);
	eval(vm, "globalThis.seen = 0; (async () => { try { await null; for (;;); } catch { seen = 1 } finally { seen += 2 } })()");
	CHECK(!day_run_jobs(vm) && day_is_interrupt(vm, day_take_exception(vm)) && eval_number(vm, "seen") == 0);
	const char *source = "for (;;);";
	CHECK(throws(vm, day_eval_module(vm, "endless", source, strlen(source)), "Error: Time limit exceeded"));
	day_free(vm);
}

static void storm(void) {
	day_vm *vm = prepared();
	eval(vm, "globalThis.work = (length) => { let n = 0; const o = { v: 1 }; for (let i = 0; i < length; i++) { n += o.v; if (i % 100 === 0) /(a|b)+c/.test('ababab') } return n }");
	int finished = 0, cut = 0;
	for (int i = 0; i < 300 / LOAD; i++) {
		day_scope scope = day_open_scope(vm);
		int length = 20000 << i % 5;
		char work[32];
		snprintf(work, sizeof work, "work(%d)", length);
		stopper s = {vm, 0};
		pthread_t thread;
		CHECK(pthread_create(&thread, NULL, stop, &s) == 0);
		day_value v = eval(vm, work);
		if (day_typeof(vm, v) == DAY_EXCEPTION) { CHECK(day_is_interrupt(vm, day_take_exception(vm))); cut++; }
		else { CHECK(day_equal(vm, v, day_number(length))); finished++; }
		pthread_join(thread, NULL);
		v = eval(vm, "1");
		if (day_typeof(vm, v) == DAY_EXCEPTION) CHECK(day_is_interrupt(vm, day_take_exception(vm)));
		CHECK(eval_number(vm, "work(20000)") == 20000);
		day_close_scope(vm, scope, day_undefined());
	}
	CHECK(finished + cut == 300 / LOAD && cut > 0);
	day_free(vm);
}

static void swallowed(void) {
	day_vm *vm = prepared();
	const char *source = "for (;;);";
	day_value ctor = day_get(vm, day_global(vm), "Promise"), endless = eval(vm, "() => { for (;;); }");
	for (int i = 0; i < 300 / LOAD; i++) {
		day_scope scope = day_open_scope(vm);
		char name[32];
		snprintf(name, sizeof name, "endless%d", i);
		for (int module = 0; module < 2; module++) {
			CHECK(day_set_time_limit(vm, 1 + i % 3));
			day_value v = module ? day_eval_module(vm, name, source, strlen(source)) : day_construct(vm, ctor, &endless, 1);
			CHECK(day_set_time_limit(vm, 0) && throws(vm, v, "Error: Time limit exceeded"));
		}
		day_close_scope(vm, scope, day_undefined());
	}
	day_free(vm);
}

static day_value stop_and_fill(day_vm *vm, const day_arguments *a) {
	day_interrupt(vm);
	return day_array(vm, a->data, 2 << 20);
}
static day_value wait_and_fill(day_vm *vm, const day_arguments *a) {
	usleep(BUDGET * 1500);
	return day_array(vm, a->data, 2 << 20);
}
static void refused(void) {
	day_vm *vm = prepared();
	day_value *values = malloc((2 << 20) * sizeof *values);
	for (int i = 0; i < 2 << 20; i++) values[i] = day_number(i);
	day_set_heap_limit(vm, 8 << 20);
	put_global(vm, "fill", day_function(vm, "fill", 0, stop_and_fill, values, NULL));
	day_value v = eval(vm, "fill()");
	CHECK(day_typeof(vm, v) == DAY_EXCEPTION && day_is_interrupt(vm, day_take_exception(vm)));
	CHECK(eval_number(vm, "1 + 1") == 2);
	put_global(vm, "late", day_function(vm, "late", 0, wait_and_fill, values, NULL));
	day_vm *outer = day_enter(vm);
	CHECK(day_set_time_limit(vm, BUDGET));
	v = eval(vm, "late()");
	CHECK(day_typeof(vm, v) == DAY_EXCEPTION && day_is_interrupt(vm, day_take_exception(vm)) && day_set_time_limit(vm, 0));
	CHECK(eval_number(vm, "1 + 1") == 2);
	day_leave(vm, outer);
	day_free(vm);
	free(values);
}

static void long_scans(void) {
	day_vm *vm = prepared();
	CHECK(eval_number(vm, "/x[^b]*c/.exec('x' + 'a'.repeat(40000) + 'bxac').index") == 40002);
	CHECK(eval_number(vm, "/\\[[^\\]]*\\]\\(/.exec('['.repeat(40000) + '](').index") == 0);
	CHECK(eval_number(vm, "/^\\s+|\\s+$/.exec('x' + ' '.repeat(200000)).index") == 1);
	CHECK(eval_number(vm, "/(a*)\\1b/.exec('a'.repeat(100000) + 'b').index") == 0);
	CHECK(eval_number(vm, "{ let n = 0; for (let i = 16300; i < 16420; i++) n += /^x[^]*bc/.test('x' + 'a'.repeat(400) + 'b' + 'a'.repeat(i) + 'bd'); n }") == 0);
	day_free(vm);
}

static void digits(void) {
	static const char *format[] = {
		"for (let i = 0;; i++) (10 ** (i % 600 - 300)).toPrecision(i % 100 + 1)",
		"for (let i = 0;; i++) (1.7 ** (i % 1000 - 500)).toExponential(i % 7 * 15)",
		"for (let i = 0;; i++) (i / 7).toFixed(i % 101)",
	};
	day_vm *vm = prepared();
	for (int i = 0; i < 3000 / LOAD; i++) {
		day_scope scope = day_open_scope(vm);
		stopper s = {vm, 0};
		pthread_t thread;
		CHECK(pthread_create(&thread, NULL, stop, &s) == 0);
		CHECK(day_typeof(vm, eval(vm, format[i % 3])) == DAY_EXCEPTION && day_is_interrupt(vm, day_take_exception(vm)));
		pthread_join(thread, NULL);
		day_close_scope(vm, scope, day_undefined());
	}
	day_free(vm);
}

typedef struct striker { day_vm *vm; atomic_int state; } striker;
static void *strike(void *data) {
	striker *s = data;
	unsigned random = 1;
	for (int state; (state = atomic_load(&s->state)) != 2;) {
		if (state != 1) { sched_yield(); continue; }
		random = random * 1103515245 + 12345;
		for (volatile unsigned n = random >> 16 & 1023; n; n--) {}
		atomic_store(&s->state, 0);
		day_interrupt(s->vm);
	}
	return NULL;
}
static day_value armed(UNUSED day_vm *vm, const day_arguments *a) {
	atomic_store(&((striker *)a->data)->state, 1);
	return day_undefined();
}
static void lines(void) {
	static const char *const source[] = {
		"{ const o = { get x() { return 1 } }; arm(); for (;;)\n o.x }\narm()\narm()",
		"{ const o = { set x(v) {} }; arm(); for (;;)\n o.x = 1 }\narm()\narm()",
	};
	day_vm *vm = prepared();
	striker s = {.vm = vm};
	put_global(vm, "arm", day_function(vm, "arm", 0, armed, &s, NULL));
	pthread_t thread;
	CHECK(pthread_create(&thread, NULL, strike, &s) == 0);
	for (int i = 0; i < 40000 / LOAD; i++) {
		day_scope scope = day_open_scope(vm);
		day_value v = eval(vm, source[i % 2]);
		CHECK(day_typeof(vm, v) == DAY_EXCEPTION);
		v = day_take_exception(vm);
		const char *text = day_inspect(vm, v, NULL);
		if (!day_is_interrupt(vm, v)) { fprintf(stderr, "not an interrupt: %s\n", text); _exit(1); }
		if (strstr(text, "test.js:3") || strstr(text, "test.js:4")) { fprintf(stderr, "a line that never ran: %s\n", text); _exit(1); }
		day_close_scope(vm, scope, day_undefined());
	}
	atomic_store(&s.state, 2);
	pthread_join(thread, NULL);
	day_free(vm);
}

static void *churn(void *data) {
	int seed = (int)(size_t)data;
	for (int i = 0; i < (LOAD > 10 ? 3 : 20); i++) {
		day_vm *vm = day_new();
		CHECK(day_set_time_limit(vm, i % 3 == 2 ? 3600000 : 5 + (seed + i) % 7 * 3));
		if (i % 3 == 2) CHECK(eval_number(vm, "1 + 1") == 2);
		else {
			day_scope scope = day_open_scope(vm);
			CHECK(day_typeof(vm, eval(vm, "for (;;);")) == DAY_EXCEPTION && day_is_interrupt(vm, day_take_exception(vm)));
			day_close_scope(vm, scope, day_undefined());
		}
		day_free(vm);
	}
	return NULL;
}

#ifndef CROWD
#define CROWD 16
#endif
static void crowd(void) {
	pthread_t threads[CROWD];
	for (int i = 0; i < CROWD; i++) CHECK(pthread_create(threads + i, NULL, churn, (void *)(size_t)i) == 0);
	for (int i = 0; i < CROWD; i++) pthread_join(threads[i], NULL);
	churn(NULL);
}

#if defined(__has_feature)
#if __has_feature(thread_sanitizer)
#define NO_THREADS_AFTER_FORK
#endif
#endif
UNUSED static void ends(day_vm *vm) {
	CHECK(day_typeof(vm, eval(vm, "for (;;);")) == DAY_EXCEPTION && day_is_interrupt(vm, day_take_exception(vm)));
}
static void forked(void) {
#ifndef NO_THREADS_AFTER_FORK
	day_vm *parent = day_new(), *limited = day_new();
	CHECK(day_set_time_limit(limited, BUDGET));
	ends(limited);
	CHECK(day_set_time_limit(parent, 3600000) && eval_number(parent, "1 + 1") == 2);
	for (int round = 0; round < 8; round++) {
		pid_t child = fork();
		if (child == 0) {
			alarm(20);
			if (round % 2 == 0) ends(limited);
			day_vm *own = day_new();
			CHECK(day_set_time_limit(own, BUDGET) && day_set_time_limit(parent, BUDGET));
			ends(own);
			ends(parent);
			ends(limited);
			day_free(limited);
			day_free(own);
			day_free(parent);
			_exit(0);
		}
		int status;
		CHECK(child > 0 && waitpid(child, &status, 0) == child && status == 0);
		ends(limited);
	}
	day_free(limited);
	day_free(parent);
#endif
}

#ifndef NO_THREADS_AFTER_FORK
static atomic_int ticks;
static void tick(int number) {
	volatile char deep[48 << 10];
	for (size_t i = 0; i < sizeof deep; i += 8) deep[i] = 0x41;
	atomic_fetch_add(&ticks, number == SIGALRM);
}
#endif
static void ticked(void) {
#ifndef NO_THREADS_AFTER_FORK
	struct sigaction before, during = {.sa_handler = tick, .sa_flags = SA_RESTART | SA_ONSTACK};
	struct itimerval often = {{0, 25}, {0, 25}}, never = {{0, 0}, {0, 0}};
	day_vm *vm = day_new();
	CHECK(sigaction(SIGALRM, &during, &before) == 0 && setitimer(ITIMER_REAL, &often, NULL) == 0);
	double wrong = eval_number(vm,
		"let kept = [], wrong = 0; const end = Date.now() + 400;"
		"const grown = n => n ? { n, a: grown(n - 1), b: [n, String(n), { n }] } : null;"
		"const right = o => !o || o.b[0] === o.n && o.b[1] === String(o.n) && o.b[2].n === o.n && right(o.a);"
		"for (let i = 0; Date.now() < end; i++) { kept[i % 200] = grown(20); if (!right(kept[i * 7 % kept.length])) wrong++ }"
		"wrong");
	CHECK(setitimer(ITIMER_REAL, &never, NULL) == 0);
	usleep(20000);
	CHECK(signal(SIGALRM, SIG_IGN) != SIG_ERR && sigaction(SIGALRM, &before, NULL) == 0);
	CHECK(wrong == 0 && ticks > 100);
	day_free(vm);
#endif
}

#if defined(__linux__) && !defined(NO_THREADS_AFTER_FORK)
static atomic_int filtered;
static void answered(UNUSED int signal, UNUSED siginfo_t *info, void *data) {
	ucontext_t *context = data;
	atomic_fetch_add(&filtered, 1);
#ifdef __x86_64__
	context->uc_mcontext.gregs[REG_RAX] = -ENOMEM;
#else
	context->uc_mcontext.regs[0] = (unsigned long)-ENOMEM;
#endif
}
static void filter(uint32_t least) {
	struct sigaction act = {.sa_sigaction = answered, .sa_flags = SA_SIGINFO};
	struct sock_filter rules[] = {
		BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, nr)),
		BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, SYS_mmap, 0, 5),
		BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, args[1])),
		BPF_JUMP(BPF_JMP | BPF_JGE | BPF_K, least, 0, 3),
		BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, args[3])),
		BPF_JUMP(BPF_JMP | BPF_JSET | BPF_K, MAP_NORESERVE, 0, 1),
		BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_TRAP),
		BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW),
	};
	struct sock_fprog program = {sizeof rules / sizeof *rules, rules};
	CHECK(!sigaction(SIGSYS, &act, NULL) && !prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0));
	if (prctl(PR_SET_SECCOMP, SECCOMP_MODE_FILTER, &program)) _exit(8);
}
static void sandboxed(uint32_t least, bool begins) {
	fflush(stdout);
	pid_t child = fork();
	if (child == 0) {
		day_vm *vm = day_new();
		CHECK(vm);
		filter(least);
		CHECK(day_set_time_limit(vm, BUDGET) == begins);
		if (begins) ends(vm);
		CHECK(atomic_load(&filtered) > 0);
		day_free(vm);
		_exit(7);
	}
	int status = 0;
	CHECK(child > 0 && waitpid(child, &status, 0) == child && WIFEXITED(status));
	CHECK(WEXITSTATUS(status) == 7 || WEXITSTATUS(status) == 8);
	if (WEXITSTATUS(status) == 8) puts("no filter of system calls here");
}
#else
static void sandboxed(UNUSED uint32_t least, UNUSED bool begins) {}
#endif

int main(int count, char **arguments) {
	if (count == 3) { run(atoi(arguments[1]), atoi(arguments[2])); puts("interrupt ok"); return 0; }
	sandboxed(64 << 20, true);
	sandboxed(0, false);
	sticky();
	jobs();
	storm();
	swallowed();
	refused();
	long_scans();
	digits();
	lines();
	crowd();
	forked();
	ticked();
	puts("interrupt ok");
	return 0;
}
