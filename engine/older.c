#include <stddef.h>
#include <stdint.h>
#ifdef __APPLE__
#include <Availability.h>
#if __MAC_OS_X_VERSION_MIN_REQUIRED < 140400
extern int __ulock_wait2(uint32_t, void *, uint64_t, uint64_t, uint64_t);
extern int __ulock_wake(uint32_t, void *, uint64_t);
enum { WHILE_EQUAL = 1, OF_ANY_PROCESS = 3, EVERYONE = 0x100, NO_ERRNO = 0x1000000 };

static uint32_t kind(uint32_t among) { return NO_ERRNO | (among ? OF_ANY_PROCESS : WHILE_EQUAL); }
int ownsync_wait_on_address(void *at, uint64_t expected, size_t bytes, uint32_t among) {
	(void)bytes;
	return __ulock_wait2(kind(among), at, expected, 0, 0);
}
int ownsync_wait_on_address_with_timeout(void *at, uint64_t expected, size_t bytes, uint32_t among, uint32_t clock, uint64_t nanos) {
	(void)bytes, (void)clock;
	return __ulock_wait2(kind(among), at, expected, nanos ? nanos : 1, 0);
}
int ownsync_wake_by_address_any(void *at, size_t bytes, uint32_t among) {
	(void)bytes;
	return __ulock_wake(kind(among), at, 0);
}
int ownsync_wake_by_address_all(void *at, size_t bytes, uint32_t among) {
	(void)bytes;
	return __ulock_wake(kind(among) | EVERYONE, at, 0);
}
#endif
#else
#include <pthread.h>
__attribute__((used)) static int (*const comes_from_static_libraries)(void (*)(void), void (*)(void), void (*)(void)) = pthread_atfork;
extern int __cxa_thread_atexit_impl(void (*)(void *), void *, void *) __attribute__((weak));
static pthread_once_t begun = PTHREAD_ONCE_INIT;
static pthread_key_t blocks;
static void (*release)(void *);
static int refused = -1;

static void begin(void) { refused = pthread_key_create(&blocks, release); }
__attribute__((destructor)) static void unload(void) { if (!refused) pthread_key_delete(blocks); }
int own_called_at_thread_end(void (*ends)(void *), void *block, void *image) {
	if (__cxa_thread_atexit_impl) return __cxa_thread_atexit_impl(ends, block, image);
	__atomic_store_n(&release, ends, __ATOMIC_RELAXED);
	pthread_once(&begun, begin);
	return refused ? refused : pthread_setspecific(blocks, block);
}
#endif
