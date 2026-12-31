#!/bin/sh
cd "$(dirname "$0")/../.."
run() { perl -e 'alarm shift; exec @ARGV' "${SECONDS_EACH:-20}" build/day-watch "$@" 2>&1; }
room=${MEGABYTES:-64}
timeless() { printf %s "$1" | grep -v "^ms "; }
if [ "$1" = --one ]; then
	want=$(run "$2" 0 0 0 0 "$room")
	case "$want" in *ncaught*|*fatal*|*panic*) echo "$2: $want"; exit 1 ;; esac
	for trial in "0 0 1 0" "50 300 1 0" "7 0 50 0" "0 1000 1 0" "0 0 1 2147483650"; do
		got=$(run "$2" $trial "$room")
		if [ $? = 142 ]; then
			echo "$2 ($trial): not finished in ${SECONDS_EACH:-20} s"
		elif [ "$(timeless "$got")" != "$(timeless "$want")" ]; then
			echo "$2 ($trial): $(printf %s "$got" | tail -3 | cut -c1-300)"
			exit 1
		fi
	done
	exit 0
fi
[ $# = 0 ] && set -- tests/heap/*.js
root=$PWD; . tools/dream.sh
rm -rf build/watch; copy_source build/watch; let_stress build/watch
(cd build/watch && "$dream" build -O src/gc_script.dream -o ../day-watch) >/dev/null 2>&1 || exit 1
rm -rf build/watch
said=$(printf '%s\n' "$@" | xargs -P 3 -n 1 "$0" --one)
wrong=$?
[ -n "$said" ] && printf '%s\n' "$said"
[ $wrong = 0 ] || exit 1
slow=$(printf '%s\n' "$said" | grep -c "not finished in")
echo "$# scripts, no wrong result, $slow runs not finished"
[ "$slow" = 0 ]
