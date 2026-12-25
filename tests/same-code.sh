#!/bin/sh
set -e
cd "$(dirname "$0")/.."
case ${1:-} in -*) echo "usage: [DREAM=PATH] [CC=COMPILER] [JOBS=N] tests/same-code.sh [KIND [TARGET [MISTAKES]]]; shows that the tools that shorten the machine code of release or lib change nothing it does, then plants mistakes that have to be found; on x86-64 also that AMD's processors can tell the ways to a handler's jump apart and few jumps cross 32 bytes"; exit 2 ;; esac
case $(uname -sm) in "Darwin arm64") target=aarch64-macos ;; "Linux x86_64") target=x86_64-linux ;; *) target=aarch64-linux ;; esac
kind=${1:-release}; target=${2:-$target}; mistakes=${3:-10}
DAY_PAIR=$(mktemp -d); export DAY_PAIR; trap 'rm -rf "$DAY_PAIR"' EXIT
sh engine/objects.sh "$kind" "$target" "$DAY_PAIR/out"
case $target in
  x86_64-*)
    python3 tests/turns.py --plant "$DAY_PAIR/before.o" "$DAY_PAIR/after.o"
    python3 tests/settle-elf.py "$DAY_PAIR/before.o" $((mistakes * 8)) ;;
  *) python3 tests/same-code.py "$DAY_PAIR/before.o" "$DAY_PAIR/after.o" --plant "$mistakes" ;;
esac
