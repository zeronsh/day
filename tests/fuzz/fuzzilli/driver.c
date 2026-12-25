#define _GNU_SOURCE
#pragma clang section text = "driver"
#include "day.h"
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <ucontext.h>
#include <unistd.h>

enum { CONTROL_IN = 100, CONTROL_OUT, SCRIPT_IN, FUZZ_OUT };
enum { SCRIPT_MOST = 16 << 20, SHARED_BYTES = 0x200000, TRAP = 0xcc, PAGE = 4096 };
struct plan { uint64_t start, end, count; uint32_t at[]; };

static const struct plan *plan;
static const uint8_t *kept;
static uint8_t *shared;
static const char *program;
static size_t program_length;

static const char MODULE_TEXT[] =
	"import * as self from './self'; import { live as other } from './cycle'; export let live = 1;"
	"export function bump() { return live++; }"
	"export class Kept { static #count = 0; static next() { return ++Kept.#count; } }"
	"export * from './cycle'; export default { self, other: typeof bump };";
static const char ASYNC_TEXT[] =
	"import { live } from './self'; import * as main from './main';"
	"export let live_later = await new Promise((resolve) => Promise.resolve(live).then(resolve));"
	"for await (let x of [1, Promise.resolve(2)]) live_later += x; export default live_later;";

static void die(const char *what) {
	dprintf(2, "%s\n", what);
	_exit(3);
}

static void met(int number, siginfo_t *info, void *context) {
	(void)number, (void)info;
	greg_t *regs = ((ucontext_t *)context)->uc_mcontext.gregs;
	uint64_t at = (uint64_t)regs[REG_RIP] - 1 - plan->start, low = 0, high = plan->count;
	while (low < high) {
		uint64_t middle = (low + high) / 2;
		if (plan->at[middle] < at) low = middle + 1;
		else high = middle;
	}
	if (low == plan->count || plan->at[low] != at) {
		signal(SIGTRAP, SIG_DFL);
		return;
	}
	__atomic_fetch_or(shared + 4 + ((low + 1) >> 3), 1 << ((low + 1) & 7), __ATOMIC_RELAXED);
	__atomic_store_n((uint8_t *)plan->start + at, kept[low], __ATOMIC_SEQ_CST);
	regs[REG_RIP] -= 1;
}

static void arm(void) {
	const char *name = getenv("SHM_ID");
	if (!name) return;
	char path[4096];
	ssize_t n = readlink("/proc/self/exe", path, sizeof path - 8);
	if (n <= 0) die("no name of its own");
	strcpy(path + n, ".plan");
	int file = open(path, O_RDONLY), room = shm_open(name, O_RDWR, 0600);
	struct stat about;
	if (file < 0 || fstat(file, &about) || room < 0) die("no plan or no room for the coverage");
	plan = mmap(0, about.st_size, PROT_READ, MAP_SHARED, file, 0);
	shared = mmap(0, SHARED_BYTES, PROT_READ | PROT_WRITE, MAP_SHARED, room, 0);
	if (plan == MAP_FAILED || shared == MAP_FAILED || plan->count >= (SHARED_BYTES - 4) * 8) die("the coverage does not fit");
	kept = (const uint8_t *)(plan->at + plan->count);
	*(uint32_t *)shared = plan->count + 1;
	struct sigaction action = {.sa_sigaction = met, .sa_flags = SA_SIGINFO | SA_ONSTACK | SA_NODEFER};
	uint64_t from = plan->start & -PAGE;
	if (sigaction(SIGTRAP, &action, 0) || mprotect((void *)from, plan->end - from, PROT_READ | PROT_WRITE | PROT_EXEC)) die("the code stays read-only");
	for (uint64_t i = 0; i < plan->count; i++) ((uint8_t *)plan->start)[plan->at[i]] = TRAP;
}

static day_value collect(day_vm *vm, const day_arguments *a) {
	if (!a->count || day_to_boolean(vm, a->values[0])) day_collect(vm);
	else day_idle(vm, 100);
	return day_undefined();
}

static day_value fuzzilli(day_vm *vm, const day_arguments *a) {
	if (a->count < 2) return day_undefined();
	const char *operation = day_to_string(vm, a->values[0], NULL);
	if (!operation) return day_undefined();
	if (!strcmp(operation, "FUZZILLI_CRASH")) {
		double kind = 0;
		day_to_number(vm, a->values[1], &kind);
		if (kind == 0) __builtin_trap();
		if (kind == 1) abort();
		*(volatile char *)0xff0 = 1;
	}
	if (!strcmp(operation, "FUZZILLI_PRINT")) {
		size_t length;
		const char *text = day_to_string(vm, a->values[1], &length);
		if (text) dprintf(FUZZ_OUT, "%.*s\n", (int)length, text);
	}
	return day_undefined();
}

static day_value resolve(day_vm *vm, void *data, const char *specifier, const char *referrer) {
	(void)data, (void)referrer;
	if (*specifier != '.') return day_throw_error(vm, DAY_TYPE_ERROR, "no such module");
	return day_string(vm, specifier, strlen(specifier));
}

static day_value load(day_vm *vm, void *data, const char *name, const char *type) {
	(void)data;
	if (!strcmp(name, "./main") && program) return day_string(vm, program, program_length);
	const char *text = MODULE_TEXT;
	if ((type && !strcmp(type, "json")) || strstr(name, "json")) text = "{\"a\":[1,{\"b\":null}]}";
	else if (strstr(name, "async")) text = ASYNC_TEXT;
	else if (strstr(name, "throw")) text = "import './async'; throw new Error('module')";
	return day_string(vm, text, strlen(text));
}

static bool run(day_vm *vm, const char *text, size_t length) {
	static const char prefix[] = "\"use module\"";
	day_scope scope = day_open_scope(vm);
	bool module = length >= sizeof prefix - 1 && !memcmp(text, prefix, sizeof prefix - 1);
	program = module ? text : NULL, program_length = length;
	day_value v = module ? day_import(vm, "./main") : day_eval(vm, "fuzz.js", text, length);
	bool ok = day_typeof(vm, v) != DAY_EXCEPTION;
	if (ok) ok = day_run_jobs(vm);
	day_value reason = ok ? v : day_take_exception(vm);
	if (ok && module && day_promise_status(vm, v) == DAY_REJECTED) ok = false, reason = day_promise_result(vm, v);
	if (!ok) {
		const char *shown = day_inspect(vm, reason, NULL);
		dprintf(2, "Uncaught %s\n", shown ? shown : "?");
	}
	day_close_scope(vm, scope, day_undefined());
	day_idle(vm, 100);
	day_collect(vm);
	return ok;
}

static int run_apart(day_vm *vm, const char *text, size_t length) {
	pid_t parent = getpid(), child = fork();
	int status;
	if (child < 0) die("fork failed");
	if (!child) {
		prctl(PR_SET_PDEATHSIG, SIGKILL);
		if (getppid() != parent) _exit(0);
		_exit(!run(vm, text, length));
	}
	while (waitpid(child, &status, 0) < 0) if (errno != EINTR) die("waitpid failed");
	return status;
}

static void leave_out_common(day_vm *vm) {
	static const char common[] = "let o = { a: [1, 2.5, 'x'] }; for (let i = 0; i < 3; i++) o['b' + i] = o.a.map((x) => x + i); try { o.x.y } catch (e) { `${e}` } class A { #p = 1; m() { return this.#p } } new A().m();";
	run_apart(vm, common, sizeof common - 1);
	for (uint64_t i = 0; i < plan->count; i++) if (shared[4 + ((i + 1) >> 3)] >> ((i + 1) & 7) & 1) ((uint8_t *)plan->start)[plan->at[i]] = kept[i];
	memset(shared + 4, 0, SHARED_BYTES - 4);
}

static bool receive(int file, void *into, size_t length) {
	for (size_t at = 0; at < length;) {
		ssize_t n = read(file, (char *)into + at, length - at);
		if (n < 0 && errno == EINTR) continue;
		if (n <= 0) return false;
		at += n;
	}
	return true;
}

static void serve(day_vm *vm) {
	char word[4];
	if (write(CONTROL_OUT, "HELO", 4) != 4 || !receive(CONTROL_IN, word, 4) || memcmp(word, "HELO", 4)) die("no handshake");
	char *text = malloc(SCRIPT_MOST);
	for (;;) {
		uint64_t length;
		if (!receive(CONTROL_IN, word, 4)) return;
		if (memcmp(word, "exec", 4)) die("unknown command");
		if (!receive(CONTROL_IN, &length, 8) || length > SCRIPT_MOST) die("bad size");
		if (!receive(SCRIPT_IN, text, length)) die("short script");
		int status = run_apart(vm, text, length);
		if (WIFSIGNALED(status)) {
			signal(WTERMSIG(status), SIG_DFL);
			raise(WTERMSIG(status));
			_exit(1);
		}
		status &= 0xff00;
		if (write(CONTROL_OUT, &status, 4) != 4) return;
	}
}

static char *contents(const char *path, size_t *length) {
	FILE *file = fopen(path, "rb");
	char *text = malloc(SCRIPT_MOST);
	if (!file) die(path);
	*length = fread(text, 1, SCRIPT_MOST, file);
	fclose(file);
	return text;
}

int main(int count, char **words) {
	size_t limit = 64, length;
	const char *preload = NULL;
	bool repl = false, failed = false;
	int files = 0;
	for (int i = 1; i < count; i++) {
		if (!strcmp(words[i], "--reprl")) repl = true;
		else if (!strncmp(words[i], "--preload=", 10)) preload = words[i] + 10;
		else if (!strncmp(words[i], "--heap-limit=", 13)) limit = strtoul(words[i] + 13, NULL, 10);
		else words[files++] = words[i];
	}
	day_vm *vm = day_new();
	if (!vm) die("cannot reserve memory for a VM");
	day_set_heap_limit(vm, limit << 20);
	day_set_modules(vm, resolve, load, NULL);
	day_scope scope = day_open_scope(vm);
	day_set(vm, day_global(vm), "fuzzilli", day_function(vm, "fuzzilli", 2, fuzzilli, NULL, NULL));
	day_set(vm, day_global(vm), "gc", day_function(vm, "gc", 0, collect, NULL, NULL));
	if (preload && day_typeof(vm, day_eval(vm, "preload.js", contents(preload, &length), length)) == DAY_EXCEPTION) die("the preload file threw");
	day_close_scope(vm, scope, day_undefined());
	if (repl) {
		arm();
		if (plan) leave_out_common(vm);
		serve(vm);
		return 0;
	}
	if (!files) die("usage: day [--heap-limit=MB] [--preload=FILE] --reprl | file...");
	for (int i = 0; i < files; i++) {
		char *text = contents(words[i], &length);
		if (files == 1) return !run(vm, text, length);
		int status = run_apart(vm, text, length);
		if (status) printf("%s %d %s\n", WIFSIGNALED(status) ? "signal" : "exit", WIFSIGNALED(status) ? WTERMSIG(status) : WEXITSTATUS(status), words[i]);
		failed |= WIFSIGNALED(status);
		free(text);
	}
	return failed;
}
