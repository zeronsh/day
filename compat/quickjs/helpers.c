#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#if !defined(_WIN32) && !defined(__wasm__)
#include <sys/mman.h>
#include <unistd.h>
#endif
#ifdef __APPLE__
#include <mach/mach.h>
#include <malloc/malloc.h>
#elif defined(__linux__)
#include <fcntl.h>
#include <stdlib.h>
#ifdef __GLIBC__
#include <malloc.h>
#endif
#endif

typedef struct { uint64_t u; int64_t tag; } JSValue;
typedef struct JSContext JSContext;
enum { PLAIN, TYPE, RANGE, SYNTAX, REFERENCE, INTERNAL, DOM };

JSValue day_quickjs_error(JSContext *ctx, int kind, const char *name, const char *text, bool throws);

static const char *const atoms[] = {
    0,
#define DEF(name, text) text,
#include "quickjs-atom.h"
#undef DEF
    0,
};

const char *day_quickjs_atom(int index) { return atoms[index]; }

#define ERROR(function, kind, throws)                              \
    JSValue function(JSContext *ctx, const char *format, ...) {    \
        char text[1024];                                           \
        va_list args;                                              \
        va_start(args, format);                                    \
        vsnprintf(text, sizeof text, format, args);                \
        va_end(args);                                              \
        return day_quickjs_error(ctx, kind, 0, text, throws);      \
    }

ERROR(JS_NewInternalError, INTERNAL, false)
ERROR(JS_NewPlainError, PLAIN, false)
ERROR(JS_NewRangeError, RANGE, false)
ERROR(JS_NewReferenceError, REFERENCE, false)
ERROR(JS_NewSyntaxError, SYNTAX, false)
ERROR(JS_NewTypeError, TYPE, false)
ERROR(JS_ThrowInternalError, INTERNAL, true)
ERROR(JS_ThrowPlainError, PLAIN, true)
ERROR(JS_ThrowRangeError, RANGE, true)
ERROR(JS_ThrowReferenceError, REFERENCE, true)
ERROR(JS_ThrowSyntaxError, SYNTAX, true)
ERROR(JS_ThrowTypeError, TYPE, true)

JSValue JS_ThrowDOMException(JSContext *ctx, const char *name, const char *format, ...) {
    char text[1024];
    va_list args;
    va_start(args, format);
    vsnprintf(text, sizeof text, format, args);
    va_end(args);
    return day_quickjs_error(ctx, DOM, name, text, true);
}

void day_quickjs_unback(void *from, size_t size) {
#if !defined(_WIN32) && !defined(__wasm__) && defined(MADV_DONTNEED)
    uintptr_t page = (uintptr_t)sysconf(_SC_PAGESIZE);
    uintptr_t low = ((uintptr_t)from + page - 1) & ~(page - 1), high = ((uintptr_t)from + size) & ~(page - 1);
    if (low >= high) return;
#ifdef __APPLE__
    madvise((void *)low, high - low, MADV_FREE);
#else
    madvise((void *)low, high - low, MADV_DONTNEED);
#endif
#endif
}

size_t day_quickjs_memory(void) {
#ifdef __APPLE__
    struct mach_task_basic_info info;
    mach_msg_type_number_t count = MACH_TASK_BASIC_INFO_COUNT;
    if (task_info(mach_task_self(), MACH_TASK_BASIC_INFO, (task_info_t)&info, &count) != KERN_SUCCESS) return 0;
    malloc_statistics_t heap;
    malloc_zone_statistics(NULL, &heap);
    size_t spare = heap.size_allocated - heap.size_in_use;
    return info.resident_size > spare ? info.resident_size - spare : 1;
#elif defined(__linux__)
    char text[96];
    int file = open("/proc/self/statm", O_RDONLY | O_CLOEXEC);
    if (file < 0) return 0;
    ssize_t n = read(file, text, sizeof text - 1);
    close(file);
    if (n <= 0) return 0;
    text[n] = 0;
    char *rest;
    strtoul(text, &rest, 10);
    size_t used = strtoul(rest, NULL, 10) * (size_t)sysconf(_SC_PAGESIZE), spare = 0;
#if defined(__GLIBC__) && (__GLIBC__ > 2 || __GLIBC_MINOR__ >= 33)
    spare = mallinfo2().fordblks;
#endif
    return used > spare ? used - spare : 1;
#else
    return 0;
#endif
}

void day_quickjs_unload(void);
__attribute__((destructor)) static void unload(void) { day_quickjs_unload(); }
