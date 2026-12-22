#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#if !defined(_WIN32) && !defined(__wasm__)
#include <sys/mman.h>
#include <unistd.h>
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
