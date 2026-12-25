#!/bin/sh
set -e
cd "$(dirname "$0")/.."
leaks=1; sdk=; narrow=; more=; [ "$(uname)" != Darwin ] || { leaks=0; sdk="-isysroot $(xcrun --show-sdk-path)"; }
export ASAN_OPTIONS=detect_stack_use_after_return=0:detect_leaks=$leaks
cc=clang; for c in /opt/homebrew/opt/llvm@22/bin/clang /usr/local/opt/llvm@22/bin/clang; do [ ! -x $c ] || cc=$c; done
work=build/embed; jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN)}; shards=8
case ${DAY_ENGINE:-odin} in
  dream) usual="lib shared stress"; hosts=day; narrow=-DNARROW; more=hostile ;;
  *)     usual="lib shared asan tsan stress asan-stress"; hosts="day day-asan day-boundary" ;;
esac
variants=${1:-$usual}
rm -rf "$work"; mkdir -p "$work"

library() {
  case $1 in
    lib)         ./build.sh lib "$work/lib" ;;
    asan)        ./build.sh lib-asan "$work/asan" ;;
    stress)      DAY_GC_STRESS=1 ./build.sh lib-stress "$work/stress" ;;
    tsan)        ./build.sh lib-tsan "$work/tsan" ;;
    asan-stress) DAY_GC_STRESS=1 ./build.sh lib-asan "$work/asan-stress" ;;
  esac
}
programs() {
  from=$1; flags="-O1"
  case $1 in
    shared) from=lib; link="-L$work/lib -lday -Wl,-rpath,$PWD/$work/lib" ;;
    *)      link="$work/$1/libday.a" ;;
  esac
  case $1 in
    asan)        flags="-g -fsanitize=address -DSLACK=1500 -DLOAD=10 -DBUDGET=500" ;;
    tsan)        flags="-g -fsanitize=thread -DSLACK=5000 -DLOAD=10 -DBUDGET=1000 -DSMALL_STACKS=0" ;;
    stress)      flags="-g -DSLACK=5000 -DLOAD=100 -DBUDGET=1000" ;;
    asan-stress) flags="-g -fsanitize=address -DSLACK=8000 -DLOAD=100 -DBUDGET=2000" ;;
  esac
  for t in api interrupt threads together misuse host nested storm chaos sequence saved damaged edges rest $more; do
    $cc $sdk $flags $narrow -Wall -Wextra -Werror -Iinclude "tests/embed/$t.c" $link -lm -ldl -lpthread -o "$work/$1-$t"
  done
  [ "$1$more" != sharedhostile ] || $cc $sdk $flags -Wall -Wextra -Werror -Iinclude -DLIBRARY="\"$(ls "$PWD/$work"/lib/libday.[sd][oy]*)\"" tests/embed/guest.c -ldl -lpthread -lm -o "$work/shared-guest"
}
./build.sh embed "$work/day" &
if [ "$hosts" != day ]; then
  ./build.sh boundary "$work/day-boundary" &
  ./build.sh embed-asan "$work/day-asan" &
  ./build.sh fuzz-image "$work/image" &
fi
for v in $variants; do [ "$v" = shared ] || library "$v" & done; wait
for v in $variants; do programs "$v" & done; wait

{
for h in $hosts; do echo "smoke $h"; done
i=0; while [ "$hosts" != day ] && [ $i -lt $shards ]; do echo "image $((i * 150)) 150"; i=$((i + 1)); done
for v in $variants; do
  [ "$v$more" != sharedhostile ] || echo shared-guest
  for t in api misuse threads together host interrupt saved edges rest $more; do [ "$v-$t" = asan-stress-api ] || echo "$v-$t"; done
  for i in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do echo "$v-api $i"; done
  for i in 0 1 2 3 4 5 6; do echo "$v-nested $i"; done
  for i in 0 1 2 3; do echo "$v-storm $i"; echo "$v-damaged ${i}0000000 10000"; done
  for i in 1 2; do echo "$v-chaos $i 5000"; echo "$v-sequence $i 10000"; done
  i=0; while [ $i -lt $shards ]; do echo "$v-interrupt $i $shards"; i=$((i + 1)); done
done
} > "$work/list"
cat > "$work/run.sh" <<'R'
log="$0.$(echo "$*" | tr ' ' '-').log"
status=0
if [ "$1" = smoke ]; then
  binary=$2; shift 2
  [ $binary != day-asan ] || set -- $(ls tests/modules/*.mjs tests/builtins/*.js | sed 's/.*\///; s/\.[a-z]*$//')
  export SMOKE_SECONDS=60 ASAN_OPTIONS=detect_stack_use_after_return=0:detect_leaks=0
  sh tests/smoke.sh "$(dirname "$0")/$binary" "$@" > "$log" 2>&1 && echo "ok smoke $binary" && exit 0
  echo "FAILED smoke $binary"; tail -20 "$log"; exit 1
fi
files=$(ls tests/smoke/*.js tests/builtins/*.js tests/semantics/*.js tests/modules/*.mjs | grep -v 'heap_limit\|chained_oper\|wait_')
case $1 in *-damaged) set -- "$@" $files ;; image) set -- "$@" $(ls tests/smoke/*.js tests/builtins/*.js tests/semantics/*.js tests/modules/*.mjs | grep -v 'heap_limit\|gc_stress\|chained_oper') ;; *-storm)
  shard=$2; skip='hostile|heap_limit'
  [ "$1 $(uname)" != "tsan-storm Darwin" ] || skip="$skip|native_depth|compiler_limits"
  set -- "$1" "$2" 2 $(ls tests/smoke/*.js tests/builtins/*.js tests/semantics/*.js tests/modules/*.mjs | awk "NR % 4 == $shard && !/$skip/") ;;
esac
perl -e 'alarm 100; exec @ARGV or exit 127' "$(dirname "$0")"/$* > "$log" 2>&1 || status=$?
case $1 in *-storm) grep -q "^storm ok" "$log" || status=1 ;; esac
case $1 in *-host) cmp -s "$log" tests/embed/host.out || status=1 ;; esac
[ $status -eq 0 ] && echo "ok $1 $2" || { echo "FAILED $1 $2 ($status)"; tail -20 "$log"; exit 1; }
R
if xargs -P "$jobs" -I{} sh -c "sh $work/run.sh {}" < "$work/list" > "$work/results"; then
  echo "embed: $(grep -c '^ok' "$work/results") passed"
else
  grep -v '^ok' "$work/results"
  echo "embed: $(grep -c '^FAILED' "$work/results") failed, $(grep -c '^ok' "$work/results") passed"
  exit 1
fi
