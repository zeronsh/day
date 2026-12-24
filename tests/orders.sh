#!/bin/sh
set -e
cd "$(dirname "$0")/.."
[ "$(uname)" = Linux ] || { echo "the orders are explored on Linux" >&2; exit 2; }
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT; export work
seconds=${SECONDS_EACH:-8}; export seconds; export dream="${DREAM:-dream}" from="$PWD"

cat > "$work/one.sh" <<'R'
file=$1 name=$2 test=$3 change=$4
at=$(mktemp -d "$work/XXXXXX")
mkdir "$at/tests"; cp -R "$from/engine" "$from/tests/orders" "$at"; mv "$at/orders" "$at/tests"; cd "$at"
rm -rf engine/.dream
if [ -n "$file" ]; then
  cp "$file" was; perl -0777 -pi -e "$change" "$file"
  ! cmp -s "$file" was || { echo "FAILED $name: the fault no longer fits $file"; exit 1; }
fi
cp tests/orders/*.dream engine
clang -g -O1 -fPIC -fsanitize=thread -c tests/orders/model.c -o model.o
clang -g -O1 -fPIC -c tests/orders/bridge.c -o bridge.o
clang -shared model.o bridge.o -o libday_own.so
cd engine; status=0
LD_LIBRARY_PATH=$at "$dream" test --accept-assume "--library-path=$at" "--rpath=$at" "--orders=$seconds" stop_orders.dream ${test:+"$test"} > "$at/log" 2>&1 || status=$?
if [ -z "$file" ]; then
  grep "orders.*right\|^FAILED\|passed, " "$at/log" | sed 's/ that read an outdated value.*right/ are right/'
  [ $status -eq 0 ] || { tail -40 "$at/log"; exit 1; }
elif grep -q "^FAILED $test" "$at/log"; then echo "ok $name"
else echo "FAILED $name: not found"; grep "error" "$at/log" | head -3; exit 1; fi
rm -rf "$at"
R

run() { xargs -0 -P "${JOBS:-4}" -n 4 sh "$work/one.sh"; }
status=0
case ${1:-all} in all|state)
  sh engine/build.sh lib "$work/lib"
  objdump -t "$work/lib/libday.a" | awk 'NF > 4 && $(NF-2) ~ /^(\.data|\.bss|\.tdata|\.tbss|\*COM\*)/ && $(NF-2) !~ /\.rel\.ro/ && $NF !~ /^\./ { print $NF }' | sort > "$work/state"
  diff tests/orders/state "$work/state" && echo "ok the VMs share what they shared" || status=1 ;;
esac
case ${1:-all} in all|present) printf '\0present\0\0\0' | run || status=1 ;; esac
case ${1:-all} in all|faults)
  while IFS='|' read -r file name test change; do printf '%s\0%s\0%s\0%s\0' "$file" "$name" "$test" "$change"; done < tests/orders/faults | run || status=1 ;;
esac
exit $status
