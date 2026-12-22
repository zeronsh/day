#include "check.h"

#ifndef WORKERS
#define WORKERS 4
#endif
#define HOSTS 9
#define REFS 12
#define VALUES 24

typedef struct { int kind; day_ref ref; double tag; void *resource; } held_ref;
typedef struct host {
	day_vm *vm;
	pthread_mutex_t owner, gate;
	int depth, live;
	bool quiet;
	held_ref refs[REFS];
} host;
typedef struct { host *home; double tag; _Alignas(8) unsigned char bytes[56]; } resource;
typedef struct { day_value values[VALUES]; int count; } frame;

static host hosts[HOSTS];
static _Atomic bool finished, calm;
static _Atomic long steps, freed, stopped, nested, sent, created;
static __thread uint64_t state;
static __thread bool mine[HOSTS];
static __thread int budget, level;

static uint64_t next(uint64_t n) { state ^= state << 13; state ^= state >> 7; state ^= state << 17; return (state >> 11) % n; }
static void seed(uint64_t n) { state = n * 0x9e3779b97f4a7c15u + 0x1234567; for (int i = 0; i < 8; i++) next(2); }

static const char *setup =
	"globalThis.kept = []; globalThis.keep = v => { kept[Math.random() * 20 | 0] = v; return v };"
	"globalThis.wrong = []; globalThis.words = new Int32Array(new SharedArrayBuffer(64));";

static const char *programs[] = {
	"[5, 3, 9, 1, 7].sort((a, b) => { reenter(a, b); return a - b }).join('') === '13579' ? 1 : wrong.push(0)",
	"'a-b-c'.replace(/[a-c]/g, m => { reenter(m); return m + m }) === 'aa-bb-cc' ? 1 : wrong.push(1)",
	"JSON.stringify({ x: { toJSON() { reenter(1); return [1, 2] } }, y: 1n > 0n }) === '{\"x\":[1,2],\"y\":true}' ? 1 : wrong.push(2)",
	"JSON.parse('[1,{\"a\":[2,3]}]', function (k, v) { reenter(1); return typeof v === 'number' ? v + 1 : v })[1].a[1] === 4 ? 1 : wrong.push(3)",
	"{ let s = 0; for (const [k, v] of new Map([[1, 2], [3, 4], [5, 6]])) { reenter(k); s += k * v } s === 44 ? 1 : wrong.push(4) }",
	"{ function* g() { try { yield 1; reenter(); yield 2 } finally { reenter(1) } } [...g()].length === 2 ? 1 : wrong.push(5) }",
	"(async () => { let s = 0; for await (const x of [1, Promise.resolve(2), 3]) { reenter(x); s += x } if (s !== 6) wrong.push(6) })()",
	"Promise.all([1, 2, 3].map(async x => { await null; reenter(x); return x * 2 })).then(a => { if (a.join() !== '2,4,6') wrong.push(7) })",
	"{ const p = new Proxy({ a: 1 }, { get(t, k) { reenter(k); return t[k] }, has: () => (reenter(), true) }); p.a + ('z' in p) === 2 ? 1 : wrong.push(8) }",
	"Array.from({ length: 5, get 2() { reenter(1); return 9 } }, x => x ?? 0).join() === '0,0,9,0,0' ? 1 : wrong.push(9)",
	"{ class A { static #n = 0; #v = reenter(1); static make() { return new A().#v, ++A.#n } } A.make() === 1 ? 1 : wrong.push(10) }",
	"{ const o = { valueOf() { reenter(2); return 21 } }; o * 2 === 42 && `${{ toString: () => (reenter(), 'q') }}` === 'q' ? 1 : wrong++ }",
	"new Uint8Array([3, 1, 2]).sort((a, b) => (reenter(a), a - b)).join() === '1,2,3' ? 1 : wrong++",
	"try { reenter(1); throw keep(new Error('x')) } catch (e) { reenter(e); 1 } finally { reenter(2) }",
	"keep(Array.from({ length: 2000 }, (_, i) => ({ i, s: 'k' + i }))).every((o, i) => o.i === i && o.s === 'k' + i) ? 1 : wrong++",
	"{ let s = ''; for (let i = 0; i < 3000; i++) s += String.fromCharCode(97 + i % 26); keep(s); s.length === 3000 && s[2999] === 'j' ? 1 : wrong++ }",
	"{ const l = []; for (;;) { l.push(new Array(500).fill(l.length)); if (l.length > 40000) break } l.length }",
	"(function f(n) { reenter(n); return n ? f(n - 1) + 1 : 0 })(6) === 6 ? 1 : wrong++",
	"(function f() { return f() + 1 })()",
	"for (const v of kept) if (v instanceof ArrayBuffer && !v.detached) { new Uint8Array(v).fill(7); if (Math.random() < .3) keep(v.transfer()) } 1",
	"keep(new FinalizationRegistry(() => { reenter() })).register({}, 1); keep(new WeakRef(keep({}))); 1",
	"Atomics.wait(words, 1, 0, Math.random() * 3) === 'timed-out' ? 1 : wrong++",
	"Atomics.wait(words, 1, 1) === 'not-equal' ? 1 : wrong++",
	"{ const w = Atomics.waitAsync(words, 2, 0, 2); if (w.async) w.value.then(v => { if (v !== 'timed-out') wrong++ }); 1 }",
	"{ const a = new Int32Array(new SharedArrayBuffer(16)); const w = Atomics.waitAsync(a, 0, 0); w.value.then(v => { if (v !== 'ok') wrong++ }); Atomics.notify(a, 0) === 1 && Atomics.notify(a, 0) === 0 ? 1 : wrong++ }",
	"keep(Atomics.waitAsync(new Int32Array(new SharedArrayBuffer(16)), 0, 0).value.then(() => { wrong++ })); 1",
	"import('m' + (Math.random() * 6 | 0)).then(m => { if (m.id !== m.same()) wrong++ }, () => {}); 1",
	"eval('var q = 3; (() => { reenter(q); return q })()') === 3 ? 1 : wrong++",
	"/(a+)+$/.test('a'.repeat(24) + 'b') ? wrong++ : 1",
	"(3n ** 2000n / 3n ** 1999n) === 3n && BigInt((7n ** 300n).toString()) === 7n ** 300n ? 1 : wrong++",
	"console.log('text', keep({ a: [1, 2] })); 1",
	"{ const ref = keep(reenter); ref(1, 2, 3); new made(1); 1 }",
};
#define PROGRAMS (int)(sizeof programs / sizeof *programs)

static void act(host *h, frame *f);
static host *acquire(void);
static void leave(host *h);

static void add(frame *f, day_value v) { if (f->count < VALUES) f->values[f->count++] = v; else f->values[next(VALUES)] = v; }
static day_value any(frame *f) { return f->count && next(8) ? f->values[next((uint64_t)f->count)] : next(2) ? day_number((double)next(5)) : day_undefined(); }

static bool settle(host *h, frame *f, bool fine) {
	if (fine) return true;
	day_value error = day_take_exception(h->vm);
	CHECK(day_typeof(h->vm, error) != DAY_EXCEPTION);
	if (day_is_interrupt(h->vm, error)) stopped++;
	add(f, error);
	return false;
}
static bool got(host *h, frame *f, day_value v) {
	if (!settle(h, f, day_typeof(h->vm, v) != DAY_EXCEPTION)) return false;
	add(f, v);
	return true;
}

static void released(void *data) {
	resource *r = data;
	CHECK(r->home);
	r->home->live--;
	r->home = NULL;
	free(r);
}
static const day_class type = {released}, other = {NULL};
static resource *resource_new(host *h) {
	static _Atomic int tags;
	resource *r = malloc(sizeof *r);
	*r = (resource){h, ++tags, {0}};
	h->live++;
	return r;
}

static host *home_of(day_vm *vm) {
	for (int i = 0; i < HOSTS; i++) if (mine[i] && hosts[i].vm == vm) return &hosts[i];
	CHECK(!"a callback for a VM this thread does not have");
	return NULL;
}
static void several(host *h, frame *f, int most) { for (int n = (int)next((uint64_t)most) + 1; n > 0 && budget > 0; n--) act(h, f); }

static day_value reenter(day_vm *vm, const day_arguments *a) {
	host *h = home_of(vm);
	frame f = {.count = 0};
	add(&f, a->self);
	add(&f, a->target);
	for (size_t i = 0; i < a->count && i < 8; i++) add(&f, a->values[i]);
	if (level > 5 || budget <= 0) return next(2) ? day_object(vm) : day_undefined();
	level++;
	nested++;
	several(h, &f, 3);
	level--;
	if (day_typeof(vm, a->target) != DAY_UNDEFINED) return day_object(vm);
	return next(12) ? any(&f) : next(2) ? day_throw(vm, any(&f)) : day_throw_error(vm, (day_error)next(5), "from the host");
}
static day_value tagged(day_vm *vm, const day_arguments *a) { (void)vm; return day_number(((resource *)a->data)->tag); }

static day_value resolve(day_vm *vm, void *data, const char *specifier, const char *referrer) {
	(void)referrer;
	CHECK(home_of(vm) == data);
	return next(20) ? day_string(vm, specifier, strlen(specifier)) : day_throw_error(vm, DAY_TYPE_ERROR, "unresolved");
}
static day_value load(day_vm *vm, void *data, const char *name, const char *kind) {
	(void)kind;
	char text[200];
	int id = atoi(name + 1);
	frame f = {.count = 0};
	if (level < 5 && next(4) == 0) { level++; several(data, &f, 2); level--; }
	if (next(20) == 0) return day_string(vm, "export let = ;", 14);
	snprintf(text, sizeof text, "import * as o from 'm%d'; reenter(o); export const id = %d; export const same = () => id; %s", (id + 1) % 6, id, next(3) ? "" : "await null;");
	return day_string(vm, text, strlen(text));
}
static void console(void *data, bool error, const char *text, size_t length) {
	(void)data; (void)error;
	CHECK(length == 0 || memchr(text, 0, length) == NULL);
}

static void open_vm(host *h) {
	day_vm *vm = day_new();
	CHECK(vm && h->live == 0);
	created++;
	pthread_mutex_lock(&h->gate);
	h->vm = vm;
	pthread_mutex_unlock(&h->gate);
	memset(h->refs, 0, sizeof h->refs);
	day_set_console(vm, console, NULL);
	day_set_modules(vm, resolve, load, h);
	for (;;) {
		day_scope scope = day_open_scope(vm);
		bool fine = day_set(vm, day_global(vm), "reenter", day_function(vm, "reenter", 2, reenter, NULL, NULL))
			&& day_set(vm, day_global(vm), "made", day_constructor(vm, "made", 1, reenter, NULL, NULL, day_undefined()))
			&& day_typeof(vm, eval(vm, setup)) != DAY_EXCEPTION;
		if (!fine) CHECK(day_is_interrupt(vm, day_take_exception(vm)));
		day_close_scope(vm, scope, day_undefined());
		if (fine) break;
	}
	day_set_heap_limit(vm, (8 + next(24)) << 20);
}

static void close_vm(host *h) {
	CHECK(h->depth == 0);
	pthread_mutex_lock(&h->gate);
	day_vm *vm = h->vm;
	h->vm = NULL;
	pthread_mutex_unlock(&h->gate);
	day_free(vm);
	CHECK(h->live == 0);
	freed++;
}

static void quiet(host *h, bool on) {
	pthread_mutex_lock(&h->gate);
	h->quiet = on;
	pthread_mutex_unlock(&h->gate);
}
static double ask(day_vm *vm, const char *source) {
	double n = NAN;
	for (int i = 0; i < 3; i++) {
		day_scope scope = day_open_scope(vm);
		bool fine = day_to_number(vm, eval(vm, source), &n);
		if (!fine) {
			day_value error = day_take_exception(vm);
			if (!day_is_interrupt(vm, error)) { fprintf(stderr, "%s failed: %s\n", source, day_inspect(vm, error, NULL)); return NAN; }
		}
		day_close_scope(vm, scope, day_undefined());
		if (fine) return n;
	}
	return NAN;
}

static void inspect_vm(host *h) {
	quiet(h, true);
	day_set_time_limit(h->vm, 0);
	day_set_heap_limit(h->vm, 512 << 20);
	double wrong = ask(h->vm, "wrong.length ? wrong[0] + 1 : 0");
	if (wrong > 0) fprintf(stderr, "wrong result of %s\n", programs[(int)wrong - 1]);
	CHECK(wrong == 0);
	CHECK(ask(h->vm, "{ let s = 0; const m = new Map; for (let i = 0; i < 300; i++) { m.set('k' + i % 9, { i }); s += m.get('k' + i % 9).i } s + [3, 1, 2].sort()[0] }") == 44851);
	quiet(h, false);
	day_set_heap_limit(h->vm, (8 + next(24)) << 20);
}

static void session(host *h, int most) {
	if (!h->vm) open_vm(h);
	h->depth++;
	day_scope scope = day_open_scope(h->vm);
	frame f = {.count = 0};
	several(h, &f, most);
	day_close_scope(h->vm, scope, day_undefined());
	h->depth--;
	if (h->depth) return;
	if (next(4) == 0) inspect_vm(h);
	if (next(3) == 0) close_vm(h);
}

static host *acquire(void) {
	int i = (int)next(HOSTS);
	if (mine[i]) return &hosts[i];
	if (pthread_mutex_trylock(&hosts[i].owner) != 0) return NULL;
	mine[i] = true;
	return &hosts[i];
}
static void leave(host *h) {
	if (h->depth) return;
	mine[h - hosts] = false;
	pthread_mutex_unlock(&h->owner);
}

static void check_ref(host *h, frame *f, held_ref *r) {
	day_vm *vm = h->vm;
	day_value v = day_held(vm, r->ref);
	add(f, v);
	double n = 0;
	int64_t whole;
	size_t length;
	char want[64];
	switch (r->kind) {
	case 1:
		CHECK(day_typeof(vm, v) == DAY_OBJECT);
		v = day_get(vm, v, "tag");
		if (settle(h, f, day_typeof(vm, v) != DAY_EXCEPTION) && settle(h, f, day_to_number(vm, v, &n))) CHECK(n == r->tag);
		break;
	case 2: {
		const char *text = day_to_string(vm, v, &length);
		int size = snprintf(want, sizeof want, "text \xc3\xa9 \xe2\x82\xac %.0f", r->tag);
		if (settle(h, f, text != NULL)) CHECK(length == (size_t)size && memcmp(text, want, length) == 0);
		break;
	}
	case 3: {
		unsigned char *bytes = day_bytes(vm, v, &length);
		if (length) { CHECK(bytes == ((resource *)r->resource)->bytes && length == 56); for (size_t i = 0; i < length; i++) bytes[i]++; }
		break;
	}
	case 4:
		CHECK(day_host_data(vm, v, &type) == r->resource && !day_host_data(vm, v, &other) && ((resource *)r->resource)->home == h);
		break;
	case 5:
		v = day_call(vm, v, day_undefined(), NULL, 0);
		if (settle(h, f, day_typeof(vm, v) != DAY_EXCEPTION) && settle(h, f, day_to_number(vm, v, &n))) CHECK(n == r->tag);
		break;
	case 6:
		if (settle(h, f, day_to_int64(vm, v, &whole))) CHECK(whole == (int64_t)r->tag * 1000000007);
		break;
	}
}

static void hold(host *h, frame *f) {
	day_vm *vm = h->vm;
	held_ref *r = &h->refs[next(REFS)];
	if (r->kind) {
		check_ref(h, f, r);
		if (next(2) == 0 && r->kind) { day_drop(vm, r->ref); r->kind = 0; }
		return;
	}
	static _Atomic int tags;
	int kind = 1 + (int)next(6);
	double tag = ++tags;
	resource *made = NULL;
	day_value v = day_undefined();
	char text[64];
	switch (kind) {
	case 1:
		v = day_object(vm);
		if (day_typeof(vm, v) == DAY_EXCEPTION || !day_define(vm, v, day_string(vm, "tag", 3), day_number(tag), 0)) { settle(h, f, false); return; }
		break;
	case 2: v = day_string(vm, text, (size_t)snprintf(text, sizeof text, "text \xc3\xa9 \xe2\x82\xac %.0f", tag)); break;
	case 3: made = resource_new(h); v = day_array_buffer(vm, made->bytes, sizeof made->bytes, released, made); break;
	case 4: made = resource_new(h); v = day_host_object(vm, &type, made, next(2) ? day_undefined() : day_null()); break;
	case 5: made = resource_new(h); tag = made->tag; v = day_function(vm, "tagged", 0, tagged, made, released); break;
	case 6: v = day_bigint(vm, (int64_t)tag * 1000000007); break;
	}
	if (!got(h, f, v)) { CHECK(!made); return; }
	if (r->kind) return;
	*r = (held_ref){kind, day_hold(vm, v), tag, made};
}

static void act(host *h, frame *f) {
	day_vm *vm = h->vm;
	budget--;
	steps++;
	day_value a = any(f), b = any(f), c = any(f), list[3] = {a, b, c};
	size_t length;
	double n;
	int64_t whole;
	const char *names[] = {"a", "b", "0", "length", "constructor", "then"};
	const char *name = names[next(6)];
	switch (next(52)) {
	case 0: case 1: case 2: case 3: case 4: case 5: case 6: case 7: {
		const char *source = programs[next((uint64_t)PROGRAMS)];
		got(h, f, eval(vm, source));
		break;
	}
	case 8: {
		const char *source = programs[next((uint64_t)PROGRAMS)];
		day_value code = day_compile(vm, "compiled.js", source, strlen(source));
		if (got(h, f, code)) for (int i = 0; i < 2; i++) got(h, f, day_call(vm, code, day_undefined(), NULL, 0));
		break;
	}
	case 9: got(h, f, day_import(vm, next(2) ? "m1" : "m4")); break;
	case 10: {
		static _Atomic int modules;
		char label[32];
		const char *source = next(2) ? "import { id } from 'm2'; reenter(id); await null; reenter()" : "import 'm3'; export default keep(import.meta)";
		snprintf(label, sizeof label, "main%d", ++modules);
		got(h, f, day_eval_module(vm, label, source, strlen(source)));
		break;
	}
	case 11: case 12: hold(h, f); hold(h, f); break;
	case 13: hold(h, f); break;
	case 14: day_collect(vm); break;
	case 15: day_set_heap_limit(vm, (8 + next(24)) << 20); break;
	case 16: CHECK(day_heap_size(vm) > 0); break;
	case 17: CHECK(day_set_time_limit(vm, next(2) ? 0 : 1 + next(30))); break;
	case 18: if (next(3) == 0) day_interrupt(vm); break;
	case 19: case 20: settle(h, f, day_run_jobs(vm)); break;
	case 21: day_has_jobs(vm); while (day_next_rejection(vm, &a)) add(f, a); break;
	case 22: {
		day_scope scope = day_open_scope(vm);
		frame inside = {.count = 0};
		add(&inside, a);
		several(h, &inside, 4);
		add(f, day_close_scope(vm, scope, any(&inside)));
		break;
	}
	case 23: got(h, f, day_array(vm, list, next(4))); break;
	case 24: got(h, f, day_call(vm, a, b, list, next(4))); break;
	case 25: got(h, f, day_construct(vm, a, list, next(4))); break;
	case 26: settle(h, f, day_set(vm, a, name, b)); break;
	case 27: settle(h, f, day_set_key(vm, a, b, c)); break;
	case 28: got(h, f, day_get(vm, a, name)); break;
	case 29: got(h, f, day_get_key(vm, a, b)); break;
	case 30: settle(h, f, day_define(vm, a, day_number((double)next(4)), b, (int)next(8))); break;
	case 31: settle(h, f, day_define_accessor(vm, a, day_number((double)next(4)), b, day_undefined(), DAY_CONFIGURABLE)); break;
	case 32: settle(h, f, day_to_number(vm, a, &n)); settle(h, f, day_to_int64(vm, b, &whole)); break;
	case 33: { const char *text = day_to_string(vm, a, &length); if (settle(h, f, text != NULL)) CHECK(strlen(text) <= length); break; }
	case 34: { const char *text = day_inspect(vm, a, &length); if (settle(h, f, text != NULL)) CHECK(strlen(text) <= length); break; }
	case 35: day_equal(vm, a, b); day_to_boolean(vm, a); CHECK(!day_is_array(vm, a) || day_typeof(vm, a) == DAY_OBJECT); add(f, day_global(vm)); break;
	case 36: {
		day_value yes, no, p = day_promise(vm, &yes, &no);
		CHECK(day_promise_status(vm, p) == DAY_PENDING);
		add(f, p);
		bool accept = next(2);
		if (got(h, f, day_call(vm, accept ? yes : no, day_undefined(), (day_value[]){day_number(3)}, 1))) {
			CHECK(day_promise_status(vm, p) == (accept ? DAY_FULFILLED : DAY_REJECTED) && day_equal(vm, day_promise_result(vm, p), day_number(3)));
		}
		break;
	}
	case 37: day_promise_status(vm, a); add(f, day_promise_result(vm, a)); break;
	case 38: got(h, f, day_array_buffer(vm, NULL, next(4096), NULL, NULL)); break;
	case 39: settle(h, f, day_detach(vm, a)); break;
	case 40: { unsigned char *bytes = day_bytes(vm, a, &length); if (length) { bytes[0]++; bytes[length - 1]++; } break; }
	case 44: case 45: {
		day_vm *outer = day_enter(vm);
		several(h, f, 6);
		day_leave(vm, outer);
		break;
	}
	case 46: got(h, f, day_keys(vm, a)); break;
	case 47: settle(h, f, day_delete(vm, a, day_number((double)next(4)))); break;
	case 48: {
		char text[40];
		memset(text, 1, sizeof text);
		length = day_utf8(vm, a, text, 32);
		CHECK((length == SIZE_MAX) == (day_typeof(vm, a) != DAY_STRING));
		if (length > 32) CHECK(text[0] == 1);
		CHECK(text[length > 32 ? 32 : length] == 1);
		break;
	}
	case 49: {
		uint64_t words[6], back[6];
		size_t filled = next(7);
		bool negative = next(2), sign = false;
		for (int i = 0; i < 6; i++) words[i] = next(3) ? next(UINT64_MAX) : 0;
		day_value big = day_bigint_words(vm, negative, words, filled);
		if (!got(h, f, big)) break;
		size_t used = day_bigint_read(vm, big, &sign, back, 6);
		while (filled && !words[filled - 1]) filled--;
		CHECK(used == filled && memcmp(words, back, used * 8) == 0 && (used == 0 || sign == negative));
		break;
	}
	case 50: {
		ptrdiff_t bytes = (ptrdiff_t)next(4 << 20);
		day_adjust_memory(vm, bytes);
		several(h, f, 2);
		day_adjust_memory(vm, -bytes);
		break;
	}
	case 51:
		if (next(4)) day_set_eval(vm, next(2));
		else if (next(10) == 0) settle(h, f, day_freeze(vm));
		break;
	case 41: case 42: case 43: {
		host *x = acquire();
		if (!x) break;
		if (x->depth > 2) break;
		if (x == h && next(2)) break;
		session(x, 4);
		leave(x);
		break;
	}
	}
}

static void *work(void *data) {
	seed((uint64_t)(uintptr_t)data);
	while (!finished) {
		host *h = acquire();
		if (!h) { usleep(50); continue; }
		budget = 40 + (int)next(120);
		level = 0;
		session(h, 60);
		leave(h);
	}
	return NULL;
}

static void *disturb(void *data) {
	seed((uint64_t)(uintptr_t)data);
	while (!calm) {
		usleep((useconds_t)next(3000));
		host *h = &hosts[next(HOSTS)];
		pthread_mutex_lock(&h->gate);
		if (h->vm && !h->quiet) { day_interrupt(h->vm); sent++; }
		pthread_mutex_unlock(&h->gate);
	}
	return NULL;
}

int main(int count, char **arguments) {
	uintptr_t first = (count > 1 ? strtoull(arguments[1], NULL, 10) : 1) * 100;
	uint64_t until = now_ms() + (count > 2 ? strtoull(arguments[2], NULL, 10) : 5000);
	for (int i = 0; i < HOSTS; i++) { pthread_mutex_init(&hosts[i].owner, NULL); pthread_mutex_init(&hosts[i].gate, NULL); }
	pthread_t threads[WORKERS + 1];
	pthread_attr_t attributes;
	pthread_attr_init(&attributes);
	CHECK(pthread_attr_setstacksize(&attributes, 64 << 20) == 0);
	for (int i = 0; i <= WORKERS; i++) CHECK(pthread_create(&threads[i], &attributes, i < WORKERS ? work : disturb, (void *)(first + (uintptr_t)i)) == 0);
	while (now_ms() < until) usleep(10000);
	finished = true;
	for (int i = 0; i < WORKERS; i++) pthread_join(threads[i], NULL);
	calm = true;
	pthread_join(threads[WORKERS], NULL);
	for (int i = 0; i < HOSTS; i++) if (hosts[i].vm) { inspect_vm(&hosts[i]); close_vm(&hosts[i]); }
	CHECK(created == freed && steps > 0);
	printf("sequence ok, %ld calls, %ld from callbacks, %ld VMs, %ld interrupts sent, %ld seen\n", steps, nested, created, sent, stopped);
	return 0;
}
