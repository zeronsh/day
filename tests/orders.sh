#!/bin/sh
set -e
cd "$(dirname "$0")/.."
[ "$(uname)" = Linux ] || [ "$1" = hard ] || { echo "usage: tests/orders.sh hard [SECONDS]; the other parts run on Linux" >&2; exit 2; }
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT; export work
seconds=${SECONDS_EACH:-8}; export seconds; root=$PWD; . tools/dream.sh; export dream from="$PWD"

libc() {
  real=$(clang -print-file-name=libc.so.6); export real; mkdir "$work/names"
  { nm -D --defined-only "$real" | awk '$2 != "A" { sub(/@.*/, "", $3); print $3 }'; printf '%s\n' _NSGetExecutablePath posix_spawn_file_actions_addinherit_np; } |
    sort -u | awk '{ print ".globl " $1 "\n.type " $1 ", %function\n" $1 ":" }' > "$work/names.s"
  clang -shared -nostdlib -Wl,-soname,libc.so.6 "$work/names.s" -o "$work/names/libc.so.6"
}

cat > "$work/one.sh" <<'R'
file=${1#-} name=$2 test=${3#-} change=$4
at=$(mktemp -d "$work/XXXXXX")
mkdir "$at/tests"; cp -R "$from/engine" "$from/tests/orders" "$at"; mv "$at/orders" "$at/tests"; cd "$at"
rm -rf engine/.dream
if [ -n "$file" ]; then
  cp "$file" was; perl -0777 -pi -e "$change" "$file"
  ! cmp -s "$file" was || { echo "FAILED $name: the fault no longer fits $file"; exit 1; }
fi
cp tests/orders/*.dream engine
perl -pi -e 's/^use table\.spread_to$/use usual.spread_to/' engine/stop.dream
clang -g -O1 -fPIC -fsanitize=thread -c tests/orders/model.c -o model.o
clang -g -O1 -fPIC -c tests/orders/bridge.c -o bridge.o
clang -shared model.o bridge.o -o libday_own.so
cd engine; status=0
LD_LIBRARY_PATH=$(dirname "$real"):$at "$dream" test --accept-assume "--library-path=$work/names" "--library-path=$at" "--rpath=$at" "--orders=$seconds" stop_orders.dream ${test:+"$test"} > "$at/log" 2>&1 || status=$?
if [ -z "$file" ]; then
  grep "orders.*right\|^FAILED\|passed, " "$at/log" | sed 's/ that read an outdated value.*right/ are right/'
  [ $status -eq 0 ] || { tail -40 "$at/log"; exit 1; }
  perl -ne 'if (/^(.*): .*there are more \((\d+) ms/ && $2 < 1000 * $ENV{seconds}) { print "FAILED $1: orders were cut off before the time was over\n"; $cut = 1 } END { exit($cut // 0) }' "$at/log"
elif grep -q "^FAILED $test" "$at/log"; then echo "ok $name"
else echo "FAILED $name: not found"; grep "error" "$at/log" | head -3; exit 1; fi
rm -rf "$at"
R

cat > "$work/told.sh" <<'R'
file=${1#-} name=$2 hosts=$3 change=$4
at=$(mktemp -d "$work/XXXXXX")
cp -R "$from/build.sh" "$from/engine" "$from/tools" "$at"; cd "$at/engine"
[ -z "$file" ] || { cp "$file" ../was; perl -0777 -pi -e "$change" "$file"; ! cmp -s "$file" ../was || { echo "FAILED $name: the fault no longer fits $file"; exit 1; }; }
perl "$from/tests/orders/told.pl"
printf '#!/bin/sh\nexec "%s" "$@" --accept-assume\n' "$(command -v "$dream")" > ../dream; chmod +x ../dream
told="-include $from/tests/orders/told.h"
DREAM=$at/dream CC="clang $told" sh ../build.sh lib "$at/lib" > ../log 2>&1 || { cat ../log; exit 1; }
status=1; first=; tries=$hosts
[ -z "$file" ] || { first=--exit-on-first-error=yes; tries="$hosts $hosts $hosts $hosts $hosts $hosts $hosts $hosts"; }
for host in $tries; do
  [ -x "$at/$host" ] || clang -g -O1 -DLOAD=300 -DSLACK=20000 -DBUDGET=2000 -DSMALL_STACKS=0 -DCROWD=4 -DNO_THREADS_AFTER_FORK $told -I"$from/include" "$from/tests/embed/$host.c" "$at/lib/libday.a" -lm -ldl -lpthread -o "$at/$host"
  found=0
  timeout 170 valgrind -q --tool=helgrind --fair-sched=yes --history-level=approx --error-exitcode=9 "--suppressions=$work/quiet" $first "$at/$host" > "$at/$host.log" 2>&1 || found=$?
  if [ -n "$file" ]; then ! grep -q "Possible data race" "$at/$host.log" || { status=0; break; }
  elif [ $found -eq 0 ]; then echo "ok $host has no race"; [ $status -eq 2 ] || status=0
  else echo "FAILED $host ($found)"; grep -v "Announcement\|created" "$at/$host.log" | head -60; status=2; fi
done
if [ -n "$file" ]; then [ $status -eq 0 ] && echo "ok $name" || echo "FAILED $name: not found"; fi
rm -rf "$at"; exit $status
R

cat > "$work/hard.sh" <<'R'
file=${1#-} name=$2 change=$4
at=$(mktemp -d "$work/XXXXXX"); mkdir "$at/tests"; cp -R "$from/engine" "$at"; cp "$from/tests/orders/hard.dream" "$from/tests/orders/usual.dream" "$at/engine"; cd "$at"
perl -pi -e 's/^use table\.spread_to$/use usual.spread_to/' engine/stop.dream
[ -z "$file" ] || perl -0777 -pi -e "$change" "$file"
cd engine
case $(uname) in Darwin) own="-dynamiclib -o $at/libday_own.dylib" ;; *) own="-shared -o $at/libday_own.so" ;; esac
clang -O2 -fPIC -DHANDLERS=2 outside.c older.c $own
"$dream" build -O --accept-assume "--library-path=$at" "--rpath=$at" hard.dream -o "$at/hard" > "$at/log" 2>&1 || { tail -40 "$at/log"; exit 1; }
status=0; "$at/hard" "$hard" > "$at/log" || status=$?
echo "== ${name}"; cat "$at/log"; rm -rf "$at"
[ -n "$file" ] || exit $status
R

fed() { while IFS='|' read -r file name test change; do printf '%s\0%s\0%s\0%s\0' "${file:--}" "$name" "${test:--}" "${change:--}"; done < "$1"; }
for kind in Misc Dubious; do printf '{\n glibc_signals_again_in_its_own_wait\n Helgrind:%s\n ...\n fun:__pthread_cond_wait_common\n ...\n}\n' $kind; done > "$work/quiet"
printf '{\n dream_notes_the_same_word_at_the_first_call_of_every_thread\n Helgrind:Race\n fun:called.first*\n}\n' >> "$work/quiet"
told() { xargs -0 -P 1 -n 4 sh "$work/told.sh"; }
run() { xargs -0 -P "${JOBS:-4}" -n 4 sh "$work/one.sh"; }
status=0
case ${1:-all} in all|state)
  ./build.sh lib "$work/lib"
  { sed -n 's/^\(pub \)*foreign let \([a-z_]*\):.*/\2/p' engine/*.dream
  objdump -t "$work/lib/libday.a" | awk 'NF > 4 && $(NF-2) ~ /^(\.data|\.bss|\.tdata|\.tbss|\*COM\*)/ && $(NF-2) !~ /\.rel\.ro/ && $NF !~ /^\./ { print $NF }'; } | sort > "$work/state"
  diff tests/orders/state "$work/state" && echo "ok the VMs share what they shared" || status=1 ;;
esac
case ${1:-all} in all|present|faults) libc ;; esac
case ${1:-all} in all|present) printf -- '-\0present\0-\0-\0' | run || status=1 ;; esac
case ${1:-all} in all|faults) fed tests/orders/faults | run || status=1 ;; esac
case ${1:-all} in all|races) { printf -- '-\0present\0together threads interrupt\0-\0'; fed tests/orders/races; } | told || status=1 ;; esac
[ "$1" != hard ] || {
  export hard=${2:-10}
  printf -- '-\0present\0-\0-\0' | xargs -0 -n 4 sh "$work/hard.sh" || status=1
  grep "fence \|requested relaxed\|a room is\|plain write" tests/orders/faults | grep -v "two steps" > "$work/shown"
  echo; echo "faults put in on purpose, WRONG means that this machine shows them"
  fed "$work/shown" | xargs -0 -n 4 sh "$work/hard.sh"
}
exit $status
