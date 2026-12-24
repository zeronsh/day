#include <stdatomic.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct stop {
	struct stop *next, *previous;
	_Atomic uint64_t *stack_limit, *native_limit;
	_Atomic uint64_t *handlers;
	uint64_t caught;
	_Atomic int64_t deadline;
	_Atomic uint32_t wake, requested, arming, armed, cut;
	bool watched;
} stop;

uint64_t *own_words(void);
void own_stop_offset(size_t offset);
void own_arm(stop *s);
bool own_watch(stop *s);
void own_unwatch(stop *s);
void own_deadline(stop *s, int64_t nanos);
uint64_t own_calm(void);
typedef uint64_t (*host_callback)(void *vm, const void *arguments);
uint64_t own_called(host_callback callback, void *vm, const void *arguments, uint64_t *was);
void own_uncalm(uint64_t was);
void own_end(void);
uint64_t own_blank(void);
void own_vm_made(void);
bool own_vm_was_last(void);
uint64_t own_room_taken(uint32_t kind);
bool own_room_left(uint32_t kind, uint64_t room);
int own_quiet(void);
int own_quietly(void);
