#include "check.h"
#ifdef __APPLE__
#include <mach/mach.h>
static long resident(void) {
	task_vm_info_data_t info;
	mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
	CHECK(task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) == KERN_SUCCESS);
	return (long)(info.phys_footprint / 1024);
}
#elif defined(__linux__)
static long resident(void) {
	long anonymous = -1;
	char line[256];
	FILE *file = fopen("/proc/self/smaps_rollup", "r");
	CHECK(file);
	while (anonymous < 0 && fgets(line, sizeof line, file)) sscanf(line, "Pss_Anon: %ld", &anonymous);
	fclose(file);
	CHECK(anonymous >= 0);
	return anonymous;
}
#else
static long resident(void) { return 0; }
#endif

enum { MANY = 24 };

static void grows_not_at_rest(const char *source, long slack) {
	day_vm *vms[MANY];
	for (int i = 0; i < MANY; i++) {
		vms[i] = day_new();
		CHECK(eval_number(vms[i], source) == 7);
		day_run_jobs(vms[i]);
	}
	long before = resident();
	for (int turn = 0; turn < 3; turn++) {
		for (int i = 0; i < MANY; i++) {
			for (int k = 0; k < 10000 && day_idle(vms[i], 1000); k++) {}
		}
	}
	long after = resident();
	if (after > before + slack * MANY) fprintf(stderr, "%ld KB before, %ld KB after\n", before / MANY, after / MANY);
	CHECK(after <= before + slack * MANY);
	for (int i = 0; i < MANY; i++) {
		CHECK(eval_number(vms[i], "[1, 2, 4].map(x => x + 1).length + 4") == 7);
		day_free(vms[i]);
	}
}

int main(void) {
	grows_not_at_rest("7", 0);
	grows_not_at_rest("var kept = []; for (let i = 0; i < 100; i++) kept.push({ i, text: `text ${i}` }); 7", 0);
	return 0;
}
