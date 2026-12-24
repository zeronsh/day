#include "processor.h"
#include <stddef.h>
#include <unistd.h>

void day_program(int, size_t);

int main(int n, char **words) {
#ifdef __x86_64__
	static const char unfit[] = UNFIT "\n";
	if (!processor_fits()) return write(2, unfit, sizeof unfit - 1) < 0 ? 2 : 1;
#endif
	day_program(n, (size_t)words);
	return 0;
}
