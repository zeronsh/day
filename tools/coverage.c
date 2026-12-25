#define _GNU_SOURCE
#include <fcntl.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <ucontext.h>
#include <unistd.h>

enum { TRAP = 0xcc, PAGE = 4096 };
struct plan { uint64_t start, end, count; uint32_t at[]; };

static char room[4096];

static const char *beside(const char *name) {
	ssize_t n = readlink("/proc/self/exe", room, sizeof room - 32);
	if (n <= 0) return 0;
	room[n] = 0;
	char *last = strrchr(room, '/');
	if (!last) return 0;
	strcpy(last + 1, name);
	return room;
}

#ifdef LAUNCHER
int main(int n, char **words) {
	(void)n;
	const char *path = beside("traps.so");
	if (!path || setenv("LD_PRELOAD", path, 1)) return 2;
	execv(beside("traced"), words);
	perror("traced");
	return 2;
}
#else
static const struct plan *plan;
static uint8_t *seen;
static const uint8_t *kept;

static void met(int signal, siginfo_t *info, void *context) {
	(void)signal, (void)info;
	greg_t *regs = ((ucontext_t *)context)->uc_mcontext.gregs;
	uint64_t at = (uint64_t)regs[REG_RIP] - 1 - plan->start, low = 0, high = plan->count;
	while (low < high) {
		uint64_t middle = (low + high) / 2;
		if (plan->at[middle] < at) low = middle + 1;
		else high = middle;
	}
	if (low == plan->count || plan->at[low] != at) abort();
	seen[low] = 1;
	__atomic_store_n((uint8_t *)plan->start + at, kept[low], __ATOMIC_SEQ_CST);
	regs[REG_RIP] -= 1;
}

static void *opened(const char *name, int how, size_t *size) {
	const char *path = beside(name);
	int fd = path ? open(path, how) : -1;
	struct stat about;
	if (fd < 0 || fstat(fd, &about)) return 0;
	void *at = mmap(0, *size = about.st_size, how == O_RDWR ? PROT_READ | PROT_WRITE : PROT_READ, MAP_SHARED, fd, 0);
	close(fd);
	return at == MAP_FAILED ? 0 : at;
}

__attribute__((constructor)) static void start(void) {
	size_t size, marks;
	unsetenv("LD_PRELOAD");
	const char *path = beside("");
	if (!path) return;
	char self[4096];
	ssize_t n = readlink("/proc/self/exe", self, sizeof self - 1);
	if (n < 7 || memcmp(self + n - 7, "/traced", 7)) return;
	plan = opened("plan", O_RDONLY, &size);
	seen = opened("seen", O_RDWR, &marks);
	if (!plan || !seen || marks != plan->count) return;
	kept = (const uint8_t *)(plan->at + plan->count);
	struct sigaction action = {.sa_sigaction = met, .sa_flags = SA_SIGINFO | SA_ONSTACK | SA_NODEFER};
	if (sigaction(SIGTRAP, &action, 0)) return;
	uint64_t from = plan->start & -PAGE;
	if (mprotect((void *)from, plan->end - from, PROT_READ | PROT_WRITE | PROT_EXEC)) return;
	for (uint64_t i = 0; i < plan->count; i++) if (!seen[i]) ((uint8_t *)plan->start)[plan->at[i]] = TRAP;
}
#endif
