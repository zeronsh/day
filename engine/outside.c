#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#ifdef _WIN32
#include "outside_windows.h"
#else
#include "outside.h"
#include <limits.h>
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>
#ifdef __APPLE__
#include <Availability.h>
#if __MAC_OS_X_VERSION_MIN_REQUIRED >= 140400
#include <os/os_sync_wait_on_address.h>
#else
int ownsync_wake_by_address_all(void *, size_t, uint32_t);
#endif
#else
#include <linux/futex.h>
#include <sys/syscall.h>
#endif
#endif

#include "processor.h"

#ifndef HANDLERS
#define HANDLERS 1024
#endif
enum { WATCH_STACK = 256 << 10, WORDS = 8, REFUSED = 5, BLANK_WORDS = 3 * 1025, SHARED_FROM = 3080, SHARED_WORDS = 16 };
_Static_assert(offsetof(stop, stack_limit) == 16 && offsetof(stop, handlers) == 32 && offsetof(stop, caught) == 40, "stop.dream has another order");
_Static_assert(offsetof(stop, deadline) == 48 && offsetof(stop, wake) == 56 && offsetof(stop, requested) == 60, "stop.dream has another order");
_Static_assert(offsetof(stop, arming) == 64 && offsetof(stop, armed) == 68 && offsetof(stop, cut) == 72 && offsetof(stop, watched) == 76, "stop.dream has another order");
static const int64_t NO_DEADLINE = 0, PASSED = 1;

#ifdef _WIN32
typedef place lock, bell;
typedef void *thread;
#else
typedef pthread_mutex_t lock;
typedef pthread_cond_t bell;
typedef pthread_t thread;
#endif
static struct {
	lock lock;
	bell changed;
	_Atomic int64_t until;
	stop *first;
	thread thread;
	size_t run;
	_Atomic bool running;
	bool survives_forks;
} watch
#ifndef _WIN32
	= {.lock = PTHREAD_MUTEX_INITIALIZER}
#endif
	;
static _Atomic size_t stop_offset;
static _Thread_local uint64_t mine[WORDS];
uint64_t *own_words(void) { return mine; }
#ifdef _WIN32
void own_registers(void *into) { RtlCaptureContext(into); }
#elif defined(__aarch64__)
__attribute__((naked)) void own_registers(__attribute__((unused)) void *into) {
	__asm__("stp x19, x20, [x0]\nstp x21, x22, [x0, #16]\nstp x23, x24, [x0, #32]\nstp x25, x26, [x0, #48]\nstp x27, x28, [x0, #64]\n"
		"stp d8, d9, [x0, #80]\nstp d10, d11, [x0, #96]\nstp d12, d13, [x0, #112]\nstp d14, d15, [x0, #128]\nstr x29, [x0, #144]\nret");
}
#else
__attribute__((naked)) void own_registers(__attribute__((unused)) void *into) {
	__asm__("movq %rbx, (%rdi)\nmovq %rbp, 8(%rdi)\nmovq %r12, 16(%rdi)\nmovq %r13, 24(%rdi)\nmovq %r14, 32(%rdi)\nmovq %r15, 40(%rdi)\nret");
}
#endif
void own_stop_offset(size_t offset) { atomic_store_explicit(&stop_offset, offset, memory_order_relaxed); }

uint64_t own_blank(void) {
	_Static_assert(BLANK_WORDS <= SHARED_FROM && SHARED_FROM % 8 == 0, "the shared words lie behind the blank cache");
	static _Alignas(64) uint64_t blank[SHARED_FROM + SHARED_WORDS];
	return (uint64_t)blank;
}

#ifdef _WIN32
static void room_ends(void *room, __attribute__((unused)) size_t bytes) {
	const uint32_t whole = 0x8000;
	VirtualFree(room, 0, whole);
}
#else
static void room_ends(void *room, size_t bytes) { munmap(room, bytes); }
__attribute__((destructor))
#endif
static void rooms_end(void) {
	enum { SCRATCH, REGEXP, KINDS, MOST = 4, PAGE = 4096 };
	uint64_t *words = (uint64_t *)own_blank() + SHARED_FROM;
	for (int i = 0; i < KINDS * MOST; i++) {
		uint64_t word = __atomic_exchange_n(&words[i], 0, __ATOMIC_ACQ_REL);
		if (word) room_ends((void *)(word / PAGE * PAGE), ((size_t)1 << word % 64) * (i / MOST == REGEXP ? 12 : 1));
	}
}
#ifdef _WIN32
#include "outside_windows.c"
#else
static const bool loaded = true;
#endif

static int64_t now(void) {
#ifdef _WIN32
	const uint64_t second = 1000000000;
	uint64_t count, speed;
	QueryPerformanceCounter(&count);
	QueryPerformanceFrequency(&speed);
	return (int64_t)(count / speed * second + count % speed * second / speed);
#elif defined(__APPLE__)
	return (int64_t)clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
#else
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000000000 + t.tv_nsec;
#endif
}

static void ring(_Atomic uint32_t *bell) {
	atomic_fetch_add(bell, 1);
#ifdef _WIN32
	WakeByAddressAll((void *)bell);
#elif defined(__APPLE__) && __MAC_OS_X_VERSION_MIN_REQUIRED < 140400
	ownsync_wake_by_address_all((void *)bell, 4, 0);
#elif defined(__APPLE__)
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
	atomic_thread_fence(memory_order_seq_cst);
	for (size_t i = 0; i < HANDLERS; i++) atomic_store_explicit(s->handlers + i, s->caught, memory_order_relaxed);
	ring(&s->wake);
}

__attribute__((visibility("default"))) void day_interrupt(char *vm) {
	stop *s = (stop *)(vm + atomic_load_explicit(&stop_offset, memory_order_relaxed));
	atomic_fetch_add(&s->arming, 1);
	atomic_store(&s->requested, 1);
	own_arm(s);
	atomic_fetch_sub(&s->arming, 1);
}

#ifdef _WIN32
static void turn_to(lock *l) { AcquireSRWLockExclusive(l); }
static void turn_from(lock *l) { ReleaseSRWLockExclusive(l); }
static void tell(bell *b) { WakeAllConditionVariable(b); }
static void step_aside(void) { SwitchToThread(); }
static void joined(thread t) {
	WaitForSingleObject(t, UINT32_MAX);
	CloseHandle(t);
}
static void rest(int64_t nanos) {
	int64_t ms = nanos < 0 || nanos / 1000000 >= UINT32_MAX - 1 ? UINT32_MAX : nanos / 1000000 + 1;
	SleepConditionVariableSRW(&watch.changed, &watch.lock, (uint32_t)ms, 0);
}
#else
static void turn_to(lock *l) { pthread_mutex_lock(l); }
static void turn_from(lock *l) { pthread_mutex_unlock(l); }
static void tell(bell *b) { pthread_cond_broadcast(b); }
static void step_aside(void) { sched_yield(); }
static void joined(thread t) { pthread_join(t, NULL); }
static void bell_made(void) {
#ifdef __APPLE__
	watch.changed = (pthread_cond_t)PTHREAD_COND_INITIALIZER;
#else
	pthread_condattr_t attributes;
	pthread_condattr_init(&attributes);
	pthread_condattr_setclock(&attributes, CLOCK_MONOTONIC);
	pthread_cond_init(&watch.changed, &attributes);
	pthread_condattr_destroy(&attributes);
#endif
}
static void fork_begins(void) { turn_to(&watch.lock); }
static void fork_ends(void) { turn_from(&watch.lock); }
static void fork_made_this(void) {
	for (stop *s = watch.first; s; s = s->next) atomic_store(&s->arming, 0);
	atomic_store(&watch.until, INT64_MAX);
	watch.running = false;
	bell_made();
	watch.lock = (pthread_mutex_t)PTHREAD_MUTEX_INITIALIZER;
}
#ifdef __linux__
extern int __register_atfork(void (*)(void), void (*)(void), void (*)(void), void *) __attribute__((weak));
extern void __cxa_finalize(void *) __attribute__((weak));
static char forks;
__attribute__((destructor)) static void forks_end(void) {
	if (watch.survives_forks && __register_atfork && __cxa_finalize) __cxa_finalize(&forks);
}
#endif
static bool forks_heard(void) {
#ifdef __linux__
	if (__register_atfork) return __register_atfork(fork_begins, fork_ends, fork_made_this, &forks) == 0;
#endif
	return pthread_atfork(fork_begins, fork_ends, fork_made_this) == 0;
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
#endif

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

#ifdef _WIN32
static uint32_t watched(void *run) {
#else
static void *watched(void *run) {
#endif
	turn_to(&watch.lock);
	while (watch.run == (size_t)run) {
		int64_t at = now(), next = scan(at);
		atomic_store(&watch.until, next);
		if (scan(at) < next) continue;
		rest(next == INT64_MAX ? -1 : next - at);
	}
	turn_from(&watch.lock);
	return 0;
}

static bool begun(void) {
#ifdef _WIN32
	const uint32_t only_reserved = 0x10000;
	watch.thread = CreateThread(NULL, WATCH_STACK, watched, (void *)++watch.run, only_reserved, NULL);
	return watch.running = watch.thread != NULL;
#else
	pthread_attr_t attributes;
	sigset_t all, before;
	if (!watch.survives_forks) {
		if (!forks_heard()) return false;
		bell_made();
		watch.survives_forks = true;
	}
	watch.run++;
	if (pthread_attr_init(&attributes) != 0) return false;
	pthread_attr_setstacksize(&attributes, WATCH_STACK);
	sigfillset(&all);
	pthread_sigmask(SIG_BLOCK, &all, &before);
	watch.running = pthread_create(&watch.thread, &attributes, watched, (void *)watch.run) == 0;
	pthread_sigmask(SIG_SETMASK, &before, NULL);
	pthread_attr_destroy(&attributes);
	return watch.running;
#endif
}

bool own_watch(stop *s) {
	if (s->watched && atomic_load(&watch.running)) return true;
	turn_to(&watch.lock);
	bool ready = watch.running || begun();
	if (ready && !s->watched) {
		s->watched = true;
		s->next = watch.first;
		s->previous = NULL;
		if (watch.first) watch.first->previous = s;
		watch.first = s;
	}
	turn_from(&watch.lock);
	return ready;
}

void own_unwatch(stop *s) {
	if (s->watched) {
		turn_to(&watch.lock);
		if (s->previous) s->previous->next = s->next;
		else watch.first = s->next;
		if (s->next) s->next->previous = s->previous;
		thread last_thread = watch.thread;
		bool last = !watch.first && watch.running;
		if (last) {
			watch.run++;
			watch.running = false;
			tell(&watch.changed);
		}
		turn_from(&watch.lock);
		if (last) joined(last_thread);
	}
	while (atomic_load(&s->arming)) step_aside();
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
	turn_to(&watch.lock);
	bool ready = watch.running || begun();
	tell(&watch.changed);
	turn_from(&watch.lock);
	if (ready) return;
	atomic_store(&s->deadline, PASSED);
	own_arm(s);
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
uint64_t *own_arrived(uint64_t *was) {
	if (was) *was = own_calm();
	return own_words();
}
uint64_t own_called(host_callback callback, void *vm, const void *arguments, uint64_t *was) {
	uint64_t made = callback(vm, arguments);
	if (__builtin_expect((mode() & MODES) != CALM, 0)) *was = own_calm();
	return made;
}
void own_uncalm(uint64_t was) { set_mode(was & ~SAVED); }
#ifdef _WIN32
void own_end(void) { __asm__ volatile("int $0x29" : : "c"(7)); }
#else
void own_end(void) { abort(); }
#endif

#ifdef __x86_64__
static bool fits(void) {
	static _Atomic bool known;
	if (atomic_load_explicit(&known, memory_order_relaxed)) return true;
	bool found = processor_fits();
	atomic_store_explicit(&known, found, memory_order_relaxed);
	return found;
}
void *own_new(void);
__attribute__((visibility("default"))) void *day_new(void) { return fits() && loaded ? own_new() : NULL; }
#else
static bool fits(void) { return loaded; }
#define UNFIT NULL
#endif
__attribute__((visibility("default"))) const char *day_new_error(void) {
	if (!fits()) return UNFIT;
	if (mine[REFUSED] == 1) return "this thread runs on a stack Day does not know, describe it with day_set_stack(NULL, low, high)";
	return mine[REFUSED] ? "this thread has too little stack left for a VM" : "a VM could not be created";
}
