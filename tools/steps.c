#define _GNU_SOURCE
#include <fcntl.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/personality.h>
#include <sys/ptrace.h>
#include <sys/user.h>
#include <sys/wait.h>
#include <unistd.h>

enum { OUTSIDE = 0xffffffff, WINDOW_ENDS = 0xfffffffe };

int main(int count, char **words) {
	if (count < 6) return fprintf(stderr, "usage: steps OUTPUT STEPS MICROSECONDS WINDOWS PROGRAM [ARGUMENT...]\nWrites the place of every instruction in some windows of a run, as 32 bits from the first byte of the program.\n"), 2;
	pid_t child = fork();
	if (!child) {
		personality(ADDR_NO_RANDOMIZE);
		int nowhere = open("/dev/null", O_WRONLY);
		dup2(nowhere, 1);
		dup2(nowhere, 2);
		ptrace(PTRACE_TRACEME, 0, 0, 0);
		execv(words[5], words + 5);
		_exit(127);
	}
	int status;
	waitpid(child, &status, 0);
	char path[64], line[256];
	snprintf(path, sizeof path, "/proc/%d/maps", child);
	FILE *maps = fopen(path, "r"), *out = fopen(words[1], "wb");
	if (!maps || !out || !fgets(line, sizeof line, maps)) return 1;
	uint64_t first = strtoull(line, NULL, 16);
	for (int window = atoi(words[4]); window > 0 && !WIFEXITED(status); window--) {
		ptrace(PTRACE_CONT, child, 0, 0);
		usleep(atoi(words[3]));
		kill(child, SIGSTOP);
		waitpid(child, &status, 0);
		for (long step = atol(words[2]); step > 0 && !WIFEXITED(status); step--) {
			struct user_regs_struct registers;
			ptrace(PTRACE_GETREGS, child, 0, &registers);
			uint64_t from_first = registers.rip - first;
			uint32_t place = from_first < 1u << 30 ? from_first : OUTSIDE;
			fwrite(&place, sizeof place, 1, out);
			ptrace(PTRACE_SINGLESTEP, child, 0, 0);
			waitpid(child, &status, 0);
		}
		uint32_t end = WINDOW_ENDS;
		fwrite(&end, sizeof end, 1, out);
	}
	kill(child, SIGKILL);
	return fclose(out) != 0;
}
