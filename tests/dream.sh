#!/bin/sh
set -e
cd "$(dirname "$0")/.."
root=$PWD; . tools/dream.sh
work=$root/build/dream; at=bindings/dream; parts=${1:-"debug release stress refused ends stacks example"}
mkdir -p "$work"
rm -f "$work/failed"
./build.sh lib "$work/lib" & plain=$!
./build.sh lib-stress "$work/lib-stress" & stress=$!
wait $plain; wait $stress
linked() { echo "--library-path=$work/$1 --rpath=$work/$1"; }
refused() {
  "$dream" check --json "$at/tests/refused.dream" > "$work/refused.json" 2>&1 && return 1
  awk '
    FNR == NR { if (match($0, /"code":"E[0-9]+"/)) code = tolower(substr($0, RSTART + 8, RLENGTH - 9)); if (match($0, /"line":[0-9]+/)) said[substr($0, RSTART + 7, RLENGTH - 7) " " code] = 1; next }
    /^fn / { name = $2; sub(/\(.*/, "", name); wanted = substr(name, 1, 5); found = 0
      for (key in said) { split(key, of, " "); if (of[1] == FNR) { found = found || of[2] == wanted; any[FNR] = 1 } }
      if (wanted ~ /^e[0-9]/ ? !found : any[FNR]) { print "not as expected: " name; bad = 1 } else if (wanted ~ /^e[0-9]/) print "refused " name }
    END { exit bad }
  ' "$work/refused.json" "$at/tests/refused.dream"
}
ends() {
  "$dream" build "$at/tests/ends.dream" -o "$work/ends" $(linked lib-stress) || return 1
  for case in "none 0 three" "panic 101 two" "exit 7 two" "fail 1 two" "lent 101 one" "nested 101 one" "waits 101 one"; do
    set -- $case
    status=0; "$work/ends" "$1" > "$work/ends.$1" 2> "$work/ends.$1.err" || status=$?
    [ "$status $(tail -1 "$work/ends.$1")" = "$2 $3" ] || { echo "$1 ended with $status after \"$(tail -1 "$work/ends.$1")\""; return 1; }
  done
}
stacks() {
  "$dream" build "$at/tests/stacks.dream" -o "$work/stacks" $(linked lib) || return 1
  "$dream" build -O "$at/tests/stacks.dream" -o "$work/stacks-fast" $(linked lib) || return 1
  "$dream" build "$at/tests/stacks.dream" -o "$work/stacks-stress" $(linked lib-stress) || return 1
  for case in "stacks deep" "stacks-fast deep" "stacks-stress light"; do
    set -- $case
    rounds=$("$work/$1" "$2") || { echo "$1 $2 ended with $?"; return 1; }
    [ "$rounds" = 6 ] || { echo "$1 $2: $rounds rounds"; return 1; }
  done
}
example() {
  "$dream" build -O "$at/examples/plugins.dream" -o "$work/plugins" $(linked lib) || return 1
  "$work/plugins" > "$work/plugins.txt" || return 1
  diff "$at/examples/plugins.txt" "$work/plugins.txt"
}
run() {
  case $1 in
    debug)   "$dream" test "$at/tests/main.dream" $(linked lib) ;;
    release) "$dream" test -O "$at/tests/main.dream" $(linked lib) ;;
    stress)  "$dream" test "$at/tests/main.dream" $(linked lib-stress) ;;
    *)       "$1" ;;
  esac
}
for part in $parts; do
  { run "$part" > "$work/$part.log" 2>&1 && echo "ok $part" || { echo "FAILED $part"; tail -40 "$work/$part.log"; echo "$part" >> "$work/failed"; }; } &
done
wait
[ ! -f "$work/failed" ]
