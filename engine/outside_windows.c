enum { BLOCK = 256, PROCESS_WORDS = 24, WORD_OF_PROCESS = 10, WORD_OF_ENDS = 20, ALIGNED_TO_16 = 5 << 20 };
enum { COMMIT = 0x1000, RESERVE = 0x2000, READ_WRITE = 4, BAD_ACCESS = (int)0xC0000005, LEAST = 64 << 10, MOST = 1 << 20 };

static size_t process_words[PROCESS_WORDS];
static const size_t first_block[BLOCK + WORDS] __attribute__((aligned(16))) = {[WORD_OF_PROCESS] = (size_t)process_words};
uint32_t _tls_index;
const blocks _tls_used = {first_block, first_block + BLOCK + WORDS, &_tls_index, NULL, 0, ALIGNED_TO_16};
extern char __ImageBase;
static void *listener;

__asm__(".macro BLOCK_IN name, register\n.globl own_block_\\name\nown_block_\\name:\npush %rcx\nmovl _tls_index(%rip), %ecx\n"
	"movq %gs:0x58, \\register\nmovq (\\register,%rcx,8), \\register\npop %rcx\nret\n.endm\n"
	"BLOCK_IN rax, %rax\nBLOCK_IN rdx, %rdx\nBLOCK_IN rbx, %rbx\nBLOCK_IN rbp, %rbp\nBLOCK_IN rsi, %rsi\nBLOCK_IN rdi, %rdi\nBLOCK_IN r8, %r8\n"
	"BLOCK_IN r9, %r9\nBLOCK_IN r10, %r10\nBLOCK_IN r11, %r11\nBLOCK_IN r12, %r12\nBLOCK_IN r13, %r13\nBLOCK_IN r14, %r14\nBLOCK_IN r15, %r15\n"
	".globl own_block_rcx\nown_block_rcx:\npush %rax\nmovl _tls_index(%rip), %eax\nmovq %gs:0x58, %rcx\nmovq (%rcx,%rax,8), %rcx\npop %rax\nret\n");

uint64_t *own_words(void) {
	size_t **all;
	__asm__("movq %%gs:0x58, %0" : "=r"(all));
	return (uint64_t *)all[_tls_index] + BLOCK;
}

static size_t image_bytes(void) { return *(uint32_t *)(&__ImageBase + *(uint32_t *)(&__ImageBase + 60) + 80); }

static size_t bytes_before(const region *here) {
	region before;
	if (!VirtualQuery(here->base - 1, &before, sizeof before) || before.owner != here->owner || before.state != COMMIT) return 0;
	return before.bytes;
}

static int32_t heard(faults *all) {
	enum { SEARCH = 0, GO_ON = -1 };
	fault *f = all->record;
	region here;
	if ((int)f->code != BAD_ACCESS || f->count < 2 || (size_t)(f->at - &__ImageBase) >= image_bytes()) return SEARCH;
	char *at = (char *)f->words[1];
	if (!VirtualQuery(at, &here, sizeof here)) return SEARCH;
	if (here.state == COMMIT) return here.protect == READ_WRITE ? GO_ON : SEARCH;
	if (here.state != RESERVE || here.first_protect != READ_WRITE) return SEARCH;
	size_t step = bytes_before(&here);
	step = step < LEAST ? LEAST : step > MOST ? MOST : step / LEAST * LEAST;
	char *from = (char *)((size_t)at / LEAST * LEAST), *until = from + step;
	if (from < here.base) from = here.base;
	if (until > here.base + here.bytes) until = here.base + here.bytes;
	return VirtualAlloc(from, (size_t)(until - from), COMMIT, READ_WRITE) ? GO_ON : SEARCH;
}

int DllMain(__attribute__((unused)) void *library, uint32_t what, void *process_ends) {
	enum { LEAVES, ENTERS };
	if (what == ENTERS) {
		if (((size_t)&__ImageBase + image_bytes()) >> 31) return false;
		listener = AddVectoredExceptionHandler(1, heard);
		return listener != NULL;
	}
	if (what == LEAVES && !process_ends) {
		if (process_words[WORD_OF_ENDS]) FlsFree((uint32_t)process_words[WORD_OF_ENDS] - 1);
		RemoveVectoredExceptionHandler(listener);
	}
	return true;
}
