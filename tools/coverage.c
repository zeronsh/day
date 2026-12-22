#include <fcntl.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <unistd.h>

extern uint32_t __start___sancov_guards[], __stop___sancov_guards[];
uint8_t *day_op_seen;
static uint8_t *edges;

void __sanitizer_cov_trace_pc_guard_init(uint32_t *start, uint32_t *stop) {}

void __sanitizer_cov_pcs_init(const uintptr_t *start, const uintptr_t *stop) {}

void __sanitizer_cov_trace_pc_guard(uint32_t *guard) {
  if (*guard) edges[*guard - 1] = 1;
  *guard = 0;
}

__attribute__((constructor)) static void start(void) {
  const char *path = getenv("DAY_COVERAGE");
  size_t n = __stop___sancov_guards - __start___sancov_guards;
  int fd = path ? open(path, O_RDWR | O_CREAT, 0644) : -1;
  if (fd < 0 || ftruncate(fd, 256 + n)) return;
  uint8_t *map = mmap(0, 256 + n, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
  close(fd);
  if (map == MAP_FAILED) return;
  day_op_seen = map;
  edges = map + 256;
  for (size_t i = 0; i < n; i++) __start___sancov_guards[i] = i + 1;
}
