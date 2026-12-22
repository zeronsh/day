#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>

void *__real_malloc(size_t n);
void *__real_calloc(size_t n, size_t size);
void *__real_realloc(void *p, size_t n);
void __real_free(void *p);
void *__real_mmap(void *at, size_t n, int prot, int flags, int fd, off_t offset);
int __real_munmap(void *at, size_t n);
int __real_pthread_create(pthread_t *thread, const pthread_attr_t *attr, void *(*entry)(void *), void *data);

static _Atomic long taken, blocks, pages, refused, fail_from, fail_until;

static inline bool refuse(void) {
	long n = atomic_fetch_add(&taken, 1);
	if (n < atomic_load(&fail_from) || n >= atomic_load(&fail_until)) return false;
	atomic_fetch_add(&refused, 1);
	return true;
}

static inline void arm(long from, long count) {
	atomic_store(&taken, 0);
	atomic_store(&refused, 0);
	atomic_store(&fail_from, from);
	atomic_store(&fail_until, count < 0 ? __LONG_MAX__ : from + count);
}

static inline void disarm(void) { atomic_store(&fail_until, 0); }

void *__wrap_malloc(size_t n) {
	void *p = refuse() ? NULL : __real_malloc(n);
	if (p) atomic_fetch_add(&blocks, 1);
	return p;
}

void *__wrap_calloc(size_t n, size_t size) {
	void *p = refuse() ? NULL : __real_calloc(n, size);
	if (p) atomic_fetch_add(&blocks, 1);
	return p;
}

void *__wrap_realloc(void *old, size_t n) {
	void *p = refuse() ? NULL : __real_realloc(old, n);
	if (p && !old) atomic_fetch_add(&blocks, 1);
	return p;
}

void __wrap_free(void *p) {
	if (p) atomic_fetch_sub(&blocks, 1);
	__real_free(p);
}

void *__wrap_mmap(void *at, size_t n, int prot, int flags, int fd, off_t offset) {
	void *p = refuse() ? MAP_FAILED : __real_mmap(at, n, prot, flags, fd, offset);
	if (p != MAP_FAILED && !(flags & MAP_FIXED)) atomic_fetch_add(&pages, (long)n);
	return p;
}

int __wrap_munmap(void *at, size_t n) {
	int failed = __real_munmap(at, n);
	if (!failed) atomic_fetch_sub(&pages, (long)n);
	return failed;
}

int __wrap_pthread_create(pthread_t *thread, const pthread_attr_t *attr, void *(*entry)(void *), void *data) {
	return refuse() ? 11 : __real_pthread_create(thread, attr, entry, data);
}
