#!/bin/sh
cd "$(dirname "$0")/../.."
dream=${DREAM:-$HOME/.cache/day-engines/dream/dream}
[ "$1" = --one ] && {
	want=$(perl -e 'alarm 60; exec @ARGV' build/day-watch "$2" 2>&1)
	case "$want" in *uncaught*|*fatal*|*panic*) echo "$2: $want"; exit 1 ;; esac
	for trial in "0 0 1" "50 300 1" "7 0 50" "0 1000 1" "0 0 1 2147483650"; do
		got=$(perl -e 'alarm 60; exec @ARGV' build/day-watch "$2" $trial 2>&1)
		[ "$got" = "$want" ] || { echo "$2 ($trial): $(printf %s "$got" | tail -3 | cut -c1-300)"; exit 1; }
	done
	exit 0
}
[ $# = 0 ] && set -- tests/heap/*.js
(cd engine && $dream build -O --accept-assume gc_script.dream -o ../build/day-watch) >/dev/null || exit 1
printf '%s\n' "$@" | xargs -P 3 -n 1 "$0" --one && echo "$# scripts live through every way to collect"
