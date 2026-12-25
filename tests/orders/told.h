#include <stdatomic.h>
#include <stddef.h>
#include <stdint.h>
#include <valgrind/helgrind.h>

static inline int takes(int order) { return order == memory_order_acquire || order == memory_order_acq_rel || order == memory_order_seq_cst; }
static inline int gives(int order) { return order == memory_order_release || order == memory_order_acq_rel || order == memory_order_seq_cst; }
static inline void told_before(const volatile void *at, size_t bytes, int order) {
	VALGRIND_HG_DISABLE_CHECKING(at, bytes);
	if (gives(order)) ANNOTATE_HAPPENS_BEFORE(at);
}
static inline void told_after(const volatile void *at, int order) {
	if (takes(order)) ANNOTATE_HAPPENS_AFTER(at);
}
__attribute__((weak)) void own_before(uint64_t at, uint64_t bytes, uint32_t order) {
	static const int orders[] = {memory_order_relaxed, memory_order_acquire, memory_order_release, memory_order_acq_rel, memory_order_seq_cst};
	told_before((void *)at, bytes, orders[order]);
}
__attribute__((weak)) void own_after(uint64_t at, uint32_t order) {
	static const int orders[] = {memory_order_relaxed, memory_order_acquire, memory_order_release, memory_order_acq_rel, memory_order_seq_cst};
	told_after((void *)at, orders[order]);
}

extern char **environ;
__attribute__((unused)) static void told_block_of_the_runtime(const void *block) {
	size_t words = 262;
	for (char **one = environ; one && *one; one++) words++;
	VALGRIND_HG_DISABLE_CHECKING(block, words * 8);
}

#define TOLD(at, given, taken, act) __extension__({ \
	__auto_type told_at = (at); \
	told_before(told_at, sizeof *told_at, given); \
	__auto_type told_x = act; \
	told_after(told_at, taken); \
	told_x; \
})
#undef atomic_load
#undef atomic_load_explicit
#undef atomic_store
#undef atomic_store_explicit
#undef atomic_fetch_add
#undef atomic_fetch_sub
#undef atomic_compare_exchange_strong
#define atomic_load_explicit(at, order) TOLD(at, memory_order_relaxed, order, __c11_atomic_load(told_at, order))
#define atomic_load(at) atomic_load_explicit(at, memory_order_seq_cst)
#define atomic_store_explicit(at, x, order) (void)TOLD(at, order, memory_order_relaxed, (__c11_atomic_store(told_at, x, order), 0))
#define atomic_store(at, x) atomic_store_explicit(at, x, memory_order_seq_cst)
#define atomic_fetch_add(at, x) TOLD(at, memory_order_seq_cst, memory_order_seq_cst, __c11_atomic_fetch_add(told_at, x, memory_order_seq_cst))
#define atomic_fetch_sub(at, x) TOLD(at, memory_order_seq_cst, memory_order_seq_cst, __c11_atomic_fetch_sub(told_at, x, memory_order_seq_cst))
#define atomic_compare_exchange_strong(at, was, x) TOLD(at, memory_order_seq_cst, memory_order_seq_cst, __c11_atomic_compare_exchange_strong(told_at, was, x, memory_order_seq_cst, memory_order_seq_cst))
