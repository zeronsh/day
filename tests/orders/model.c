#define _GNU_SOURCE
#include <limits.h>
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/syscall.h>
#include <linux/futex.h>
#include <time.h>
#include <unistd.h>
#include "bridge.h"

#ifndef HANDLERS
#define HANDLERS 2
#endif
#define UNSEEN __attribute__((no_sanitize("thread"), noinline))

typedef _Atomic uint32_t word;
enum { SERVERS = 2, REST = 2 };
static struct box {
	word asked, ended;
	void *(*entry)(void *);
	void *data;
} boxes[SERVERS];
static word taken;

static void lock_taken(word *l) {
	uint32_t none = 0;
	if (atomic_compare_exchange_strong_explicit(l, &none, 1, memory_order_acquire, memory_order_relaxed)) return;
	while (atomic_exchange_explicit(l, 2, memory_order_acquire) != 0) bridge.wait((uint64_t)l, 2, UINT64_MAX);
}
static void lock_left(word *l) {
	if (atomic_exchange_explicit(l, 0, memory_order_release) == 2) bridge.wake((uint64_t)l, 1);
}
static int waited_for(word *bell, word *l, uint64_t nanos) {
	uint32_t seen = atomic_load_explicit(bell, memory_order_relaxed);
	lock_left(l);
	bridge.wait((uint64_t)bell, seen, nanos);
	lock_taken(l);
	return 0;
}
static int rung(word *bell) {
	atomic_fetch_add_explicit(bell, 1, memory_order_relaxed);
	bridge.wake((uint64_t)bell, INT_MAX);
	return 0;
}
static uint64_t until(const struct timespec *at) {
	int64_t left = at->tv_sec * 1000000000 + at->tv_nsec - (int64_t)bridge.clock();
	return left < 0 ? 0 : (uint64_t)left;
}
static int clock_told(struct timespec *t) {
	uint64_t now = bridge.clock();
	*t = (struct timespec){(time_t)(now / 1000000000), (long)(now % 1000000000)};
	return 0;
}
static int started(pthread_t *thread, void *(*entry)(void *), void *data) {
	uint32_t i = atomic_fetch_add_explicit(&taken, 1, memory_order_relaxed);
	if (i >= SERVERS) abort();
	*thread = i;
	boxes[i].entry = entry;
	boxes[i].data = data;
	atomic_store_explicit(&boxes[i].asked, 1, memory_order_release);
	bridge.wake((uint64_t)&boxes[i].asked, 1);
	return 0;
}
static int joined_with(pthread_t i) {
	while (atomic_load_explicit(&boxes[i].ended, memory_order_acquire) == 0) bridge.wait((uint64_t)&boxes[i].ended, 0, UINT64_MAX);
	return 0;
}

void model_serve(uint32_t i) {
	struct box *b = &boxes[i];
	while (atomic_load_explicit(&b->asked, memory_order_acquire) == 0) bridge.wait((uint64_t)&b->asked, 0, UINT64_MAX);
	if (atomic_load_explicit(&b->asked, memory_order_relaxed) == REST) return;
	b->entry(b->data);
	atomic_store_explicit(&b->ended, 1, memory_order_release);
	bridge.wake((uint64_t)&b->ended, 1);
}
void model_rest(uint32_t i) {
	uint32_t none = 0;
	if (atomic_compare_exchange_strong_explicit(&boxes[i].asked, &none, REST, memory_order_relaxed, memory_order_relaxed)) bridge.wake((uint64_t)&boxes[i].asked, 1);
}
bool model_ended(uint32_t i) { return atomic_load_explicit(&boxes[i].ended, memory_order_relaxed) == 1; }

#define pthread_mutex_lock(l) lock_taken((word *)(l))
#define pthread_mutex_unlock(l) lock_left((word *)(l))
#define pthread_cond_broadcast(b) rung((word *)(b))
#define pthread_cond_wait(b, l) waited_for((word *)(b), (word *)(l), UINT64_MAX)
#define pthread_cond_timedwait(b, l, t) waited_for((word *)(b), (word *)(l), until(t))
#define pthread_cond_init(b, a) atomic_store_explicit((word *)(b), 0, memory_order_relaxed)
#define pthread_condattr_init(a) (void)(a)
#define pthread_condattr_setclock(a, c) (void)(a)
#define pthread_condattr_destroy(a) (void)(a)
#define pthread_attr_init(a) ((void)(a), 0)
#define pthread_attr_setstacksize(a, n) (void)(a)
#define pthread_attr_destroy(a) (void)(a)
#define pthread_sigmask(how, set, old) (void)((void)(set), (old))
#define pthread_create(t, a, entry, data) started(t, entry, data)
#define pthread_join(t, r) joined_with(t)
#define sched_yield() bridge.aside()
#define pthread_atfork(before, parent, child) ((void)(before), (void)(parent), (void)(child), 0)
#define __register_atfork never_registered
#define clock_gettime(c, t) clock_told(t)
#define syscall(n, at, ...) bridge.wake((uint64_t)(at), INT_MAX)

#define destructor unused
#include "../../engine/outside.c"

UNSEEN void model_reset(void) {
	memset((void *)&watch, 0, sizeof watch);
	memset((void *)boxes, 0, sizeof boxes);
	*(uint32_t *)&taken = 0;
	*(size_t *)&stop_offset = 0;
}
