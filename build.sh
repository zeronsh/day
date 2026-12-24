#!/bin/sh
set -e
cd "$(dirname "$0")"
mode=${1:-release}; out=${2:-build/day-$mode}
case $mode in lib*|quickjs*) out=${2:-build/$mode} ;; esac
mkdir -p "$(dirname "$out")"
if [ "${DAY_ENGINE:-odin}" = dream ]; then exec sh engine/build.sh "$mode" "$out"; fi
set --
case "$mode $(uname)" in "asan Darwin"|"embed-asan Darwin"|"fuzz-image Darwin") set -- -extra-linker-flags:"-Wl,-stack_size,0x2000000" ;; esac
gc="-define:DAY_GC_SLICE=${DAY_GC_SLICE:-0} -define:DAY_GC_VERIFY=${DAY_GC_VERIFY:-1}"
small="-o:size -no-bounds-check -disable-assert -no-type-assert -source-code-locations:none"
[ $mode != flags ] || { echo "$small"; exit; }
small="$small -microarch:${DAY_CPU:-native}"
hardened="-Wl,--as-needed -lm -ldl -lpthread -Wl,-z,now -Wl,-z,relro -Wl,-T,tools/no-unwind.ld -Wl,--no-eh-frame-hdr"
if [ "$(uname)" = Linux ]; then
  libc=$(getconf GNU_LIBC_VERSION 2>/dev/null || true)
  [ "$(printf '%s\n' "glibc 2.36" "$libc" | sort -V | head -1)" != "glibc 2.36" ] || hardened="$hardened -Wl,-z,pack-relative-relocs"
fi
space() { [ "$(uname -sm)" != "Darwin arm64" ] || python3 tools/space-handlers.py "$1" "$1"; }
object() {
  object=$1; shift
  case "$* $(clang -march="${DAY_CPU:-native}" -### -c -x c /dev/null 2>&1)" in
    *" -debug "*) odin build "$@" -out:"$object" -build-mode:obj -reloc-mode:pic ;;
    *'"-target-cpu" "skylake'*|*'"-target-cpu" "cascadelake"'*)
      odin build "$@" -out:"${object%.o}.S" -build-mode:asm -reloc-mode:pic
      clang -c -x assembler -march="${DAY_CPU:-native}" -mbranches-within-32B-boundaries "${object%.o}.S" -o "$object"
      rm "${object%.o}.S" ;;
    *) odin build "$@" -out:"$object" -build-mode:obj -reloc-mode:pic; space "$object" ;;
  esac
}
library() {
  mkdir -p "$out"
  object "$out/day.o" lib -no-entry-point -disable-non-constant-globals -define:DAY_EMBED=true -define:DAY_HOST_STATS="${DAY_HOST_STATS:-false}" ${DAY_DEFINES:-} "$@"
  rm -f "$out/libday.a"
}
quickjs() {
  headers=${QUICKJS_HEADERS:?set it to the folder with quickjs-atom.h of the QuickJS version to stand in for}
  mkdir -p "$out"
  odin build compat/quickjs -out:"$out/day.o" -build-mode:obj -reloc-mode:pic -no-entry-point -disable-non-constant-globals -define:DAY_EMBED=true -define:DAY_QUICKJS=true -define:DAY_HOST_STATS="${DAY_HOST_STATS:-false}" "$@"
  case " $* " in *" -debug "*) ;; *) space "$out/day.o" ;; esac
  clang -c compat/quickjs/helpers.c -o "$out/helpers.o" -O2 -fPIC -I"$headers"
  rm -f "$out/libquickjs.a"
  ar rcs "$out/libquickjs.a" "$out"/*.o
  rm "$out"/*.o
}
case $mode in
  debug)   exec odin build cmd/day -out:"$out" -debug -o:none ;;
  release|embed) set -- $small
    [ $mode = release ] || set -- "$@" -define:DAY_EMBED=true
    [ "$(uname -sm)" != "Darwin x86_64" ] || exec odin build cmd/day -out:"$out" "$@" -extra-linker-flags:-Wl,-no_compact_unwind
    object "$out.o" cmd/day "$@"
    [ "$(uname)" = Linux ] || hardened="-Wl,-dead_strip -Wl,-no_compact_unwind"
    clang "$out.o" -o "$out" -pie $hardened
    rm "$out.o" ;;
  boundary) exec odin build cmd/day -out:"$out" -debug -o:speed -define:DAY_BOUNDARY=true ;;
  roundtrip) exec odin build cmd/day -out:"$out" -debug -o:speed -define:DAY_ROUNDTRIP=true ;;
  asan)    exec odin build cmd/day -out:"$out" -debug -o:none -sanitize:address -define:DAY_GC_STRESS="${DAY_GC_STRESS:-0}" $gc "$@" ;;
  embed-asan) exec odin build cmd/day -out:"$out" -debug -o:none -sanitize:address -define:DAY_EMBED=true "$@" ;;
  fuzz-image) exec odin build tests/image -out:"$out" -debug -o:none -sanitize:address -define:DAY_EMBED=true -define:DAY_VERIFY=false "$@" ;;
  stress)  exec odin build cmd/day -out:"$out" -debug -o:speed -define:DAY_GC_STRESS="${DAY_GC_STRESS:-1}" $gc ;;
  lib)     library $small
    if [ "$(uname)" = Linux ]; then
      clang -shared "$out/day.o" -o "$out/libday.so" -s -Wl,-soname,libday.so -Wl,--version-script,tools/exports.map $hardened
      objcopy --remove-section .eh_frame "$out/day.o"
    else clang -dynamiclib "$out/day.o" -o "$out/libday.dylib" -install_name @rpath/libday.dylib -Wl,-exported_symbol,'_day_*' -Wl,-no_compact_unwind; fi
    ar rcs "$out/libday.a" "$out/day.o"
    rm "$out/day.o" ;;
  lib-asan) library -debug -o:none -sanitize:address -define:DAY_GC_STRESS="${DAY_GC_STRESS:-0}" $gc
    ar rcs "$out/libday.a" "$out/day"*.o
    rm "$out/day"*.o ;;
  lib-stress) library -debug -o:speed -define:DAY_GC_STRESS="${DAY_GC_STRESS:-1}" $gc
    ar rcs "$out/libday.a" "$out/day"*.o
    rm "$out/day"*.o ;;
  lib-tsan) library -debug -o:speed -sanitize:thread
    ar rcs "$out/libday.a" "$out/day"*.o
    rm "$out/day"*.o ;;
  quickjs) quickjs $small ;;
  quickjs-asan) quickjs -debug -o:none -sanitize:address -define:DAY_GC_STRESS="${DAY_GC_STRESS:-0}" ;;
  quickjs-stress) quickjs -debug -o:speed -define:DAY_GC_STRESS="${DAY_GC_STRESS:-1}" ;;
  *) echo "unknown mode $mode" >&2; exit 2 ;;
esac
