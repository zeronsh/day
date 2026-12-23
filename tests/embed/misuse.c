#include "check.h"
#ifndef _WIN32
#include <sys/wait.h>
#endif

static day_value kept;
static day_vm *other;

static void closed_scope(day_vm *vm) {
	day_scope scope = day_open_scope(vm);
	day_value v = day_object(vm);
	day_close_scope(vm, scope, day_undefined());
	day_object(vm);
	day_get(vm, v, "x");
}
static void foreign_value(day_vm *vm) { day_get(vm, day_object(other), "x"); }
static day_value keep(day_vm *vm, const day_arguments *a) { kept = a->values[0]; (void)vm; return day_undefined(); }
static void kept_argument(day_vm *vm) {
	put_global(vm, "keep", day_function(vm, "keep", 1, keep, NULL, NULL));
	eval(vm, "keep({})");
	day_typeof(vm, kept);
}
static void dropped(day_vm *vm) {
	day_ref ref = day_hold(vm, day_object(vm));
	day_drop(vm, ref);
	day_hold(vm, day_object(vm));
	day_held(vm, ref);
}
static void dropped_twice(day_vm *vm) {
	day_ref ref = day_hold(vm, day_object(vm));
	day_drop(vm, ref);
	day_drop(vm, ref);
}
static void scopes_crossed(day_vm *vm) {
	day_scope a = day_open_scope(vm);
	day_scope b = day_open_scope(vm);
	day_close_scope(vm, a, day_undefined());
	day_close_scope(vm, b, day_undefined());
}
static day_scope outer_scope;
static day_value close_outer(day_vm *vm, const day_arguments *a) { (void)a; day_close_scope(vm, outer_scope, day_undefined()); return day_undefined(); }
static void scope_of_the_caller(day_vm *vm) {
	outer_scope = day_open_scope(vm);
	day_call(vm, day_function(vm, "", 0, close_outer, NULL, NULL), day_undefined(), NULL, 0);
}
static void garbage(day_vm *vm) { day_typeof(vm, (day_value){day_undefined().bits + 0x1000}); }
static day_value free_it(day_vm *vm, const day_arguments *a) { (void)a; day_free(vm); return day_undefined(); }
static void freed_while_running(day_vm *vm) { day_call(vm, day_function(vm, "", 0, free_it, NULL, NULL), day_undefined(), NULL, 0); }
static day_vm *finalizing;
static void call_back(void *data) { (void)data; day_object(finalizing); }
static const day_class calls_back = {call_back};
static void finalizer_calls(day_vm *vm) {
	finalizing = vm;
	day_scope scope = day_open_scope(vm);
	for (int i = 0; i < 100; i++) day_host_object(vm, &calls_back, NULL, day_undefined());
	day_close_scope(vm, scope, day_undefined());
	for (int i = 0; i < 5; i++) day_collect(vm);
}
static void left_twice(day_vm *vm) { day_vm *outer = day_enter(vm); day_leave(vm, outer); day_leave(vm, outer); }
static void freed_inside(day_vm *vm) { day_enter(vm); day_free(vm); }

static void crossed_visits(day_vm *vm) {
	day_vm *outer = day_enter(vm);
	day_enter(other);
	day_leave(vm, outer);
}

static const struct { void (*run)(day_vm *); const char *says; } cases[] = {
	{closed_scope, "day: a value was used after its scope closed, or in another VM\n"},
	{foreign_value, "day: a value was used after its scope closed, or in another VM\n"},
	{kept_argument, "day: a value was used after its scope closed, or in another VM\n"},
	{dropped, "day: a reference was used after it was dropped, or in another VM\n"},
	{dropped_twice, "day: a reference was used after it was dropped, or in another VM\n"},
	{scopes_crossed, "day: a scope was closed twice or out of order\n"},
	{scope_of_the_caller, "day: a scope was closed twice or out of order\n"},
	{garbage, "day: not a value\n"},
	{freed_while_running, "day: a VM was freed while it was running\n"},
	{finalizer_calls, "day: a finalizer called into the VM\n"},
	{left_twice, "day: a VM was left more often than it was entered\n"},
	{freed_inside, "day: a VM was freed while it was running\n"},
	{crossed_visits, "day: visits to VMs have to end in the reverse order\n"},
};

static void misbehave(size_t i) {
	signal(SIGABRT, SIG_DFL);
	other = day_new();
	cases[i].run(day_new());
}

#ifdef _WIN32
static bool dies(const char *self, size_t i, char *said, size_t room) {
	char command[1024];
	snprintf(command, sizeof command, "\"\"%s\" %zu 2>&1\"", self, i);
	FILE *child = _popen(command, "r");
	CHECK(child != NULL);
	said[fread(said, 1, room - 1, child)] = 0;
	return _pclose(child) != 0;
}
#else
static bool dies(const char *self, size_t i, char *said, size_t room) {
	(void)self;
	int ends[2], status;
	size_t length = 0;
	CHECK(pipe(ends) == 0);
	pid_t child = fork();
	if (child == 0) {
		dup2(ends[1], 2);
		misbehave(i);
		_exit(0);
	}
	close(ends[1]);
	for (ssize_t n; (n = read(ends[0], said + length, room - 1 - length)) > 0; ) length += (size_t)n;
	close(ends[0]);
	said[length] = 0;
	waitpid(child, &status, 0);
	return status != 0;
}
#endif

int main(int count, char **arguments) {
	if (count == 2) { misbehave((size_t)atoi(arguments[1])); return 0; }
	for (size_t i = 0; i < sizeof cases / sizeof *cases; i++) {
		char said[512];
		bool died = dies(arguments[0], i, said, sizeof said);
		if (!died || strncmp(said, cases[i].says, strlen(cases[i].says)) != 0) {
			fprintf(stderr, "case %zu: %s, said: %s\nexpected: %s", i, died ? "died" : "went on", said, cases[i].says);
			return 1;
		}
	}
	puts("misuse ok");
	return 0;
}
