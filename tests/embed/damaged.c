#include "check.h"
#include <sys/wait.h>

enum { AHEAD = 16, FIELD_SUM = 12, BATCH = 100 };
typedef struct image { unsigned char *bytes; size_t length; const char *name; } image;
static uint64_t state;
static long loaded, refused, threw;
static bool single;

static size_t below(size_t n) {
	state ^= state << 13;
	state ^= state >> 7;
	state ^= state << 17;
	return (size_t)((state >> 11) % n);
}

static uint64_t word(const unsigned char *at) { uint64_t v; memcpy(&v, at, 8); return v; }
static uint64_t fold(uint64_t a, uint64_t b) { __extension__ unsigned __int128 v = (unsigned __int128)a * b; return (uint64_t)v ^ (uint64_t)(v >> 64); }

static uint32_t sum_of(const unsigned char *bytes, size_t n) {
	const uint64_t first = 0xa0761d6478bd642fu, second = 0xe7037ed1a0b428dbu;
	uint64_t seed = first ^ n;
	for (size_t i = 0; n - i > 16; i += 16) seed = fold(word(bytes + i) ^ second, word(bytes + i + 8) ^ seed);
	uint64_t h = fold(word(bytes + n - 16) ^ second, word(bytes + n - 8) ^ seed);
	return ((uint32_t)h ^ (uint32_t)(h >> 32)) | 0x80000000u;
}

static void put(unsigned char *at, uint64_t v, size_t n) { memcpy(at, &v, n); }

static size_t damage(unsigned char *x, size_t n) {
	static const uint32_t edges[] = {0, 1, 2, 3, 7, 8, 15, 16, 31, 63, 64, 127, 128, 255, 256, 0x7fff, 0x8000, 0xffff, 0x10000, 0x7fffffff, 0x80000000, 0xfffffffe, 0xffffffff};
	for (size_t k = 1 + below(below(3) ? 2 : 8); k > 0; k--) {
		size_t at = AHEAD + below(n - AHEAD - 4), other = AHEAD + below(n - AHEAD - 4), four = at & ~(size_t)3, two = at & ~(size_t)1;
		uint32_t v;
		memcpy(&v, x + four, 4);
		switch (below(10)) {
		case 0: x[at] ^= (unsigned char)(1 << below(8)); break;
		case 1: x[at] = (unsigned char)below(256); break;
		case 2: put(x + four, edges[below(sizeof edges / sizeof *edges)], 4); break;
		case 3: put(x + four, v + below(9) - 4, 4); break;
		case 4: memcpy(x + four, x + (other & ~(size_t)3), 4); break;
		case 5: { size_t room = n - (at > other ? at : other); memmove(x + at, x + other, below(room < 64 ? room : 64)); break; }
		case 6: if (!below(16) && at > 128) return at; break;
		case 7: put(x + two, below(4) ? below(300) : edges[below(sizeof edges / sizeof *edges)], 2); break;
		case 8: x[at] = (unsigned char)(x[at] + below(5) - 2); break;
		default: x[at] = !x[at];
		}
	}
	return n;
}

static void silent(void *data, bool error, const char *text, size_t length) { (void)data; (void)error; (void)text; (void)length; }

static void once(image given, uint64_t seed) {
	state = seed * 0x9e3779b97f4a7c15u | 1;
	for (int i = 0; i < 4; i++) below(2);
	unsigned char *bytes = malloc(given.length);
	memcpy(bytes, given.bytes, given.length);
	size_t length = given.length;
	if (single) bytes[AHEAD + below(length - AHEAD)] ^= below(2) ? 1 << below(8) : 1 + below(255);
	else length = damage(bytes, length);
	bool hidden = below(20);
	if (hidden) {
		if (length != given.length) put(bytes + 8, length, 4);
		put(bytes + FIELD_SUM, sum_of(bytes + AHEAD, length - AHEAD), 4);
	}
	day_vm *vm = day_new();
	CHECK(vm);
	day_set_console(vm, silent, NULL);
	day_set_heap_limit(vm, 24 << 20);
	CHECK(day_set_time_limit(vm, 20));
	day_scope scope = day_open_scope(vm);
	day_value f = day_load(vm, bytes, length, 0);
	free(bytes);
	CHECK(hidden || !single || day_typeof(vm, f) == DAY_EXCEPTION);
	if (day_typeof(vm, f) == DAY_EXCEPTION) {
		refused++;
		day_inspect(vm, day_take_exception(vm), NULL);
	} else {
		loaded++;
		if (day_typeof(vm, day_call(vm, f, day_undefined(), NULL, 0)) == DAY_EXCEPTION) {
			threw++;
			day_inspect(vm, day_take_exception(vm), NULL);
		}
		for (int i = 0; i < 3 && !day_run_jobs(vm); i++) day_take_exception(vm);
		day_collect(vm);
	}
	day_close_scope(vm, scope, day_undefined());
	day_free(vm);
}

static image compiled(const char *path) {
	FILE *f = fopen(path, "rb");
	CHECK(f && fseek(f, 0, SEEK_END) == 0);
	size_t length = (size_t)ftell(f);
	rewind(f);
	char *text = malloc(length + 1);
	CHECK(fread(text, 1, length, f) == length);
	fclose(f);
	day_vm *vm = day_new();
	size_t name = strlen(path);
	bool module = name > 4 && strcmp(path + name - 4, ".mjs") == 0;
	day_value v = module ? day_compile_module(vm, path, text, length) : day_compile(vm, path, text, length);
	image made = {NULL, 0, path};
	const void *bytes = day_typeof(vm, v) == DAY_EXCEPTION ? NULL : day_bytes(vm, day_save(vm, v, name % 3 ? DAY_STRIP_LINES : 0), &made.length);
	if (bytes) {
		made.bytes = malloc(made.length);
		memcpy(made.bytes, bytes, made.length);
	}
	day_free(vm);
	free(text);
	return made;
}

int main(int count, char **arguments) {
	CHECK(count > 3);
	single = arguments[1][0] == '+';
	uint64_t first = strtoull(arguments[1] + single, NULL, 10), seed = first;
	uint64_t until = now_ms() + strtoull(arguments[2], NULL, 10);
	int images = 0, failed = 0;
	image *all = calloc((size_t)count, sizeof *all);
	for (int i = 3; i < count; i++) {
		all[images] = compiled(arguments[i]);
		if (all[images].bytes) images++;
	}
	CHECK(images > 0);
	if (getenv("ONCE")) { once(all[0], seed); puts("damaged ok"); return 0; }
	for (; now_ms() < until && failed < 20; seed += BATCH) {
		int line[2];
		CHECK(pipe(line) == 0);
		fflush(NULL);
		pid_t child = fork();
		if (child == 0) {
			loaded = refused = threw = 0;
			for (uint64_t n = seed; n < seed + BATCH; n++) {
				CHECK(write(line[1], &n, sizeof n) == sizeof n);
				once(all[n % (uint64_t)images], n);
			}
			long told[] = {-1, loaded, refused, threw};
			CHECK(write(line[1], told, sizeof told) == sizeof told);
			_exit(0);
		}
		close(line[1]);
		uint64_t n = 0, last = 0;
		while (read(line[0], &n, sizeof n) == sizeof n && n != UINT64_MAX) last = n;
		long told[3];
		if (n == UINT64_MAX && read(line[0], told, sizeof told) == sizeof told) { loaded += told[0]; refused += told[1]; threw += told[2]; }
		close(line[0]);
		int status;
		CHECK(waitpid(child, &status, 0) == child);
		if (status == 0) continue;
		failed++;
		printf("FAILED ONCE=1 %s %s%llu 0 %s, status %x\n", arguments[0], single ? "+" : "", (unsigned long long)last, all[last % (uint64_t)images].name, status);
	}
	printf("damaged %s, %llu images, %ld loaded, %ld refused, %ld threw\n", failed ? "FAILED" : "ok", (unsigned long long)(seed - first), loaded, refused, threw);
	return failed > 0;
}
