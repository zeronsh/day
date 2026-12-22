#!/bin/sh
set -e
cd "$(dirname "$0")/.."
headers=${QUICKJS_HEADERS:?set it to the folder with quickjs.h and quickjs-atom.h of the QuickJS version to stand in for}
leaks=1; [ "$(uname)" != Darwin ] || leaks=0
export ASAN_OPTIONS=detect_stack_use_after_return=0:detect_leaks=$leaks
clang -fsyntax-only -Wall -Werror -I"$headers" tests/quickjs/layer.c
work=build/quickjs-test; rm -rf "$work"; mkdir -p "$work"
one() {
  mode=quickjs; flags=-O1
  case $1 in
    asan)   mode=quickjs-asan; flags="-g -fsanitize=address" ;;
    stress) mode=quickjs-stress ;;
  esac
  ./build.sh $mode "$work/$1"
  clang $flags -Wall -I"$headers" tests/quickjs/layer.c "$work/$1/libquickjs.a" -lm -ldl -lpthread -o "$work/layer-$1"
  perl -e 'alarm 60; exec @ARGV or exit 127' "$work/layer-$1"
}
for v in ${1:-release asan stress}; do
  { one "$v" > "$work/$v.log" 2>&1 && echo "ok $v"; } || { echo "FAILED $v"; tail -20 "$work/$v.log"; } &
done > "$work/results"
wait
cat "$work/results"
! grep -q FAILED "$work/results"
