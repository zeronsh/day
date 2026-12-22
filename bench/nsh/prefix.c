#include <stddef.h>
#define ALIAS(type, name, parameters, arguments) type name parameters; type qjsjit_##name parameters { return name arguments; }
#define ALIAS_VOID(name, parameters, arguments) void name parameters; void qjsjit_##name parameters { name arguments; }
ALIAS(void *, js_calloc_rt, (void *rt, size_t n, size_t s), (rt, n, s))
ALIAS(void *, js_malloc_rt, (void *rt, size_t s), (rt, s))
ALIAS_VOID(js_free_rt, (void *rt, void *p), (rt, p))
ALIAS(void *, js_realloc_rt, (void *rt, void *p, size_t s), (rt, p, s))
ALIAS(size_t, js_malloc_usable_size_rt, (void *rt, const void *p), (rt, p))
ALIAS(void *, js_mallocz_rt, (void *rt, size_t s), (rt, s))
ALIAS(void *, js_calloc, (void *c, size_t n, size_t s), (c, n, s))
ALIAS(void *, js_malloc, (void *c, size_t s), (c, s))
ALIAS_VOID(js_free, (void *c, void *p), (c, p))
ALIAS(void *, js_realloc, (void *c, void *p, size_t s), (c, p, s))
ALIAS(size_t, js_malloc_usable_size, (void *c, const void *p), (c, p))
ALIAS(void *, js_mallocz, (void *c, size_t s), (c, s))
ALIAS(char *, js_strdup, (void *c, const char *s), (c, s))
ALIAS(char *, js_strndup, (void *c, const char *s, size_t n), (c, s, n))
