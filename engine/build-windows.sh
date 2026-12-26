#!/bin/sh
set -e
root=$(cd "$(dirname "$0")/.." && pwd)
out=${1:-$root/build/windows}
case $out in /*) ;; *) out=$PWD/$out ;; esac
. "$root/tools/dream.sh"
for tools in /opt/homebrew/opt/lld /opt/homebrew/opt/llvm /opt/homebrew/opt/lld@22 /opt/homebrew/opt/llvm@22; do PATH=$PATH:$tools/bin; done
export PATH
for tool in clang lld-link llvm-dlltool llvm-nm python3; do
  command -v "$tool" > /dev/null || { echo "engine/build-windows.sh needs $tool" >&2; exit 2; }
done
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$out" "$work/program" "$work/library" "$work/engine" "$work/outside"
cp -R "$root"/engine/[!.]* "$work/engine"
image_version "$work/engine"
perl -pi -e "s/const KEEPS_ROW: bool = true/const KEEPS_ROW: bool = false/" "$work/engine/step.dream"
flags="/nologo /machine:x64 /nodefaultlib /dynamicbase /nxcompat /opt:noref /Brepro"

compiled() { "$dream" build -O --small ${DAY_CPU:+"--cpu=$DAY_CPU"} --target=x86_64-windows "$1" -o "$2" > "$2.log" 2>&1 || { cat "$2.log" >&2; exit 1; }; }
object() {
  python3 "$root/tools/settle-elf.py" "$1/day.elf" "$1/day.elf" || echo "the object stays as the compiler made it" >&2
  python3 "$root/tools/pe-object.py" close "$1/day.elf" "$1/day.obj"
}
without_sockets() {
  [ "$(sed 1,2d "$1/ws2_32.def" 2> /dev/null | sort | xargs)" = "$(printf 'closesocket\nWSAGetLastError\n' | sort | xargs)" ] || return 0
  echo 'static void never(void) { __builtin_trap(); } void *const __imp_closesocket = never, *const __imp_WSAGetLastError = never;' |
    clang --target=x86_64-pc-windows-msvc -O2 -ffreestanding -x c -c - -o "$1/sockets.obj"
  rm "$1/ws2_32.def"
}
libraries() { for d in "$1"/*.def; do llvm-dlltool -m i386:x86-64 -d "$d" -l "${d%.def}.lib"; done; }

program() {
  cd "$work/engine"
  compiled main.dream "$work/program/whole.exe"
  if ! python3 "$root/tools/pe-object.py" open "$work/program/whole.exe" "$work/program/day.elf" "$work/program"; then
    echo "day.exe stays as the compiler made it" >&2
    cp "$work/program/whole.exe" "$out/day.exe"
    return
  fi
  object "$work/program"
  without_sockets "$work/program"
  libraries "$work/program"
  lld-link $flags /highentropyva:no /entry:dream_windows_begin /subsystem:console,6.0 /base:0x400000 /stack:0x800000,0x10000 "/out:$out/day.exe" "$work"/program/*.obj "$work"/program/*.lib
}

case ${DAY_CPU:-} in x86-64-v2) base=-DDAY_V2 ;; *) base= ;; esac
outside() { clang $base --target=x86_64-pc-windows-msvc -O2 -ffreestanding -mno-incremental-linker-compatible "$@" -c outside.c; }
library() {
  cp -R "$work"/engine/* "$work/outside"
  cd "$work/outside"
  compiled library.dream "$work/library/whole.dll"
  python3 "$root/tools/pe-object.py" open "$work/library/whole.dll" "$work/library/day.elf" "$work/library" --library
  perl -0777 -pi -e 's/\0day_new\0/\0own_new\0/g == 1 or die "the library begins a VM in another way\n"' "$work/library/day.elf"
  rm "$work/library/whole.lib"
  object "$work/library"
  outside -DALONE -o "$work/library/alone.obj"
  outside -o "$work/library/own.obj"
  llvm-nm -u "$work/library/own.obj" | sed -n 's/.*__imp_//p' > "$work/used"
  cat "$work"/library/*.def > "$work/told"
  grep -vxFf "$work/told" "$work/used" >> "$work/library/kernel32.def" || true
  libraries "$work/library"
  { printf 'LIBRARY day.dll\nEXPORTS\nday_interrupt\nday_new_error\n'; cat "$work/library/exports"; } > "$work/day.def"
  lld-link $flags /dll /entry:DllMain "/def:$work/day.def" "/implib:$out/day.lib" "/out:$out/day.dll" "$work/library/day.obj" "$work/library/alone.obj" "$work"/library/*.lib
  cd "$work/library"
  llvm-nm day.obj own.obj | sed -n 's/^.* [A-Z] \(\(own\|dream\)_[a-z0-9_]*\)$/\1 day_\1/p' | sort -u > names
  for part in day own; do llvm-objcopy --redefine-syms=names $part.obj; done
  lld-link /lib /nologo /out:libday.a day.obj own.obj $(ls *.lib | grep -v kernel32)
  cp libday.a "$out"
}

program &
first=$!
library
wait $first
cp "$root/include/day.h" "$out"
ls -l "$out"
