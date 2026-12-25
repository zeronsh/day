#include "check.h"

static int released;
static void count_release(void *data) { released += data ? *(int *)data : 1; }

static void values(day_vm *vm) {
	double n = 0;
	int64_t i = 0;
	size_t length = 0;
	day_value zero = {0};
	CHECK(day_typeof(vm, zero) == DAY_UNDEFINED);
	CHECK(day_typeof(vm, day_undefined()) == DAY_UNDEFINED);
	CHECK(day_typeof(vm, day_null()) == DAY_NULL);
	CHECK(day_typeof(vm, day_boolean(true)) == DAY_BOOLEAN);
	CHECK(day_typeof(vm, day_number(1.5)) == DAY_NUMBER);
	CHECK(day_typeof(vm, day_string(vm, "x", 1)) == DAY_STRING);
	CHECK(day_typeof(vm, day_bigint(vm, -5)) == DAY_BIGINT);
	CHECK(day_typeof(vm, day_object(vm)) == DAY_OBJECT);
	CHECK(day_typeof(vm, eval(vm, "Symbol('s')")) == DAY_SYMBOL);
	CHECK(day_typeof(vm, eval(vm, "() => 1")) == DAY_FUNCTION);
	CHECK(day_to_number(vm, day_number(-0.0), &n) && n == 0 && signbit(n));
	CHECK(day_to_number(vm, day_number(NAN), &n) && isnan(n));
	CHECK(day_to_number(vm, day_number(1e300), &n) && n == 1e300);
	CHECK(day_to_number(vm, day_string(vm, " 42 ", 4), &n) && n == 42);
	CHECK(!day_to_number(vm, day_bigint(vm, 1), &n) && throws(vm, day_throw(vm, day_take_exception(vm)), "TypeError: Cannot convert a BigInt value to a number"));
	CHECK(day_to_int64(vm, day_bigint(vm, INT64_MIN), &i) && i == INT64_MIN);
	CHECK(day_to_int64(vm, day_number(1e30), &i) && i == INT64_MAX);
	CHECK(day_to_int64(vm, day_number(-7.9), &i) && i == -7);
	CHECK(day_to_boolean(vm, day_string(vm, "a", 1)) && !day_to_boolean(vm, day_string(vm, "", 0)));
	const char *text = day_to_string(vm, day_string(vm, "a\0\xc3\xa9\xf0\x9f\x98\x80", 8), &length);
	CHECK(length == 8 && memcmp(text, "a\0\xc3\xa9\xf0\x9f\x98\x80", 9) == 0);
	CHECK(is_text(vm, day_string(vm, "\xff", 1), "\xef\xbf\xbd"));
	CHECK(day_equal(vm, day_string(vm, "ab", 2), eval(vm, "'a' + 'b'")) && day_equal(vm, day_number(1), day_number(1)));
	CHECK(!day_equal(vm, day_object(vm), day_object(vm)) && !day_equal(vm, day_number(NAN), day_number(NAN)));
	CHECK(day_equal(vm, day_bigint(vm, 5), eval(vm, "5n")));
	CHECK(!day_to_string(vm, eval(vm, "Symbol('s')"), NULL) && day_typeof(vm, day_take_exception(vm)) == DAY_OBJECT);
	CHECK(day_typeof(vm, day_take_exception(vm)) == DAY_UNDEFINED);
}

static void properties(day_vm *vm) {
	day_value o = day_object(vm), key = eval(vm, "globalThis.sym = Symbol('k')");
	CHECK(day_set(vm, o, "a", day_number(1)) && day_set_key(vm, o, day_number(3), day_number(4)) && day_set_key(vm, o, key, day_number(5)));
	put_global(vm, "o", o);
	CHECK(eval_number(vm, "o.a * 100 + o[3] * 10 + o[sym]") == 145);
	CHECK(day_equal(vm, day_get(vm, o, "3"), day_number(4)) && day_equal(vm, day_get_key(vm, o, key), day_number(5)));
	CHECK(day_typeof(vm, day_get(vm, o, "none")) == DAY_UNDEFINED);
	CHECK(day_define(vm, o, day_string(vm, "fixed", 5), day_number(7), DAY_ENUMERABLE));
	CHECK(!day_set(vm, o, "fixed", day_number(8)) && is_text(vm, day_get(vm, day_take_exception(vm), "name"), "TypeError"));
	CHECK(!day_define(vm, o, day_string(vm, "fixed", 5), day_number(9), 0) && day_typeof(vm, day_take_exception(vm)) == DAY_OBJECT);
	CHECK(day_define_accessor(vm, o, day_string(vm, "twice", 5), eval(vm, "(function () { return this.a * 2 })"), eval(vm, "(function (v) { this.a = v })"), DAY_CONFIGURABLE));
	CHECK(eval_number(vm, "o.a = 21; o.twice") == 42 && eval_number(vm, "o.twice = 4; o.a") == 4);
	CHECK(!day_define_accessor(vm, o, day_string(vm, "bad", 3), day_number(1), day_undefined(), 0) && day_typeof(vm, day_take_exception(vm)) == DAY_OBJECT);
	CHECK(is_text(vm, eval(vm, "Object.keys(o).join()"), "3,a,fixed"));
	CHECK(throws(vm, day_get(vm, day_null(), "x"), "TypeError: Cannot read properties of null (reading 'x')"));
	CHECK(!day_set(vm, day_undefined(), "x", o) && day_typeof(vm, day_take_exception(vm)) == DAY_OBJECT);
	CHECK(throws(vm, day_get_key(vm, o, eval(vm, "({ toString() { throw 'key' } })")), "key"));
	day_value list[3] = {day_number(1), day_string(vm, "two", 3), o};
	day_value array = day_array(vm, list, 3);
	CHECK(day_is_array(vm, array) && !day_is_array(vm, o) && day_equal(vm, day_get(vm, array, "length"), day_number(3)));
	CHECK(day_equal(vm, day_get_key(vm, array, day_number(2)), o));
}

static void running(day_vm *vm) {
	day_value sum = eval(vm, "(function (...a) { return a.reduce((x, y) => x + y, this.start) })");
	day_value self = eval(vm, "({ start: 1000 })"), many[100];
	for (int i = 0; i < 100; i++) many[i] = day_number(i);
	CHECK(day_equal(vm, day_call(vm, sum, self, many, 100), day_number(5950)));
	CHECK(day_equal(vm, day_call(vm, sum, self, NULL, 0), day_number(1000)));
	day_value date = day_construct(vm, day_get(vm, day_global(vm), "Date"), &many[7], 1);
	CHECK(day_equal(vm, day_call(vm, day_get(vm, date, "getTime"), date, NULL, 0), day_number(7)));
	CHECK(day_typeof(vm, day_construct(vm, day_number(1), NULL, 0)) == DAY_EXCEPTION && day_typeof(vm, day_take_exception(vm)) == DAY_OBJECT);
	CHECK(day_typeof(vm, day_call(vm, day_undefined(), day_undefined(), NULL, 0)) == DAY_EXCEPTION && day_typeof(vm, day_take_exception(vm)) == DAY_OBJECT);
	CHECK(day_typeof(vm, day_call(vm, day_get(vm, day_null(), "f"), day_undefined(), NULL, 0)) == DAY_EXCEPTION);
	CHECK(is_text(vm, day_take_exception(vm), "TypeError: Cannot read properties of null (reading 'f')"));
	const char *source = "globalThis.runs = (globalThis.runs || 0) + 1";
	day_value script = day_compile(vm, "counter.js", source, strlen(source));
	for (int i = 1; i <= 50; i++) CHECK(day_equal(vm, day_call(vm, script, day_undefined(), NULL, 0), day_number(i)));
	CHECK(day_typeof(vm, day_eval(vm, NULL, "", 0)) == DAY_UNDEFINED);
	CHECK(day_typeof(vm, eval(vm, "let 1")) == DAY_EXCEPTION && is_text(vm, day_get(vm, day_take_exception(vm), "name"), "SyntaxError"));
	CHECK(day_typeof(vm, eval(vm, "\nfunction deep() { throw new RangeError('no') }\ndeep()")) == DAY_EXCEPTION);
	day_value error = day_take_exception(vm);
	CHECK(is_text(vm, day_get(vm, error, "stack"), "RangeError: no\n    at deep (test.js:2:25)\n    at test.js:3:1"));
	CHECK(strstr(day_inspect(vm, error, NULL), "RangeError: no\n    at deep (test.js:2:25)"));
	CHECK(strcmp(day_inspect(vm, eval(vm, "({ a: [1, 'x'] })"), NULL), "{ a: [ 1, 'x' ] }") == 0);
	CHECK(throws(vm, day_throw_error(vm, DAY_RANGE_ERROR, "100% \xc3\xa9"), "RangeError: 100% \xc3\xa9"));
	CHECK(throws(vm, eval(vm, "(function f() { f() })()"), "RangeError: Maximum call stack size exceeded"));
}

static day_value add(day_vm *vm, const day_arguments *a) {
	double total = 0, n;
	for (size_t i = 0; i < a->count; i++) {
		if (!day_to_number(vm, a->values[i], &n)) return day_throw(vm, day_take_exception(vm));
		total += n;
	}
	return day_number(total + *(int *)a->data);
}
static day_value call_back(day_vm *vm, const day_arguments *a) {
	for (int i = 0; i < 1000; i++) day_object(vm);
	return day_call(vm, a->values[0], a->self, a->values + 1, a->count - 1);
}
static day_value forgetful(day_vm *vm, const day_arguments *a) { return day_call(vm, a->values[0], a->self, NULL, 0); }
static day_value silent(day_vm *vm, const day_arguments *a) { return day_get(vm, day_throw(vm, day_undefined()), a->count ? "x" : "y"); }
static day_value recurse(day_vm *vm, const day_arguments *a) { return day_call(vm, day_get(vm, day_global(vm), "recurse"), a->self, a->values, a->count); }

static void functions(day_vm *vm) {
	static int bias = 100, one = 1;
	released = 0;
	put_global(vm, "add", day_function(vm, "add", 2, add, &bias, count_release));
	put_global(vm, "callBack", day_function(vm, "callBack", 1, call_back, NULL, NULL));
	put_global(vm, "forgetful", day_function(vm, "forgetful", 1, forgetful, NULL, NULL));
	put_global(vm, "silent", day_function(vm, "silent", 0, silent, NULL, NULL));
	put_global(vm, "recurse", day_function(vm, "recurse", 0, recurse, NULL, NULL));
	CHECK(eval_number(vm, "add(1, 2, 3) + add.length + (add.name === 'add')") == 109);
	CHECK(eval_number(vm, "add(...Array(5000).fill(1))") == 5100);
	CHECK(eval_number(vm, "callBack.call({ k: 3 }, function (x) { return this.k * x }, 14)") == 42);
	CHECK(eval_number(vm, "[3, 1, 2].map(x => callBack(y => y + 1, x)).reduce((a, b) => a + b)") == 9);
	CHECK(eval_number(vm, "try { callBack(() => { throw 5 }) } catch (e) { e }") == 5);
	CHECK(eval_number(vm, "try { add(1n) } catch (e) { e instanceof TypeError ? 1 : 0 }") == 1);
	CHECK(eval_number(vm, "try { forgetful(() => { throw 6 }) } catch (e) { e }") == 6);
	CHECK(eval_number(vm, "try { silent(1) } catch (e) { e === undefined ? 2 : 0 }") == 2);
	CHECK(eval_number(vm, "try { new add } catch (e) { e instanceof TypeError ? 3 : 0 }") == 3);
	CHECK(eval_number(vm, "try { recurse() } catch (e) { e instanceof RangeError ? 4 : 0 }") == 4);
	day_function(vm, NULL, 0, add, &one, count_release);
}

typedef struct { double x, y; } point;
static int points;
static void point_free(void *data) { points--; free(data); }
static const day_class point_class = {point_free}, other_class = {NULL};

static day_value point_new(day_vm *vm, const day_arguments *a) {
	if (day_typeof(vm, a->target) == DAY_UNDEFINED) return day_throw_error(vm, DAY_TYPE_ERROR, "Point needs new");
	point *p = malloc(sizeof *p);
	p->x = p->y = 0;
	if (a->count > 0) CHECK(day_to_number(vm, a->values[0], &p->x));
	if (a->count > 1) CHECK(day_to_number(vm, a->values[1], &p->y));
	day_value o = day_host_object(vm, &point_class, p, day_get(vm, a->target, "prototype"));
	if (day_typeof(vm, o) == DAY_EXCEPTION) free(p); else points++;
	return o;
}
static day_value point_length(day_vm *vm, const day_arguments *a) {
	point *p = day_host_data(vm, a->self, &point_class);
	if (!p) return day_throw_error(vm, DAY_TYPE_ERROR, "not a Point");
	return day_number(sqrt(p->x * p->x + p->y * p->y));
}

static void host_objects(day_vm *vm) {
	day_value proto = day_object(vm);
	CHECK(day_define_accessor(vm, proto, day_string(vm, "length", 6), day_function(vm, "length", 0, point_length, NULL, NULL), day_undefined(), DAY_CONFIGURABLE));
	put_global(vm, "Point", day_constructor(vm, "Point", 2, point_new, NULL, NULL, proto));
	CHECK(eval_number(vm, "new Point(3, 4).length") == 5);
	CHECK(eval_number(vm, "class P3 extends Point { constructor() { super(6, 8); this.z = 1 } get twice() { return this.length * 2 } } new P3().twice") == 20);
	CHECK(eval_number(vm, "const p = new Point(1); p instanceof Point && p.constructor === Point && !(p instanceof P3) ? 1 : 0") == 1);
	CHECK(throws(vm, eval(vm, "Point(1)"), "TypeError: Point needs new"));
	CHECK(throws(vm, eval(vm, "Point.prototype.length"), "TypeError: not a Point"));
	day_value p = eval(vm, "p");
	CHECK(day_host_data(vm, p, &point_class) && !day_host_data(vm, p, &other_class) && !day_host_data(vm, day_object(vm), &point_class) && !day_host_data(vm, day_number(1), &point_class));
	CHECK(eval_number(vm, "p.tag = { deep: 11 }; for (let i = 0; i < 2000; i++) new Point(i); p.tag.deep") == 11);
	day_collect(vm);
	CHECK(points < 1000);
	day_value null_proto = day_host_object(vm, &other_class, NULL, day_null());
	put_global(vm, "bare", null_proto);
	CHECK(eval_number(vm, "Object.getPrototypeOf(bare) === null ? 1 : 0") == 1);
}

static void scopes(day_vm *vm) {
	day_scope outer = day_open_scope(vm);
	day_value kept = day_undefined();
	for (int i = 0; i < 1000; i++) {
		day_scope inner = day_open_scope(vm);
		day_value o = day_object(vm);
		CHECK(day_set(vm, o, "i", day_number(i)));
		kept = day_close_scope(vm, inner, o);
	}
	day_collect(vm);
	CHECK(day_equal(vm, day_get(vm, kept, "i"), day_number(999)));
	day_ref refs[200];
	for (int i = 0; i < 200; i++) {
		day_value o = day_object(vm);
		CHECK(day_set(vm, o, "i", day_number(i)));
		refs[i] = day_hold(vm, o);
	}
	for (int i = 0; i < 200; i += 2) day_drop(vm, refs[i]);
	for (int i = 0; i < 200; i += 4) refs[i] = day_hold(vm, day_number(i));
	day_close_scope(vm, outer, day_undefined());
	day_collect(vm);
	double n;
	for (int i = 0; i < 200; i++) {
		if (i % 4 == 2) continue;
		if (i % 4 == 0) CHECK(day_equal(vm, day_held(vm, refs[i]), day_number(i)));
		else CHECK(day_to_number(vm, day_get(vm, day_held(vm, refs[i]), "i"), &n) && n == i);
		day_drop(vm, refs[i]);
	}
	day_drop(vm, (day_ref){0});
	CHECK(day_typeof(vm, day_held(vm, (day_ref){0})) == DAY_UNDEFINED);
	outer = day_open_scope(vm);
	day_open_scope(vm);
	day_close_scope(vm, outer, day_undefined());
}

static void promises(day_vm *vm) {
	day_value resolve, reject, reason;
	day_value p = day_promise(vm, &resolve, &reject);
	put_global(vm, "given", p);
	CHECK(day_promise_status(vm, p) == DAY_PENDING && day_promise_status(vm, day_number(1)) == DAY_NOT_A_PROMISE);
	day_value q = eval(vm, "(async () => { const v = await given; return v + 1 })()");
	day_value forty = day_number(41);
	day_call(vm, resolve, day_undefined(), &forty, 1);
	day_call(vm, reject, day_undefined(), &forty, 1);
	CHECK(day_has_jobs(vm) && day_promise_status(vm, q) == DAY_PENDING);
	CHECK(day_run_jobs(vm) && !day_has_jobs(vm));
	CHECK(day_promise_status(vm, q) == DAY_FULFILLED && day_equal(vm, day_promise_result(vm, q), day_number(42)));
	CHECK(!day_next_rejection(vm, &reason));
	eval(vm, "Promise.reject('lost'); Promise.reject('found').catch(() => 0)");
	CHECK(day_run_jobs(vm) && day_next_rejection(vm, &reason) && is_text(vm, reason, "lost") && !day_next_rejection(vm, &reason));
	eval(vm, "globalThis.order = []; queueMicrotask(() => { throw 'job' }); queueMicrotask(() => order.push(1))");
	CHECK(!day_run_jobs(vm) && is_text(vm, day_take_exception(vm), "job"));
	CHECK(day_run_jobs(vm) && eval_number(vm, "order.length") == 1);
	eval(vm, "globalThis.woken = 0; const shared = new Int32Array(new SharedArrayBuffer(8)); Atomics.waitAsync(shared, 0, 0).value.then(v => { woken = v }); Atomics.notify(shared, 0)");
	CHECK(day_has_jobs(vm) && day_run_jobs(vm) && is_text(vm, eval(vm, "woken"), "ok"));
}

static day_value resolve_module(day_vm *vm, void *data, const char *specifier, const char *referrer) {
	(void)data;
	if (strcmp(specifier, "missing") == 0) return day_undefined();
	if (strcmp(specifier, "denied") == 0) return day_throw_error(vm, DAY_ERROR, referrer);
	return day_string(vm, specifier, strlen(specifier));
}
static day_value load_module(day_vm *vm, void *data, const char *name, const char *type) {
	++*(int *)data;
	const char *text = strcmp(type, "json") == 0 ? "{\"n\": 5}"
		: strcmp(name, "a") == 0 ? "import { b } from 'b'; import data from 'c' with { type: 'json' }; export const a = b + data.n; export let hits = 0; export const hit = () => ++hits"
		: strcmp(name, "b") == 0 ? "export const b = 10; export const where = import.meta.url"
		: strcmp(name, "bad") == 0 ? "export const = 1"
		: strcmp(name, "throws") == 0 ? "throw new Error('body')"
		: strcmp(name, "late") == 0 ? "await null; export const late = 1" : NULL;
	return text ? day_string(vm, text, strlen(text)) : day_undefined();
}

static void modules(day_vm *vm) {
	int loads = 0;
	const char *main = "import { a } from 'a'; import * as b from 'b'; export const total = a + b.b; export const where = b.where; globalThis.dynamic = import('late')";
	CHECK(day_typeof(vm, day_import(vm, "a")) == DAY_EXCEPTION && day_typeof(vm, day_take_exception(vm)) == DAY_OBJECT);
	day_set_modules(vm, resolve_module, load_module, &loads);
	day_value p = day_eval_module(vm, "main", main, strlen(main));
	CHECK(day_run_jobs(vm) && day_promise_status(vm, p) == DAY_FULFILLED);
	day_value ns = day_promise_result(vm, p);
	CHECK(day_equal(vm, day_get(vm, ns, "total"), day_number(25)) && is_text(vm, day_get(vm, ns, "where"), "b") && loads == 4);
	CHECK(day_equal(vm, day_get(vm, day_promise_result(vm, eval(vm, "dynamic")), "late"), day_number(1)));
	p = day_import(vm, "a");
	CHECK(day_run_jobs(vm) && day_promise_status(vm, p) == DAY_FULFILLED && loads == 4);
	ns = day_promise_result(vm, p);
	day_call(vm, day_get(vm, ns, "hit"), day_undefined(), NULL, 0);
	CHECK(day_equal(vm, day_get(vm, ns, "hits"), day_number(1)));
	p = day_import(vm, "main");
	CHECK(day_run_jobs(vm) && day_promise_status(vm, p) == DAY_FULFILLED && loads == 4);
	CHECK(throws(vm, day_import(vm, "missing"), "TypeError: Cannot resolve module 'missing' imported from ''"));
	CHECK(throws(vm, day_eval_module(vm, "m2", "import 'denied'", 15), "Error: m2"));
	CHECK(day_typeof(vm, day_import(vm, "bad")) == DAY_EXCEPTION && is_text(vm, day_get(vm, day_take_exception(vm), "name"), "SyntaxError"));
	CHECK(day_typeof(vm, day_import(vm, "unknown")) == DAY_EXCEPTION && day_typeof(vm, day_take_exception(vm)) == DAY_OBJECT);
	p = day_import(vm, "throws");
	CHECK(day_run_jobs(vm) && day_promise_status(vm, p) == DAY_REJECTED && is_text(vm, day_promise_result(vm, p), "Error: body"));
	CHECK(eval_number(vm, "globalThis.r = 0; import('missing').catch(() => { r = 1 }); 0") == 0 && day_run_jobs(vm) && eval_number(vm, "r") == 1);
	day_set_modules(vm, NULL, NULL, NULL);
}

static void image_release(void *vm) {
	released++;
	day_adjust_memory(vm, -(1 << 20));
}
static const day_class image_class = {image_release};
static int dropped;
static void count_drop(void *data) { (void)data; dropped++; }
static const day_class counted_class = {count_drop};
static double large[1 << 17];

static void buffers(day_vm *vm) {
	static double memory[4] = {1.5, 2.5, 0, 0};
	size_t length;
	released = 0;
	day_scope scope = day_open_scope(vm);
	day_value buffer = day_array_buffer(vm, memory, sizeof memory, count_release, NULL);
	put_global(vm, "buffer", buffer);
	CHECK(eval_number(vm, "var view = new Float64Array(buffer); view[2] = view[0] + view[1]; view.length") == 4 && memory[2] == 4);
	CHECK(day_bytes(vm, buffer, &length) == (void *)memory && length == 32);
	CHECK(day_bytes(vm, eval(vm, "view.subarray(1, 3)"), &length) == (void *)(memory + 1) && length == 16);
	CHECK(day_bytes(vm, eval(vm, "new DataView(buffer, 4, 6)"), &length) == (void *)((char *)memory + 4) && length == 6);
	CHECK(!day_bytes(vm, day_object(vm), &length) && length == 0);
	CHECK(eval_number(vm, "var moved = buffer.transfer(); buffer.detached && moved.byteLength === 32 && new Float64Array(moved)[1]") == 2.5);
	day_collect(vm);
	CHECK(released == 0);
	CHECK(day_detach(vm, eval(vm, "moved")) && eval_number(vm, "moved.byteLength + view.length") == 0);
	CHECK(!day_detach(vm, buffer) && is_text(vm, day_get(vm, day_take_exception(vm), "name"), "TypeError"));
	CHECK(!day_detach(vm, day_object(vm)) && day_typeof(vm, day_take_exception(vm)) == DAY_OBJECT);
	day_close_scope(vm, scope, day_undefined());
	for (int i = 0; i < 3 && released == 0; i++) day_collect(vm);
	CHECK(released == 1);
	released = 0;
	size_t before = day_heap_size(vm);
	for (int i = 0; i < 400; i++) {
		scope = day_open_scope(vm);
		day_array_buffer(vm, large, sizeof large, count_release, NULL);
		day_close_scope(vm, scope, day_undefined());
	}
	CHECK(released > 100 && released < 401);
	for (int i = 0; i < 3 && released < 400; i++) day_collect(vm);
	CHECK(released >= 398 && day_heap_size(vm) < before + (4 << 20));
	released = 0;
	for (int i = 0; i < 400; i++) {
		scope = day_open_scope(vm);
		day_host_object(vm, &image_class, vm, day_null());
		day_adjust_memory(vm, 1 << 20);
		day_close_scope(vm, scope, day_undefined());
	}
	CHECK(released > 100);
	for (int i = 0; i < 3 && released < 400; i++) day_collect(vm);
	CHECK(released >= 398 && day_heap_size(vm) < before + (4 << 20));
	day_ref recent[8];
	int most = 0;
	for (int i = 0; i < 8 + 192 / LOAD; i++) {
		static day_value objects[1000];
		scope = day_open_scope(vm);
		for (int j = 0; j < 1000 / LOAD; j++) objects[j] = day_host_object(vm, &counted_class, NULL, day_null());
		if (i >= 8) day_drop(vm, recent[i % 8]);
		recent[i % 8] = day_hold(vm, day_array(vm, objects, 1000 / LOAD));
		day_close_scope(vm, scope, day_undefined());
		if ((i + 1) * (1000 / LOAD) - dropped > most) most = (i + 1) * (1000 / LOAD) - dropped;
	}
	CHECK(most < 50000);
	for (int i = 0; i < 8; i++) day_drop(vm, recent[i]);
	released = 1;
	day_value own = day_array_buffer(vm, NULL, 1000, NULL, NULL);
	unsigned char *bytes = day_bytes(vm, own, &length);
	CHECK(bytes && length == 1000 && bytes[999] == 0);
	CHECK(day_typeof(vm, day_array_buffer(vm, (char *)memory + 1, 8, count_release, NULL)) == DAY_EXCEPTION && released == 1);
	day_take_exception(vm);
}

static size_t heard;
static bool heard_error;
static void hear(void *data, bool error, const char *text, size_t length) { heard += length; heard_error = error; if (data) CHECK(memcmp(text, data, length) == 0); }

static void limits(day_vm *vm) {
	heard = 0;
	eval(vm, "console.log('nobody listens')");
	day_set_console(vm, hear, "a 1 [ 2 ]\n");
	eval(vm, "console.error('a', 1, [2])");
	CHECK(heard == 10 && heard_error);
	day_set_console(vm, NULL, NULL);
	eval(vm, "console.log('quiet again')");
	CHECK(heard == 10);
	day_set_heap_limit(vm, 16 << 20);
	CHECK(throws(vm, eval(vm, "{ let keep = []; for (;;) keep.push(new Array(1000).fill(1.5)) }"), "RangeError: Heap limit exceeded"));
	CHECK(throws(vm, eval(vm, "'x'.repeat(1 << 24)"), "RangeError: Invalid string length"));
	day_collect(vm);
	CHECK(day_heap_size(vm) < 16 << 20 && eval_number(vm, "1 + 1") == 2);
	char *big = malloc(64 << 20);
	memset(big, 'a', 64 << 20);
	CHECK(day_typeof(vm, day_string(vm, big, 64 << 20)) == DAY_EXCEPTION && day_typeof(vm, day_take_exception(vm)) == DAY_OBJECT);
	CHECK(day_typeof(vm, day_eval(vm, "big", big, 64 << 20)) == DAY_EXCEPTION && day_typeof(vm, day_take_exception(vm)) == DAY_OBJECT);
	free(big);
	CHECK(eval_number(vm, "6 * 7") == 42);
}

static day_value enter_again(day_vm *vm, const day_arguments *a) {
	day_vm *other = a->data, *outer = day_enter(other);
	CHECK(outer == vm && eval_number(other, "6 * 7") == 42 && eval_number(vm, "6 * 8") == 48);
	day_vm *back = day_enter(vm);
	CHECK(back == other && eval_number(vm, "6 * 9") == 54);
	day_leave(vm, back);
	CHECK(eval_number(other, "6 * 7") == 42);
	day_leave(other, outer);
	return day_boolean(true);
}

typedef struct { int calls, late; uint64_t first, longest; } idled;

static idled idle_through(day_vm *vm, const char *between) {
	idled r = {0};
	for (bool more = true; more; r.calls++) {
		uint64_t from = now_us();
		more = day_idle(vm, 50);
		uint64_t took = now_us() - from;
		if (took > r.longest) r.longest = took;
		r.late += took > 1000;
		CHECK(r.calls < 1000000);
		if (r.calls == 0) r.first = took, eval(vm, between);
	}
	return r;
}

static void budget_is_kept(day_vm *vm, int waiting) {
	bool kept = false;
	for (int i = 0; i < 5 && !kept; i++) {
		day_scope scope = day_open_scope(vm);
		day_ref fresh = day_hold(vm, eval(vm, "Array.from({ length: 400000 / LOAD }, (_, i) => ({ i, next: { i } }))"));
		if (waiting) {
			day_collect(vm);
			day_adjust_memory(vm, 128 << 20);
			CHECK(day_idle(vm, 1) || LOAD > 1);
			day_adjust_memory(vm, (int64_t)waiting << 20);
		}
		idled r = idle_through(vm, "0");
		kept = LOAD > 1 || (r.calls > 3 && r.first < 150 && r.late * 4 <= r.calls);
		if (waiting) day_adjust_memory(vm, -((int64_t)(waiting + 128) << 20));
		day_close_scope(vm, scope, day_undefined());
		day_drop(vm, fresh);
		day_collect(vm);
	}
	CHECK(kept);
}

static void idle(day_vm *vm) {
	day_set_heap_limit(vm, (size_t)1 << 30);
	while (day_idle(vm, 1000)) {}
	CHECK(!day_idle(vm, 0) && !day_idle(vm, 1000000));
	released = 0;
	size_t before = day_heap_size(vm);
	day_scope scope = day_open_scope(vm);
	put_global(vm, "LOAD", day_number(LOAD));
	day_ref kept = day_hold(vm, eval(vm, "Array.from({ length: 300000 / LOAD }, (_, i) => ({ i, text: 'text ' + i }))"));
	day_value local = eval(vm, "({ deep: { value: 7 } })");
	day_collect(vm);
	for (int i = 0; i < 4; i++) day_host_object(vm, &image_class, vm, day_null()), day_adjust_memory(vm, 1 << 20);
	eval(vm, "{ let last; for (let i = 0; i < 30000 / LOAD; i++) last = { last: i % 100 ? last : null, i } }");
	day_adjust_memory(vm, 64 << 20);
	CHECK(day_heap_size(vm) > before + (68 << 20) && (LOAD > 1 || day_idle(vm, 0)));
	idled r = idle_through(vm, "globalThis.late = { made: { between: 'calls' } }");
	CHECK((LOAD > 1 || r.calls > 3) && r.longest < (20 + SLACK) * 1000);
	CHECK(is_text(vm, eval(vm, "late.made.between"), "calls"));
	CHECK(is_text(vm, day_get(vm, day_get(vm, day_held(vm, kept), "299"), "text"), "text 299"));
	CHECK(day_equal(vm, day_get(vm, day_get(vm, local, "deep"), "value"), day_number(7)));
	day_close_scope(vm, scope, day_undefined());
	day_drop(vm, kept);
	budget_is_kept(vm, 0);
	budget_is_kept(vm, 200);
	eval(vm, "delete globalThis.late; delete globalThis.LOAD");
	day_adjust_memory(vm, 64 << 20);
	while (day_idle(vm, 1000)) {}
	day_adjust_memory(vm, -(128 << 20));
	CHECK(released >= 3 && day_heap_size(vm) < before + (2 << 20));
}

static void quiet(day_vm *vm) {
	day_scope scope = day_open_scope(vm);
	put_global(vm, "ITEMS", day_number(LOAD > 1 ? 24 : 400));
	eval(vm, "globalThis.item = (n, i) => ({ n, i, text: 'item ' + n + '.' + i, list: [i, [n]], when: i / 3 });"
		"globalThis.store = Array(1200).fill(item(0, 0));"
		"globalThis.work = function (n) {"
		" for (let i = 0; i < ITEMS; i++) { const o = item(n, i); if (i % 7 === 0) store.push(o); if (i % 11 === 0) store[(n * 97 + i) % store.length] = o; }"
		" let total = 0; for (const o of store) total += o.list[0] === o.i && o.list[1][0] === o.n && o.text === 'item ' + o.n + '.' + o.i && o.when === o.i / 3 ? 1 : 1e9;"
		" return total === store.length ? new Function('a', 'return a * ' + n)(2) : -1; }");
	for (int i = 0; i < (LOAD > 1 ? 3 : 24); i++) {
		char call[32];
		snprintf(call, sizeof call, "work(%d)", i);
		CHECK(eval_number(vm, call) == 2 * i);
		if (i % 3 == 0) day_collect(vm);
		if (i % 3 == 1) for (int k = 0; k < 4; k++) while (day_idle(vm, 1000)) {}
		CHECK(eval_number(vm, call) == 2 * i);
	}
	eval(vm, "delete globalThis.item; delete globalThis.store; delete globalThis.work; delete globalThis.ITEMS");
	day_close_scope(vm, scope, day_undefined());
}

static void visits(day_vm *vm) {
	day_vm *other = day_new(), *outer = day_enter(vm);
	CHECK(!outer);
	put_global(vm, "enterAgain", day_function(vm, "", 0, enter_again, other, NULL));
	CHECK(eval_number(vm, "enterAgain() ? 1 : 0") == 1);
	CHECK(day_set_time_limit(vm, BUDGET));
	CHECK(day_typeof(vm, eval(vm, "for (;;);")) == DAY_EXCEPTION);
	day_value error = day_take_exception(vm);
	CHECK(day_is_interrupt(vm, error) && strncmp(day_inspect(vm, error, NULL), "Error: Time limit exceeded\n    at test.js:1:", 44) == 0);
	CHECK(day_typeof(vm, eval(vm, "1")) == DAY_EXCEPTION && day_is_interrupt(vm, day_take_exception(vm)));
	day_leave(vm, outer);
	CHECK(day_set_time_limit(vm, 0));
	outer = day_enter(vm);
	CHECK(eval_number(vm, "1") == 1);
	day_leave(vm, outer);
	CHECK(eval_number(vm, "enterAgain() ? 1 : 0") == 1);
	day_free(other);
}

static void texts_return(day_vm *vm) {
	static const char *parts[] = {"a", "abcdefghijk", "\xc3\xa9", "\xe2\x82\xac", "\xf0\x9f\x98\x80", "z\xc3\xbf"};
	char text[440], back[440];
	for (int kind = 0; kind < 36; kind++) for (int most = 1; most < 40; most++) {
		size_t length = 0, told = 0;
		for (int i = 0; i < most; i++) {
			const char *part = parts[i % 3 ? kind % 6 : kind / 6];
			memcpy(text + length, part, strlen(part));
			length += strlen(part);
		}
		day_scope scope = day_open_scope(vm);
		day_value made = day_string(vm, text, length);
		const char *kept = day_to_string(vm, made, &told);
		CHECK(kept && told == length && memcmp(kept, text, length) == 0 && kept[length] == 0);
		CHECK(day_utf8(vm, made, back, length) == length && memcmp(back, text, length) == 0);
		CHECK(day_utf8(vm, made, back, length - 1) == length);
		day_close_scope(vm, scope, day_null());
	}
}

static void exchange(day_vm *vm) {
	texts_return(vm);
	char buffer[16];
	uint64_t words[3] = {5, 7, 0};
	bool negative = false;
	CHECK(day_utf8(vm, day_string(vm, "h\xc3\xa9", 3), buffer, 3) == 3 && memcmp(buffer, "h\xc3\xa9", 3) == 0);
	buffer[0] = '-';
	CHECK(day_utf8(vm, eval(vm, "'\\u20ac'.repeat(3) + 'ab'"), buffer, 10) == 11 && buffer[0] == '-');
	CHECK(day_utf8(vm, day_string(vm, "", 0), NULL, 0) == 0 && day_utf8(vm, day_number(1), buffer, 16) == SIZE_MAX);
	CHECK(is_text(vm, day_bigint_words(vm, true, words, 3), "-129127208515966861317"));
	CHECK(day_equal(vm, day_bigint_words(vm, true, words + 2, 1), day_bigint(vm, 0)) && day_equal(vm, day_bigint_words(vm, false, NULL, 0), day_bigint(vm, 0)));
	words[0] = words[1] = 0;
	CHECK(day_bigint_read(vm, eval(vm, "-(7n * 2n ** 64n + 5n)"), &negative, words, 1) == 2 && negative && words[0] == 5 && words[1] == 0);
	CHECK(day_bigint_read(vm, day_number(1), NULL, NULL, 0) == SIZE_MAX);
	CHECK(day_typeof(vm, day_bigint_words(vm, false, words, (size_t)1 << 40)) == DAY_EXCEPTION && day_typeof(vm, day_take_exception(vm)) == DAY_OBJECT);
	CHECK(is_text(vm, day_keys(vm, eval(vm, "({ b: 1, 2: 1, [Symbol()]: 1, get a() { throw 1 }, __proto__: { c: 1 } })")), "2,b,a"));
	CHECK(throws(vm, day_keys(vm, eval(vm, "new Proxy({}, { ownKeys() { throw 'trap' } })")), "trap"));
	CHECK(day_typeof(vm, day_keys(vm, day_null())) == DAY_EXCEPTION && day_typeof(vm, day_take_exception(vm)) == DAY_OBJECT);
	put_global(vm, "indirect", day_get(vm, day_global(vm), "eval"));
	day_set_eval(vm, false);
	const char *denied[] = {"eval('1')", "indirect('1')", "Function('1')", "new (async () => {}).constructor('1')", "(function* () {}).constructor('1')", "(() => { let x = 1; return eval('x') })()"};
	for (size_t i = 0; i < sizeof denied / sizeof *denied; i++) CHECK(throws(vm, eval(vm, denied[i]), "EvalError: Code generation from strings is not allowed here"));
	CHECK(eval_number(vm, "eval(5)") == 5);
	day_set_eval(vm, true);
	CHECK(eval_number(vm, "eval('2') + Function('return 3')()") == 5);
	size_t size = day_heap_size(vm);
	day_adjust_memory(vm, 1 << 20);
	CHECK(day_heap_size(vm) >= size + (1 << 20));
	day_adjust_memory(vm, -(1 << 20));
	day_collect(vm);
	CHECK(day_heap_size(vm) < size + (1 << 20));
}

static void crowds(day_vm *vm) {
	day_scope scope = day_open_scope(vm);
	int64_t held = 0;
	while (day_typeof(vm, day_global(vm)) != DAY_EXCEPTION) held++;
	CHECK(held > 1 << 20);
	CHECK(is_text(vm, day_take_exception(vm), "RangeError: Too many values are held; open and close a scope around repeated work"));
	while (day_typeof(vm, day_global(vm)) != DAY_EXCEPTION) held++;
	CHECK(day_typeof(vm, day_function(vm, "", 0, add, NULL, count_release)) == DAY_EXCEPTION);
	CHECK(day_typeof(vm, day_host_object(vm, &point_class, NULL, day_undefined())) == DAY_EXCEPTION);
	CHECK(eval_number(vm, "1 + 1") == 2);
	day_close_scope(vm, scope, day_undefined());
	scope = day_open_scope(vm);
	while (day_typeof(vm, day_global(vm)) != DAY_EXCEPTION);
	day_close_scope(vm, scope, day_take_exception(vm));
	CHECK(eval_number(vm, "6 * 7") == 42);
}

static void frozen(day_vm *vm) {
	put_global(vm, "add", day_function(vm, "add", 2, add, &(int){0}, NULL));
	eval(vm, "globalThis.mine = { deep: { a: 1 } }; delete globalThis.Map; delete globalThis.Object");
	day_value o = eval(vm, "({ a: 1, get b() { return 1 } })");
	CHECK(day_delete(vm, o, day_string(vm, "a", 1)) && day_delete(vm, o, day_string(vm, "none", 4)) && is_text(vm, day_keys(vm, o), "b"));
	CHECK(day_freeze(vm));
	CHECK(!day_delete(vm, day_get(vm, day_global(vm), "mine"), day_string(vm, "deep", 4)) && is_text(vm, day_take_exception(vm), "TypeError: Cannot delete property \"deep\" of #<Object>"));
	const char *kept[] = {"mine.deep.a = 2", "add.x = 1", "Array.prototype.push = 1", "Array = 1", "delete globalThis.Array", "Math.PI2 = 3",
		"[][Symbol.iterator]().__proto__.next = 1", "(function* () {}).__proto__.prototype.next = 1", "(async () => {}).constructor.x = 1",
		"(class { static { this.x = 1 } }).__proto__.y = 1", "({}).constructor.keys = 1", "Object.getOwnPropertyDescriptor"};
	for (size_t i = 0; i < sizeof kept / sizeof *kept; i++) {
		char source[200];
		snprintf(source, sizeof source, "'use strict'; { let r = 'changed'; try { %s } catch { r = 'kept' } r }", kept[i]);
		if (!is_text(vm, eval(vm, source), "kept")) { fprintf(stderr, "%s\n", kept[i]); _exit(1); }
	}
	CHECK(eval_number(vm, "var fresh = [3, 1, 2]; fresh.sort(); fresh.push(4); class K extends Array {} const k = new K(1, 2); k.z = 1; fresh.join('').length + k.length + add(1, 2)") == 9);
	CHECK(day_freeze(vm));
	day_vm *traps = day_new();
	eval(traps, "{ let first = true; const churn = () => { const l = []; for (let i = 0; i < 200; i++) l.push({ i }); return l }; globalThis.proxy = new Proxy({}, {"
		"ownKeys() { churn(); const keys = first ? ['p', 'q', 'r'] : []; first = false; return keys },"
		"getOwnPropertyDescriptor(t, k) { churn(); return { value: { fresh: [k, {}] }, configurable: true, enumerable: true, writable: true } },"
		"preventExtensions(t) { Object.preventExtensions(t); churn(); return true } }) }");
	CHECK(day_freeze(traps));
	day_free(traps);
}

__attribute__((noinline)) static void paint(int byte) {
	char area[200000];
	memset(area, byte, sizeof area);
	__asm__ volatile("" : : "r"(area) : "memory");
}

static void nothing_old(void) {
	paint(0xa5);
	day_vm *vm = day_new();
	const unsigned char *bytes = (const unsigned char *)vm;
	for (size_t at = 0; at < 0x8000; at++) CHECK(bytes[at] != 0xa5 || bytes[at + 1] != 0xa5 || bytes[at + 2] != 0xa5);
	day_free(vm);
}

int main(int count, char **arguments) {
	void (*tests[])(day_vm *) = {values, properties, running, functions, host_objects, scopes, promises, modules, buffers, visits, exchange, crowds, limits, frozen, idle, quiet};
	size_t total = sizeof tests / sizeof *tests;
	if (count == 2) {
		day_vm *vm = day_new();
		tests[atoi(arguments[1]) % total](vm);
		day_free(vm);
		CHECK(points == 0);
	} else {
		nothing_old();
		day_vm *shared = day_new();
		CHECK(shared);
		for (size_t i = 0; i < total; i++) tests[i](shared);
		day_free(shared);
		CHECK(points == 0);
	}
	day_free(NULL);
	puts("api ok");
	return 0;
}
