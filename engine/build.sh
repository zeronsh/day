#!/bin/sh
set -e
root=$(cd "$(dirname "$0")/.." && pwd)
out=${2:-$root/build/day-dream}
case $out in /*) ;; *) out=$PWD/$out ;; esac
cd "$root/engine"
dream=${DREAM:-dream}
mkdir -p "$(dirname "$out")"
case ${1:-release} in
  debug) exec "$dream" build main.dream -o "$out" ;;
  fast)  exec "$dream" build -O --accept-assume main.dream -o "$out" ;;
  release) ;;
  *) echo "usage: engine/build.sh [release | fast | debug] [OUTPUT]" >&2; exit 2 ;;
esac
[ "$(uname -sm)" = "Darwin arm64" ] || exec "$dream" build -O --small --accept-assume main.dream -o "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
"$dream" build -O --small --accept-assume main.dream -o "$out" > "$work/log" 2>&1 || { cat "$work/log" >&2; exit 1; }
cp dream.assume "$work/assume"
"$dream" build -O --small --accept-assume program.dream -o "$work/libday.a" > "$work/log" 2>&1 || { cp "$work/assume" dream.assume; cat "$work/log" >&2; exit 1; }
cp "$work/assume" dream.assume
(cd "$work" && ar x libday.a)
python3 ../tools/place-handlers.py "$work/dream.o" "$work/placed.o"
SDKROOT=${SDKROOT:-$(xcrun --show-sdk-path)}; export SDKROOT
printf '#include <stddef.h>\nvoid day_program(int, size_t);\nint main(int n, char **words) { day_program(n, (size_t)words); return 0; }\n' > "$work/main.c"
clang -O2 -c "$work/main.c" -o "$work/main.o"
clang "$work/placed.o" "$work/main.o" -o "$out" -Wl,-dead_strip
