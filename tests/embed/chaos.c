#include "check.h"
#ifdef FAULTS
#include "../faults/inject.h"
#else
static inline void arm(long from, long count) { (void)from; (void)count; }
static inline void disarm(void) {}
static const long blocks, pages, refused;
#endif

static uint64_t state;
static uint64_t next(uint64_t n) { state ^= state << 13; state ^= state >> 7; state ^= state << 17; return (state >> 11) % n; }

static _Alignas(8) char memory[8][64];
static int busy[8], depth, actions[33];
static void release(void *data) { *(int *)data = 0; }
static day_ref held[16];
static bool holding[16];
static void finalized(void *data) { (void)data; }
static const day_class thing = {finalized};
static day_vm *other;

static day_value chaos(day_vm *vm, const day_arguments *a) {
	if (depth > 6) return day_undefined();
	depth++;
	day_value any = a->count ? a->values[next(a->count)] : a->self, v = day_undefined();
	size_t length, slot = next(16);
	double n;
	int64_t i;
	size_t action = next(33);
	actions[action]++;
	switch (action) {
	case 0: day_collect(vm); break;
	case 1: day_set_heap_limit(vm, (8 + next(24)) << 20); break;
	case 2: if (!holding[slot]) { held[slot] = day_hold(vm, any); holding[slot] = true; } break;
	case 3: if (holding[slot]) { v = day_held(vm, held[slot]); day_drop(vm, held[slot]); holding[slot] = false; } break;
	case 4: v = eval(vm, "globalThis.pool ? pool[Math.random() * pool.length | 0] : 1"); break;
	case 5: v = eval(vm, "for (const x of pool) { try { x.length = 0 } catch {} } [1, 2]"); break;
	case 6: v = eval(vm, "for (const x of pool) if (x instanceof ArrayBuffer && Math.random() < .5) try { x.transfer(8) } catch {} 0"); break;
	case 7: day_detach(vm, any); break;
	case 8: day_bytes(vm, any, &length); break;
	case 9: slot %= 8; if (!busy[slot]) { busy[slot] = 1; v = day_array_buffer(vm, memory[slot], 64, release, &busy[slot]); if (day_typeof(vm, v) == DAY_EXCEPTION) busy[slot] = 0; } break;
	case 10: v = day_host_object(vm, &thing, NULL, day_undefined()); break;
	case 11: day_to_string(vm, any, &length); break;
	case 12: day_to_number(vm, any, &n); break;
	case 13: day_to_int64(vm, any, &i); break;
	case 14: day_run_jobs(vm); break;
	case 15: v = day_throw_error(vm, DAY_RANGE_ERROR, "chaos"); break;
	case 16: v = day_call(vm, any, a->self, a->values, a->count); break;
	case 17: v = day_construct(vm, any, a->values, a->count); break;
	case 18: day_inspect(vm, any, NULL); break;
	case 19: day_set(vm, any, next(2) ? "0" : "length", day_number((double)next(4))); break;
	case 20: v = day_get(vm, any, next(2) ? "constructor" : "1"); break;
	case 21: { day_scope s = day_open_scope(vm); for (int k = 0; k < 40; k++) v = day_object(vm); v = day_close_scope(vm, s, v); break; }
	case 22: day_set_time_limit(vm, next(2) ? 0 : 1 + next(20)); break;
	case 23: day_interrupt(vm); break;
	case 24: eval(other, "globalThis.k = (globalThis.k || 0) + [3, 1, 2].sort().length"); day_take_exception(other); break;
	case 25: v = eval(vm, "pool.push([1, 2.5, 'x'], new Map([[1, {}]]), new Uint8Array(20)); pool.length > 60 && (pool.length = 20); pool.at(-1)"); break;
	case 26: v = day_keys(vm, any); break;
	case 27: day_delete(vm, any, day_number((double)next(4))); break;
	case 28: { uint64_t words[4] = {next(9), next(9), 0, next(2)}; v = day_bigint_words(vm, next(2), words, next(5)); break; }
	case 29: { char text[8]; day_utf8(vm, any, text, sizeof text); break; }
	case 30: { day_vm *outer = day_enter(vm); v = day_get_key(vm, any, a->self); day_leave(vm, outer); break; }
	case 31: day_adjust_memory(vm, (ptrdiff_t)next(1 << 20) - (1 << 19)); break;
	case 32: if (!next(200)) day_freeze(vm); break;
	}
	depth--;
	if (day_typeof(vm, v) == DAY_EXCEPTION && next(2)) return v;
	day_take_exception(vm);
	return day_typeof(vm, v) == DAY_EXCEPTION ? day_undefined() : v;
}

static const char *setup =
	"const roots = [Object, Function, Array, String, Number, BigInt, Symbol, Map, Set, WeakMap, WeakSet, WeakRef, Promise, Proxy, Reflect, RegExp, Date, JSON, Math, ArrayBuffer, SharedArrayBuffer, DataView, Uint8Array, Int32Array, Float64Array, BigInt64Array, Error, AggregateError, Iterator, FinalizationRegistry, Object.getPrototypeOf(Uint8Array), DisposableStack];"
	"globalThis.calls = [];"
	"for (const root of roots) for (const o of [root, root.prototype]) if (o) for (const k of Reflect.ownKeys(o)) { const d = Reflect.getOwnPropertyDescriptor(o, k); for (const f of [d.value, d.get, d.set]) if (typeof f === 'function' && f !== Function.prototype) calls.push([f, root, o]) }"
	"globalThis.pool = [];"
	"globalThis.trap = () => ({ valueOf: chaos, toString: chaos, [Symbol.toPrimitive]: undefined, get length() { chaos(this); return 3 }, get 0() { return chaos(this) }, 1: chaos, get done() { return chaos() === undefined }, next: chaos, then: chaos, get constructor() { return chaos(this) }, [Symbol.iterator]() { let n = 0; return { next() { chaos(); return { done: n++ > 3, value: n } }, return: chaos } } });"
	"globalThis.fill = () => { pool.length = 0; pool.push([1, 2, 3], [1.5, , 'a'], { a: 1 }, 'text', 'a'.repeat(300) + 'b', 5, -1.5, 9n, Symbol.iterator, null, undefined, true, new Map([[1, 2], [3, 4]]), new Set([1, 'b']), new Uint8Array(16), new Float64Array(4), new ArrayBuffer(64), new ArrayBuffer(8, { maxByteLength: 64 }), new DataView(new ArrayBuffer(16)), /a+(b)?/g, /x/y, new Date(0), new Error('e'), chaos, chaos, (a, b) => chaos(a, b), function* () { yield chaos(); yield 2 }, (function* () { yield 1; chaos(); yield 2 })(), new Proxy([1, 2], new Proxy({}, { get: (t, k) => Math.random() < .5 ? undefined : chaos })), trap(), trap(), Promise.resolve(1), new WeakMap, class { constructor() { chaos(this) } }, [3, 1, 2].values(), Object.freeze([1]), new String('str'), chaos.bind(1, 2), arguments_()) };"
	"globalThis.arguments_ = function () { return arguments };"
	"globalThis.one = (a, b, c, d, e, f) => { const [fn, root, home] = calls[a % calls.length], at = i => pool[i % pool.length];"
	"  const self = b % 3 ? at(c) : pool.find(x => { try { return home.isPrototypeOf(x) } catch {} }) ?? at(c); const args = [at(d), at(e), at(f)].slice(0, 1 + b % 3);"
	"  if (fn === Atomics.wait || fn === String.prototype.repeat || fn === String.prototype.padEnd || fn === String.prototype.padStart) return;"
	"  let r = a % 7 === 0 ? Reflect.construct(fn, args) : Reflect.apply(fn, self, args); if (pool.length < 60) pool.push(r); return 0 }";

static bool alive(day_vm *vm) {
	for (int i = 0; i < 4; i++) {
		if (day_typeof(vm, eval(vm, "[1, 2, 3].length")) != DAY_EXCEPTION) return true;
		day_take_exception(vm);
		day_collect(vm);
	}
	return false;
}

int main(int count, char **arguments) {
	state = (count > 1 ? strtoull(arguments[1], NULL, 10) : 1) * 0x9e3779b97f4a7c15u + 7;
	uint64_t until = now_ms() + (count > 2 ? strtoull(arguments[2], NULL, 10) : 5000);
	int calls = 0, vms = 0, returned = 0, lost = 0;
	long failed = 0;
	day_free(day_new());
	day_vm *first = day_new();
	CHECK(day_set_time_limit(first, 30000));
	CHECK(day_typeof(first, eval(first, "/a+b/.test('aab')")) != DAY_EXCEPTION);
	day_free(first);
	const long blocks_before = blocks, pages_before = pages;
	static const long lengths[] = {1, 1, 2, 5, 30, 300, -1};
	other = day_new();
	while (now_ms() < until) {
		day_vm *vm = day_new();
		vms++;
		memset(holding, 0, sizeof holding);
		day_scope scope = day_open_scope(vm);
		put_global(vm, "chaos", day_function(vm, "chaos", 0, chaos, NULL, NULL));
		CHECK(day_typeof(vm, eval(vm, setup)) != DAY_EXCEPTION && day_typeof(vm, eval(vm, "fill()")) != DAY_EXCEPTION);
		day_ref one = day_hold(vm, day_get(vm, day_global(vm), "one")), fill = day_hold(vm, day_get(vm, day_global(vm), "fill"));
		day_close_scope(vm, scope, day_undefined());
		for (int i = 0; i < 400 && now_ms() < until; i++) {
			scope = day_open_scope(vm);
			day_value numbers[6];
			for (int k = 0; k < 6; k++) numbers[k] = day_number((double)next(1 << 20));
			CHECK(day_set_time_limit(vm, 30));
			if (getenv("VERBOSE")) fprintf(stderr, "%d %d\n", vms, i);
			depth = 0;
			arm(0, 0);
			if (next(4)) arm((long)next(next(2) ? 20 : 400), lengths[next(7)]);
			returned += day_typeof(vm, day_call(vm, day_held(vm, one), day_undefined(), numbers, 6)) != DAY_EXCEPTION;
			day_take_exception(vm);
			calls++;
			if (i % 20 == 0) day_call(vm, day_held(vm, fill), day_undefined(), NULL, 0), day_run_jobs(vm);
			disarm();
			failed += refused;
			day_take_exception(vm);
			if (!alive(other)) lost++, day_free(other), other = day_new();
			if (i % 20 == 0) {
				day_set_heap_limit(vm, 64 << 20);
				if (!alive(vm)) { lost++; break; }
				day_call(vm, day_held(vm, fill), day_undefined(), NULL, 0);
				day_take_exception(vm);
				while (!day_run_jobs(vm)) day_take_exception(vm);
			}
			day_close_scope(vm, scope, day_undefined());
		}
		day_free(vm);
		for (int k = 0; k < 8; k++) CHECK(!busy[k]);
	}
	day_free(other);
	if (calls > 5000) for (int i = 0; i < 33; i++) CHECK(actions[i] > 0);
	CHECK(blocks == blocks_before && pages == pages_before);
	CHECK(calls < 1000 || returned > calls / 10);
	printf("chaos ok, %d calls in %d VMs, %d returned, %d actions of a kind, %ld failed allocations, %d poisoned\n", calls, vms, returned, actions[0], failed, lost);
	return 0;
}
