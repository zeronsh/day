#include "check.h"
#ifdef _WIN32
#include <windows.h>
#else
#include <sys/mman.h>
#endif

enum { FIELD_VERSION = 4, FIELD_SUM = 12 };

static const char *const program =
	"function add(a, b) { return a + b }\n"
	"class Point { #x = 1; static made = 0; constructor(y) { this.y = y; Point.made++ } get sum() { return this.#x + this.y } }\n"
	"function* count(n) { for (let i = 0; i < n; i++) yield i }\n"
	"function pick(x) { switch (x) { case 1: return 'one'; case 2: return 'two'; case 3: return 'three'; default: return `<${x}>` } }\n"
	"function fail() {\n  return null.x\n}\n"
	"const tag = (s, ...v) => s.raw.join('|') + v;\n"
	"var made = [add(1, 2), new Point(41).sum, [...count(4)], [1, 2, 3, 4].map(pick), tag`a\\n${1}b`, 12345678901234567890n * 2n, /a(b+)/i.exec('xABBc')[1],\n"
	"  { a: 1.5, b: [null, , true], 'ключ': '\\u{1f600}' }, (() => { try { throw 1 } catch { return 'caught' } finally { made = 0 } })()];\n"
	"JSON.stringify(made, (k, v) => typeof v === 'bigint' ? `${v}` : v)";
static const char *const expected =
	"[3,42,[0,1,2,3],[\"one\",\"two\",\"three\",\"<4>\"],\"a\\\\n|b1\",\"24691357802469135780\",\"BB\",{\"a\":1.5,\"b\":[null,null,true],\"ключ\":\"\U0001f600\"},\"caught\"]";

typedef struct image { unsigned char *bytes; size_t length; } image;

static image keep(day_vm *vm, day_value function, unsigned flags) {
	image saved = {0};
	day_value buffer = day_save(vm, function, flags);
	const void *bytes = day_bytes(vm, buffer, &saved.length);
	CHECK(bytes && saved.length > 64);
	saved.bytes = malloc(saved.length);
	memcpy(saved.bytes, bytes, saved.length);
	return saved;
}

static image compile(const char *name, const char *source, bool module, unsigned flags) {
	day_vm *vm = day_new();
	day_value function = module ? day_compile_module(vm, name, source, strlen(source)) : day_compile(vm, name, source, strlen(source));
	CHECK(day_typeof(vm, function) == DAY_FUNCTION);
	image saved = keep(vm, function, flags);
	day_free(vm);
	return saved;
}

static day_value run(day_vm *vm, image saved, unsigned flags) {
	day_value function = day_load(vm, saved.bytes, saved.length, flags);
	return day_typeof(vm, function) == DAY_FUNCTION ? day_call(vm, function, day_undefined(), NULL, 0) : function;
}

static void scripts(void) {
	size_t sizes[3];
	const unsigned strips[] = {0, DAY_STRIP_SOURCE, DAY_STRIP_LINES};
	for (unsigned strip = 0; strip < 3; strip++) {
		image saved = compile("app.js", program, false, strips[strip]);
		sizes[strip] = saved.length;
		for (unsigned flags = 0; flags <= (DAY_TRUSTED | DAY_BORROWED); flags++) {
			day_vm *vm = day_new();
			CHECK(is_text(vm, run(vm, saved, flags), expected));
			CHECK(is_text(vm, eval(vm, "String(add)"), strip ? "function add() { [native code] }" : "function add(a, b) { return a + b }"));
			CHECK(is_text(vm, eval(vm, "add.name + add.length + pick.name"), "add2pick"));
			CHECK(is_text(vm, eval(vm, "try { fail() } catch (e) { `${e.message} ${/app.js:?\\d*/.exec(e.stack)[0]}` }"),
				strip == 2 ? "Cannot read properties of null (reading 'x') app.js:0" : "Cannot read properties of null (reading 'x') app.js:6"));
			CHECK(throws(vm, run(vm, saved, flags), "SyntaxError: Identifier 'Point' has already been declared"));
			day_collect(vm);
			day_free(vm);
		}
		free(saved.bytes);
	}
	CHECK(sizes[2] < sizes[1] && sizes[1] < sizes[0]);
}

static void again(void) {
	day_vm *vm = day_new();
	image first = compile("app.js", "(function (n) { return n * 2 })", false, 0);
	day_value function = day_load(vm, first.bytes, first.length, 0);
	image second = keep(vm, function, 0), third = keep(vm, function, DAY_STRIP_LINES);
	CHECK(second.length == first.length && memcmp(first.bytes, second.bytes, first.length) == 0);
	day_value stripped = day_load(vm, third.bytes, third.length, 0);
	image fourth = keep(vm, stripped, DAY_STRIP_LINES);
	CHECK(third.length < first.length && fourth.length == third.length && memcmp(third.bytes, fourth.bytes, third.length) == 0);
	day_value twice = day_call(vm, day_load(vm, fourth.bytes, fourth.length, 0), day_undefined(), NULL, 0), four = day_number(4);
	double n;
	CHECK(day_to_number(vm, day_call(vm, twice, day_undefined(), &four, 1), &n) && n == 8);
	const char *const only = "TypeError: Only a compiled script or module can be saved";
	CHECK(throws(vm, day_save(vm, eval(vm, "Math.max"), 0), only));
	CHECK(throws(vm, day_save(vm, eval(vm, "((a) => () => a)(1)"), 0), only));
	CHECK(throws(vm, day_save(vm, day_number(1), 0), only));
	day_free(vm);
	free(first.bytes), free(second.bytes), free(third.bytes), free(fourth.bytes);
}

static image parts[2];

static day_value resolve(day_vm *vm, void *data, const char *specifier, const char *referrer) {
	(void)data, (void)referrer;
	return day_string(vm, specifier, strlen(specifier));
}

static day_value load(day_vm *vm, void *data, const char *name, const char *type) {
	(void)data, (void)type;
	if (strcmp(name, "text") == 0) return day_string(vm, "export default 'plain'", 22);
	image part = parts[strcmp(name, "left") != 0];
	return day_load(vm, part.bytes, part.length, 0);
}

static void modules(void) {
	parts[0] = compile("left", "import { right } from 'right'; export let left = 1; export const bump = () => { left++; return right() }; export * as self from 'left'", true, 0);
	parts[1] = compile("right", "import * as l from 'left'; import text from 'text'; export function right() { return l.left + text }", true, DAY_STRIP_LINES);
	image main = compile("main", "import { left, bump, self } from 'left'; const said = bump(); await null; globalThis.out = [left, said, Object.keys(self), import.meta !== undefined].join()", true, 0);
	day_vm *vm = day_new();
	day_set_modules(vm, resolve, load, NULL);
	day_value promise = run(vm, main, 0);
	CHECK(day_promise_status(vm, promise) == DAY_PENDING);
	CHECK(day_run_jobs(vm));
	CHECK(day_promise_status(vm, promise) == DAY_FULFILLED);
	CHECK(is_text(vm, eval(vm, "out"), "2,2plain,bump,left,self,true"));
	day_free(vm);
	free(main.bytes), free(parts[0].bytes), free(parts[1].bytes);
}

#ifdef _WIN32
static void *pages(size_t size) { return VirtualAlloc(NULL, size, MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE); }
static bool read_only(void *page, size_t size) { DWORD old; return VirtualProtect(page, size, PAGE_READONLY, &old); }
static void unmap(void *page, size_t size) { (void)size; VirtualFree(page, 0, MEM_RELEASE); }
#else
static void *pages(size_t size) {
	void *page = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
	return page == MAP_FAILED ? NULL : page;
}
static bool read_only(void *page, size_t size) { return mprotect(page, size, PROT_READ) == 0; }
static void unmap(void *page, size_t size) { munmap(page, size); }
#endif

static void in_place(void) {
	image saved = compile("app.js", program, false, 0);
	size_t size = (saved.length + 65535) & ~(size_t)65535;
	void *page = pages(size);
	CHECK(page != NULL);
	memcpy(page, saved.bytes, saved.length);
	CHECK(read_only(page, size));
	image mapped = {page, saved.length};
	day_vm *vm = day_new();
	CHECK(is_text(vm, run(vm, mapped, DAY_BORROWED), expected));
	day_free(vm);
	unmap(page, size);
	unsigned char *odd = malloc(saved.length + 1);
	memcpy(odd + 1, saved.bytes, saved.length);
	vm = day_new();
	CHECK(is_text(vm, run(vm, (image){odd + 1, saved.length}, DAY_BORROWED), expected));
	day_free(vm);
	free(odd), free(saved.bytes);
}

static void refused(void) {
	image saved = compile("app.js", program, false, 0);
	day_vm *vm = day_new();
	const char *const damaged = "SyntaxError: Cannot load compiled code: it is cut off or damaged";
	for (size_t n = 0; n < saved.length; n += n < 200 ? 1 : 1 + n % 7) {
		unsigned char *part = malloc(n ? n : 1);
		memcpy(part, saved.bytes, n);
		day_scope scope = day_open_scope(vm);
		CHECK(throws(vm, day_load(vm, part, n, n & 1 ? DAY_BORROWED : 0), n < 4 ? "SyntaxError: Cannot load compiled code: it is something else" : n < 8 ? "SyntaxError: Cannot load compiled code: it is from another version of the engine" : damaged));
		day_close_scope(vm, scope, day_undefined());
		free(part);
	}
	for (size_t i = 8; i < saved.length; i += 1 + i % 3) {
		saved.bytes[i] ^= (unsigned char)(1 + i % 255);
		day_scope scope = day_open_scope(vm);
		CHECK(throws(vm, day_load(vm, saved.bytes, saved.length, 0), damaged));
		day_close_scope(vm, scope, day_undefined());
		saved.bytes[i] ^= (unsigned char)(1 + i % 255);
	}
	saved.bytes[FIELD_VERSION]++;
	CHECK(throws(vm, day_load(vm, saved.bytes, saved.length, DAY_TRUSTED), "SyntaxError: Cannot load compiled code: it is from another version of the engine"));
	saved.bytes[FIELD_VERSION]--;
	for (size_t i = 0; i < 52; i += 4) {
		unsigned char *w = saved.bytes + i, a = w[0], b = w[1];
		w[0] = w[3], w[1] = w[2], w[2] = b, w[3] = a;
	}
	CHECK(throws(vm, day_load(vm, saved.bytes, saved.length, DAY_TRUSTED), "SyntaxError: Cannot load compiled code: it is for machines of the other byte order"));
	CHECK(throws(vm, day_load(vm, "print(1)", 8, 0), "SyntaxError: Cannot load compiled code: it is something else"));
	day_free(vm);
	free(saved.bytes);
}

typedef struct { const char *source, *expected; } step;
static const step sequences[][6] = {
	{
		{"function read() { return LIMIT * 2 } function kind() { return typeof LIMIT } boom(); const LIMIT = 4", "threw ReferenceError"},
		{"try { read() } catch (e) { e.name }", "ReferenceError"},
		{"try { kind() } catch (e) { e.name }", "ReferenceError"},
		{"try { LIMIT++ } catch (e) { e.name }", "ReferenceError"},
		{"globalThis.LIMIT = 5; try { read() } catch (e) { e.name }", "ReferenceError"},
	},
	{
		{"function read() { return LIMIT * 2 } function other() { return LIMIT + 1 } var boom = () => { throw 1 }; const LIMIT = boom()", "threw 1"},
		{"try { read() } catch (e) { e.name }", "ReferenceError"},
		{"try { other() } catch (e) { e.name }", "ReferenceError"},
		{"try { eval('LIMIT') } catch (e) { e.name }", "ReferenceError"},
	},
	{
		{"function read() { return typeof LIMIT } function later() { return LIMIT + 1 } function last() { return LIMIT } read()", "undefined"},
		{"globalThis.LIMIT = 3; later()", "4"},
		{"const LIMIT = 8; read() + later() + last()", "number98"},
		{"LIMIT + globalThis.LIMIT + last()", "19"},
		{"delete globalThis.LIMIT; later() + last()", "17"},
	},
	{
		{"function read() { return [STEP, SIZE] } function late() { return STEP + SIZE } String(1); let STEP = 2; const SIZE = 3; read().join()", "2,3"},
		{"STEP = 7; late() + read().join()", "107,3"},
		{"SIZE = 9", "threw TypeError"},
		{"read().join() + late()", "7,310"},
	},
	{
		{"globalThis.f = function () { return NAME + NAME.length }; String(1); const NAME = 'wide'; function make(n) { const each = n; return () => each + NAME } make(1)()", "1wide"},
		{"f() + make(2)()", "wide42wide"},
		{"f() + make('x')()", "wide4xwide"},
		{"try { NAME = 1 } catch (e) { e.name + f() }", "TypeErrorwide4"},
	},
	{
		{"class A { static read() { return SOON } get() { return () => SOON } } try { A.read() } catch (e) { e.name }", "ReferenceError"},
		{"try { new A().get()() } catch (e) { e.name }", "ReferenceError"},
		{"const get = new A().get(); let SOON = 1; get() + A.read()", "2"},
		{"SOON = 5; get() + A.read()", "10"},
	},
	{
		{"function outer(x) { function small() { const twice = LIMIT * 2; const half = twice / 2; return half + twice - twice; } function tiny(y) { let sum = 0; for (const each of [y, LIMIT]) sum += each * LIMIT; return sum + small(); } return [small(), tiny(x), small() + tiny(1)].join(); } String(1); const LIMIT = 5; outer(3)", "5,45,40"},
		{"outer(4)", "5,50,40"},
	},
};

static bool told(day_vm *vm, day_value v, const char *expected) {
	if (day_typeof(vm, v) != DAY_EXCEPTION) return is_text(vm, v, expected);
	day_value error = day_take_exception(vm);
	put_global(vm, "thrown", error);
	return is_text(vm, eval(vm, "`threw ${thrown?.name || thrown}`"), expected);
}

static void one_after_another(void) {
	static char source[200000];
	for (size_t i = 0; i < sizeof sequences / sizeof *sequences; i++) {
		for (unsigned way = 0; way < 6; way++) {
			day_vm *vm = day_new();
			for (const step *s = sequences[i]; s < sequences[i] + 6 && s->source; s++) {
				snprintf(source, sizeof source, "%*s%s\n//%*s", way & 4 ? 150000 : 0, "", s->source, way & 1 ? 5000 : 1, "");
				if (way & 2) {
					image saved = compile("step.js", source, false, 0);
					CHECK(told(vm, run(vm, saved, 0), s->expected));
					free(saved.bytes);
				} else {
					CHECK(told(vm, eval(vm, source), s->expected));
				}
			}
			day_free(vm);
		}
	}
}

int main(void) {
	void (*tests[])(void) = {scripts, one_after_another, again, modules, in_place, refused};
	for (size_t i = 0; i < sizeof tests / sizeof *tests; i++) tests[i]();
	puts("saved ok");
	return 0;
}
