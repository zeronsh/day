#!/bin/sh
set -e
cd "$(dirname "$0")/.."
sdk=; [ "$(uname)" != Darwin ] || sdk="-isysroot $(xcrun --show-sdk-path)"
cc=clang; for c in /opt/homebrew/opt/llvm@22/bin/clang /usr/local/opt/llvm@22/bin/clang; do [ ! -x $c ] || cc=$c; done
work=build/embed; jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN)}; shards=8
variants=${1:-"lib shared stress"}
rm -rf "$work"; mkdir -p "$work"

library() {
  case $1 in
    lib)    ./build.sh lib "$work/lib" ;;
    stress) DAY_GC_STRESS=1 ./build.sh lib-stress "$work/stress" ;;
  esac
}
programs() {
  flags="-O1"; link="$work/$1/libday.a"
  case $1 in
    shared) link="-L$work/lib -lday -Wl,-rpath,$PWD/$work/lib" ;;
    stress) flags="-g -DSLACK=5000 -DLOAD=100 -DBUDGET=1000" ;;
  esac
  for t in $tests; do
    $cc $sdk $flags -Wall -Wextra -Werror -Iinclude "tests/embed/$t.c" $link -lm -ldl -lpthread -o "$work/$1-$t"
  done
  [ "$1" != shared ] || $cc $sdk $flags -Wall -Wextra -Werror -Iinclude -DLIBRARY="\"$(ls "$PWD/$work"/lib/libday.[sd][oy]*)\"" tests/embed/guest.c -ldl -lpthread -lm -o "$work/shared-guest"
}
tests="api interrupt threads together misuse host nested storm chaos sequence saved damaged edges rest hostile room"
./build.sh release "$work/day" &
for v in $variants; do [ "$v" = shared ] || library "$v" & done; wait
for v in $variants; do programs "$v" & done; wait

{
echo smoke
for v in $variants; do
  [ "$v" != shared ] || echo shared-guest
  for t in api misuse threads together host interrupt saved edges rest hostile room; do echo "$v-$t"; done
  for i in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do echo "$v-api $i"; done
  for i in 0 1 2 3 4 5 6 7; do echo "$v-nested $i"; done
  for i in 0 1 2 3; do echo "$v-storm $i"; echo "$v-damaged ${i}0000000 10000"; echo "$v-damaged +${i}0000000 10000"; done
  for i in 1 2; do echo "$v-chaos $i 5000"; echo "$v-sequence $i 10000"; done
  i=0; while [ $i -lt $shards ]; do echo "$v-interrupt $i $shards"; i=$((i + 1)); done
done
} > "$work/list"
cat > "$work/run.sh" <<'R'
log="$0.$(echo "$*" | tr ' ' '-').log"
status=0
if [ "$1" = smoke ]; then
  export SMOKE_SECONDS=60
  sh tests/smoke.sh "$(dirname "$0")/day" > "$log" 2>&1 && echo "ok smoke" && exit 0
  echo "FAILED smoke"; tail -20 "$log"; exit 1
fi
files=$(ls tests/smoke/*.js tests/builtins/*.js tests/semantics/*.js tests/modules/*.mjs | grep -v 'heap_limit\|chained_oper\|wait_')
case $1 in
  *-damaged) set -- "$@" $files ;;
  *-storm) set -- "$1" "$2" 2 $(ls tests/smoke/*.js tests/builtins/*.js tests/semantics/*.js tests/modules/*.mjs | awk "NR % 4 == $2 && !/hostile|heap_limit/") ;;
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
