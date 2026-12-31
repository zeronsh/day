#!/bin/sh
set -e
root=$(cd "$(dirname "$0")" && pwd)
mode=${1:-release}
case $mode in
  release|stress|debug|fast|shown) out=${2:-$root/build/day-$mode} ;;
  lib|lib-stress) out=${2:-$root/build/$mode} ;;
  *) echo "usage: ./build.sh [release | stress | debug | fast | shown | lib | lib-stress] [OUTPUT]" >&2; exit 2 ;;
esac
case $out in /*) ;; *) out=$PWD/$out ;; esac
. "$root/tools/dream.sh"
cd "$root"
mkdir -p "$(dirname "$out")"
case $(uname -sm) in "Darwin arm64") target=aarch64-macos ;; "Linux x86_64") target=x86_64-linux ;; "Linux aarch64") target=aarch64-linux ;; *) target= ;; esac
case $mode in
  debug) exec "$dream" build $cpu src/main.dream -o "$out" ;;
  fast)  exec "$dream" build -O $cpu src/main.dream -o "$out" ;;
  shown) exec "$dream" build -O --small $cpu src/shown.dream -o "$out" ;;
esac
[ -n "$target" ] || { echo "build.sh: $(uname -sm) is no machine Day is built on" >&2; exit 2; }
hardened="-Wl,--as-needed -lm -ldl -lpthread -Wl,-z,now -Wl,-z,relro -Wl,-T,$root/tools/no-unwind.ld -Wl,--no-eh-frame-hdr"
libc=$(getconf GNU_LIBC_VERSION 2>/dev/null || true)
[ "$(printf '%s\n' "glibc 2.36" "$libc" | sort -V | head -1)" != "glibc 2.36" ] || hardened="$hardened -Wl,-z,pack-relative-relocs"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sh engine/objects.sh "$mode" "$target" "$work"
case $target in *-macos) export MACOSX_DEPLOYMENT_TARGET=${MACOSX_DEPLOYMENT_TARGET:-11.0} ;; esac
case $mode-$target in
  lib*)
    mkdir -p "$out"
    rm -f "$out/libday.a"
    if [ $target = aarch64-macos ]; then
      ld -r -exported_symbol '_day_*' "$work/lib.o" "$work/unload.o" "$work/older.o" -o "$work/day.o"
      clang -dynamiclib "$work/day.o" -o "$out/libday.dylib" -install_name @rpath/libday.dylib -Wl,-dead_strip -Wl,-exported_symbol,'_day_*' -Wl,-no_compact_unwind
    else
      mv "$work/lib.o" "$work/day.o"
      clang -shared "$work/day.o" -o "$out/libday.so" -s -Wl,-soname,libday.so -Wl,--version-script,"$root/tools/exports.map" $hardened
    fi
    ar rcs "$out/libday.a" "$work/day.o" ;;
  *-macos)
    SDKROOT=${SDKROOT:-$(xcrun --show-sdk-path)}; export SDKROOT
    clang "$work/day.o" "$work/main.o" "$work/older.o" -o "$out" -Wl,-dead_strip ;;
  *) clang "$work/day.o" "$work/main.o" "$work/older.o" -o "$out" -pie $hardened ;;
esac
