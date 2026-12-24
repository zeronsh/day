#include "bridge.h"
#include <string.h>

bridge_to bridge;
void bridge_open(const void *const *all) { memcpy(&bridge, all, sizeof bridge); }

enum { ADD, SUB, AND, OR, XOR, SWAP };
#define SIZED(bits, bytes) \
	uint##bits##_t __tsan_atomic##bits##_load(const volatile uint##bits##_t *at, int order) { return (uint##bits##_t)bridge.load((uint64_t)at, bytes, (uint32_t)order); } \
	void __tsan_atomic##bits##_store(volatile uint##bits##_t *at, uint##bits##_t x, int order) { bridge.store((uint64_t)at, bytes, (uint32_t)order, x); } \
	CHANGE(bits, bytes, exchange, SWAP) CHANGE(bits, bytes, fetch_add, ADD) CHANGE(bits, bytes, fetch_sub, SUB) \
	CHANGE(bits, bytes, fetch_and, AND) CHANGE(bits, bytes, fetch_or, OR) CHANGE(bits, bytes, fetch_xor, XOR) \
	uint##bits##_t __tsan_atomic##bits##_compare_exchange_val(volatile uint##bits##_t *at, uint##bits##_t was, uint##bits##_t x, int order, int other) { \
		(void)other; \
		return (uint##bits##_t)bridge.replace((uint64_t)at, bytes, (uint32_t)order, was, x); \
	}
#define CHANGE(bits, bytes, name, what) \
	uint##bits##_t __tsan_atomic##bits##_##name(volatile uint##bits##_t *at, uint##bits##_t x, int order) { return (uint##bits##_t)bridge.change((uint64_t)at, bytes, (uint32_t)order, what, x); }
SIZED(8, 1) SIZED(16, 2) SIZED(32, 4) SIZED(64, 8)
void __tsan_atomic_thread_fence(int order) { bridge.fence((uint32_t)order); }
void __tsan_atomic_signal_fence(int order) { (void)order; }

#define PLAIN(bytes) \
	void __tsan_read##bytes(void *at) { bridge.reads((uint64_t)at, bytes); } \
	void __tsan_write##bytes(void *at) { bridge.writes((uint64_t)at, bytes); } \
	void __tsan_unaligned_read##bytes(void *at) { bridge.reads((uint64_t)at, bytes); } \
	void __tsan_unaligned_write##bytes(void *at) { bridge.writes((uint64_t)at, bytes); }
PLAIN(1) PLAIN(2) PLAIN(4) PLAIN(8) PLAIN(16)
void __tsan_read_range(void *at, unsigned long n) { bridge.reads((uint64_t)at, n); }
void __tsan_write_range(void *at, unsigned long n) { bridge.writes((uint64_t)at, n); }
void *__tsan_memset(void *at, int x, unsigned long n) { bridge.writes((uint64_t)at, n); return memset(at, x, n); }
void *__tsan_memcpy(void *to, const void *from, unsigned long n) {
	bridge.reads((uint64_t)from, n);
	bridge.writes((uint64_t)to, n);
	return memcpy(to, from, n);
}
void __tsan_func_entry(void *from) { (void)from; }
void __tsan_func_exit(void) {}
void __tsan_init(void) {}
