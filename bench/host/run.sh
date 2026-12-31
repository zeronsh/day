#!/bin/sh
set -e
cd "$(dirname "$0")/../.."
ng=${QUICKJS_NG:-${DAY_ENGINES:-$HOME/.cache/day-engines}/quickjs-ng}
out=$PWD/build/host; mkdir -p "$out/ng"
if [ -z "$SKIP_BUILD" ]; then
  rm -rf "$out/tree"; mkdir -p "$out/tree"; cp -R build.sh src engine tools dream.toml "$out/tree"
  cat >> "$out/tree/src/library.dream" <<'D'

use day.embed.vm_at

pub foreign fn day_collections(home: usize, told: usize) {
    let stats = vm_at(home).heap.stats
    let words = [stats.minor as u64 + stats.major as u64, stats.nanos, stats.longest]
    for i in 0..3 { raw.store(told as u64 + i as u64 * 8, words[i]) }
}
D
  "$out/tree/build.sh" lib "$out/lib" & builds=$!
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
void collections(uint64_t *told) { memcpy(told, host_gc, sizeof host_gc); }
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
  host="clang -O2 bench/host/host.c"; libs="-lm -ldl -lpthread"
  $host -DHOST_DAY -Iinclude "$out/lib/libday.a" $libs -o "$out/day"
  $host -I"$out/ng" "$out/quickjs.o" "$out/libregexp.o" "$out/libunicode.o" "$out/dtoa.o" $libs -o "$out/quickjs-ng"
fi
exec python3 bench/host/report.py "$out" "$@"
