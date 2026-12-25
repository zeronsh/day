#!/bin/sh
cd "$(dirname "$0")/.." || exit 2
case ${1:-} in -*) echo "usage: [DREAM=PATH] [JOBS=N] [SMOKE_SECONDS=N] tests/debug.sh [name...]; builds the engine with every run-time check and runs the smoke programs with it"; exit 2 ;; esac
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
day=$work/day-debug-$$
sh engine/build.sh debug "$day" > "$work/build.log" 2>&1 || { grep -A8 "error" "$work/build.log" | head -40; echo "debug: not built"; exit 1; }
export day work SMOKE_SECONDS="${SMOKE_SECONDS:-900}"
[ $# -gt 0 ] || set -- $(ls tests/smoke/*.js tests/builtins/*.js tests/semantics/*.js tests/modules/*.mjs | sed 's|.*/||; s|\.[^.]*$||' | sort -u)
printf '%s\n' text_coding "$@" | awk -v all=" $* " 'index(all, " " $0 " ") && !seen[$0]++' | xargs -P "${JOBS:-4}" -I {} sh -c '
  if sh tests/smoke.sh "$day" "$1" > "$work/$1.log" 2>&1 && ! grep -q "0 / 0" "$work/$1.log"; then touch "$work/$1.ok"; else cat "$work/$1.log"; fi' - {}
rm -rf "build/smoke/$(basename "$day")"
passed=$(ls "$work" | grep -c '\.ok$')
echo "debug: $passed / $# smoke programs passed"
[ "$passed" -eq $# ]
