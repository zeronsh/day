#include <math.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <time.h>
#ifdef __APPLE__
#include <mach/mach.h>
#else
#include <unistd.h>
#endif

typedef struct Node Node;
static void node_release(Node *node);
static uint64_t gc_count, gc_ns, gc_longest;

#ifdef HOST_DAY
#include "day.h"
typedef day_vm *C;
typedef day_value V;
typedef day_ref R;
static void finalize_node(void *data) { node_release(data); }
static const day_class node_class = {finalize_node};
#define DROP(c, v) ((void)0)
#define FUNCTION(name)                                                                      \
	static inline V name##_body(C c, V self, int argc, const V *argv);                        \
	static V name(C c, const day_arguments *a) { return name##_body(c, a->self, (int)a->count, a->values); } \
	static inline V name##_body(C c, V self, int argc, const V *argv)
#define UNDEFINED day_undefined()
static inline V number(C c, double d) { return day_number(d); }
static inline V string(C c, const char *s, size_t n) { return day_string(c, s, n); }
static inline double to_number(C c, V v) { double d = 0; day_to_number(c, v, &d); return d; }
static inline const char *to_text(C c, V v, size_t *n) { return day_to_string(c, v, n); }
#define DROP_TEXT(c, s) ((void)0)
static inline Node *node_of(C c, V v) { return day_host_data(c, v, &node_class); }
static inline R hold(C c, V v) { return day_hold(c, v); }
static inline void drop_ref(C c, R r) { day_drop(c, r); }
static V proto;
static R proto_ref;
static inline V wrap(C c, Node *node) { return day_host_object(c, &node_class, node, day_held(c, proto_ref)); }
static inline V object(C c) { return day_object(c); }
static inline void put(C c, V o, const char *name, V v) { day_set(c, o, name, v); }
static void fail(C c) {
	V e = day_take_exception(c);
	const char *s = day_inspect(c, e, 0);
	fprintf(stderr, "script failed: %s\n", s ? s : "?");
	exit(1);
}
static inline void call(C c, R fn, int argc, V *argv) {
	V r = day_call(c, day_held(c, fn), day_undefined(), argv, argc);
	if (day_typeof(c, r) == DAY_EXCEPTION) fail(c);
}
#define SCOPE(c) day_scope scope = day_open_scope(c)
#define SCOPE_END(c) day_close_scope(c, scope, day_undefined())
#define VISIT(c) day_vm *outer = day_enter(c)
#define VISIT_END(c) day_leave(c, outer)
typedef struct { const char *name; day_callback fn; int length; } Method;
static C engine_new(void) { return day_new(); }
static void engine_free(C c) { day_free(c); }
static void collect(C c) { day_collect(c); }
static void bind(C c, V o, const char *name, day_callback fn, int length) { day_set(c, o, name, day_function(c, name, length, fn, 0, 0)); }
static void bind_getter(C c, V o, const char *name, day_callback fn) {
	day_define_accessor(c, o, day_string(c, name, strlen(name)), day_function(c, name, 0, fn, 0, 0), day_undefined(), DAY_ENUMERABLE | DAY_CONFIGURABLE);
}
static V global_of(C c) { return day_global(c); }
static R evaluate(C c, const char *name, const char *s) {
	V r = day_eval(c, name, s, strlen(s));
	if (day_typeof(c, r) == DAY_EXCEPTION) fail(c);
	return day_hold(c, r);
}
static void proto_set(C c, V v) { proto_ref = day_hold(c, v); }
static void proto_drop(C c) { day_drop(c, proto_ref); }
static void external(C c, ptrdiff_t change) { day_adjust_memory(c, change); }
#else
#include "quickjs.h"
#define VISIT(c) ((void)0)
#define VISIT_END(c) ((void)0)
typedef JSContext *C;
typedef JSValue V;
typedef JSValue R;
static JSRuntime *rt;
static JSClassID node_id;
static void finalize_node(JSRuntime *r, JSValueConst v) { Node *n = JS_GetOpaque(v, node_id); if (n) node_release(n); }
#define DROP(c, v) JS_FreeValue(c, v)
#define FUNCTION(name) static V name(C c, JSValueConst self, int argc, JSValueConst *argv)
#define UNDEFINED JS_UNDEFINED
static inline V number(C c, double d) { return JS_NewNumber(c, d); }
static inline V string(C c, const char *s, size_t n) { return JS_NewStringLen(c, s, n); }
static inline double to_number(C c, V v) { double d = 0; JS_ToFloat64(c, &d, v); return d; }
static inline const char *to_text(C c, V v, size_t *n) { return JS_ToCStringLen(c, n, v); }
#define DROP_TEXT(c, s) JS_FreeCString(c, s)
static inline Node *node_of(C c, V v) { return JS_GetOpaque(v, node_id); }
static inline R hold(C c, V v) { return JS_DupValue(c, v); }
static inline void drop_ref(C c, R r) { JS_FreeValue(c, r); }
static inline V wrap(C c, Node *node) { V o = JS_NewObjectClass(c, node_id); JS_SetOpaque(o, node); return o; }
static inline V object(C c) { return JS_NewObject(c); }
static inline void put(C c, V o, const char *name, V v) { JS_SetPropertyStr(c, o, name, v); }
static void fail(C c) {
	V e = JS_GetException(c);
	const char *s = JS_ToCString(c, e);
	fprintf(stderr, "script failed: %s\n", s ? s : "?");
	exit(1);
}
static inline void call(C c, R fn, int argc, V *argv) {
	V r = JS_Call(c, fn, JS_UNDEFINED, argc, argv);
	if (JS_IsException(r)) fail(c);
	JS_FreeValue(c, r);
}
#define SCOPE(c) ((void)0)
#define SCOPE_END(c) ((void)0)
static C engine_new(void) {
	rt = JS_NewRuntime();
	C c = JS_NewContext(rt);
	JSClassDef def = {"Node", .finalizer = finalize_node};
	JS_NewClassID(rt, &node_id);
	JS_NewClass(rt, node_id, &def);
	return c;
}
static void engine_free(C c) { JS_FreeContext(c); JS_FreeRuntime(rt); }
static void collect(C c) { JS_RunGC(rt); }
static void bind(C c, V o, const char *name, JSCFunction *fn, int length) { JS_SetPropertyStr(c, o, name, JS_NewCFunction(c, fn, name, length)); }
static void bind_getter(C c, V o, const char *name, JSCFunction *fn) {
	JSAtom a = JS_NewAtom(c, name);
	JS_DefinePropertyGetSet(c, o, a, JS_NewCFunction(c, fn, name, 0), JS_UNDEFINED, JS_PROP_ENUMERABLE | JS_PROP_CONFIGURABLE);
	JS_FreeAtom(c, a);
}
static V global_of(C c) { return JS_GetGlobalObject(c); }
static R evaluate(C c, const char *name, const char *s) {
	V r = JS_Eval(c, s, strlen(s), name, JS_EVAL_TYPE_GLOBAL);
	if (JS_IsException(r)) fail(c);
	return r;
}
static void proto_set(C c, V v) { JS_SetClassProto(c, node_id, v); }
static void proto_drop(C c) {}
static void external(C c, ptrdiff_t change) {}
#endif

static uint64_t now(void) {
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return (uint64_t)t.tv_sec * 1000000000u + (uint64_t)t.tv_nsec;
}

static uint64_t ticks(void) {
#ifdef __x86_64__
	return __builtin_ia32_rdtsc();
#else
	uint64_t t;
	__asm__ volatile("mrs %0, cntvct_el0" : "=r"(t));
	return t;
#endif
}

void host_gc_ran(uint64_t ns) {
	gc_count++;
	gc_ns += ns;
	if (ns > gc_longest) gc_longest = ns;
}
#ifdef HOST_STATS
void host_gc_stats(void *engine, uint64_t *count, uint64_t *total, uint64_t *longest);
static void gc_sample(C c) {
#ifdef HOST_DAY
	host_gc_stats(c, &gc_count, &gc_ns, &gc_longest);
#else
	host_gc_stats(rt, &gc_count, &gc_ns, &gc_longest);
#endif
}
#else
static void gc_sample(C c) {}
#endif

enum { STYLES = 12 };
struct Node {
	int refs, kind, count, room, has_handler;
	Node *parent, **children;
	double style[STYLES], width, height;
	char *text;
	size_t text_size, image_size;
	char *image;
	uint64_t unused_at;
	int unused_frame;
	R handler;
};

static C engine;
static Node *root;
static int live_nodes, peak_nodes, frame_index, split, tell;
static size_t image_bytes, image_peak;
static uint64_t host_ticks, host_calls, script_calls;
static double *delays, *delay_frames;
static int delay_count, delay_room;

#define HOST_BEGIN uint64_t begun = split ? ticks() : 0
#define HOST_END do { if (split) { host_ticks += ticks() - begun; host_calls++; } } while (0)

static void node_release(Node *node) {
	if (--node->refs > 0) return;
	for (int i = 0; i < node->count; i++) {
		node->children[i]->parent = 0;
		node_release(node->children[i]);
	}
	if (node->image) {
		image_bytes -= node->image_size;
		if (tell) external(engine, -(ptrdiff_t)node->image_size);
		free(node->image);
		if (node->unused_at) {
			if (delay_count == delay_room) {
				delay_room = delay_room ? delay_room * 2 : 1024;
				delays = realloc(delays, sizeof *delays * delay_room);
				delay_frames = realloc(delay_frames, sizeof *delay_frames * delay_room);
			}
			delay_frames[delay_count] = frame_index - node->unused_frame;
			delays[delay_count++] = (now() - node->unused_at) / 1e6;
		}
	}
	free(node->children);
	free(node->text);
	free(node);
	live_nodes--;
}

static Node *node_new(int kind) {
	Node *node = calloc(1, sizeof *node);
	node->refs = 1;
	node->kind = kind;
	if (++live_nodes > peak_nodes) peak_nodes = live_nodes;
	return node;
}

static void node_silence(Node *node) {
	if (node->has_handler) {
		node->has_handler = 0;
		drop_ref(engine, node->handler);
	}
	for (int i = 0; i < node->count; i++) node_silence(node->children[i]);
}

FUNCTION(create) {
	int kind = argc > 0 ? (int)to_number(c, argv[0]) : 0;
	HOST_BEGIN;
	Node *node = node_new(kind);
	HOST_END;
	return wrap(c, node);
}

FUNCTION(root_node) {
	root->refs++;
	return wrap(c, root);
}

static void insert_at(Node *parent, Node *child, int at) {
	if (parent->count == parent->room) {
		parent->room = parent->room ? parent->room * 2 : 4;
		parent->children = realloc(parent->children, sizeof *parent->children * parent->room);
	}
	memmove(parent->children + at + 1, parent->children + at, sizeof *parent->children * (parent->count - at));
	parent->children[at] = child;
	parent->count++;
	child->parent = parent;
	child->refs++;
}

FUNCTION(append) {
	Node *parent = node_of(c, self), *child = node_of(c, argv[0]);
	HOST_BEGIN;
	insert_at(parent, child, parent->count);
	HOST_END;
	return UNDEFINED;
}

FUNCTION(remove_child) {
	Node *parent = node_of(c, self), *child = node_of(c, argv[0]);
	HOST_BEGIN;
	int at = 0;
	while (at < parent->count && parent->children[at] != child) at++;
	if (at < parent->count) {
		memmove(parent->children + at, parent->children + at + 1, sizeof *parent->children * (parent->count - at - 1));
		parent->count--;
		child->parent = 0;
		HOST_END;
		node_silence(child);
		node_release(child);
	}
	return UNDEFINED;
}

FUNCTION(clear) {
	Node *parent = node_of(c, self);
	for (int i = 0; i < parent->count; i++) {
		parent->children[i]->parent = 0;
		node_silence(parent->children[i]);
		node_release(parent->children[i]);
	}
	parent->count = 0;
	return UNDEFINED;
}

FUNCTION(set_style) {
	Node *node = node_of(c, self);
	int key = (int)to_number(c, argv[0]);
	double value = to_number(c, argv[1]);
	HOST_BEGIN;
	node->style[(unsigned)key % STYLES] = value;
	HOST_END;
	return UNDEFINED;
}

FUNCTION(get_style) {
	Node *node = node_of(c, self);
	return number(c, node->style[(unsigned)to_number(c, argv[0]) % STYLES]);
}

FUNCTION(get_width) { return number(c, node_of(c, self)->width); }

FUNCTION(set_text) {
	Node *node = node_of(c, self);
	size_t n;
	const char *text = to_text(c, argv[0], &n);
	HOST_BEGIN;
	if (n + 1 > node->text_size) {
		node->text_size = n + 17;
		node->text = realloc(node->text, node->text_size);
	}
	memcpy(node->text, text, n + 1);
	HOST_END;
	DROP_TEXT(c, text);
	return UNDEFINED;
}

FUNCTION(on) {
	Node *node = node_of(c, self);
	if (node->has_handler) drop_ref(c, node->handler);
	node->handler = hold(c, argv[0]);
	node->has_handler = 1;
	return UNDEFINED;
}

FUNCTION(set_props) {
	Node *node = node_of(c, self);
	static const char *const names[] = {"left", "top", "width", "height", "color", "opacity"};
	for (int i = 0; i < 6; i++) {
#ifdef HOST_DAY
		V v = day_get(c, argv[0], names[i]);
#else
		V v = JS_GetPropertyStr(c, argv[0], names[i]);
#endif
		node->style[i] = to_number(c, v);
		DROP(c, v);
	}
	return UNDEFINED;
}

FUNCTION(load_image) {
	Node *node = node_new(9);
	node->image_size = (size_t)to_number(c, argv[0]);
	HOST_BEGIN;
	node->image = malloc(node->image_size);
	memset(node->image, frame_index, node->image_size);
	image_bytes += node->image_size;
	if (image_bytes > image_peak) image_peak = image_bytes;
	HOST_END;
	if (tell) external(c, (ptrdiff_t)node->image_size);
	return wrap(c, node);
}

FUNCTION(last_use) {
	Node *node = node_of(c, self);
	node->unused_at = now();
	node->unused_frame = frame_index;
	return UNDEFINED;
}

static double layout(Node *node, double x) {
	double w = node->style[2], h = node->style[3];
	if (node->text) w += strlen(node->text) * 7.0;
	for (int i = 0; i < node->count; i++) {
		w = fmax(w, layout(node->children[i], x + node->style[0]));
		h += node->children[i]->height;
	}
	node->width = w;
	node->height = h;
	return w;
}

static Node *handlers[512];
static int handler_count;
static void find_handlers(Node *node) {
	if (node->has_handler && handler_count < 512) handlers[handler_count++] = node;
	for (int i = 0; i < node->count && handler_count < 512; i++) find_handlers(node->children[i]);
}

static void events(C c, int count) {
	handler_count = 0;
	uint64_t begun = split ? ticks() : 0;
	find_handlers(root);
	if (split) host_ticks += ticks() - begun;
	if (!handler_count) return;
	for (int i = 0; i < count; i++) {
		Node *node = handlers[(unsigned)(i * 7 + frame_index) % handler_count];
		if (!node->has_handler) continue;
		SCOPE(c);
		V event = object(c);
		put(c, event, "type", string(c, "press", 5));
		put(c, event, "x", number(c, i * 0.5));
		put(c, event, "y", number(c, frame_index));
		call(c, node->handler, 1, &event);
		DROP(c, event);
		SCOPE_END(c);
		script_calls++;
	}
}

static int by_value(const void *a, const void *b) {
	double x = *(const double *)a, y = *(const double *)b;
	return (x > y) - (x < y);
}
static double at(double *sorted, int n, double q) { return n ? sorted[(int)fmin(n - 1, floor(q * n))] : 0; }

static double resident(void) {
#ifdef __APPLE__
	mach_task_basic_info_data_t info;
	mach_msg_type_number_t n = MACH_TASK_BASIC_INFO_COUNT;
	task_info(mach_task_self(), MACH_TASK_BASIC_INFO, (task_info_t)&info, &n);
	return info.resident_size / 1048576.0;
#else
	long pages = 0;
	FILE *f = fopen("/proc/self/statm", "r");
	if (fscanf(f, "%*d %ld", &pages) != 1) pages = 0;
	fclose(f);
	return pages * (double)sysconf(_SC_PAGESIZE) / 1048576.0;
#endif
}

static double peak_resident(void) {
#ifdef __APPLE__
	struct rusage u;
	getrusage(RUSAGE_SELF, &u);
	return u.ru_maxrss / 1048576.0;
#else
	char line[256];
	long kb = 0;
	FILE *f = fopen("/proc/self/status", "r");
	while (fgets(line, sizeof line, f)) if (sscanf(line, "VmHWM: %ld", &kb) == 1) break;
	fclose(f);
	return kb / 1024.0;
#endif
}

static char *read_file(const char *path) {
	FILE *f = fopen(path, "rb");
	if (!f) { perror(path); exit(1); }
	fseek(f, 0, SEEK_END);
	long n = ftell(f);
	rewind(f);
	char *s = malloc(n + 1);
	s[fread(s, 1, n, f)] = 0;
	fclose(f);
	return s;
}

int main(int argc, char **argv) {
	if (argc < 4) { fprintf(stderr, "usage: host script.js scenario frames [split] [tell] [events] [collect-every]\n"); return 2; }
	int frames = atoi(argv[3]), warm = frames / 10;
	split = argc > 4 && atoi(argv[4]);
	tell = argc > 5 && atoi(argv[5]);
	int event_count = argc > 6 ? atoi(argv[6]) : 50;
	int collect_every = argc > 7 ? atoi(argv[7]) : 0;
	char *source = read_file(argv[1]);
	uint64_t started = now();
	C c = engine = engine_new();
	root = node_new(0);
	R scenario;
	{
		SCOPE(c);
		V p = object(c), g = global_of(c);
		bind(c, p, "append", append, 1);
		bind(c, p, "remove", remove_child, 1);
		bind(c, p, "clear", clear, 0);
		bind(c, p, "style", set_style, 2);
		bind(c, p, "styleOf", get_style, 1);
		bind(c, p, "text", set_text, 1);
		bind(c, p, "on", on, 1);
		bind(c, p, "props", set_props, 1);
		bind(c, p, "lastUse", last_use, 0);
		bind_getter(c, p, "width", get_width);
		proto_set(c, p);
		bind(c, g, "create", create, 1);
		bind(c, g, "root", root_node, 0);
		bind(c, g, "loadImage", load_image, 1);
		put(c, g, "scenario", string(c, argv[2], strlen(argv[2])));
		scenario = evaluate(c, "app.js", source);
		DROP(c, g);
		SCOPE_END(c);
	}
	double ready = (now() - started) / 1e6;
	double *times = malloc(sizeof *times * frames), *pauses = malloc(sizeof *pauses * frames);
	double engine_ns = 0, host_ns = 0;
	int over_8 = 0, over_16 = 0, gc_over = 0, gc_frames = 0;
	double worst_pause = 0;
	uint64_t gc_seen = 0, tick_from = 0, ns_from = 0;
	double total = 0;
	for (frame_index = -warm; frame_index < frames; frame_index++) {
		if (frame_index == 0) {
			host_ticks = host_calls = script_calls = 0;
			gc_sample(c);
			gc_seen = gc_ns;
			tick_from = ticks();
			ns_from = now();
		}
		gc_sample(c);
		uint64_t gc_before = gc_ns, begun = now();
		VISIT(c);
		SCOPE(c);
		V arg = number(c, frame_index < 0 ? frame_index + 100000 : frame_index);
		call(c, scenario, 1, &arg);
		SCOPE_END(c);
		events(c, event_count);
		uint64_t layout_from = split ? ticks() : 0;
		layout(root, 0);
		if (split) host_ticks += ticks() - layout_from;
		if (collect_every && frame_index % collect_every == 0) collect(c);
		VISIT_END(c);
		uint64_t spent = now() - begun;
		gc_sample(c);
		double pause = (gc_ns - gc_before) / 1e6;
		if (frame_index < 0) continue;
		times[frame_index] = spent / 1e6;
		total += spent / 1e6;
		pauses[frame_index] = pause;
		if (pause > 0) gc_frames++;
		if (pause > worst_pause) worst_pause = pause;
		if (times[frame_index] > 1000 / 120.0) { over_8++; if (times[frame_index] - pause <= 1000 / 120.0) gc_over++; }
		if (times[frame_index] > 1000 / 60.0) over_16++;
	}
	double tick_ns = (double)(now() - ns_from) / (double)(ticks() - tick_from);
	uint64_t cost_from = ticks(), sink = 0;
	for (int i = 0; i < 100000; i++) sink += ticks();
	double tick_cost = (double)(ticks() - cost_from) / 100000 + (sink == 1);
	host_ns = split ? (host_ticks - host_calls * tick_cost) * tick_ns : 0;
	engine_ns = total * 1e6 - host_ns;
	double running = resident(), peak = peak_resident();
	double gc_total = (gc_ns - gc_seen) / 1e6;
	int nodes_running = live_nodes;
	size_t images_running = image_bytes;
	int pending = delay_count;
	uint64_t collect_from = now();
	collect(c);
	double collect_ms = (now() - collect_from) / 1e6;
	double settled = resident();
	int nodes_settled = live_nodes;
	qsort(times, frames, sizeof *times, by_value);
	qsort(delays, pending, sizeof *delays, by_value);
	qsort(delay_frames, pending, sizeof *delay_frames, by_value);
	printf("{\"ready\":%.3f,\"p50\":%.4f,\"p99\":%.4f,\"worst\":%.4f,\"mean\":%.4f,\"host\":%.4f,\"engine\":%.4f,\"events\":%.0f,", ready, at(times, frames, .5), at(times, frames, .99), times[frames - 1], total / frames, host_ns / 1e6 / frames, engine_ns / 1e6 / frames, (double)script_calls / frames);
	printf("\"peak\":%.1f,\"running\":%.1f,\"settled\":%.1f,\"over8\":%d,\"over16\":%d,", peak, running, settled, over_8, over_16);
	printf("\"gcFrames\":%d,\"gcTotal\":%.3f,\"gcWorst\":%.3f,\"gcOver8\":%d,\"collect\":%.3f,", gc_frames, gc_total, worst_pause, gc_over, collect_ms);
	printf("\"nodes\":%d,\"nodesPeak\":%d,\"nodesSettled\":%d,", nodes_running, peak_nodes, nodes_settled);
	printf("\"imagesPeak\":%.1f,\"images\":%.1f,\"delays\":%d,\"delay50\":%.2f,\"delay99\":%.2f,\"delayMax\":%.2f,\"delayFrames50\":%.0f,\"delayFramesMax\":%.0f}\n", image_peak / 1048576.0, images_running / 1048576.0, pending, at(delays, pending, .5), at(delays, pending, .99), pending ? delays[pending - 1] : 0, at(delay_frames, pending, .5), pending ? delay_frames[pending - 1] : 0);
	node_silence(root);
	drop_ref(c, scenario);
	proto_drop(c);
	engine_free(c);
	tell = 0;
	node_release(root);
	free(source);
	free(times);
	free(pauses);
	free(delays);
	free(delay_frames);
	return live_nodes != 0;
}
