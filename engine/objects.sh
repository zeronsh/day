#!/bin/sh
set -e
[ $# -eq 3 ] || { echo "usage: engine/objects.sh day|lib|lib-stress TARGET DIRECTORY, with CC as the C compiler for TARGET" >&2; exit 2; }
root=$(cd "$(dirname "$0")/.." && pwd)
kind=$1 target=$2; mkdir -p "$3"; out=$(cd "$3" && pwd)
dream=${DREAM:-dream} cc=${CC:-clang}
first() { for tool in "$@"; do ! command -v "$tool" || return 0; done; echo "engine/objects.sh needs $1" >&2; exit 2; }
ar=$(first ar llvm-ar)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
c() { $cc -O2 -fPIC -fvisibility=hidden -fno-asynchronous-unwind-tables -c "$1" -o "$2"; }
shared() { case $target in *-macos) $cc -dynamiclib "$@" ;; *) $cc -shared "$@" ;; esac; }
compiled() {
  "$dream" build -O --small ${DAY_CPU:+"--cpu=$DAY_CPU"} "--target=$target" "--library-path=$work" "$1" -o "$work/made.a" > "$work/log" 2>&1 || { cat "$work/log" >&2; exit 1; }
  (cd "$work" && "$ar" x made.a)
  chmod u+rw "$work/dream.o"
}
renamed() { perl -0777 -pi -e "$1" "$work/dream.o"; }
shorter() {
  [ -z "$DAY_PAIR" ] || cp "$work/dream.o" "$DAY_PAIR/before.o"
  case $target in
    x86_64-linux) python3 "$root/tools/settle-elf.py" "$work/dream.o" "$work/dream.o" || echo "the object stays as the compiler made it" >&2 ;;
    aarch64-linux) python3 "$root/tools/share-tails.py" "$work/dream.o" "$work/dream.o" || echo "the object stays as the compiler made it" >&2 ;;
    aarch64-macos) python3 "$root/tools/share-tails.py" "$work/dream.o" "$work/dream.o" ;;
  esac
  [ -z "$DAY_PAIR" ] || cp "$work/dream.o" "$DAY_PAIR/after.o"
}
settled() {
  case $target in
    *-macos)
      grep -q ownsync "$work/older.o" || return 0
      renamed 's/\0_os_sync_(?=wa)/\0_ownsync_/g; s/(\x32\0\0\0\x18\0\0\0\x01\0\0\0)\0\0\x0e\0/$1\0\0\x0b\0/' ;;
    *) renamed 's/\0__cxa_thread_atexit_impl\0/\0own_called_at_thread_end\0/ == 1 or die "the runtime hears the end of a thread in another way\n"' ;;
  esac
}

mkdir "$work/engine"
cp -R "$root"/engine/[!.]* "$work/engine"
cd "$work/engine"
[ "$kind" != lib-stress ] || perl -pi -e "s/pub stress: u32 = 0/pub stress: u32 = ${DAY_GC_STRESS:-1}/" heap.dream
! grep -q "pub stress: u32 = 0$" heap.dream || perl -pi -e "s/const STRESSES: bool = true/const STRESSES: bool = false/" heap.dream
case $target in x86_64-*) perl -pi -e "s/const KEEPS_ROW: bool = true/const KEEPS_ROW: bool = false/" step.dream ;; esac
case $target in aarch64-*) perl -pi -e "s/const TURNS: bool = false/const TURNS: bool = true/" peephole.dream ;; esac
c older.c "$work/older.o"
case $kind in
  day)
    c program.c "$out/main.o"
    compiled program.dream
    shorter
    settled
    cp "$work/dream.o" "$out/day.o"
    cp "$work/older.o" "$out" ;;
  lib|lib-stress)
    c outside.c "$work/own.o"
    case $target in *-macos) stub=libday_own.dylib ;; *) stub=libday_own.so ;; esac
    shared -O2 -fPIC outside.c older.c -o "$work/$stub"
    compiled library.dream
    case $target in
      *-macos) renamed 's/\0_sigaction\0/\0_own_quiet\0/g; s/\0_sigaltstack\0/\0_own_quietly\0/g'; shorter; settled ;;
      *)
        shorter
        settled
        case $target in
          x86_64-*)
            renamed 's/\0day_new\0/\0own_new\0/g == 1 or die "the library begins a VM in another way\n"'
            renamed 's/(\xb8\x01\0\0\0\x87\x45\0\x41\x89\xc5\x85\xc0)\x75/$1\xeb/g == 1 or die "the runtime sets its signal handlers in another way\n"' ;;
          aarch64-*) renamed 's/(\x34\xfd\x0b\xc8\xcb\xff\xff\x35\xf4\x03\x0a\xaa)(..\0\xb5)/$1 . pack("V", 0x14000000 | unpack("V", $2) >> 5 & 0x7ffff)/gse == 1 or die "the runtime sets its signal handlers in another way\n"' ;;
        esac ;;
    esac
    case $target in
      *-macos) cp "$work/dream.o" "$out/lib.o"; cp "$work/own.o" "$work/older.o" "$out" ;;
      *)
        ld=$(first ld.lld ld); objcopy=$(first llvm-objcopy objcopy)
        "$ld" -r "$work/dream.o" "$work/own.o" "$work/older.o" -o "$out/lib.o"
        "$objcopy" -w --keep-global-symbol='day_*' "$out/lib.o" ;;
    esac ;;
  *) echo "unknown kind $kind" >&2; exit 2 ;;
esac
