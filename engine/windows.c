#include <stdbool.h>
#include <stddef.h>
#include "processor.h"

typedef struct blocks { const void *from, *until; uint32_t *index; void *calls; uint32_t zeros, flags; } blocks;
enum { BLOCK = 256, WORDS_OF_PROCESS = 8, WORD_OF_PROCESS = 10, FIRST_BLOCK = WORDS_OF_PROCESS + 24, ALIGNED_TO_16 = 5 << 20 };
extern int64_t dream_blocks[FIRST_BLOCK];
int dream_windows_begin(void *image, uint32_t what, void *process_ends);
void own_library_ends(void);
void *own_new(void);
const char *own_new_error(void);
extern uint32_t _tls_index;
int64_t own_block_place, own_block_offset;
static _Thread_local size_t block[BLOCK] __attribute__((aligned(16))) = {[WORD_OF_PROCESS] = (size_t)(dream_blocks + WORDS_OF_PROCESS)};
static bool loaded;

__asm__(".macro BLOCK_IN name, register\n.globl own_block_\\name\nown_block_\\name:\nmovq own_block_place(%rip), \\register\n"
	"addq %gs:0x58, \\register\nmovq (\\register), \\register\naddq own_block_offset(%rip), \\register\nret\n.endm\n"
	"BLOCK_IN rax, %rax\nBLOCK_IN rcx, %rcx\nBLOCK_IN rdx, %rdx\nBLOCK_IN rbx, %rbx\nBLOCK_IN rbp, %rbp\nBLOCK_IN rsi, %rsi\nBLOCK_IN rdi, %rdi\n"
	"BLOCK_IN r8, %r8\nBLOCK_IN r9, %r9\nBLOCK_IN r10, %r10\nBLOCK_IN r11, %r11\nBLOCK_IN r12, %r12\nBLOCK_IN r13, %r13\nBLOCK_IN r14, %r14\n"
	"BLOCK_IN r15, %r15\n");

static bool comes_or_goes(void *image, uint32_t what, void *process_ends) {
	enum { LEAVES, ENTERS };
	static int64_t aside;
	int64_t threads;
	if (what > ENTERS || (what == LEAVES && process_ends)) return true;
	__asm__("movq %%gs:0x58, %0" : "=r"(threads));
	int64_t base = *(int64_t *)(threads + _tls_index * 8);
	if (what == ENTERS) {
		own_block_place = _tls_index * 8;
		own_block_offset = (int64_t)block - base;
		return !processor_fits() || (loaded = dream_windows_begin(image, what, NULL));
	}
	if (!loaded) return true;
	own_library_ends();
	own_block_offset = (int64_t)(dream_blocks + FIRST_BLOCK) - base;
	dream_blocks[1] = (int64_t)&aside - threads;
	dream_windows_begin(image, what, NULL);
	return true;
}

#ifdef ALONE
uint32_t _tls_index;
__attribute__((section(".tls"), aligned(16))) static char blocks_begin[16] = {0};
__attribute__((section(".tls$ZZZ"))) static char blocks_end = 0;
const blocks _tls_used = {blocks_begin, &blocks_end, &_tls_index, NULL, 0, ALIGNED_TO_16};
int DllMain(void *image, uint32_t what, void *process_ends) { return comes_or_goes(image, what, process_ends); }
#else
static void heard(void *image, uint32_t what, void *process_ends) { comes_or_goes(image, what, process_ends); }
__attribute__((section(".CRT$XLB"), used)) static void (*const hears)(void *, uint32_t, void *) = heard;
#endif

void *day_new(void) { return loaded ? own_new() : NULL; }
const char *day_new_error(void) { return loaded || processor_fits() ? own_new_error() : UNFIT; }
