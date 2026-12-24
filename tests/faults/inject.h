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

static _Atomic bool keeps_all;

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

#ifdef __linux__
#include <errno.h>
#include <linux/filter.h>
#include <linux/seccomp.h>
#include <signal.h>
#include <sys/prctl.h>
#include <sys/syscall.h>
#include <ucontext.h>
#include <unistd.h>

extern char __executable_start[], etext[], own_call[], own_call_end[];
long own_call_made(long number, long a, long b, long c, long d, long e, long f);
#ifdef __x86_64__
__asm__(".text\n.globl own_call\n.globl own_call_end\n.globl own_call_made\nown_call:\nown_call_made:\n"
	"mov %rdi,%rax\nmov %rsi,%rdi\nmov %rdx,%rsi\nmov %rcx,%rdx\nmov %r8,%r10\nmov %r9,%r8\nmov 8(%rsp),%r9\nsyscall\nown_call_end:\nret\n");
#define ARCHITECTURE 0xc000003eu
#define REGISTER(i) ((long)context->uc_mcontext.gregs[(int[]){REG_RDI, REG_RSI, REG_RDX, REG_R10, REG_R8, REG_R9}[i]])
#define RESULT context->uc_mcontext.gregs[REG_RAX]
#else
__asm__(".text\n.globl own_call\n.globl own_call_end\n.globl own_call_made\nown_call:\nown_call_made:\n"
	"mov x8,x0\nmov x0,x1\nmov x1,x2\nmov x2,x3\nmov x3,x4\nmov x4,x5\nmov x5,x6\nsvc #0\nown_call_end:\nret\n");
#define ARCHITECTURE 0xc00000b7u
#define REGISTER(i) ((long)context->uc_mcontext.regs[i])
#define RESULT context->uc_mcontext.regs[0]
#endif

static void on_call(int signal, siginfo_t *info, void *data) {
	(void)signal;
	ucontext_t *context = data;
	int number = info->si_syscall;
	long a = REGISTER(0), b = REGISTER(1), c = REGISTER(2), d = REGISTER(3), e = REGISTER(4), f = REGISTER(5);
	bool returns = number == SYS_madvise && c == MADV_DONTNEED;
	if ((returns && atomic_load(&keeps_all)) || ((returns || number == SYS_mmap || number == SYS_mremap) && refuse())) {
		RESULT = number == SYS_madvise ? -EINVAL : -ENOMEM;
		return;
	}
	long result = own_call_made(number, a, b, c, d, e, f);
	bool good = !(result < 0 && result > -4096);
	if (good && number == SYS_mmap && !(d & MAP_FIXED)) atomic_fetch_add(&pages, b);
	if (good && number == SYS_mremap) atomic_fetch_add(&pages, c - b);
	if (good && number == SYS_munmap) atomic_fetch_sub(&pages, b);
	RESULT = result;
}

__attribute__((constructor)) static void watch_calls(void) {
	struct sigaction act = {.sa_sigaction = on_call, .sa_flags = SA_SIGINFO | SA_NODEFER | SA_RESTART};
	uint64_t end = (uint64_t)own_call_end, low = (uint64_t)__executable_start, high = (uint64_t)etext;
#define FIELD(field) BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, field))
#define SAME(value, yes, no) BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, value, yes, no)
#define LEAST(value, yes, no) BPF_JUMP(BPF_JMP | BPF_JGE | BPF_K, value, yes, no)
	struct sock_filter rules[] = {
		FIELD(arch), SAME(ARCHITECTURE, 0, 11),
		FIELD(nr), SAME(SYS_mmap, 3, 0), SAME(SYS_munmap, 2, 0), SAME(SYS_mremap, 1, 0), SAME(SYS_madvise, 0, 6),
		BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, instruction_pointer) + 4), SAME((uint32_t)(low >> 32), 0, 4),
		FIELD(instruction_pointer), LEAST((uint32_t)low, 0, 2), LEAST((uint32_t)high, 1, 0), SAME((uint32_t)end, 0, 1),
		BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW),
		BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_TRAP),
	};
	struct sock_fprog program = {sizeof rules / sizeof *rules, rules};
	bool ready = low >> 32 == high >> 32 && !sigaction(SIGSYS, &act, NULL) && !prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) && !prctl(PR_SET_SECCOMP, SECCOMP_MODE_FILTER, &program);
	if (!ready) fprintf(stderr, "faults: this system does not let its calls be watched\n");
}
#endif

int __wrap_pthread_create(pthread_t *thread, const pthread_attr_t *attr, void *(*entry)(void *), void *data) {
	return refuse() ? 11 : __real_pthread_create(thread, attr, entry, data);
}
