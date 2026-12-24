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
short() { case $(uname -sm) in "Linux x86_64") python3 "$root/tools/settle-elf.py" "$1" "$1" || echo "the object stays as the compiler made it" >&2 ;; esac; }
case ${1:-release} in
  debug) exec "$dream" build main.dream -o "$out" ;;
  fast)  exec "$dream" build -O --accept-assume main.dream -o "$out" ;;
  release) ;;
  shown) exec "$dream" build -O --small --accept-assume shown.dream -o "$out" ;;
  embed)
    exec sh "$root/engine/build.sh" release "$out" ;;
  lib|lib-stress)
    mkdir -p "$out"
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    mkdir "$work/engine"
    cp -R ./[!.]* "$work/engine"
    cd "$work/engine"
    [ "$1" = lib ] || perl -pi -e "s/pub stress: u32 = 0/pub stress: u32 = ${DAY_GC_STRESS:-1}/" heap.dream
    clang -O2 -fPIC -c outside.c -o "$work/own.o"
    case $(uname) in
      Darwin) clang -dynamiclib "$work/own.o" -o "$work/libday_own.dylib" ;;
      *) clang -shared "$work/own.o" -o "$work/libday_own.so" ;;
    esac
    "$dream" build -O --small --accept-assume --library-path="$work" library.dream -o "$work/libday.a" > "$work/log" 2>&1 || { cat "$work/log" >&2; exit 1; }
    (cd "$work" && ar x libday.a)
    if [ "$(uname -sm)" = "Darwin arm64" ]; then
      python3 "$root/tools/share-tails.py" "$work/dream.o" "$work/dream.o"
      python3 "$root/tools/place-handlers.py" "$work/dream.o" "$work/dream.o"
    fi
    perl -pi -e 's/\0(_?)sigaction\0/\0$1own_quiet\0/g; s/\0(_?)sigaltstack\0/\0$1own_quietly\0/g' "$work/dream.o"
    short "$work/dream.o"
    if [ "$(uname -sm)" = "Linux x86_64" ]; then
      perl -0777 -pi -e 's/(\xb8\x01\0\0\0\x87\x45\0\x41\x89\xc5\x85\xc0)\x75/$1\xeb/g == 1 or die "the runtime sets its signal handlers in another way\n"' "$work/dream.o"
    fi
    rm -f "$out/libday.a"
    if [ "$(uname)" = Darwin ]; then
      ld -r -exported_symbol '_day_*' "$work/dream.o" "$work/own.o" -o "$work/day.o"
      clang -dynamiclib "$work/day.o" -o "$out/libday.dylib" -install_name @rpath/libday.dylib -Wl,-dead_strip -Wl,-exported_symbol,'_day_*' -Wl,-no_compact_unwind
    else
      ld -r "$work/dream.o" "$work/own.o" -o "$work/day.o"
      objcopy -w --keep-global-symbol='day_*' "$work/day.o"
      clang -shared "$work/day.o" -o "$out/libday.so" -s -Wl,-soname,libday.so -Wl,--version-script,"$root/tools/exports.map" $hardened
    fi
    ar rcs "$out/libday.a" "$work/day.o"
    exit ;;
  *) echo "usage: engine/build.sh [release | fast | debug | shown | embed | lib | lib-stress] [OUTPUT]" >&2; exit 2 ;;
esac
case $(uname -sm) in "Darwin arm64"|"Linux x86_64") ;; *) exec "$dream" build -O --small --accept-assume main.dream -o "$out" ;; esac
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
"$dream" build -O --small --accept-assume main.dream -o "$out" > "$work/log" 2>&1 || { cat "$work/log" >&2; exit 1; }
cp dream.assume "$work/assume"
"$dream" build -O --small --accept-assume program.dream -o "$work/libday.a" > "$work/log" 2>&1 || { cp "$work/assume" dream.assume; cat "$work/log" >&2; exit 1; }
cp "$work/assume" dream.assume
(cd "$work" && ar x libday.a)
printf '#include <stddef.h>\nvoid day_program(int, size_t);\nint main(int n, char **words) { day_program(n, (size_t)words); return 0; }\n' > "$work/main.c"
clang -O2 -c "$work/main.c" -o "$work/main.o"
if [ "$(uname)" = Linux ]; then
  short "$work/dream.o"
  clang "$work/dream.o" "$work/main.o" -o "$out" -pie $hardened
  exit
fi
python3 ../tools/share-tails.py "$work/dream.o" "$work/dream.o"
python3 ../tools/place-handlers.py "$work/dream.o" "$work/placed.o"
SDKROOT=${SDKROOT:-$(xcrun --show-sdk-path)}; export SDKROOT
clang "$work/placed.o" "$work/main.o" -o "$out" -Wl,-dead_strip
