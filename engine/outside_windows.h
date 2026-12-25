#include "outside.h"

typedef struct place { void *p; } place;
typedef struct region { char *base, *owner; uint32_t first_protect, part; size_t bytes; uint32_t state, protect, kind; } region;
typedef struct fault { uint32_t code, flags; struct fault *before; char *at; uint32_t count; size_t words[15]; } fault;
typedef struct faults { fault *record; void *context; } faults;
typedef struct blocks { const void *from, *until; uint32_t *index; void *calls; uint32_t zeros, flags; } blocks;

#define WINDOWS(result) __declspec(dllimport) result
WINDOWS(void) AcquireSRWLockExclusive(place *);
WINDOWS(void) ReleaseSRWLockExclusive(place *);
WINDOWS(int) SleepConditionVariableSRW(place *, place *, uint32_t, uint32_t);
WINDOWS(void) WakeAllConditionVariable(place *);
WINDOWS(void *) CreateThread(void *, size_t, uint32_t (*)(void *), void *, uint32_t, void *);
WINDOWS(uint32_t) WaitForSingleObject(void *, uint32_t);
WINDOWS(int) CloseHandle(void *);
WINDOWS(int) SwitchToThread(void);
WINDOWS(int) QueryPerformanceCounter(uint64_t *);
WINDOWS(int) QueryPerformanceFrequency(uint64_t *);
WINDOWS(void) WakeByAddressAll(void *);
WINDOWS(void) RtlCaptureContext(void *);
WINDOWS(int) FlsFree(uint32_t);
WINDOWS(void *) AddVectoredExceptionHandler(uint32_t, int32_t (*)(faults *));
WINDOWS(uint32_t) RemoveVectoredExceptionHandler(void *);
WINDOWS(size_t) VirtualQuery(const void *, region *, size_t);
WINDOWS(void *) VirtualAlloc(void *, size_t, uint32_t, uint32_t);
