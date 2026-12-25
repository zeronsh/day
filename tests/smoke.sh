#!/bin/sh
cd "$(dirname "$0")/.." || exit 2
usage() {
  echo "usage: tests/smoke.sh [-u] [day-binary] [name...]"
  echo "Runs tests/{smoke,builtins,semantics}/*.js and diffs the output with the .out files; -u records them with node."
  exit 2
}
update=
case ${1:-} in -u) update=1; shift ;; -*) usage ;; esac
day=build/day-release
if [ -z "$update" ] && [ $# -gt 0 ]; then day=$1; shift; fi
[ -n "$update" ] || [ -x "$day" ] || { echo "missing $day; run ./build.sh release"; exit 2; }
out=build/smoke/$(basename "$day")
mkdir -p "$out"
failed=0 total=0
for file in tests/smoke/*.js tests/builtins/*.js tests/semantics/*.js tests/modules/*.mjs; do
  expected=${file%.*}.out
  name=$(basename "${file%.*}")
  if [ $# -gt 0 ]; then case " $* " in *" $name "*) ;; *) continue ;; esac; fi
  if [ -n "$update" ]; then node "$file" > "$expected" || exit 1; continue; fi
  total=$((total + 1))
  case $name in heap_limit*) limit="--heap-limit 8" ;; *) limit= ;; esac
  TZ=UTC perl -e 'alarm($ENV{SMOKE_SECONDS} || 10); exec @ARGV' "$day" $limit "$file" > "$out/$name.out" 2> "$out/$name.err"
  code=$?
  if [ $code -eq 0 ] && cmp -s "$expected" "$out/$name.out"; then continue; fi
  failed=$((failed + 1))
  echo "FAIL $name (exit $code)"
  diff "$expected" "$out/$name.out" | cut -c1-200 | head -6
  head -3 "$out/$name.err" | cut -c1-200
done
[ -n "$update" ] && exit 0
echo "smoke: $((total - failed)) / $total passed"
[ $failed -eq 0 ]
