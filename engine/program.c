#include "processor.h"
#include <stddef.h>
#include <unistd.h>

void day_program(int, size_t);

#if defined(__APPLE__) && defined(__aarch64__)
#include <dlfcn.h>

#define EACH(X) \
	X(__error) X(_exit) X(_tlv_atexit) X(abort) X(alarm) X(clock_gettime_nsec_np) X(close) X(dup2) X(fork) \
	X(getcwd) X(getentropy) X(getenv) X(getrlimit) X(lseek) X(madvise) X(mmap) X(mprotect) X(munmap) \
	X(nanosleep) X(openat) X(os_sync_wait_on_address) X(os_sync_wait_on_address_with_timeout) \
	X(os_sync_wake_by_address_all) X(os_sync_wake_by_address_any) X(pread) X(pthread_attr_destroy) \
	X(pthread_attr_init) X(pthread_attr_setstack) X(pthread_create) X(pthread_get_stackaddr_np) \
	X(pthread_get_stacksize_np) X(pthread_join) X(pthread_key_create) X(pthread_key_delete) \
	X(pthread_self) X(pthread_setspecific) X(read) X(sigaction) X(sigaltstack) X(strlen) X(wait4) X(write) \
	X(__ulock_wait2) X(__ulock_wake)
#define TEXT(name) #name "\0"
#define ONE(name) + 1
#define ENTRY(name) ".private_extern _" #name "\n.alt_entry _" #name "\n_" #name ": adr x17, .\nb Llate_go\n"

__attribute__((visibility("hidden"))) void *late_places[EACH(ONE)];

__asm__(".section __TEXT,__text,regular,pure_instructions\n.p2align 3\n_late_entries:\nLlate_entries:\n" EACH(ENTRY)
	"Llate_go: adr x16, Llate_entries\nsub x17, x17, x16\n"
	"adrp x16, _late_places@PAGE\nadd x16, x16, _late_places@PAGEOFF\nadd x16, x16, x17\n"
	"ldr x17, [x16]\ncbz x17, 1f\nbr x17\n"
	"1: stp x29, x30, [sp, #-208]!\nmov x29, sp\n"
	"stp x0, x1, [sp, #16]\nstp x2, x3, [sp, #32]\nstp x4, x5, [sp, #48]\nstp x6, x7, [sp, #64]\n"
	"stp q0, q1, [sp, #80]\nstp q2, q3, [sp, #112]\nstp q4, q5, [sp, #144]\nstp q6, q7, [sp, #176]\n"
	"mov x0, x16\nbl _late_find\nmov x17, x0\n"
	"ldp q0, q1, [sp, #80]\nldp q2, q3, [sp, #112]\nldp q4, q5, [sp, #144]\nldp q6, q7, [sp, #176]\n"
	"ldp x0, x1, [sp, #16]\nldp x2, x3, [sp, #32]\nldp x4, x5, [sp, #48]\nldp x6, x7, [sp, #64]\n"
	"ldp x29, x30, [sp], #208\nbr x17\n");

__attribute__((used, visibility("hidden"))) void *late_find(void **place) {
	const volatile char *name = EACH(TEXT);
	for (ptrdiff_t n = place - late_places; n; n--) while (*name++) {}
	void *at = dlsym(RTLD_NEXT, (const char *)name);
	if (!at) __builtin_trap();
	return *place = at;
}
#endif

int main(int n, char **words) {
#ifdef __x86_64__
	static const char unfit[] = UNFIT "\n";
	if (!processor_fits()) return write(2, unfit, sizeof unfit - 1) < 0 ? 2 : 1;
#endif
	day_program(n, (size_t)words);
	return 0;
}
