#!/bin/sh
set -e
cd "$(dirname "$0")/.."
leaks=1; sdk=; [ "$(uname)" != Darwin ] || { leaks=0; sdk="-isysroot $(xcrun --show-sdk-path)"; }
export ASAN_OPTIONS=detect_stack_use_after_return=0:detect_leaks=$leaks
cc=clang; for c in /opt/homebrew/opt/llvm@22/bin/clang /usr/local/opt/llvm@22/bin/clang; do [ ! -x $c ] || cc=$c; done
work=build/embed; jobs=$(getconf _NPROCESSORS_ONLN); shards=8
variants=${1:-"lib shared asan stress asan-stress"}
rm -rf "$work"; mkdir -p "$work"

library() {
  case $1 in
    lib)         ./build.sh lib "$work/lib" ;;
    asan)        ./build.sh lib-asan "$work/asan" ;;
    stress)      DAY_GC_STRESS=1 ./build.sh lib-stress "$work/stress" ;;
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
    stress)      flags="-g -DSLACK=5000 -DLOAD=100 -DBUDGET=1000" ;;
    asan-stress) flags="-g -fsanitize=address -DSLACK=8000 -DLOAD=100 -DBUDGET=2000" ;;
  esac
  for t in api interrupt threads misuse host; do
    $cc $sdk $flags -Wall -Wextra -Werror -Iinclude "tests/embed/$t.c" $link -lm -ldl -lpthread -o "$work/$1-$t"
  done
}
./build.sh embed "$work/day"
sh tests/smoke.sh "$work/day"
for v in $variants; do [ "$v" = shared ] || library "$v" & done; wait
for v in $variants; do programs "$v" & done; wait

for v in $variants; do
  for t in api misuse threads host interrupt; do echo "$v-$t"; done
  for i in 0 1 2 3 4 5 6 7 8 9; do echo "$v-api $i"; done
  i=0; while [ $i -lt $shards ]; do echo "$v-interrupt $i $shards"; i=$((i + 1)); done
done > "$work/list"
cat > "$work/run.sh" <<'R'
log="$0.$(echo "$*" | tr ' ' '-').log"
status=0
perl -e 'alarm 100; exec @ARGV or exit 127' "$(dirname "$0")"/$* > "$log" 2>&1 || status=$?
case $1 in *-host) cmp -s "$log" tests/embed/host.out || status=1 ;; esac
[ $status -eq 0 ] && echo "ok $*" || { echo "FAILED $* ($status)"; tail -20 "$log"; exit 1; }
R
if xargs -P "$jobs" -I{} sh -c "sh $work/run.sh {}" < "$work/list" > "$work/results"; then
  echo "embed: $(grep -c '^ok' "$work/results") passed"
else
  grep -v '^ok' "$work/results"
  echo "embed: $(grep -c '^FAILED' "$work/results") failed, $(grep -c '^ok' "$work/results") passed"
  exit 1
fi
