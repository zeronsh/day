#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "outside.h"
#include <limits.h>
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <time.h>
#include <unistd.h>
#ifdef __APPLE__
#include <os/os_sync_wait_on_address.h>
#else
#include <linux/futex.h>
#include <sys/syscall.h>
#endif

enum { HANDLERS = 1024, WATCH_STACK = 256 << 10, WORDS = 8 };
_Static_assert(offsetof(stop, stack_limit) == 16 && offsetof(stop, handlers) == 32 && offsetof(stop, caught) == 40, "stop.dream has another order");
_Static_assert(offsetof(stop, deadline) == 48 && offsetof(stop, wake) == 56 && offsetof(stop, requested) == 60, "stop.dream has another order");
_Static_assert(offsetof(stop, arming) == 64 && offsetof(stop, armed) == 68 && offsetof(stop, cut) == 72 && offsetof(stop, watched) == 76, "stop.dream has another order");
static const int64_t NO_DEADLINE = 0, PASSED = 1;

static struct {
	pthread_mutex_t lock;
	pthread_cond_t changed;
	_Atomic int64_t until;
	stop *first;
	pthread_t thread;
	size_t run;
	bool running;
	_Atomic pid_t process;
} watch;
static _Atomic size_t stop_offset;
static _Thread_local uint64_t mine[WORDS];

uint64_t *own_words(void) { return mine; }
void own_stop_offset(size_t offset) { atomic_store_explicit(&stop_offset, offset, memory_order_relaxed); }

static int64_t now(void) {
#ifdef __APPLE__
	return (int64_t)clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
#else
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000000000 + t.tv_nsec;
#endif
}

static void ring(_Atomic uint32_t *bell) {
	atomic_fetch_add(bell, 1);
#ifdef __APPLE__
	os_sync_wake_by_address_all((void *)bell, 4, OS_SYNC_WAKE_BY_ADDRESS_NONE);
#else
	syscall(SYS_futex, bell, FUTEX_WAKE_PRIVATE, INT_MAX, NULL, NULL, 0);
#endif
}

void own_arm(stop *s) {
	atomic_store(&s->armed, 1);
	atomic_store(s->stack_limit, 0);
	atomic_store(s->native_limit, UINT64_MAX);
	atomic_store(&s->cut, 1);
	for (size_t i = 0; i < HANDLERS; i++) atomic_store_explicit(s->handlers + i, s->caught, memory_order_release);
	ring(&s->wake);
}

void day_interrupt(char *vm) {
	stop *s = (stop *)(vm + atomic_load_explicit(&stop_offset, memory_order_relaxed));
	atomic_fetch_add(&s->arming, 1);
	atomic_store(&s->requested, 1);
	own_arm(s);
	atomic_fetch_sub(&s->arming, 1);
}

static void renewed(void) {
#ifdef __APPLE__
	watch.changed = (pthread_cond_t)PTHREAD_COND_INITIALIZER;
#else
	pthread_condattr_t attributes;
	pthread_condattr_init(&attributes);
	pthread_condattr_setclock(&attributes, CLOCK_MONOTONIC);
	pthread_cond_init(&watch.changed, &attributes);
	pthread_condattr_destroy(&attributes);
#endif
	watch.lock = (pthread_mutex_t)PTHREAD_MUTEX_INITIALIZER;
	watch.running = false;
}

static void owned(void) {
	pid_t me = getpid();
	for (pid_t owner = atomic_load(&watch.process); owner != me; owner = atomic_load(&watch.process)) {
		if (owner >= 0 && atomic_compare_exchange_strong(&watch.process, &owner, -1)) {
			renewed();
			atomic_store(&watch.process, me);
			return;
		}
		sched_yield();
	}
}

static int64_t scan(int64_t at) {
	int64_t next = INT64_MAX;
	for (stop *s = watch.first; s; s = s->next) {
		int64_t due = atomic_load(&s->deadline);
		if (due <= PASSED) continue;
		if (due > at) {
			if (due < next) next = due;
			continue;
		}
		atomic_fetch_add(&s->arming, 1);
		if (atomic_compare_exchange_strong(&s->deadline, &due, PASSED)) own_arm(s);
		atomic_fetch_sub(&s->arming, 1);
	}
	return next;
}

static void rest(int64_t nanos) {
	if (nanos < 0) {
		pthread_cond_wait(&watch.changed, &watch.lock);
		return;
	}
#ifdef __APPLE__
	struct timespec t = {nanos / 1000000000, nanos % 1000000000};
	pthread_cond_timedwait_relative_np(&watch.changed, &watch.lock, &t);
#else
	int64_t at = now();
	at = nanos > INT64_MAX - at ? INT64_MAX : at + nanos;
	struct timespec t = {at / 1000000000, at % 1000000000};
	pthread_cond_timedwait(&watch.changed, &watch.lock, &t);
#endif
}

static void *watched(void *run) {
	pthread_mutex_lock(&watch.lock);
	while (watch.run == (size_t)run) {
		int64_t at = now(), next = scan(at);
		atomic_store(&watch.until, next);
		if (scan(at) < next) continue;
		rest(next == INT64_MAX ? -1 : next - at);
	}
	pthread_mutex_unlock(&watch.lock);
	return NULL;
}

static bool begun(void) {
	pthread_attr_t attributes;
	sigset_t all, before;
	watch.run++;
	if (pthread_attr_init(&attributes) != 0) return false;
	pthread_attr_setstacksize(&attributes, WATCH_STACK);
	sigfillset(&all);
	pthread_sigmask(SIG_BLOCK, &all, &before);
	watch.running = pthread_create(&watch.thread, &attributes, watched, (void *)watch.run) == 0;
	pthread_sigmask(SIG_SETMASK, &before, NULL);
	pthread_attr_destroy(&attributes);
	return watch.running;
}

bool own_watch(stop *s) {
	owned();
	pthread_mutex_lock(&watch.lock);
	bool ready = watch.running || begun();
	if (ready && !s->watched) {
		s->watched = true;
		s->next = watch.first;
		s->previous = NULL;
		if (watch.first) watch.first->previous = s;
		watch.first = s;
	}
	pthread_mutex_unlock(&watch.lock);
	return ready;
}

void own_unwatch(stop *s) {
	if (s->watched) {
		owned();
		pthread_mutex_lock(&watch.lock);
		if (s->previous) s->previous->next = s->next;
		else watch.first = s->next;
		if (s->next) s->next->previous = s->previous;
		pthread_t thread = watch.thread;
		bool last = !watch.first && watch.running;
		if (last) {
			watch.run++;
			watch.running = false;
			pthread_cond_broadcast(&watch.changed);
		}
		pthread_mutex_unlock(&watch.lock);
		if (last) pthread_join(thread, NULL);
	}
	while (atomic_load(&s->arming)) sched_yield();
}

void own_deadline(stop *s, int64_t nanos) {
	if (nanos == 0) {
		atomic_store(&s->deadline, NO_DEADLINE);
		return;
	}
	int64_t at = now();
	at = nanos > INT64_MAX - at ? INT64_MAX : at + nanos;
	atomic_store(&s->deadline, at);
	if (atomic_load(&watch.until) <= at) return;
	pthread_mutex_lock(&watch.lock);
	pthread_cond_broadcast(&watch.changed);
	pthread_mutex_unlock(&watch.lock);
}

#if defined(__aarch64__)
enum { CALM = 0, MODES = 0x07f7ff07 };
static uint64_t mode(void) {
	uint64_t now;
	__asm__ volatile("mrs %0, fpcr" : "=r"(now));
	return now;
}
static void set_mode(uint64_t mode) { __asm__ volatile("msr fpcr, %0" : : "r"(mode)); }
#else
#include <xmmintrin.h>
enum { CALM = 0x1f80, MODES = 0xffc0 };
static uint64_t mode(void) { return _mm_getcsr(); }
static void set_mode(uint64_t mode) { _mm_setcsr((unsigned)mode); }
#endif
static const uint64_t SAVED = (uint64_t)1 << 63;

uint64_t own_calm(void) {
	uint64_t was = mode();
	if (__builtin_expect((was & MODES) == CALM, 1)) return 0;
	set_mode(CALM);
	return was | SAVED;
}
uint64_t own_called(host_callback callback, void *vm, const void *arguments, uint64_t *was) {
	uint64_t made = callback(vm, arguments);
	if (__builtin_expect((mode() & MODES) != CALM, 0)) *was = own_calm();
	return made;
}
void own_uncalm(uint64_t was) { set_mode(was & ~SAVED); }

int own_quiet(void) { return 0; }
int own_quietly(void) { return 0; }
