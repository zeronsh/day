#!/bin/sh
set -e
cd "$(dirname "$0")/.."
system=$(uname); cc=clang; limits=limits
if [ "$system" = Darwin ]; then
  llvm=$(for d in /opt/homebrew/opt/llvm@22 /usr/local/opt/llvm@22; do [ ! -x $d/bin/llvm-objcopy ] || echo $d/bin; done)
  [ -n "$llvm" ] || { echo "faults: needs llvm-objcopy, brew install llvm@22"; exit 1; }
  cc="$llvm/clang -isysroot $(xcrun --show-sdk-path)"; limits=
fi
export ASAN_OPTIONS=detect_stack_use_after_return=0:detect_leaks=0
work=build/faults; jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN)}; shards=8
case ${DAY_ENGINE:-odin} in dream) usual="lib stress" ;; *) usual="lib tiny asan stress" ;; esac
variants=${1:-$usual}; seconds=${2:-20}; seed=${3:-1}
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
    program="$work/$1-$(basename $t)"
    if [ "$system" = Darwin ]; then
      $cc -DFAULTS -g -O1 $flags -Wall -Wextra -Werror -Iinclude -c "tests/$t.c" -o "$program.o"
      for f in malloc calloc realloc free mmap munmap pthread_create; do echo "___real_$f _$f"; done > "$program.real"
      for f in malloc calloc realloc free mmap munmap pthread_create; do echo "_$f ___wrap_$f"; done > "$program.wrap"
      "$llvm/llvm-objcopy" --redefine-syms="$program.real" "$program.o"
      "$llvm/llvm-objcopy" --redefine-syms="$program.wrap" "$work/$1/libday.a" "$program.a"
      $cc $flags "$program.o" "$program.a" -o "$program"
      continue
    fi
    $cc -D_GNU_SOURCE -DFAULTS -g -O1 $flags -Wall -Wextra -Werror -Iinclude "tests/$t.c" "$work/$1/libday.a" $wrap -lm -ldl -lpthread -o "$program"
  done
}
for v in $variants; do library "$v" & done; wait
python3 tests/heap_limit.py --write "$work/limits"
node tests/packages/run.mjs --bench "$work/packages" > "$work/packages.log" 2>&1 || echo "faults: no packages, run tests/packages/fetch.mjs to sweep them"

for v in $variants; do
  echo "$v create 0"
  case $v in asan) kinds="corpus saved packages chaos" ;; stress) kinds="corpus saved chaos" ;; *) kinds="corpus saved packages $limits chaos" ;; esac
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
  corpus)   export HELD=\$i; set -- "$work/\$v-sweep" $seconds tests/faults/work.js \$(pick tests/smoke/*.js tests/builtins/*.js tests/semantics/*.js tests/modules/*.mjs | grep -v heap_limit) ;;
  saved)    export SAVED=1; set -- "$work/\$v-sweep" $seconds \$(pick tests/smoke/*.js tests/builtins/*.js tests/semantics/*.js tests/modules/*.mjs | grep -v heap_limit) ;;
  packages) export FIRST=14; set -- "$work/\$v-sweep" $seconds \$(find $work/packages -name '*.js' | sort | awk "NR % $shards == \$i") ;;
  limits)   export LIMITS=2; set -- "$work/\$v-sweep" $seconds \$(pick $work/limits/*.js) ;;
  chaos)    set -- "$work/\$v-chaos" \$SEED ${seconds}000 ;;
esac
[ \$# -gt 2 ] || { echo "ok \$v \$kind \$i nothing to run"; exit 0; }
perl -e 'alarm shift; exec @ARGV or exit 127' \$(($seconds * 4 + 180)) "\$@" > "\$log" 2>&1 || status=\$?
[ \$status -eq 0 ] && echo "ok \$v \$kind \$i \$(tail -1 "\$log")" || { echo "FAILED \$v \$kind \$i (\$status)"; tail -20 "\$log"; exit 1; }
R
if xargs -P "$jobs" -I{} sh -c "sh $work/run.sh {}" < "$work/list" > "$work/results"; then status=0; else status=1; fi
grep -v '^ok' "$work/results" || true
echo "faults: $(grep -c '^ok' "$work/results") passed, $(grep -c '^FAILED' "$work/results" || true) failed"
exit $status
