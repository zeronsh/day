#!/bin/sh
set -e
cd "$(dirname "$0")/../.."
ng=${QUICKJS_NG:-${DAY_ENGINES:-$HOME/.cache/day-engines}/quickjs-ng}
headers=${QUICKJS_HEADERS:?set it to the folder with quickjs.h and quickjs-atom.h of the QuickJS version the layer stands in for}
out=$PWD/build/host; mkdir -p "$out/ng"
if [ -z "$SKIP_BUILD" ]; then
  DAY_HOST_STATS=true ./build.sh lib "$out/lib" & builds=$!
  DAY_HOST_STATS=true ./build.sh quickjs "$out/layer-lib" & builds="$builds $!"
  cp "$ng"/*.c "$ng"/*.h "$out/ng/"
  python3 - "$out/ng/quickjs.c" <<'P'
import sys
path = sys.argv[1]
text = open(path).read()
head = "void JS_RunGC(JSRuntime *rt)\n{"
assert text.count(head) == 1
text = text.replace(head, """#include <time.h>
static uint64_t host_gc[3];
static void run_gc(JSRuntime *rt);
void host_gc_stats(void *rt, uint64_t *count, uint64_t *total, uint64_t *longest) { *count = host_gc[0]; *total = host_gc[1]; *longest = host_gc[2]; }
void JS_RunGC(JSRuntime *rt)
{
    struct timespec a, b;
    clock_gettime(CLOCK_MONOTONIC, &a);
    run_gc(rt);
    clock_gettime(CLOCK_MONOTONIC, &b);
    uint64_t ns = (uint64_t)(b.tv_sec - a.tv_sec) * 1000000000u + (uint64_t)b.tv_nsec - (uint64_t)a.tv_nsec;
    host_gc[0]++;
    host_gc[1] += ns;
    if (ns > host_gc[2]) host_gc[2] = ns;
}
static void run_gc(JSRuntime *rt)
{""")
open(path, "w").write(text)
P
  for f in quickjs libregexp libunicode dtoa; do
    clang -O3 -DNDEBUG -std=gnu11 -DQUICKJS_NG_BUILD -D_GNU_SOURCE -funsigned-char -w ${QUICKJS_FLAGS:-} -c "$out/ng/$f.c" -o "$out/$f.o" & builds="$builds $!"
  done
  for b in $builds; do wait $b; done
  host="clang -O2 -DHOST_STATS bench/host/host.c"; libs="-lm -ldl -lpthread"
  $host -DHOST_DAY -Iinclude "$out/lib/libday.a" $libs -o "$out/day"
  $host -I"$headers" "$out/layer-lib/libquickjs.a" $libs -o "$out/layer"
  $host -I"$out/ng" "$out/quickjs.o" "$out/libregexp.o" "$out/libunicode.o" "$out/dtoa.o" $libs -o "$out/quickjs-ng"
  [ -z "$FORK_OBJECTS" ] || $host -UHOST_STATS -I"$headers" "$FORK_OBJECTS"/*.o $libs -o "$out/quickjs-fork"
fi
exec python3 bench/host/report.py "$out" "$@"
