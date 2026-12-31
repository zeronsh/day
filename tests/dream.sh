#!/bin/sh
set -e
cd "$(dirname "$0")/.."
root=$PWD; . tools/dream.sh
work=$root/build/dream; at=bindings/dream; parts=${1:-"debug release stress refused ends stacks example fresh"}
mkdir -p "$work"
rm -f "$work/failed"
stressed=$work/stressed; rm -rf "$stressed"
copy_source "$stressed"; let_stress "$stressed" 1; mkdir -p "$stressed/bindings"; cp -R "$at" "$stressed/bindings"
built() {
  "$dream" build "$@" > "$work/built.$$" 2>&1 || { grep -A6 "error" "$work/built.$$"; return 1; }
  ! grep "the compiler made a mistake" "$work/built.$$"
}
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
  built "$stressed/$at/tests/ends.dream" -o "$work/ends" || return 1
  for case in "none 0 three" "panic 101 two" "exit 7 two" "fail 1 two" "lent 101 one" "nested 101 one" "waits 101 one"; do
    set -- $case
    status=0; "$work/ends" "$1" > "$work/ends.$1" 2> "$work/ends.$1.err" || status=$?
    [ "$status $(tail -1 "$work/ends.$1")" = "$2 $3" ] || { echo "$1 ended with $status after \"$(tail -1 "$work/ends.$1")\""; return 1; }
  done
}
stacks() {
  built "$at/tests/stacks.dream" -o "$work/stacks" || return 1
  built -O "$at/tests/stacks.dream" -o "$work/stacks-fast" || return 1
  built "$stressed/$at/tests/stacks.dream" -o "$work/stacks-stress" || return 1
  for case in "stacks deep" "stacks-fast deep" "stacks-stress light"; do
    set -- $case
    rounds=$("$work/$1" "$2") || { echo "$1 $2 ended with $?"; return 1; }
    [ "$rounds" = 6 ] || { echo "$1 $2: $rounds rounds"; return 1; }
  done
}
example() {
  built -O "$at/examples/plugins.dream" -o "$work/plugins" || return 1
  "$work/plugins" > "$work/plugins.txt" || return 1
  diff "$at/examples/plugins.txt" "$work/plugins.txt"
}
fresh() {
  far=$(mktemp -d); trap 'rm -rf "$far"' EXIT
  (cd "$far" && "$dream" new app && cd app && "$dream" add "$root" --accept) || return 1
  cp "$at/examples/plugin.js" "$far/app"; cp "$at/examples/plugins.dream" "$far/app/src/main.dream"
  for flags in "" -O --small; do
    (cd "$far/app" && built $flags -o app) || return 1
    "$far/app/app" > "$work/fresh.txt" || return 1
    diff "$at/examples/plugins.txt" "$work/fresh.txt" || return 1
  done
}
run() {
  case $1 in
    debug)   "$dream" test "$at/tests/main.dream" ;;
    release) "$dream" test -O "$at/tests/main.dream" ;;
    stress)  "$dream" test "$stressed/$at/tests/main.dream" ;;
    *)       "$1" ;;
  esac
}
for part in $parts; do
  { run "$part" > "$work/$part.log" 2>&1 && echo "ok $part" || { echo "FAILED $part"; tail -40 "$work/$part.log"; echo "$part" >> "$work/failed"; }; } &
done
wait
[ ! -f "$work/failed" ]
