#!/bin/sh
cd "$(dirname "$0")/../engine" || exit 2
case ${1:-} in -*) echo "usage: [DREAM=PATH] [JOBS=N] tests/units.sh [module...]; without names every module that no other one uses is tested, and with it all it uses"; exit 2 ;; esac
root=..; . ../tools/dream.sh; export dream
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT; export work
used=$(sed -nE 's/^ *(pub )?use ([a-z_0-9]+).*/\2/p' [a-z]*.dream | sort -u)
[ $# -gt 0 ] || set -- $(ls [a-z]*.dream | grep -v '\..*\.' | sed 's/\.dream$//' | sort | { echo "$used" > "$work/used"; comm -23 - "$work/used"; })
[ $# -gt 0 ] || { echo "no modules found"; exit 2; }
cat > "$work/one.sh" <<'END'
"$dream" test $4 -j "$1" "$2.dream" > "$work/$2.log" 2>&1; code=$?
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
