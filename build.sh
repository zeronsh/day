#!/bin/sh
# ./build.sh [debug|release] [out]      debug: bounds checks + asserts, fast to compile
set -e
cd "$(dirname "$0")"
mode=${1:-release}; out=${2:-build/day-$mode}
mkdir -p "$(dirname "$out")"
case $mode in
  debug)   exec odin build cmd/day -out:"$out" -debug -o:none ;;
  release) exec odin build cmd/day -out:"$out" -o:speed -no-bounds-check -disable-assert -microarch:native ;;
  *) echo "unknown mode $mode" >&2; exit 2 ;;
esac
