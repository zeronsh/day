#include "check.h"
#include <stdarg.h>

typedef struct text { char *at; size_t length, room; } text;

static void add(text *t, const char *format, ...) {
	char piece[1024];
	va_list list;
	va_start(list, format);
	int n = vsnprintf(piece, sizeof piece, format, list);
	va_end(list);
	CHECK(n >= 0 && (size_t)n < sizeof piece);
	if (t->length + (size_t)n + 1 > t->room) {
		t->room = (t->room + (size_t)n) * 2 + 64;
		t->at = realloc(t->at, t->room);
		CHECK(t->at);
	}
	memcpy(t->at + t->length, piece, (size_t)n + 1);
	t->length += (size_t)n;
}

#define WITHS "with(o)with(o)with(o)with(o)with(o)with(o)with(o)with(o)with(o)with(o)with(o)with(o)with(o)with(o)with(o)with(o)with(o)with(o)with(o)with(o)"
#define SHARE (LOAD > 1 ? 100 : 1)

typedef struct shape { const char *open, *each, *close; int count; bool numbered; } shape;

static const shape shapes[] = {
	{"", "{let a=1;()=>a}", "", 100000, false},
	{"", "async function*q(){for await(let x of y)yield*x}", "", 100000, false},
	{"var x=[", "1.5,", "1]", 1000000, false},
	{"var x=''", "+'abcdefgh'", "", 300000, false},
	{"", "function f%d(a){return a+%d}", "", 100000, true},
	{"function f(){", "a:;", "}f()", 300000, false},
	{"var a=1;function f(){return a", "&&a", "}f()", 500000, false},
	{"var a=1;function f(){", "eval(a);", "}f()", 200000, false},
	{"function f(o){" WITHS WITHS "{", "a;", "}}f({a:1})", 200000, false},
	{"class A{", "#m%d(){}", "}", 60000, true},
	{"if(0){", "/a%d/;", "}", 200000, true},
	{"var ", "a%d,", "z", 300000, true},
	{"if(0)f(", "[", "", 100000, false},
};
enum { SHAPES = sizeof shapes / sizeof *shapes };

static text source_of(shape s) {
	text t = {0};
	add(&t, "%s", s.open);
	for (int i = 0; i < s.count / SHARE; i++) {
		if (s.numbered) {
			#pragma GCC diagnostic push
			#pragma GCC diagnostic ignored "-Wformat-nonliteral"
			add(&t, s.each, i, i);
			#pragma GCC diagnostic pop
		} else {
			add(&t, "%s", s.each);
		}
	}
	add(&t, "%s", s.close);
	return t;
}

static int refusals;

static bool survives(day_vm *vm, day_value v) {
	if (day_typeof(vm, v) != DAY_EXCEPTION) return true;
	const char *said = day_to_string(vm, day_take_exception(vm), NULL);
	CHECK(said);
	if (strncmp(said, "RangeError: ", 12) != 0 && strncmp(said, "SyntaxError: ", 13) != 0) fprintf(stderr, "%s\n", said);
	CHECK(strncmp(said, "RangeError: ", 12) == 0 || strncmp(said, "SyntaxError: ", 13) == 0);
	refusals += strstr(said, "Heap limit") != NULL;
	return false;
}

static void works(day_vm *vm) {
	CHECK(eval_number(vm, "{ const l = []; for (let i = 0; i < 1000; i++) l.push({ i }); l.map(x => x.i * 2).at(-1) + 'a-b'.split('-').length + /b+/.exec('abb')[0].length }") == 2002);
	CHECK(eval_number(vm, "new Function('a', 'return eval(\"a + 1\")')(6)") == 7);
}

static void hostile_source(shape s, size_t limit) {
	text t = source_of(s);
	day_vm *other = day_new(), *vm = day_new();
	CHECK(other && vm);
	CHECK(eval_number(other, "var kept = [1, 2, 3].map(x => ({ x })); var later = function () { return kept.length }; 1") == 1);
	size_t before = day_heap_size(other);
	day_set_heap_limit(vm, limit << 20);
	for (int turn = 0; turn < (LOAD > 1 ? 1 : 2); turn++) {
		day_scope scope = day_open_scope(vm);
		survives(vm, day_compile(vm, "hostile.js", t.at, t.length));
		works(vm);
		survives(vm, day_eval(vm, "hostile.js", t.at, t.length));
		works(vm);
		day_value module = day_eval_module(vm, "hostile.mjs", t.at, t.length);
		if (survives(vm, module) && day_promise_status(vm, module) == DAY_REJECTED) CHECK(day_to_string(vm, day_promise_result(vm, module), NULL));
		works(vm);
		survives(vm, day_string(vm, t.at, t.length));
		day_close_scope(vm, scope, day_undefined());
	}
	CHECK(day_heap_size(other) == before);
	CHECK(eval_number(other, "later() + kept[2].x") == 6);
	works(other);
	day_free(vm);
	works(other);
	day_free(other);
	free(t.at);
}

static void late_compile_works_again(void) {
	text t = {0};
	add(&t, "function first(){return 1}");
	for (int i = 0; i < 3000; i++) add(&t, "function pad%d(a){return a+%d}", i, i);
	add(&t, "function late(){let s=0;");
	for (int i = 0; i < 20000; i++) add(&t, "{let a=%d;s+=(()=>a)()}", i % 7);
	add(&t, "return s}");
	day_vm *vm = day_new();
	CHECK(vm);
	day_set_heap_limit(vm, 48 << 20);
	CHECK(day_typeof(vm, day_eval(vm, "late.js", t.at, t.length)) != DAY_EXCEPTION);
	CHECK(eval_number(vm, "var keep = []; try { for (;;) keep.push(new Array(1000).fill(1.5)) } catch { keep.length -= 40 } keep.length > 1000 ? 1 : 0") == 1);
	int refused = 0;
	for (int i = 0; i < 3; i++) {
		day_scope scope = day_open_scope(vm);
		refused += !survives(vm, eval(vm, "late()"));
		day_close_scope(vm, scope, day_undefined());
	}
	CHECK(refused == 3);
	CHECK(eval_number(vm, "keep = undefined; first()") == 1);
	CHECK(eval_number(vm, "late()") == 59997);
	works(vm);
	day_free(vm);
	free(t.at);
}

int main(void) {
	static const size_t limits[] = {4, 16, 32, 64};
	for (int i = 0; i < SHAPES; i++) {
		for (int k = 0; k < 4; k++) if (LOAD == 1 || k == i % 4) hostile_source(shapes[i], limits[k]);
	}
	if (LOAD == 1) {
		CHECK(refusals > 0);
		late_compile_works_again();
	}
	return 0;
}
