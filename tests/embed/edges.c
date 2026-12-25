#include "check.h"
#ifdef _WIN32
int main(void) { puts("edges ok"); return 0; }
#else
#include <sys/mman.h>

#ifndef MAP_ANONYMOUS
#define MAP_ANONYMOUS MAP_ANON
#endif
enum { PAGES = 4 };
static char *low, *high;
static void rooms(void) {
	size_t page = (size_t)sysconf(_SC_PAGESIZE);
	char *all = mmap(NULL, (PAGES + 2) * page, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	CHECK(all != MAP_FAILED && mprotect(all, page, PROT_NONE) == 0);
	low = all + page;
	high = low + PAGES * page;
	CHECK(mprotect(high, page, PROT_NONE) == 0);
}

static const char *const pieces[] = {
	"a", "0", "9", ".", "\"", "'", "\\", "/", "*", "\n", " ", "$", "_", "`", "{", "[", "1e", "0x", "\xc3\xa9", "\xc5\x82", "\xe2\x82\xac",
	"\xf0\x9f\x98\x80", "\xff", "\xc3", "\xe2\x82", "\xf0\x9f", "//", "/*", "var ", "\xe2\x80\xa8",
};
enum { PIECES = sizeof pieces / sizeof *pieces, LONGEST = 140 };
static unsigned seed = 1;
static unsigned dice(unsigned n) { seed = seed * 1103515245 + 12345; return (seed >> 16) % n; }

static size_t written(char *into, size_t length, unsigned kind) {
	size_t at = 0;
	while (at < length) {
		const char *piece = kind < PIECES ? pieces[at == 0 || kind % 2 || at + 4 >= length ? kind : 0] : pieces[dice(PIECES)];
		size_t n = strlen(piece);
		if (n > length - at) { piece = "x"; n = 1; }
		memcpy(into + at, piece, n);
		at += n;
	}
	return length;
}

static void texts(day_vm *vm) {
	static char right[LONGEST + 1];
	day_value o = day_object(vm);
	for (unsigned kind = 0; kind < PIECES + 6; kind += LOAD > 10 ? 9 : 1) for (size_t n = 0; n <= LONGEST; n += LOAD > 10 ? 11 : n < 70 || LOAD == 1 ? 1 : 7) {
		day_scope scope = day_open_scope(vm);
		written(right, n, kind);
		char *at[] = {high - n, low, high - n - 1};
		day_value first = day_undefined();
		for (int i = 0; i < 3; i++) {
			memcpy(at[i], right, n);
			if (i) at[i][n] = 0;
			day_value text = day_string(vm, at[i], n);
			if (i == 0) first = text; else CHECK(day_equal(vm, first, text));
			size_t length;
			const char *back = day_to_string(vm, text, &length);
			day_value again = day_string(vm, back, length);
			CHECK(day_equal(vm, again, text));
			for (size_t room = length < 40 ? 0 : length - 40; room <= length; room++) CHECK(day_utf8(vm, text, high - room, room) == length);
			memcpy(at[i], right, n);
			if (i) at[i][n] = 0;
			day_value made = day_eval(vm, "edge", at[i], n);
			if (day_typeof(vm, made) == DAY_EXCEPTION) day_take_exception(vm);
			if (!i) continue;
			CHECK(day_set(vm, o, at[i], day_number((double)n)) && day_equal(vm, day_get(vm, o, at[i]), day_number((double)n)));
			CHECK(day_typeof(vm, day_function(vm, at[i], 0, NULL, NULL, NULL)) != DAY_EXCEPTION);
			made = day_eval(vm, at[i], "1", 1);
			CHECK(day_equal(vm, made, day_number(1)));
			CHECK(day_typeof(vm, day_throw_error(vm, DAY_TYPE_ERROR, at[i])) == DAY_EXCEPTION);
			day_take_exception(vm);
		}
		day_close_scope(vm, scope, day_undefined());
		if (n % 40 == 0) o = day_object(vm);
	}
}

static const char bytes_used[] =
	"(buffer, kinds) => { for (const K of kinds) { const n = buffer.byteLength / K.BYTES_PER_ELEMENT; if (n % 1) continue;"
	"  const a = new K(buffer), big = K.name.startsWith('Big'), one = big ? 1n : 1, no = big ? 77n : 77;"
	"  a.fill(one); a.indexOf(no); a.includes(no); a.lastIndexOf(no); a.join(); a.slice(1); a.reverse(); a.sort(); a.sort((x, y) => x < y ? 1 : -1);"
	"  a.set(a.subarray(1)); a.set(a.subarray(0, n - 1), n ? 1 : 0); a.copyWithin(1, 0); a.map(x => x); Array.from(a); new K(a); new Float64Array(big ? 1 : a); new Uint8Array(big ? 1 : a);"
	"  a.toSorted(); a.toReversed(); a.findLast(x => x === no); a.with(0, one === 1 && !n ? 1 : one) }"
	"  const b = new Uint8Array(buffer); for (let i = 0; i < b.length; i++) b[i] = i * 7 + 32; b.toHex(); b.toBase64(); b.setFromHex(b.toHex()); b.setFromBase64(b.toBase64());"
	"  String.fromCharCode.apply(null, b); new Uint16Array(buffer.slice(0)).join(); const v = new DataView(buffer); if (b.length > 7) { v.setFloat64(b.length - 8, 1.5); v.getBigInt64(b.length - 8) }"
	"  let s = 0; for (const x of b) s += x; for (let i = 0; i < b.length; i++) s += b[i]; return s }";
static void memories(day_vm *vm) {
	day_value use = eval(vm, bytes_used);
	day_value kinds = eval(vm, "[Int8Array, Uint8Array, Uint8ClampedArray, Int16Array, Uint16Array, Int32Array, Uint32Array, Float32Array, Float64Array, BigInt64Array, BigUint64Array, ...(globalThis.Float16Array ? [Float16Array] : [])]");
	for (size_t n = 8; n <= 8 * 48; n += LOAD > 10 ? 88 : 8) for (int side = 0; side < 2; side++) {
		day_scope scope = day_open_scope(vm);
		day_value given[] = {day_array_buffer(vm, side ? low : high - n, n, NULL, NULL), kinds};
		day_value sum = day_call(vm, use, day_undefined(), given, 2);
		if (day_typeof(vm, sum) == DAY_EXCEPTION) { fprintf(stderr, "%zu: %s\n", n, day_inspect(vm, day_take_exception(vm), NULL)); _exit(1); }
		uint64_t words[48];
		bool negative;
		day_value big = day_bigint_words(vm, false, (uint64_t *)(void *)(high - n), n / 8);
		CHECK(day_bigint_read(vm, big, &negative, words, 48) <= 48);
		day_bigint_read(vm, big, &negative, (uint64_t *)(void *)(high - n), n / 8);
		day_value *values = (day_value *)(void *)(high - n);
		for (size_t i = 0; i < n / 8; i++) values[i] = day_number((double)i);
		CHECK(day_typeof(vm, day_array(vm, values, n / 8)) != DAY_EXCEPTION);
		CHECK(day_equal(vm, day_call(vm, day_get(vm, day_global(vm), "Math"), day_undefined(), values, n / 8), day_undefined()) || day_typeof(vm, day_take_exception(vm)) != DAY_UNDEFINED);
		day_close_scope(vm, scope, day_undefined());
	}
}

static void images(day_vm *vm) {
	for (int i = 0; i < 40; i += LOAD > 10 ? 9 : 1) {
		char source[600] = "1";
		for (int k = 0; k < i; k++) snprintf(source + strlen(source), 14, " + '%d'", k);
		day_scope scope = day_open_scope(vm);
		size_t n;
		day_value saved = day_save(vm, day_compile(vm, "x", source, strlen(source)), 0);
		CHECK(day_typeof(vm, saved) != DAY_EXCEPTION);
		void *bytes = day_bytes(vm, saved, &n);
		CHECK(bytes && n < (size_t)(high - low));
		char *at = high - n;
		memcpy(at, bytes, n);
		day_value loaded = day_load(vm, at, n, 0);
		if (day_typeof(vm, loaded) == DAY_EXCEPTION) day_take_exception(vm);
		memcpy(low, at, n);
		loaded = day_load(vm, low, n, 0);
		if (day_typeof(vm, loaded) == DAY_EXCEPTION) day_take_exception(vm);
		day_close_scope(vm, scope, day_undefined());
	}
}

static void narrow(UNUSED day_vm *vm) {
#ifdef NARROW
	uint64_t one = 1;
	union { day_value (*told)(bool); day_value (*wide)(uint64_t); } boolean = {day_boolean};
	union { day_value (*told)(day_vm *, bool, const uint64_t *, size_t); day_value (*wide)(day_vm *, uint64_t, const uint64_t *, size_t); } big = {day_bigint_words};
	union { void (*told)(day_vm *, bool); void (*wide)(day_vm *, uint64_t); } allow = {day_set_eval};
	for (uint64_t b = 0; b < 2; b++) {
		uint64_t dirty = 0xabcdef0123456700 | b;
		CHECK(day_equal(vm, boolean.wide(dirty), day_boolean(b)));
		CHECK(is_text(vm, big.wide(vm, dirty, &one, 1), b ? "-1" : "1"));
		allow.wide(vm, dirty);
		day_value made = eval(vm, "eval('1')");
		if (b) CHECK(day_equal(vm, made, day_number(1)));
		else CHECK(throws(vm, made, "EvalError: Code generation from strings is not allowed here"));
	}
#endif
}

int main(void) {
	rooms();
	day_vm *vm = day_new();
	narrow(vm);
	texts(vm);
	memories(vm);
	images(vm);
	day_free(vm);
	puts("edges ok");
	return 0;
}
#endif
