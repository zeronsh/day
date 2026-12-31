#include "check.h"
#include <stdatomic.h>

#ifdef _WIN32
#include <windows.h>
#define OPEN(path) ((void *)LoadLibraryA(path))
#define FIND(from, name) ((void *)GetProcAddress((HMODULE)(from), name))
#define CLOSE(from) FreeLibrary((HMODULE)(from))
#else
#include <dlfcn.h>
#include <sys/wait.h>
#define OPEN(path) dlopen(path, RTLD_NOW | RTLD_LOCAL)
#define FIND(from, name) dlsym(from, name)
#define CLOSE(from) (dlclose(from) == 0)
#endif

#define EACH(X) X(day_new) X(day_free) X(day_eval) X(day_to_number) X(day_set_time_limit) X(day_collect)
#define PLACE(name) __typeof__(name) *name;
#define FOUND(name) CHECK((all->name = (__typeof__(name) *)(size_t)FIND(from, #name)));
#ifndef LIBRARY
#define LIBRARY "day.dll"
#endif
enum { ROUNDS = 16, GUESTS = 3, SIGNALS = 32 };
typedef struct library { EACH(PLACE) } library;
typedef struct visit { library *of; bool stays; } visit;
static _Atomic int ready, closed;

static const char *const SCRIPT =
	"const all = []; for (let i = 0; i < 20000; i++) all.push({ i, text: 'x' + i });\n"
	"function deep(n) { return deep(n + 1) + 1 } let caught = 0; try { deep(0) } catch { caught = 1 }\n"
	"/(a+)+b/.exec('a'.repeat(18)); all.length + caught";

static void worked(library *of, day_vm *vm) {
	double n = 0;
	CHECK(of->day_to_number(vm, of->day_eval(vm, "guest.js", SCRIPT, strlen(SCRIPT)), &n) && n == 20001);
}

static void used(library *of) {
	day_vm *vm = of->day_new();
	CHECK(vm);
	of->day_set_time_limit(vm, 60000);
	worked(of, vm);
	of->day_collect(vm);
	of->day_free(vm);
}

static void *guest(void *given) {
	visit *v = given;
	used(v->of);
	atomic_fetch_add(&ready, 1);
	while (v->stays && !atomic_load(&closed)) usleep(200);
	return NULL;
}

#ifdef _WIN32
static void remember(void) {}
static void same(void) {}
static void forked(UNUSED library *of) {}
static size_t held(void) {
	MEMORYSTATUSEX all = {.dwLength = sizeof all};
	CHECK(GlobalMemoryStatusEx(&all));
	return (size_t)((all.ullTotalVirtual - all.ullAvailVirtual) >> 20);
}
static bool is_loaded(const char *path) { return GetModuleHandleA(path) != NULL; }
#else
static struct sigaction before[SIGNALS];
static void ignored(UNUSED int signal) {}
static void remember(void) {
	signal(SIGSEGV, ignored);
	signal(SIGTRAP, ignored);
	signal(SIGUSR1, ignored);
	for (int i = 1; i < SIGNALS; i++) sigaction(i, NULL, &before[i]);
}
static void same(void) {
	stack_t stack;
	for (int i = 1; i < SIGNALS; i++) {
		struct sigaction now;
		if (sigaction(i, NULL, &now)) continue;
		CHECK(now.sa_handler == before[i].sa_handler && now.sa_flags == before[i].sa_flags);
	}
	CHECK(sigaltstack(NULL, &stack) == 0 && stack.ss_flags & SS_DISABLE);
}
static void forked(library *of) {
	day_vm *vm = of->day_new();
	CHECK(vm);
	of->day_set_time_limit(vm, 60000);
	pid_t child = fork();
	if (child == 0) {
		worked(of, vm);
		of->day_free(vm);
		used(of);
		_exit(7);
	}
	int status = 0;
	CHECK(child > 0 && waitpid(child, &status, 0) == child && WIFEXITED(status) && WEXITSTATUS(status) == 7);
	worked(of, vm);
	of->day_free(vm);
}
#ifdef __linux__
static bool is_loaded(const char *path) {
	void *there = NULL;
	for (int i = 0; i < 2; i++) if ((there = dlopen(path, RTLD_NOW | RTLD_NOLOAD))) dlclose(there);
	return there != NULL;
}
static size_t held(void) {
	size_t pages = 0;
	FILE *f = fopen("/proc/self/statm", "r");
	CHECK(f && fscanf(f, "%zu", &pages) == 1);
	fclose(f);
	return pages * (size_t)getpagesize() >> 20;
}
#else
static bool is_loaded(UNUSED const char *path) { return false; }
static size_t held(void) { return 0; }
#endif
#endif

static void *closing(void *from) {
	CHECK(CLOSE(from));
	return NULL;
}

static void round_of(const char *path, bool on_main) {
	void *from = OPEN(path);
	CHECK(from);
	library found, *all = &found;
	EACH(FOUND)
	atomic_store(&ready, 0);
	atomic_store(&closed, 0);
	pthread_t threads[GUESTS];
	visit visits[GUESTS];
	for (int i = 0; i < GUESTS; i++) {
		visits[i] = (visit){all, i == 0};
		CHECK(pthread_create(&threads[i], NULL, guest, &visits[i]) == 0);
	}
	if (on_main) used(all);
	same();
	while (atomic_load(&ready) < GUESTS) usleep(200);
	for (int i = 1; i < GUESTS; i++) pthread_join(threads[i], NULL);
	if (on_main) forked(all);
	pthread_t closer;
	if (on_main) closing(from);
	else CHECK(pthread_create(&closer, NULL, closing, from) == 0 && pthread_join(closer, NULL) == 0);
	atomic_store(&closed, 1);
	pthread_join(threads[0], NULL);
	same();
}

static size_t rounds(const char *path, bool on_main) {
	size_t settled = 0;
	for (int i = 0; i < ROUNDS / 2; i++) {
		round_of(path, on_main);
		if (!on_main) CHECK(!is_loaded(path));
		if (i == 2) settled = held();
	}
	size_t end = held();
	if (end > settled + 64) fprintf(stderr, "%zu MB became %zu MB\n", settled, end);
	CHECK(end <= settled + 64);
	return end;
}

int main(int n, char **words) {
	const char *path = n > 1 ? words[1] : LIBRARY;
	remember();
	size_t by_threads = rounds(path, false), by_main = rounds(path, true);
	printf("guest ok, %zu MB, %zu MB\n", by_threads, by_main);
	return 0;
}
