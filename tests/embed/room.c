#include "check.h"
#ifdef __linux__
#include <sys/mman.h>
#include <sys/resource.h>
#include <sys/wait.h>

enum { WHOLE = 64 << 20, STEP = 64 << 10, LEAST = 2 << 20, ENOUGH = 64 << 20, REFUSED = 3, BEGAN };

static size_t held(void) {
	size_t pages = 0;
	FILE *f = fopen("/proc/self/statm", "r");
	CHECK(f && fscanf(f, "%zu", &pages) == 1);
	fclose(f);
	return pages * (size_t)getpagesize();
}

static void leave(size_t room) {
	size_t over = (held() + room) % WHOLE;
	if (over) CHECK(mmap(NULL, WHOLE - over, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0) != MAP_FAILED);
	struct rlimit limit;
	CHECK(getrlimit(RLIMIT_AS, &limit) == 0);
	limit.rlim_cur = held() + room;
	CHECK(setrlimit(RLIMIT_AS, &limit) == 0);
}

static int ended(pid_t child) {
	int status = 0;
	CHECK(child > 0 && waitpid(child, &status, 0) == child);
	return WIFEXITED(status) ? WEXITSTATUS(status) : -1;
}

static bool loop_ends(day_vm *vm) {
	return day_typeof(vm, day_eval(vm, "room.js", "for (;;);", 9)) == DAY_EXCEPTION && day_is_interrupt(vm, day_take_exception(vm));
}

static int with_room(size_t room) {
	fflush(stdout);
	pid_t child = fork();
	if (child) return ended(child);
	day_vm *vm = day_new();
	CHECK(vm);
	leave(room);
	bool began = day_set_time_limit(vm, BUDGET);
	usleep(1000);
	_exit(began ? BEGAN : REFUSED);
}

static void limited(size_t kilobytes) {
	fflush(stdout);
	pid_t child = fork();
	if (child == 0) {
		struct rlimit limit;
		CHECK(getrlimit(RLIMIT_AS, &limit) == 0);
		limit.rlim_cur = kilobytes << 10;
		CHECK(setrlimit(RLIMIT_AS, &limit) == 0);
		day_vm *vm = day_new();
		CHECK(vm && day_set_time_limit(vm, BUDGET) && loop_ends(vm));
		day_free(vm);
		_exit(BEGAN);
	}
	int end = ended(child);
	if (end != BEGAN) fprintf(stderr, "ulimit -v %zu: %d\n", kilobytes, end);
	CHECK(end == BEGAN);
}
#endif

int main(void) {
#ifdef __linux__
	for (size_t room = 0; room < LEAST; room += STEP) {
		int end = with_room(room);
		if (end != REFUSED && end != BEGAN) fprintf(stderr, "%zu KB of room: %d\n", room >> 10, end);
		CHECK(end == REFUSED || end == BEGAN);
	}
	CHECK(with_room(ENOUGH) == BEGAN);
	limited(4194304);
	limited(4000000);
#endif
	puts("room ok");
	return 0;
}
