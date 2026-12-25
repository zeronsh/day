#!/bin/sh
cd "$(dirname "$0")/.." || exit 2
case ${1:-} in ""|-*)
  echo "usage: tests/matrix.sh DAY [DAY...]"
  echo "Calls every method, operator and statement on every kind of value the engine keeps in its own way, in all pairs, and compares each answer with node."
  exit 2 ;;
esac
for day in "$@"; do [ -x "$day" ] || { echo "matrix: missing $day"; exit 2; }; done
node -e 'process.exit(process.versions.node.split(".")[0] < 24 ? 1 : 0)' || { echo "matrix: needs node 24 or later"; exit 2; }
exec node tests/matrix/run.mjs "$@"
