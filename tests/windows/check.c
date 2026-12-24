#include <windows.h>
#include <psapi.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { LANES = 4, MOST = 1024, SECONDS = 120 };
typedef struct result { DWORD code; size_t resident, committed; double ms; } result;
static char *cases[MOST];
static int count;
static volatile LONG next, failed;
static CRITICAL_SECTION speaking;

static char *file_text(const char *path, size_t *size) {
	FILE *f = fopen(path, "rb");
	if (!f) return NULL;
	fseek(f, 0, SEEK_END);
	size_t n = ftell(f), kept = 0;
	rewind(f);
	char *text = malloc(n + 1);
	n = fread(text, 1, n, f);
	fclose(f);
	for (size_t i = 0; i < n; i++) if (text[i] != '\r') text[kept++] = text[i];
	text[kept] = 0;
	*size = kept;
	return text;
}

static HANDLE fresh(const char *path) {
	SECURITY_ATTRIBUTES shared = {sizeof shared, NULL, TRUE};
	return CreateFileA(path, GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, &shared, CREATE_ALWAYS, 0, NULL);
}

static double ticks(FILETIME t) { return (((ULONGLONG)t.dwHighDateTime << 32) + t.dwLowDateTime) / 1e4; }

static result run(char *command, const char *output, const char *errors) {
	result r = {(DWORD)-1, 0, 0, 0};
	PROCESS_INFORMATION p;
	STARTUPINFOA s = {.cb = sizeof s, .dwFlags = STARTF_USESTDHANDLES, .hStdOutput = fresh(output), .hStdError = fresh(errors)};
	if (CreateProcessA(NULL, command, NULL, NULL, TRUE, 0, NULL, NULL, &s, &p)) {
		if (WaitForSingleObject(p.hProcess, SECONDS * 1000)) TerminateProcess(p.hProcess, (DWORD)-2);
		WaitForSingleObject(p.hProcess, INFINITE);
		GetExitCodeProcess(p.hProcess, &r.code);
		PROCESS_MEMORY_COUNTERS m = {.cb = sizeof m};
		GetProcessMemoryInfo(p.hProcess, &m, sizeof m);
		FILETIME from, until, kernel, user;
		GetProcessTimes(p.hProcess, &from, &until, &kernel, &user);
		r = (result){r.code, m.PeakWorkingSetSize >> 10, m.PeakPagefileUsage >> 10, ticks(until) - ticks(from)};
		CloseHandle(p.hProcess);
		CloseHandle(p.hThread);
	}
	CloseHandle(s.hStdOutput);
	CloseHandle(s.hStdError);
	return r;
}

static DWORD WINAPI lane(void *number) {
	char output[64], errors[64];
	sprintf(output, "output%d.txt", (int)(size_t)number);
	sprintf(errors, "errors%d.txt", (int)(size_t)number);
	for (int i; (i = InterlockedIncrement(&next) - 1) < count;) {
		char *expected = cases[i], *command = strchr(expected, '|');
		*command++ = 0;
		char *shown = _strdup(command);
		result r = run(command, output, errors);
		size_t n = 0, wanted = 0, told = 0;
		char *text = file_text(output, &n), *right = strcmp(expected, "-") ? file_text(expected, &wanted) : NULL, *error = file_text(errors, &told);
		if (r.code != 0 || right && (n != wanted || memcmp(text, right, n))) {
			InterlockedIncrement(&failed);
			EnterCriticalSection(&speaking);
			printf("FAILED %s (exit %lx)\n%.300s\n%.300s\n", shown, r.code, error ? error : "", text ? text : "");
			LeaveCriticalSection(&speaking);
		}
		free(text);
		free(right);
		free(error);
		free(shown);
	}
	return 0;
}

static int measured(const char *what, const char *given, size_t most) {
	result best = {0, 0, 0, 1e9};
	for (int i = 0; i < 20; i++) {
		char command[256];
		strcpy(command, given);
		result r = run(command, "output0.txt", "errors0.txt");
		if (r.ms < best.ms) best = r;
	}
	printf("%s: %zu KB resident, %zu KB committed, %.1f ms\n", what, best.resident, best.committed, best.ms);
	if (best.committed <= most) return 0;
	printf("FAILED %s: more than %zu KB committed\n", what, most);
	return 1;
}

int main(void) {
	size_t n;
	char *list = file_text("cases.txt", &n);
	if (!list) return puts("no cases.txt in this folder"), 2;
	for (char *line = strtok(list, "\n"); line && count < MOST; line = strtok(NULL, "\n")) cases[count++] = line;
	SetEnvironmentVariableA("TZ", "UTC");
	SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX);
	InitializeCriticalSection(&speaking);
	HANDLE lanes[LANES];
	for (size_t i = 0; i < LANES; i++) lanes[i] = CreateThread(NULL, 0, lane, (void *)(i + 1), 0, NULL);
	WaitForMultipleObjects(LANES, lanes, TRUE, INFINITE);
	printf("windows: %d passed, %ld failed\n", count - (int)failed, failed);
	int much = measured("an empty script", "day.exe empty.js", 8 << 10);
	much += measured("300000 objects", "day.exe objects.js", 48 << 10);
	return failed != 0 || much;
}
