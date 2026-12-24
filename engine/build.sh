#!/bin/sh
set -e
root=$(cd "$(dirname "$0")/.." && pwd)
case ${1:-release} in lib*) out=${2:-$root/build/$1} ;; *) out=${2:-$root/build/day-dream} ;; esac
case $out in /*) ;; *) out=$PWD/$out ;; esac
cd "$root/engine"
dream=${DREAM:-dream}
mkdir -p "$(dirname "$out")"
hardened="-Wl,--as-needed -lm -ldl -lpthread -Wl,-z,now -Wl,-z,relro -Wl,-T,$root/tools/no-unwind.ld -Wl,--no-eh-frame-hdr"
libc=$(getconf GNU_LIBC_VERSION 2>/dev/null || true)
[ "$(printf '%s\n' "glibc 2.36" "$libc" | sort -V | head -1)" != "glibc 2.36" ] || hardened="$hardened -Wl,-z,pack-relative-relocs"
case $(uname -sm) in "Darwin arm64") target=aarch64-macos ;; "Linux x86_64") target=x86_64-linux ;; "Linux aarch64") target=aarch64-linux ;; *) target= ;; esac
case ${1:-release} in
  debug) exec "$dream" build main.dream -o "$out" ;;
  fast)  exec "$dream" build -O main.dream -o "$out" ;;
  release) ;;
  shown) exec "$dream" build -O --small shown.dream -o "$out" ;;
  embed)
    exec sh "$root/engine/build.sh" release "$out" ;;
  lib|lib-stress)
    mkdir -p "$out"
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    sh objects.sh "$1" "$target" "$work"
    rm -f "$out/libday.a"
    if [ "$(uname)" = Darwin ]; then
      ld -r -exported_symbol '_day_*' "$work/lib.o" "$work/own.o" "$work/older.o" -o "$work/day.o"
      clang -dynamiclib "$work/day.o" -o "$out/libday.dylib" -install_name @rpath/libday.dylib -Wl,-dead_strip -Wl,-exported_symbol,'_day_*' -Wl,-no_compact_unwind
    else
      mv "$work/lib.o" "$work/day.o"
      clang -shared "$work/day.o" -o "$out/libday.so" -s -Wl,-soname,libday.so -Wl,--version-script,"$root/tools/exports.map" $hardened
    fi
    ar rcs "$out/libday.a" "$work/day.o"
    exit ;;
  *) echo "usage: engine/build.sh [release | fast | debug | shown | embed | lib | lib-stress] [OUTPUT]" >&2; exit 2 ;;
esac
[ -n "$target" ] || exec "$dream" build -O --small main.dream -o "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sh objects.sh day "$target" "$work"
if [ "$(uname)" = Linux ]; then
  clang "$work/day.o" "$work/main.o" "$work/older.o" -o "$out" -pie $hardened
  exit
fi
SDKROOT=${SDKROOT:-$(xcrun --show-sdk-path)}; export SDKROOT
clang "$work/day.o" "$work/main.o" "$work/older.o" -o "$out" -Wl,-dead_strip
