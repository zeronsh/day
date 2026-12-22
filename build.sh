#!/bin/sh
set -e
cd "$(dirname "$0")"
mode=${1:-release}; out=${2:-build/day-$mode}
mkdir -p "$(dirname "$out")"
set --
[ "$(uname -s)" != Linux ] || set -- -extra-linker-flags:"-Wl,-z,pack-relative-relocs -Wl,--gc-sections -Wl,--no-eh-frame-hdr -Wl,-T,$PWD/tools/release.ld"
case $mode in
  debug)   exec odin build cmd/day -out:"$out" -debug -o:none ;;
  release) exec odin build cmd/day -out:"$out" -o:speed -no-bounds-check -disable-assert -no-type-assert -microarch:native "$@" ;;
  *) echo "unknown mode $mode" >&2; exit 2 ;;
esac
