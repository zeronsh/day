#!/bin/sh
set -e
cd "$(dirname "$0")"
mode=${1:-release}; out=${2:-build/day-$mode}
mkdir -p "$(dirname "$out")"
case $mode in
  debug)   exec odin build cmd/day -out:"$out" -debug -o:none ;;
  release)
    set -- -o:size -no-bounds-check -disable-assert -no-type-assert -microarch:native
    [ "$(uname)" = Linux ] || exec odin build cmd/day -out:"$out" "$@"
    odin build cmd/day -out:"$out.o" -build-mode:obj -reloc-mode:pic "$@"
    set -- -pie -Wl,--as-needed -lm -ldl -lpthread -Wl,-z,now -Wl,-z,relro
    libc=$(getconf GNU_LIBC_VERSION 2>/dev/null || true)
    [ "$(printf '%s\n' "glibc 2.36" "$libc" | sort -V | head -1)" != "glibc 2.36" ] || set -- "$@" -Wl,-z,pack-relative-relocs
    clang "$out.o" -o "$out" "$@"
    rm "$out.o" ;;
  asan)    exec odin build cmd/day -out:"$out" -debug -o:none -sanitize:address -define:DAY_GC_STRESS="${DAY_GC_STRESS:-0}" ;;
  stress)  exec odin build cmd/day -out:"$out" -debug -o:speed -define:DAY_GC_STRESS="${DAY_GC_STRESS:-1}" ;;
  *) echo "unknown mode $mode" >&2; exit 2 ;;
esac
