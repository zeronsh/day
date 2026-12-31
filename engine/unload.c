#include <stddef.h>
#include <stdint.h>
uint64_t *own_rooms(void);
void *own_forks(void);

#ifdef _WIN32
__declspec(dllimport) int VirtualFree(void *, size_t, uint32_t);
static void room_ends(void *room, __attribute__((unused)) size_t bytes) {
	const uint32_t whole = 0x8000;
	VirtualFree(room, 0, whole);
}
#else
#include <sys/mman.h>
static void room_ends(void *room, size_t bytes) { munmap(room, bytes); }
#endif

static void rooms_end(void) {
	enum { SCRATCH, REGEXP, KINDS, MOST = 4, PAGE = 4096 };
	uint64_t *words = own_rooms();
	for (int i = 0; i < KINDS * MOST; i++) {
		uint64_t word = __atomic_exchange_n(&words[i], 0, __ATOMIC_ACQ_REL);
		if (word) room_ends((void *)(word / PAGE * PAGE), ((size_t)1 << word % 64) * (i / MOST == REGEXP ? 12 : 1));
	}
}

#ifndef _WIN32
#ifdef __linux__
extern int __register_atfork(void (*)(void), void (*)(void), void (*)(void), void *) __attribute__((weak));
extern void __cxa_finalize(void *) __attribute__((weak));
static void forks_end(void) { if (__register_atfork && __cxa_finalize) __cxa_finalize(own_forks()); }
#else
static void forks_end(void) {}
#endif
__attribute__((destructor)) static void unload(void) {
	rooms_end();
	forks_end();
}
#endif
