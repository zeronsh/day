#define _GNU_SOURCE
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>

enum { ANY, HEAD, REST, FREE };
enum { GRANULE = 16, PIECE = 65536, PLACES = 65536, TRIES = 64, ALIKE = 16, DREAM_FREED = 3, STACK_WORDS = 500, PLANTS = 100 };

extern char __executable_start, etext;
static uint8_t *shade;
static uint64_t base, size, *table;
static long births, planted;

static void *fresh(size_t bytes) { return mmap(NULL, bytes, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0); }

static long number(const char *name) {
	const char *text = getenv(name);
	return text ? atol(text) : 0;
}

static bool inside(uint64_t at) { return shade && at - base < size; }

static uint8_t *piece_of(uint64_t at) {
	uint64_t key = at / PIECE + 1, first = (key * 0x9e3779b97f4a7c15u) >> 48;
	for (int n = 0; n < TRIES; n++) {
		uint64_t *place = table + (first + n) % PLACES * 2;
		if (!place[0]) {
			place[0] = key;
			place[1] = (uint64_t)fresh(PIECE);
		}
		if (place[0] != key) continue;
		if (place[1] < ALIKE * 2) {
			uint8_t *piece = fresh(PIECE);
			memset(piece, place[1] - ALIKE, PIECE);
			place[1] = (uint64_t)piece;
		}
		return (uint8_t *)place[1];
	}
	return NULL;
}

static void tell_dream(uint64_t at, uint64_t left, uint8_t state) {
	while (table && left) {
		uint64_t part = PIECE - at % PIECE;
		if (part > left) part = left;
		uint8_t *piece = piece_of(at);
		if (piece) memset(piece + at % PIECE, state, part);
		at += part;
		left -= part;
	}
}

uint32_t shadow_stress(void) { return number("SHADOW_STRESS"); }

void shadow_seen(uint64_t at, uint64_t bytes, uint64_t watched) {
	base = at;
	size = bytes;
	table = (uint64_t *)watched;
	planted = number("SHADOW_PLANT");
	shade = fresh(bytes / GRANULE);
}

void shadow_state(uint64_t at, uint64_t bytes, uint64_t state) {
	if (!inside(at) || !bytes) return;
	uint64_t first = (at - base) / GRANULE, count = (at + bytes + GRANULE - 1) / GRANULE - at / GRANULE;
	memset(shade + first, state == FREE ? FREE : REST, count);
	tell_dream(at, count * GRANULE, state == FREE ? DREAM_FREED : 0);
	if (state != HEAD) return;
	shade[first] = HEAD;
	if (!planted || ++births < planted || births >= planted + PLANTS) return;
	if (getenv("SHADOW_BREAK")) shade[first] = FREE;
	else if (count > 1) shade[first + count - 1] = HEAD;
}

static void wrong(uint64_t at, uint64_t bytes, const char *why) {
	fflush(stdout);
	fprintf(stderr, "SHADOW %lu bytes at %lx: %s\n", bytes, at - base, why);
	uint64_t first = (at - base) / GRANULE, head = first;
	while (head > 0 && first - head < 4096 && shade[head] != HEAD) head--;
	fprintf(stderr, "SHADOW beside a cell at %lx of kind %lu, states", head * GRANULE, *(uint64_t *)(base + head * GRANULE) >> 32 & 255);
	for (uint64_t i = head; i < first + 4; i++) if (i == head || shade[i] != shade[i - 1]) fprintf(stderr, " %lx:%d", i * GRANULE, shade[i]);
	fprintf(stderr, "\n");
	uint64_t *stack = __builtin_frame_address(0);
	for (int i = 0; i < STACK_WORDS; i++)
		if (stack[i] > (uint64_t)&__executable_start && stack[i] < (uint64_t)&etext) fprintf(stderr, "AT %lx\n", stack[i] - (uint64_t)&__executable_start);
	fprintf(stderr, "SHADOW %s\n", why);
	abort();
}

void shadow_check(uint64_t at, uint64_t bytes) {
	if (!inside(at) || !bytes) return;
	uint64_t first = (at - base) / GRANULE, last = (at + bytes - 1 - base) / GRANULE;
	if (shade[first] == ANY) return;
	for (uint64_t i = first; i <= last; i++) {
		if (shade[i] == FREE) wrong(at, bytes, "no cell lives there");
		if (i > first && shade[i] != REST) wrong(at, bytes, "the cell ends before");
	}
}

uint64_t shadow_word(uint64_t at) { return *(uint64_t *)at; }

bool shadow_alive(uint64_t at) { return !inside(at) || shade[(at - base) / GRANULE] != FREE; }

void shadow_copy(uint64_t to, uint64_t at, uint64_t bytes) { memcpy((void *)to, (void *)at, bytes); }
