#include <stdbool.h>
#include <stdint.h>

#ifdef __x86_64__
#define UNFIT "Day needs a processor with SSE4.2 and POPCNT (x86-64-v2)"

static bool processor_fits(void) {
	enum { SSE3 = 1 << 0, SSSE3 = 1 << 9, CX16 = 1 << 13, SSE41 = 1 << 19, SSE42 = 1 << 20, POPCNT = 1 << 23, WANTED = SSE3 | SSSE3 | CX16 | SSE41 | SSE42 | POPCNT };
	uint32_t of = 1, others, told, more;
	__asm__("cpuid" : "+a"(of), "=b"(others), "=c"(told), "=d"(more) : "c"(0));
	return (told & WANTED) == WANTED;
}
#endif
