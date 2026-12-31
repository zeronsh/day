#!/bin/sh
set -e
root=$(cd "$(dirname "$0")/.." && pwd)
out=${1:-$root/build/windows}
case $out in /*) ;; *) out=$PWD/$out ;; esac
target=x86_64-windows
. "$root/tools/dream.sh"
for tools in /opt/homebrew/opt/lld /opt/homebrew/opt/llvm /opt/homebrew/opt/lld@22 /opt/homebrew/opt/llvm@22; do PATH=$PATH:$tools/bin; done
export PATH
for tool in clang lld-link llvm-dlltool llvm-nm llvm-objcopy python3; do
  command -v "$tool" > /dev/null || { echo "engine/build-windows.sh needs $tool" >&2; exit 2; }
done
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$out" "$work/library" "$work/engine" "$work/outside"
cp -R "$root"/engine/[!.]* "$work/engine"
image_version "$work/engine"
perl -pi -e "s/const KEEPS_ROW: bool = true/const KEEPS_ROW: bool = false/" "$work/engine/step.dream"
flags="/nologo /machine:x64 /nodefaultlib /dynamicbase /nxcompat /opt:noref /Brepro"

compiled() {
  module=$1; shift
  "$dream" build -O --small $cpu --target=$target $module.dream "$@" > "$work/$module.log" 2>&1 || { cat "$work/$module.log" >&2; exit 1; }
  ! grep "the compiler made a mistake" "$work/$module.log" >&2 || exit 1
}
libraries() { for d in "$1"/*.def; do llvm-dlltool -m i386:x86-64 -d "$d" -l "${d%.def}.lib"; done; }

program() { cd "$work/engine"; compiled main --strip -o "$out/day.exe"; }

outside() { clang --target=x86_64-pc-windows-msvc -O2 -ffreestanding -mno-incremental-linker-compatible "$@" -c outside.c; }
library() {
  cp -R "$work"/engine/* "$work/outside"
  cd "$work/outside"
  compiled library -o "$work/library/whole.dll"
  python3 "$root/tools/pe-object.py" "$work/library/whole.dll" "$work/library/day.obj" "$work/library"
  llvm-objcopy --redefine-sym=day_new=own_new "$work/library/day.obj"
  rm "$work/library/whole.lib"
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
