#include <stdbool.h>
#include <stdint.h>

#if defined(__x86_64__) && defined(DAY_V2)
#define UNFIT "Day needs a processor with SSE4.2 and POPCNT (x86-64-v2)"

static bool processor_fits(void) {
	enum { SSE3 = 1 << 0, SSSE3 = 1 << 9, CX16 = 1 << 13, SSE41 = 1 << 19, SSE42 = 1 << 20, POPCNT = 1 << 23, WANTED = SSE3 | SSSE3 | CX16 | SSE41 | SSE42 | POPCNT };
	uint32_t of = 1, others, told, more;
	__asm__("cpuid" : "+a"(of), "=b"(others), "=c"(told), "=d"(more) : "c"(0));
	return (told & WANTED) == WANTED;
}
#elif defined(__x86_64__)
#define UNFIT "Day needs a processor with AVX2, BMI2 and FMA (x86-64-v3)"

static void asked(uint32_t of, uint32_t told[4]) { __asm__("cpuid" : "=a"(told[0]), "=b"(told[1]), "=c"(told[2]), "=d"(told[3]) : "a"(of), "c"(0)); }

static bool processor_fits(void) {
	enum { FMA = 1 << 12, MOVBE = 1 << 22, POPCNT = 1 << 23, XSAVE = 1 << 27, AVX = 1 << 28, F16C = 1 << 29, FIRST = FMA | MOVBE | POPCNT | XSAVE | AVX | F16C };
	enum { BMI1 = 1 << 3, AVX2 = 1 << 5, BMI2 = 1 << 8, SECOND = BMI1 | AVX2 | BMI2 };
	enum { LZCNT = 1 << 5, WIDE_KEPT = 6 };
	uint32_t told[4], kept, high;
	asked(0, told);
	if (told[0] < 7) return false;
	asked(1, told);
	if ((told[2] & FIRST) != FIRST) return false;
	__asm__("xgetbv" : "=a"(kept), "=d"(high) : "c"(0));
	if ((kept & WIDE_KEPT) != WIDE_KEPT) return false;
	asked(7, told);
	if ((told[1] & SECOND) != SECOND) return false;
	asked(0x80000001, told);
	return told[2] & LZCNT;
}
#endif
