#!/bin/sh
set -e
cd "$(dirname "$0")/.."
[ "$(uname)" = Linux ] || { echo "faults: Linux only"; exit 0; }
export ASAN_OPTIONS=detect_stack_use_after_return=0:detect_leaks=0
work=build/faults; jobs=$(getconf _NPROCESSORS_ONLN); shards=8
variants=${1:-"lib tiny asan stress"}; seconds=${2:-20}; seed=${3:-1}
rm -rf "$work"; mkdir -p "$work/limits" "$work/packages"

small="-define:DAY_FIRST_BLOCKS=512 -define:DAY_GROW_BLOCKS=512"
wrap="-Wl,--wrap=malloc,--wrap=calloc,--wrap=realloc,--wrap=free,--wrap=mmap,--wrap=munmap,--wrap=pthread_create"
library() {
  case $1 in
    lib)    ./build.sh lib "$work/$1" ;;
    tiny)   DAY_DEFINES=$small ./build.sh lib "$work/$1" ;;
    asan)   DAY_DEFINES=$small ./build.sh lib-asan "$work/$1"; flags="-fsanitize=address" ;;
    stress) DAY_DEFINES=$small DAY_GC_STRESS=400 ./build.sh lib-stress "$work/$1" ;;
  esac
  for t in faults/sweep embed/chaos; do
    clang -D_GNU_SOURCE -DFAULTS -g -O1 $flags -Wall -Wextra -Werror -Iinclude "tests/$t.c" "$work/$1/libday.a" $wrap -lm -ldl -lpthread -o "$work/$1-$(basename $t)"
  done
}
for v in $variants; do library "$v" & done; wait
python3 tests/heap_limit.py --write "$work/limits"
node tests/packages/run.mjs --bench "$work/packages" > "$work/packages.log" 2>&1 || echo "faults: no packages, run tests/packages/fetch.mjs to sweep them"

for v in $variants; do
  echo "$v create 0"
  case $v in asan) kinds="corpus saved packages chaos" ;; stress) kinds="corpus saved chaos" ;; *) kinds="corpus saved packages limits chaos" ;; esac
  i=0; while [ $i -lt $shards ]; do
    for kind in $kinds; do echo "$v $kind $i"; done
    i=$((i + 1))
  done
done > "$work/list"
cat > "$work/run.sh" <<R
v=\$1; kind=\$2; i=\$3; log="$work/\$v-\$kind-\$i.log"; status=0
export SEED=\$(($seed * 100 + i))
pick() { ls "\$@" | awk "NR % $shards == \$i"; }
case \$kind in
  create)   set -- "$work/\$v-sweep" $seconds create ;;
  corpus)   set -- "$work/\$v-sweep" $seconds tests/faults/work.js \$(pick tests/smoke/*.js tests/builtins/*.js tests/semantics/*.js tests/modules/*.mjs | grep -v heap_limit) ;;
  saved)    export SAVED=1; set -- "$work/\$v-sweep" $seconds \$(pick tests/smoke/*.js tests/builtins/*.js tests/semantics/*.js tests/modules/*.mjs | grep -v heap_limit) ;;
  packages) set -- "$work/\$v-sweep" $seconds \$(find $work/packages -name '*.js' | sort | awk "NR % $shards == \$i") ;;
  limits)   export LIMITS=2; set -- "$work/\$v-sweep" $seconds \$(pick $work/limits/*.js) ;;
  chaos)    set -- "$work/\$v-chaos" \$SEED ${seconds}000 ;;
esac
[ \$# -gt 2 ] || { echo "ok \$v \$kind \$i nothing to run"; exit 0; }
timeout \$(($seconds * 4 + 60)) "\$@" > "\$log" 2>&1 || status=\$?
[ \$status -eq 0 ] && echo "ok \$v \$kind \$i \$(tail -1 "\$log")" || { echo "FAILED \$v \$kind \$i (\$status)"; tail -20 "\$log"; exit 1; }
R
if xargs -P "$jobs" -I{} sh -c "sh $work/run.sh {}" < "$work/list" > "$work/results"; then status=0; else status=1; fi
grep -v '^ok' "$work/results" || true
echo "faults: $(grep -c '^ok' "$work/results") passed, $(grep -c '^FAILED' "$work/results" || true) failed"
exit $status
