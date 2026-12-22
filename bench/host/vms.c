#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#ifdef __APPLE__
#include <mach/mach.h>
#endif
#ifdef HOST_DAY
#include "day.h"
typedef day_vm *Vm;
static Vm create(void) { return day_new(); }
static void collect(Vm vm) { day_collect(vm); }
static double run(Vm vm, const char *source) {
	double n = 0;
	day_scope scope = day_open_scope(vm);
	day_to_number(vm, day_eval(vm, "vms.js", source, strlen(source)), &n);
	day_close_scope(vm, scope, day_undefined());
	return n;
}
#else
#include "quickjs.h"
typedef JSContext *Vm;
static Vm create(void) { return JS_NewContext(JS_NewRuntime()); }
static void collect(Vm vm) { JS_RunGC(JS_GetRuntime(vm)); }
static double run(Vm vm, const char *source) {
	double n = 0;
	JSValue v = JS_Eval(vm, source, strlen(source), "vms.js", JS_EVAL_TYPE_GLOBAL);
	JS_ToFloat64(vm, &n, v);
	JS_FreeValue(vm, v);
	return n;
}
#endif

static const char *SCRIPT =
	"var items = []; class P { constructor(i) { this.i = i; this.name = 'n' + i } get() { return this.i * 2 } };"
	"for (let i = 0; i < 200; i++) items.push(new P(i)); var m = new Map(items.map(p => [p.name, p]));"
	"function run() { let s = 0; for (const [k, p] of m) s += p.get() + JSON.parse(JSON.stringify({ k })).k.length; return s } run()";

static size_t page = 0;

static double footprint(void) {
#ifdef __APPLE__
	task_vm_info_data_t info;
	mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
	task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count);
	return info.phys_footprint / 1024.0;
#else
	static uint64_t entries[4096];
	char line[512], kind[8];
	unsigned long from, to, inode;
	size_t used = 0, small = sysconf(_SC_PAGESIZE);
	FILE *maps = fopen("/proc/self/maps", "r");
	int pagemap = open("/proc/self/pagemap", O_RDONLY);
	while (maps && pagemap >= 0 && fgets(line, sizeof line, maps)) {
		if (sscanf(line, "%lx-%lx %7s %*s %*s %lu", &from, &to, kind, &inode) != 4 || inode || kind[1] != 'w') continue;
		uintptr_t last = 0;
		for (uintptr_t at = from; at < to; at += sizeof entries / 8 * small) {
			size_t want = (to - at) / small < sizeof entries / 8 ? (to - at) / small : sizeof entries / 8;
			if (pread(pagemap, entries, want * 8, at / small * 8) != (ssize_t)(want * 8)) break;
			for (size_t i = 0; i < want; i++) {
				uintptr_t group = (at + i * small) / page + 1;
				if (entries[i] >> 62 && group != last) used += page, last = group;
			}
		}
	}
	if (maps) fclose(maps);
	if (pagemap >= 0) close(pagemap);
	return used / 1024.0;
#endif
}

static double now(void) {
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1e6 + t.tv_nsec / 1e3;
}

static int ascending(const void *a, const void *b) {
	double x = *(const double *)a, y = *(const double *)b;
	return (x > y) - (x < y);
}

enum { MOST = 1000 };
static Vm vms[MOST];
static double took[MOST];

int main(int count, char **arguments) {
	int n = count > 1 ? atoi(arguments[1]) : 100;
	page = count > 2 ? (size_t)atoi(arguments[2]) << 10 : (size_t)sysconf(_SC_PAGESIZE);
	if (n < 2 || n > MOST || page < (size_t)sysconf(_SC_PAGESIZE)) { fputs("usage: vms [vms] [page KB, on Linux]\n", stderr); return 2; }
	footprint();
	double before = footprint(), wrong = 0;
	for (int i = 0; i < n; i++) {
		double start = now();
		vms[i] = create();
		took[i] = now() - start;
	}
	double idle = footprint(), first = took[0], second = took[1];
	qsort(took, n, sizeof *took, ascending);
	printf("start us: first %.0f second %.0f median %.0f | KB per VM: idle %.0f", first, second, took[n / 2], (idle - before) / n);
	double want = run(vms[0], SCRIPT);
	for (int i = 1; i < n; i++) wrong += run(vms[i], SCRIPT) != want;
	printf(" script %.0f", (footprint() - before) / n);
	for (int i = 0; i < n; i++) collect(vms[i]);
	printf(" collected %.0f", (footprint() - before) / n);
#ifdef HOST_DAY
	for (int k = 0; k < 4; k++) for (int i = 0; i < n; i++) while (day_idle(vms[i], 2000)) {}
	printf(" quiet %.0f", (footprint() - before) / n);
#endif
	for (int k = 0; k < 50; k++) for (int i = 0; i < n; i++) {
		wrong += run(vms[i], "run()") != want;
		if (k % 5 == 0) collect(vms[i]);
	}
	printf(" reused %.0f", (footprint() - before) / n);
	for (int i = 0; i < n; i++) collect(vms[i]);
	printf(" collected %.0f\n", (footprint() - before) / n);
	if (wrong) printf("%.0f wrong results\n", wrong);
	return wrong != 0;
}
