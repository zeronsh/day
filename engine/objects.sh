#!/bin/sh
set -e
[ $# -eq 3 ] || { echo "usage: engine/objects.sh release|stress|lib|lib-stress TARGET DIRECTORY, with CC as the C compiler for TARGET" >&2; exit 2; }
root=$(cd "$(dirname "$0")/.." && pwd)
kind=$1 target=$2; mkdir -p "$3"; out=$(cd "$3" && pwd)
. "$root/tools/dream.sh"
cc=${CC:-clang}
first() { for tool in "$@"; do ! command -v "$tool" || return 0; done; echo "engine/objects.sh needs $1" >&2; exit 2; }
ar=$(first ar llvm-ar)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
case $target in *-macos) export MACOSX_DEPLOYMENT_TARGET=${MACOSX_DEPLOYMENT_TARGET:-11.0} ;; esac
case $target in x86_64-*) frame=-fno-omit-frame-pointer ;; *) frame= ;; esac
c() { $cc -O2 $frame -g0 -fno-ident -fPIC -fvisibility=hidden -fno-asynchronous-unwind-tables -c "$1" -o "$2"; }
shared() { case $target in *-macos) $cc -dynamiclib "$@" ;; *) $cc -shared "$@" ;; esac; }
compiled() {
  "$dream" build -O --small $cpu "--target=$target" "--library-path=$work" "$1" -o "$work/made.a" > "$work/log" 2>&1 || { cat "$work/log" >&2; exit 1; }
  ! grep "the compiler made a mistake" "$work/log" >&2 || exit 1
  (cd "$work" && "$ar" x made.a)
  chmod u+rw "$work/dream.o"
}
renamed() { perl -0777 -pi -e "$1" "$work/dream.o"; }
settled() {
  case $target in
    *-macos)
      grep -q ownsync "$work/older.o" || return 0
      renamed 's/\0_os_sync_(?=wa)/\0_ownsync_/g == 4 or die "the runtime waits and wakes in another way\n"'
      renamed 's/(\x32\0\0\0\x18\0\0\0\x01\0\0\0)\0\x04\x0e\0/$1\0\0\x0b\0/g == 1 or die "the object asks for another macOS\n"' ;;
    *) renamed 's/\0__cxa_thread_atexit_impl\0/\0own_called_at_thread_end\0/g == 1 or die "the runtime hears the end of a thread in another way\n"' ;;
  esac
}

cd "$root"
case $kind in *stress) copy_source "$work/tree"; cd "$work/tree"; let_stress . "${DAY_GC_STRESS:-1}" ;; esac
c engine/older.c "$work/older.o"
case $kind in
  release|stress)
    c engine/program.c "$out/main.o"
    compiled src/program.dream
    settled
    cp "$work/dream.o" "$out/day.o"
    cp "$work/older.o" "$out" ;;
  lib|lib-stress)
    c engine/outside.c "$work/own.o"
    case $target in *-macos) stub=libday_own.dylib ;; *) stub=libday_own.so ;; esac
    shared -O2 -fPIC engine/outside.c engine/older.c -o "$work/$stub"
    compiled src/library.dream
    settled
    case $target in x86_64-*) renamed 's/\0day_new\0/\0own_new\0/g == 1 or die "the library begins a VM in another way\n"' ;; esac
    case $target in
      *-macos) cp "$work/dream.o" "$out/lib.o"; cp "$work/own.o" "$work/older.o" "$out" ;;
      *)
        ld=$(first ld.lld ld); objcopy=$(first llvm-objcopy objcopy)
        "$ld" -r "$work/dream.o" "$work/own.o" "$work/older.o" -o "$out/lib.o"
        "$objcopy" -w --keep-global-symbol='day_*' --strip-symbol='$[xd]*' "$out/lib.o" ;;
    esac ;;
  *) echo "unknown kind $kind" >&2; exit 2 ;;
esac
