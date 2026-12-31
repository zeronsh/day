#!/bin/sh
cd "$(dirname "$0")/.." || exit 2
case ${1:-} in -*) echo "usage: [DREAM=PATH] [JOBS=N] [LIMIT=SECONDS] tests/units.sh [module...]; without names every module that no other one uses is tested, and with it all it uses. A module that runs longer than LIMIT, 600 without it, is ended and its stacks stay in build/units-stuck"; exit 2 ;; esac
root=$PWD; . tools/dream.sh; export dream cpu
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT; export work
used=$(sed -nE 's/^ *(pub )?use day\.([a-z_0-9]+).*/\2/p' src/*.dream src/day/*.dream | sort -u)
[ $# -gt 0 ] || set -- $(ls src src/day | grep '\.dream$' | grep -v '\..*\.' | sed 's/\.dream$//' | grep -vx day | sort | { echo "$used" > "$work/used"; comm -23 - "$work/used"; })
[ $# -gt 0 ] || { echo "no modules found"; exit 2; }
stuck=$PWD/build/units-stuck limit=${LIMIT:-600}; export stuck limit
cat > "$work/family.sh" <<'END'
ps -A -o pid= -o ppid= | awk -v top="$1" '{ above[$1] = $2 } END { for (p in above) { q = p; for (n = 0; q != top && q in above && n < 99; n++) q = above[q]; if (q == top) print p } }' | sort -n
END
cat > "$work/watch.sh" <<'END'
until=$(($(date +%s) + limit))
while [ "$(date +%s)" -lt $until ]; do sleep 1; kill -0 "$1" 2> /dev/null || exit 0; done
mkdir -p "$stuck"; family=$(sh "$work/family.sh" "$1")
for p in $family; do
  echo "== $(ps -o pid= -o ppid= -o stat= -o time= -o args= -p "$p")"
  if [ "$(uname)" = Darwin ]; then sample "$p" 1 -mayDie 2>&1; continue; fi
  for t in /proc/"$p"/task/*; do echo "${t##*/} waits in $(cat "$t/wchan" 2> /dev/null)"; done
  gdb -p "$p" -batch -ex "thread apply all backtrace" 2>&1
done > "$stuck/$2.txt" < /dev/null
touch "$work/$2.stuck"
kill -9 $family 2> /dev/null
END
cat > "$work/one.sh" <<'END'
file=src/$2.dream; [ -e "$file" ] || file=src/day/$2.dream
"$dream" test $4 $cpu -j "$1" "$file" > "$work/$2.log" 2>&1 & run=$!
sh "$work/watch.sh" $run "$2" > /dev/null 2>&1 &
wait $run; code=$?
if [ -e "$work/$2.stuck" ]; then echo "FAIL $2 did not end in $limit seconds$3, its stacks are in build/units-stuck/$2.txt"; exit; fi
told=$(grep -E "^[0-9]+ passed, [0-9]+ failed" "$work/$2.log")
if [ $code -eq 0 ] && [ -n "$told" ]; then echo "ok $2: $told$3"; touch "$work/$2.ok"; exit; fi
if [ -z "$4" ] && grep -qE "(took|takes) longer than|ends the program, with status 0" "$work/$2.log"; then touch "$work/$2.late"; exit; fi
echo "FAIL $2 (exit $code) $told$3"
grep -vE "warning|^  also at" "$work/$2.log" | cut -c1-300 | head -40
END
printf '%s\n' "$@" | xargs -P "${JOBS:-4}" -I {} sh "$work/one.sh" 1 {} ""
for late in "$work"/*.late; do
  [ -e "$late" ] || continue
  rm "$late"
  sh "$work/one.sh" "${JOBS:-4}" "$(basename "$late" .late)" ", alone after it ran out of time"
  [ ! -e "$late" ] || sh "$work/one.sh" "${JOBS:-4}" "$(basename "$late" .late)" ", optimized after it ran out of time twice" -O
done
passed=$(ls "$work" | grep -c '\.ok$')
echo "units: $passed / $# modules passed"
[ "$passed" -eq $# ]
