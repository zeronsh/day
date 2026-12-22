#define _GNU_SOURCE
#include "quickjs.h"
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <sys/wait.h>
#include <unistd.h>

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "%s:%d: %s\n", __FILE__, __LINE__, #x); _exit(1); } } while (0)

static JSRuntime *rt;
static JSContext *ctx;
static JSClassID node_id, call_id, exotic_id;
static int finalized, buffers_freed, tracked, handled;

typedef struct { JSValue value; JSContext *ctx; } Node;

static void node_finalize(JSRuntime *r, JSValueConst v) {
	Node *n = JS_GetOpaque(v, node_id);
	finalized++;
	if (!n) return;
	JS_FreeValueRT(r, n->value);
	js_free_rt(r, n);
}
static void node_mark(JSRuntime *r, JSValueConst v, JS_MarkFunc *mark) {
	Node *n = JS_GetOpaque(v, node_id);
	if (!n) return;
	CHECK(mark != NULL);
	mark(r, (JSGCObjectHeader *)n->ctx);
	JS_MarkValue(r, n->value, mark);
}
static JSValue node_new(JSContext *c, JSValueConst self, int argc, JSValueConst *argv) {
	JSValue o = JS_NewObjectClass(c, node_id);
	Node *n = js_malloc(c, sizeof *n);
	n->value = JS_DupValue(c, argv[0]);
	n->ctx = c;
	JS_SetOpaque(o, n);
	return o;
}
static JSValue node_value(JSContext *c, JSValueConst self) {
	Node *n = JS_GetOpaque2(c, self, node_id);
	return n ? JS_DupValue(c, n->value) : JS_EXCEPTION;
}
static JSValue called(JSContext *c, JSValueConst fn, JSValueConst self, int argc, JSValueConst *argv, int flags) {
	CHECK(JS_GetOpaque(fn, call_id) == &call_id);
	return JS_NewInt32(c, argc * 10 + (flags & JS_CALL_FLAG_CONSTRUCTOR ? 1 : 0));
}

static JSValue eval_as(const char *source, int flags) { return JS_Eval(ctx, source, strlen(source), "test.js", flags); }

static double number(const char *source) {
	JSValue v = eval_as(source, JS_EVAL_TYPE_GLOBAL);
	double d = NAN;
	if (JS_IsException(v)) {
		JSValue e = JS_GetException(ctx);
		const char *s = JS_ToCString(ctx, e);
		fprintf(stderr, "%s: %s\n", source, s);
		_exit(1);
	}
	JS_ToFloat64(ctx, &d, v);
	JS_FreeValue(ctx, v);
	return d;
}

static int is(JSValue v, const char *expected) {
	const char *s = JS_ToCString(ctx, v);
	int same = s && strcmp(s, expected) == 0;
	if (!same) fprintf(stderr, "got %s, expected %s\n", s ? s : "an exception", expected);
	JS_FreeCString(ctx, s);
	JS_FreeValue(ctx, v);
	return same;
}

static int throws(JSValue v, const char *expected) {
	if (!JS_IsException(v)) { fprintf(stderr, "nothing thrown, expected %s\n", expected); return 0; }
	return is(JS_GetException(ctx), expected);
}

static void global(const char *name, JSValue v) {
	JSValue g = JS_GetGlobalObject(ctx);
	CHECK(JS_SetPropertyStr(ctx, g, name, v) == 1);
	JS_FreeValue(ctx, g);
}

static void drain(void) {
	JSContext *c;
	while (JS_ExecutePendingJob(rt, &c) > 0) {}
}

static __attribute__((noinline)) void clean_stack(void) {
	volatile char bytes[1 << 14];
	memset((void *)bytes, 0, sizeof bytes);
}

static void collect(void) {
	clean_stack();
	JS_RunGC(rt);
}

static void classes(void) {
	JSClassDef node = {"Node", .finalizer = node_finalize, .gc_mark = node_mark};
	JSClassDef callable = {"Callable", .call = called};
	JS_NewClassID(rt, &node_id);
	JS_NewClassID(rt, &call_id);
	CHECK(node_id != call_id);
	CHECK(JS_NewClass(rt, node_id, &node) == 0);
	CHECK(JS_NewClass(rt, call_id, &callable) == 0);
	JSValue proto = JS_NewObject(ctx);
	JSAtom name = JS_NewAtom(ctx, "value");
	JS_DefinePropertyGetSet(ctx, proto, name, JS_NewCFunction2(ctx, (JSCFunction *)(void *)node_value, "value", 0, JS_CFUNC_getter, 0), JS_UNDEFINED, JS_PROP_CONFIGURABLE);
	JS_FreeAtom(ctx, name);
	JS_SetClassProto(ctx, node_id, proto);
	global("node", JS_NewCFunction(ctx, node_new, "node", 1));
	number("for (let i = 0; i < 1000; i++) { const o = {}; o.node = node(o); } globalThis.kept = node({ x: 42 }); 0");
	collect();
	CHECK(finalized >= 990 && finalized <= 1000);
	CHECK(number("kept.value.x") == 42);
	JSValue held = eval_as("node({ y: 7 })", 0);
	collect();
	global("back", JS_DupValue(ctx, held));
	CHECK(number("back.value.y") == 7);
	JS_FreeValue(ctx, held);
	CHECK(throws(eval_as("Object.getOwnPropertyDescriptor(Object.getPrototypeOf(kept), 'value').get.call({})", 0), "TypeError: Node object expected"));

	JSValue fn = JS_NewObjectClass(ctx, call_id);
	JS_SetOpaque(fn, &call_id);
	CHECK(JS_IsFunction(ctx, fn));
	global("callable", fn);
	CHECK(number("callable(1, 2)") == 20);
}

static int exotic_own(JSContext *c, JSPropertyDescriptor *d, JSValueConst self, JSAtom name) {
	const char *s = JS_AtomToCString(c, name);
	int found = s && s[0] == 'x';
	if (found && d) {
		d->flags = JS_PROP_ENUMERABLE;
		d->value = JS_NewInt32(c, (int)strlen(s));
		d->getter = d->setter = JS_UNDEFINED;
	}
	JS_FreeCString(c, s);
	return found;
}

static void exotics(void) {
	static JSClassExoticMethods methods = {.get_own_property = exotic_own};
	JSClassDef def = {"Exotic", .exotic = &methods};
	JS_NewClassID(rt, &exotic_id);
	JS_NewClass(rt, exotic_id, &def);
	JSValue v = JS_NewObjectClass(ctx, exotic_id);
	JS_SetOpaque(v, &exotic_id);
	CHECK(JS_GetOpaque(v, exotic_id) == &exotic_id);
	global("exotic", v);
	CHECK(number("exotic.xyz + ('xy' in exotic ? 10 : 0) + (exotic.other === undefined ? 100 : 0)") == 113);
}

static void values(void) {
	JSAtom a = JS_NewAtom(ctx, "length"), b = JS_NewAtomLen(ctx, "length", 6), i = JS_NewAtom(ctx, "17");
	CHECK(a == b);
	CHECK(is(JS_AtomToString(ctx, i), "17"));

	JS_FreeAtom(ctx, a);
	JS_FreeAtom(ctx, b);
	JS_FreeAtom(ctx, i);
	char wide[] = "a\xc3\xa9\xf0\x9f\x98\x80";
	CHECK(is(JS_NewString(ctx, wide), wide));
	JSValue many = JS_NewObject(ctx);
	for (int n = 0; n < 100000; n++) JS_DupValue(ctx, many);
	for (int n = 0; n < 100000; n++) JS_FreeValue(ctx, many);
	JS_SetPropertyStr(ctx, many, "x", JS_NewFloat64(ctx, 1.5));
	collect();
	JSValue x = JS_GetPropertyStr(ctx, many, "x");
	CHECK(JS_VALUE_GET_TAG(x) == JS_TAG_FLOAT64 && JS_VALUE_GET_FLOAT64(x) == 1.5);
	JSValue left = eval_as("'ab' + 'c'.repeat(300)", 0), right = eval_as("'abc' + 'c'.repeat(299)", 0);
	CHECK(JS_IsSameValue(NULL, left, right) && !JS_IsSameValue(NULL, left, many));
	JS_FreeValue(ctx, left);
	JS_FreeValue(ctx, right);
	JS_FreeValue(ctx, many);
	int64_t big;
	JSValue v = eval_as("2n ** 62n", 0);
	CHECK(JS_ToBigInt64(ctx, &big, v) == 0 && big == (int64_t)1 << 62);
	JS_FreeValue(ctx, v);
	CHECK(number("typeof console === 'undefined' && typeof print === 'undefined' ? 1 : 0") == 1);
	CHECK(number("btoa('day') === 'ZGF5' && atob('ZGF5') === 'day' && new DOMException('m', 'AbortError').code") == 20);
	CHECK(throws(JS_ThrowDOMException(ctx, "SyntaxError", "at %d", 3), "SyntaxError: at 3"));
}

static void errors(void) {
	CHECK(throws(eval_as("null.x", 0), "TypeError: Cannot read properties of null (reading 'x')"));
	CHECK(is(eval_as("function thrower() { throw new Error('m'); }\ntry { thrower(); } catch (e) { e.stack }", 0), "    at thrower (test.js:1:28)\n    at <anonymous> (test.js:2:7)\n"));
	CHECK(throws(JS_ThrowRangeError(ctx, "%s %d", "limit", 5), "RangeError: limit 5"));
	CHECK(!JS_HasException(ctx));
	JSValue v = eval_as("(function f() { f(); })()", 0);
	CHECK(JS_IsException(v));
	JSValue e = JS_GetException(ctx);
	CHECK(JS_IsError(e));
	JS_FreeValue(ctx, e);
	JS_ThrowInternalError(ctx, "stop");
	e = JS_GetException(ctx);
	JS_SetUncatchableError(ctx, e);
	global("fatal", JS_DupValue(ctx, e));
	CHECK(JS_IsUncatchableError(e));
	JS_FreeValue(ctx, e);
}

static void tracker(JSContext *c, JSValueConst promise, JSValueConst reason, bool is_handled, void *data) {
	CHECK(data == &tracked);
	if (is_handled) handled++; else tracked++;
}

static JSValue job(JSContext *c, int argc, JSValueConst *argv) {
	JSValue r = JS_Call(c, argv[0], JS_UNDEFINED, 0, NULL);
	return r;
}

static void promises(void) {
	JS_SetHostPromiseRejectionTracker(rt, tracker, &tracked);
	JSValue v = eval_as("globalThis.order = []; const p = Promise.reject(1); Promise.resolve().then(() => order.push(1)); p", 0);
	CHECK(tracked == 1 && JS_PromiseState(ctx, v) == JS_PROMISE_REJECTED);
	JS_FreeValue(ctx, v);
	v = eval_as("(() => order.push(2))", 0);
	CHECK(JS_EnqueueJob(ctx, job, 1, &v) == 0);
	JS_FreeValue(ctx, v);
	number("p.catch(() => order.push(3)); 0");
	CHECK(handled == 1 && JS_IsJobPending(rt));
	drain();
	CHECK(is(eval_as("order.join()", 0), "1,2,3"));
	JSValue resolvers[2], promise = JS_NewPromiseCapability(ctx, resolvers), five = JS_NewInt32(ctx, 5);
	JS_FreeValue(ctx, JS_Call(ctx, resolvers[0], JS_UNDEFINED, 1, &five));
	CHECK(JS_PromiseState(ctx, promise) == JS_PROMISE_FULFILLED && is(JS_PromiseResult(ctx, promise), "5"));
	JS_FreeValue(ctx, resolvers[0]);
	JS_FreeValue(ctx, resolvers[1]);
	JS_FreeValue(ctx, promise);
	JS_SetHostPromiseRejectionTracker(rt, NULL, NULL);
}

static int native_init(JSContext *c, JSModuleDef *m) { return JS_SetModuleExport(c, m, "answer", JS_NewInt32(c, 42)); }

static JSModuleDef *load(JSContext *c, const char *name, void *opaque) {
	if (strcmp(name, "native") == 0) {
		JSModuleDef *m = JS_NewCModule(c, name, native_init);
		JS_AddModuleExport(c, m, "answer");
		return m;
	}
	if (strcmp(name, "./dep.js") != 0) {
		JS_ThrowReferenceError(c, "no module %s", name);
		return NULL;
	}
	const char *source = "import { answer } from 'native'; export const twice = answer * 2; export const url = import.meta.url;";
	JSValue v = JS_Eval(c, source, strlen(source), name, JS_EVAL_TYPE_MODULE | JS_EVAL_FLAG_COMPILE_ONLY);
	if (JS_IsException(v)) return NULL;
	JSModuleDef *m = JS_VALUE_GET_PTR(v);
	JSValue meta = JS_GetImportMeta(c, m);
	JS_DefinePropertyValueStr(c, meta, "url", JS_NewString(c, "day:dep"), JS_PROP_C_W_E);
	JS_FreeValue(c, meta);
	JS_FreeValue(c, v);
	return m;
}
static char *normalize(JSContext *c, const char *base, const char *name, void *opaque) { return js_strdup(c, name); }

static uint8_t *compiled(const char *source, int flags, int strip, size_t *size) {
	static const int strips[] = { 0, JS_WRITE_OBJ_STRIP_SOURCE, JS_WRITE_OBJ_STRIP_SOURCE | JS_WRITE_OBJ_STRIP_DEBUG };
	JSValue v = JS_Eval(ctx, source, strlen(source), "kept.js", flags | JS_EVAL_FLAG_COMPILE_ONLY);
	CHECK(!JS_IsException(v) && JS_WriteObject(ctx, size, v, 0) == NULL);
	JS_FreeValue(ctx, JS_GetException(ctx));
	JSSABTab table;
	uint8_t *bytes = JS_WriteObject2(ctx, size, v, JS_WRITE_OBJ_BYTECODE | strips[strip], &table);
	CHECK(bytes && table.len == 0 && bytes[0] == 29);
	JS_FreeValue(ctx, v);
	return bytes;
}
static JSValue restored(uint8_t *bytes, size_t size) {
	uint8_t *copy = malloc(size);
	memcpy(copy, bytes, size);
	JSValue v = JS_ReadObject(ctx, copy, size, JS_READ_OBJ_BYTECODE);
	memset(copy, 0xff, size);
	free(copy);
	return v;
}
static void stored(int strip, int large) {
	static const int fill[] = { 0, 20 << 10, 200 << 10 };
	size_t size, n = 0;
	char *source = malloc(fill[large] + 1000);
	n += sprintf(source, "const twice = x => x * 2;\nfunction late() { return [twice(21), late.toString().length > 60, new Error('here').stack]; }\nglobalThis.kept = late;\n");
	while (n < (size_t)fill[large]) n += sprintf(source + n, "function f%zu(a) { return a + '%0900d'; }\n", n, 0);
	uint8_t *bytes = compiled(source, JS_EVAL_TYPE_MODULE, strip, &size);
	if (strip) CHECK(!memmem(bytes, size, "x * 2", 5));
	for (int i = 0; i < 2; i++) {
		JSValue v = restored(bytes, size);
		CHECK(JS_VALUE_GET_TAG(v) == JS_TAG_MODULE);
		JS_FreeValue(ctx, JS_EvalFunction(ctx, v));
		drain();
		CHECK(number("kept()[0]") == 42 && number("+kept()[1]") == !strip && number("+kept()[2].includes('kept.js:2')") == (strip < 2));
	}
	JSValue again = restored(bytes, size);
	size_t same;
	uint8_t *second = JS_WriteObject(ctx, &same, again, JS_WRITE_OBJ_BYTECODE);
	CHECK(second && same > 0);
	JS_FreeValue(ctx, again);
	js_free(ctx, second);
	CHECK(JS_IsException(JS_ReadObject(ctx, bytes, size, 0)));
	JS_FreeValue(ctx, JS_GetException(ctx));
	CHECK(JS_IsException(restored(bytes, size - 5)));
	JS_FreeValue(ctx, JS_GetException(ctx));
	bytes[size / 2] ^= 1;
	CHECK(JS_IsException(restored(bytes, size)));
	JS_FreeValue(ctx, JS_GetException(ctx));
	js_free(ctx, bytes);
	bytes = compiled("(function () { return typeof this === 'undefined'; })() ? 7 : 8", JS_EVAL_TYPE_GLOBAL | JS_EVAL_FLAG_STRICT, strip, &size);
	JSValue v = JS_EvalFunction(ctx, restored(bytes, size));
	CHECK(JS_VALUE_GET_INT(v) == 7);
	js_free(ctx, bytes);
	free(source);
}

static void modules(void) {
	JS_SetModuleLoaderFunc(rt, normalize, load, NULL);
	JSValue v = eval_as("import { twice, url } from './dep.js'; globalThis.result = url + twice;", JS_EVAL_TYPE_MODULE);
	CHECK(!JS_IsException(v));
	JS_FreeValue(ctx, v);
	drain();
	CHECK(is(eval_as("result", 0), "day:dep84"));
	v = eval_as("import('missing').catch(e => { globalThis.failure = String(e); })", 0);
	JS_FreeValue(ctx, v);
	drain();
	CHECK(is(eval_as("failure", 0), "ReferenceError: no module missing"));

	v = eval_as("import { twice } from './dep.js'; globalThis.stored = twice + 1;", JS_EVAL_TYPE_MODULE | JS_EVAL_FLAG_COMPILE_ONLY);
	size_t size;
	uint8_t *bytes = JS_WriteObject(ctx, &size, v, JS_WRITE_OBJ_BYTECODE);
	CHECK(bytes && size > 0);
	JS_FreeValue(ctx, v);
	v = JS_ReadObject(ctx, bytes, size, JS_READ_OBJ_BYTECODE);
	js_free(ctx, bytes);
	CHECK(!JS_IsException(v) && JS_ResolveModule(ctx, v) == 0);
	v = JS_EvalFunction(ctx, v);
	CHECK(!JS_IsException(v));
	JS_FreeValue(ctx, v);
	drain();
	CHECK(number("stored") == 85);
	for (int strip = 0; strip < 3; strip++) for (int large = 0; large < 3; large++) stored(strip, large);
}

static void buffer_free(JSRuntime *r, void *opaque, void *data) {
	buffers_freed++;
	free(data);
}

static void *buffer_resize(JSRuntime *r, void *opaque, void *data, size_t size) {
	CHECK(size == 0);
	buffer_free(r, opaque, data);
	return NULL;
}

static void buffers(void) {
	enum { SIZE = 1 << 20 };
	for (int i = 0; i < 400; i++) {
		void *data = calloc(1, SIZE);
		JSValue v = JS_NewArrayBuffer(ctx, data, SIZE, 0, buffer_resize, NULL, false);
		size_t size;
		CHECK(JS_GetArrayBuffer(ctx, &size, v) == data && size == SIZE);
		JS_FreeValue(ctx, v);
	}
	CHECK(buffers_freed > 100);
	collect();
	CHECK(buffers_freed >= 395);
}

static int interrupts, patient;
static int interrupt(JSContext *c, void *opaque) { return ++interrupts % 3 == 0 && !patient; }

static int busy(JSContext *c, void *opaque) {
	clock_t end = clock() + CLOCKS_PER_SEC / 50;
	for (int i = 0; i < 40000 && clock() < end; i++) JS_FreeValue(ctx, JS_NewObject(ctx));
	return ++interrupts >= 6;
}

static void busy_interruption(void) {
	JS_SetInterruptHandler(rt, busy, NULL);
	for (int i = 0; i < 4; i++) {
		interrupts = 0;
		CHECK(throws(eval_as(i & 1 ? "for (;;) {}" : "(() => { const own = { a: [1, 2, 3] }; for (;;) if (own.a.length !== 3) throw 0; })()", 0), "InternalError: interrupted"));
	}
	JS_SetInterruptHandler(rt, NULL, NULL);
	interrupts = 0;
}

static void interruption(void) {
	JS_SetInterruptHandler(rt, interrupt, NULL);
	JSValue v = eval_as("try { for (;;) {} } catch { globalThis.caught = 1; }", 0);
	CHECK(JS_IsException(v));
	JSValue e = JS_GetException(ctx);
	CHECK(JS_IsUncatchableError(e) && interrupts >= 3);
	CHECK(is(e, "InternalError: interrupted"));
	JS_SetHostPromiseRejectionTracker(rt, tracker, &tracked);
	tracked = 0;
	CHECK(throws(eval_as("(async () => { try { for (;;) {} } catch {} })()", 0), "InternalError: interrupted"));
	JS_FreeValue(ctx, eval_as("(async () => { await null; for (;;) {} })()", 0));
	JSContext *c;
	CHECK(JS_ExecutePendingJob(rt, &c) < 0 && throws(JS_EXCEPTION, "InternalError: interrupted"));
	CHECK(JS_ExecutePendingJob(rt, &c) == 0 && tracked == 0);
	patient = 1;
	for (int i = 0; i < 200; i++) number("eval('let deep = ' + '['.repeat(200) + ']'.repeat(200)); 0");
	JS_SetHostPromiseRejectionTracker(rt, NULL, NULL);
	JS_SetInterruptHandler(rt, NULL, NULL);
	CHECK(number("typeof caught === 'undefined' ? 1 : 0") == 1);
}

static void limits(void) {
	JS_SetMemoryLimit(rt, 32 << 20);
	JSValue v = eval_as("const all = []; for (;;) all.push(new Array(1000).fill(all.length));", 0);
	CHECK(throws(v, "RangeError: out of memory"));
	JS_SetMemoryLimit(rt, 0);
	collect();
	CHECK(number("1 + 1") == 2);
}

typedef struct { size_t used, most, limit; int refused; } Budget;
static bool fits(Budget *b, size_t size) {
	if (b->used + size > b->limit) { b->refused++; return false; }
	b->used += size;
	if (b->used > b->most) b->most = b->used;
	return true;
}
static size_t sized_usable(const void *p) { return p ? ((const size_t *)p)[-2] : 0; }
static void *sized_calloc(void *b, size_t count, size_t size) {
	size_t *p = fits(b, count * size) ? calloc(1, count * size + 16) : NULL;
	if (!p) return NULL;
	*p = count * size;
	return p + 2;
}
static void *sized_malloc(void *b, size_t size) { return sized_calloc(b, 1, size); }
static void sized_free(void *b, void *p) {
	if (!p) return;
	((Budget *)b)->used -= sized_usable(p);
	free((size_t *)p - 2);
}
static void *sized_realloc(void *b, void *p, size_t size) {
	void *to = sized_malloc(b, size);
	if (!to) return NULL;
	size_t old = sized_usable(p);
	if (p) memcpy(to, p, old < size ? old : size);
	sized_free(b, p);
	return to;
}

static void refusals(void) {
	JSContext *outer = ctx;
	JSMallocFunctions functions = { sized_calloc, sized_malloc, sized_free, sized_realloc, sized_usable };
	Budget budget = { .limit = 32 << 10 };
	JSRuntime *small = JS_NewRuntime2(&functions, &budget);
	CHECK(JS_NewContext(small) == NULL && JS_NewContext(small) == NULL && budget.refused >= 2);
	budget.refused = 0;
	budget.limit = 8 << 20;
	ctx = JS_NewContext(small);
	CHECK(ctx != NULL);
	CHECK(number("let last; for (let i = 0; i < 2e4; i++) last = new Array(200).fill(i); typeof atob === 'function' ? last[0] : 0") == 19999);
	CHECK(budget.refused == 0);
	CHECK(number("let all = []; 0") == 0);
	for (int i = 0; i < 4; i++) {
		CHECK(JS_IsException(eval_as("all = []; try { while (all.length < 2e4) all.push(new Array(200).fill(0)); } catch (e) { all = null; throw e; }", 0)));
		JS_FreeValue(ctx, JS_GetException(ctx));
	}
	CHECK(budget.refused >= 4 && budget.most > 4 << 20 && budget.most <= 8 << 20);
	JS_RunGC(small);
	CHECK(budget.used >= 64 << 10 && budget.used < 2 << 20);
	JS_FreeContext(ctx);
	JS_FreeRuntime(small);
	CHECK(budget.used == 0);
	small = JS_NewRuntime();
	JS_SetMaxStackSize(small, 512);
	ctx = JS_NewContext(small);
	CHECK(ctx != NULL);
	JSValue deep = eval_as("1", 0);
	JS_SetMaxStackSize(small, 0);
	CHECK(throws(deep, "RangeError: Maximum call stack size exceeded"));
	CHECK(number("atob('MQ==')") == 1);
	JS_FreeContext(ctx);
	JS_FreeRuntime(small);
	ctx = outer;
}

static JSValue nested(JSContext *c, JSValueConst self, int argc, JSValueConst *argv) {
	JSRuntime *inner = JS_NewRuntime();
	JSContext *other = JS_NewContext(inner);
	const char *source = "(2n ** 3000n).toString().length";
	JSValue v = JS_Eval(other, source, strlen(source), "inner.js", 0);
	int n = 0;
	JS_ToInt32(other, &n, v);
	JS_FreeContext(other);
	JS_FreeRuntime(inner);
	return JS_NewInt32(c, n);
}

static void stacks(void) {
	JS_SetMaxStackSize(rt, 1);
	JSValue v = eval_as("[1].map(x => [x].map(x => x))", 0);
	JS_SetMaxStackSize(rt, 0);
	CHECK(throws(v, "RangeError: Maximum call stack size exceeded"));
	CHECK(number("[1].map(x => x + 1)[0]") == 2);
}

static void nesting(void) {
	global("nested", JS_NewCFunction(ctx, nested, "nested", 0));
	CHECK(number("nested() + (3n ** 2000n).toString().length") == 904 + 955);
}

static int soon(JSContext *c, void *opaque) { return ++*(int *)opaque == 3; }

static void *thread(void *data) {
	JSRuntime *r = JS_NewRuntime();
	JSContext *c = JS_NewContext(r);
	const char *source = "let s = 0; for (const x of Array.from({ length: 1000 }, (_, i) => ({ i }))) s += x.i; s";
	JSValue v = JS_Eval(c, source, strlen(source), "thread.js", 0);
	int n = 0;
	JS_ToInt32(c, &n, v);
	CHECK(n == 499500);
	int polls = 0;
	JS_SetInterruptHandler(r, soon, &polls);
	source = "for (;;) {}";
	CHECK(JS_IsException(JS_Eval(c, source, strlen(source), "endless.js", 0)) && polls == 3);
	JS_FreeValue(c, JS_GetException(c));
	JS_FreeContext(c);
	JS_FreeRuntime(r);
	return NULL;
}

static JSClassID image_id;
static int images, most_images;
static void image_finalize(JSRuntime *r, JSValueConst v) {
	free(JS_GetOpaque(v, image_id));
	images--;
}

static JSValue image_new(JSContext *c, JSValueConst self, int argc, JSValueConst *argv) {
	JSValue v = JS_NewObjectClass(c, image_id);
	JS_SetOpaque(v, memset(malloc(1 << 20), 1, 1 << 20));
	if (++images > most_images) most_images = images;
	return v;
}

static void unreported(void) {
	JSRuntime *r = JS_NewRuntime();
	JSContext *c = JS_NewContext(r);
	JSClassDef def = {"Image", .finalizer = image_finalize};
	JS_NewClassID(r, &image_id);
	JS_NewClass(r, image_id, &def);
	JSValue g = JS_GetGlobalObject(c);
	JS_SetPropertyStr(c, g, "image", JS_NewCFunction(c, image_new, "image", 0));
	JS_FreeValue(c, g);
	const char *source = "for (let i = 0; i < 600; i++) image(); 1";
	JSValue v = JS_Eval(c, source, strlen(source), "images.js", 0);
	CHECK(JS_VALUE_GET_TAG(v) == JS_TAG_INT);
#ifdef __linux__
	CHECK(most_images < 200);
#endif
	JS_FreeContext(c);
	JS_FreeRuntime(r);
	CHECK(images == 0);
}

static double release_time(JSInterruptHandler *handler) {
	double best = 1e9;
	for (int i = 0; i < 10; i++) {
		JSRuntime *other = JS_NewRuntime();
		JS_SetInterruptHandler(other, handler, NULL);
		usleep(1000);
		struct timespec a, b;
		clock_gettime(CLOCK_MONOTONIC, &a);
		JS_FreeRuntime(other);
		clock_gettime(CLOCK_MONOTONIC, &b);
		best = fmin(best, (b.tv_sec - a.tv_sec) * 1e3 + (b.tv_nsec - a.tv_nsec) / 1e6);
	}
	return best;
}

int main(void) {
	CHECK(release_time(interrupt) < release_time(NULL) + 1.5);
	rt = JS_NewRuntime();
	ctx = JS_NewContext(rt);
	classes();
	exotics();
	values();
	errors();
	promises();
	modules();
	buffers();
	interruption();
	busy_interruption();
	limits();
	refusals();
	stacks();
	nesting();
	int before = finalized;
	JS_FreeContext(ctx);
	JS_FreeRuntime(rt);
	CHECK(finalized == 1002 && before <= 1001);
	unreported();
	pthread_t threads[4];
	for (int i = 0; i < 4; i++) pthread_create(&threads[i], NULL, thread, NULL);
	for (int i = 0; i < 4; i++) pthread_join(threads[i], NULL);
	fflush(stdout);
	pid_t child = fork();
	if (child == 0) {
		alarm(30);
		thread(NULL);
		exit(0);
	}
	int status = -1;
	waitpid(child, &status, 0);
	CHECK(status == 0);
	printf("layer ok, %d images at most\n", most_images);
	return 0;
}
