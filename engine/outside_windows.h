#include "outside.h"

typedef struct place { void *p; } place;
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
WINDOWS(int) VirtualFree(void *, size_t, uint32_t);
