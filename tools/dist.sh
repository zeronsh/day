#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
all="linux-amd64 linux-arm64 linux-amd64-musl linux-arm64-musl windows-amd64 macos-arm64"
usage() {
  echo "usage: tools/dist.sh [-t] [target...]"
  echo "Builds build/dist/day-TARGET.{tar.gz,zip} with the program, the libraries and day.h. -t also runs them, under qemu or wine where needed."
  echo "DAY_CPU=NAME replaces the baseline processor. Needs tools/setup-cross.sh. Targets: $all"
  exit 2
}
check=
case ${1:-} in -t) check=1; shift ;; -*) usage ;; esac
[ $# -gt 0 ] || set -- $all
dist=build/dist
mkdir -p "$dist"
bare="-Wl,-T,tools/no-unwind.ld -Wl,--no-eh-frame-hdr"
llvm=$(dirname "$(readlink -f "$(command -v llvm-objcopy)")")

describe() {
  program=day; shared=libday.so
  case $1 in
    linux-amd64)      dream=x86_64-linux; cc=x86_64-linux-gnu.2.17 ;;
    linux-arm64)      dream=aarch64-linux; cc=aarch64-linux-gnu.2.17 ;;
    linux-amd64-musl) dream=x86_64-linux; cc=x86_64-linux-musl; shared= ;;
    linux-arm64-musl) dream=aarch64-linux; cc=aarch64-linux-musl; shared= ;;
    windows-amd64)    dream=x86_64-windows; cc=x86_64-windows-gnu; shared=day.dll; program=day.exe ;;
    macos-arm64)      dream=aarch64-macos; cc=aarch64-macos.11.0; shared=libday.dylib ;;
    *) usage ;;
  esac
  cc="zig cc -target $cc"
}

build() {
  describe "$1"
  out=$dist/day-$1; work=$dist/work/$1
  rm -rf "$out" "$work"; mkdir -p "$out/bin" "$out/lib" "$out/include" "$work"
  cp include/day.h "$out/include"; cp LICENSE "$out"
  case $1 in
    windows-*) sh engine/build-windows.sh "$work" ;;
    *) for kind in release lib; do CC=$cc sh engine/objects.sh $kind $dream "$work"; done ;;
  esac
  main="$work/day.o $work/main.o $work/older.o"; libs="-Wl,--as-needed -lm -ldl -lpthread -Wl,-z,now -Wl,-z,relro"
  case $1 in
    linux-*-musl) $cc $main -o "$out/bin/day" -static -s -Wl,-z,relro $bare ;;
    linux-*)
      $cc $main -o "$out/bin/day" -pie -s $libs $bare
      $cc -shared "$work/lib.o" -o "$out/lib/$shared" -s -Wl,-soname,$shared -Wl,--version-script,tools/exports.map $libs $bare ;;
    windows-*)
      cp "$work/day.exe" "$work/day.dll" "$out/bin"
      cp "$work/day.lib" "$work/libday.a" "$out/lib" ;;
    macos-*)
      mkdir -p "$work/sdk/usr/lib"
      cp "$(zig env | sed -n 's/.*lib_dir"* *[:=] *"\([^"]*\)".*/\1/p')/libc/darwin/libSystem.tbd" "$work/sdk/usr/lib"
      ld=$llvm/ld64.lld; [ -x "$ld" ] || ld=ld64.lld
      link="$ld -arch arm64 -platform_version macos 11.0 11.0 -syslibroot $work/sdk -lSystem -dead_strip -x -S -adhoc_codesign"
      $link $main -o "$out/bin/day" -e _main
      $link -dylib "$work/lib.o" "$work/unload.o" "$work/older.o" -o "$out/lib/$shared" -install_name "@rpath/$shared" -exported_symbol "_day_*"
      llvm-ar rcs --format=darwin "$out/lib/libday.a" "$work/lib.o" "$work/unload.o" "$work/older.o" ;;
  esac
  case $1 in linux-*)
    llvm-objcopy --remove-section .eh_frame "$work/lib.o"
    llvm-ar rcs --format=gnu "$out/lib/libday.a" "$work/lib.o" ;;
  esac
  cp "$out/lib/libday.a" "$dist/libday-$1.a"
  pack "$1"
}

pack() {
  python3 - "$dist" "day-$1" "$(git log -1 --format=%ct)" <<'P'
import gzip, os, sys, tarfile, time, zipfile
dist, name, stamp = sys.argv[1], sys.argv[2], int(sys.argv[3])
files = sorted(os.path.join(at, f) for at, _, fs in os.walk(os.path.join(dist, name)) for f in fs)
mode = lambda f: 0o755 if "/bin/" in f or ".so" in f or ".dylib" in f else 0o644
if "windows" in name:
    with zipfile.ZipFile(f"{dist}/{name}.zip", "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for f in files:
            i = zipfile.ZipInfo(os.path.relpath(f, dist), time.gmtime(stamp)[:6])
            i.external_attr, i.compress_type = mode(f) << 16, zipfile.ZIP_DEFLATED
            z.writestr(i, open(f, "rb").read())
else:
    with open(f"{dist}/{name}.tar.gz", "wb") as raw, gzip.GzipFile("", "wb", 9, raw, stamp) as g, tarfile.open(fileobj=g, mode="w") as t:
        for f in files:
            i = tarfile.TarInfo(os.path.relpath(f, dist))
            i.size, i.mode, i.mtime = os.path.getsize(f), mode(f), stamp
            with open(f, "rb") as data: t.addfile(i, data)
P
}

try() {
  describe "$1"
  out=$dist/day-$1; work=$dist/work/$1; run=
  case $1 in
    linux-arm64*) [ "$(uname -m)" = aarch64 ] || run="qemu-aarch64-static -L ${DAY_SYSROOT:-/usr/aarch64-linux-gnu}" ;;
    windows-*) run=wine; export WINEDEBUG=-all WINEPREFIX="${WINEPREFIX:-$HOME/.cache/day-engines/wine}"; mkdir -p "$WINEPREFIX"; wineboot -u > /dev/null 2>&1 || true; wineserver -w || true; wineserver -p300 || true ;;
    macos-*) [ "$(uname)" = Darwin ] || { echo "$1: built, not run"; return 0; } ;;
  esac
  [ -z "$run" ] || export SMOKE_SECONDS="${SMOKE_SECONDS:-90}"
  here=$PWD
  printf '#!/bin/sh\nexec %s %s "$@"\n' "$run" "$here/$out/bin/$program" > "$work/run-$1"
  chmod +x "$work/run-$1"
  sh tests/smoke.sh "$work/run-$1" > "$work/smoke.log" 2>&1 || { tail -20 "$work/smoke.log"; echo "$1: FAILED"; return 1; }
  native=$here/$dist/day-linux-$(uname -m | sed 's/x86_64/amd64/; s/aarch64/arm64/')/bin/day
  if [ -x "$native" ]; then
    for script in every_piece_of_syntax classes generators; do
      (cd tests/smoke && "$native" --compile $script.js > "$here/$work/native.day" && "$here/$work/run-$1" --compile $script.js > "$here/$work/other.day") &&
        "$native" "$work/other.day" | cmp - tests/smoke/$script.out && "$work/run-$1" "$work/native.day" | tr -d '\r' | cmp - tests/smoke/$script.out ||
        { echo "$1: FAILED compiled code from another machine: $script"; return 1; }
    done
  fi
  extra=; case $1 in *-musl) extra=-static ;; linux-*) extra="-ldl -lpthread -lm" ;; esac
  ways=host-static
  $cc -O1 -DBUDGET=2000 -Iinclude tests/embed/host.c "$out/lib/libday.a" $extra -o "$work/host-static.exe"
  if [ -n "$shared" ]; then
    ways="$ways host-shared"
    case $1 in
      windows-*) cp "$out/bin/$shared" "$work"; $cc -O1 -DBUDGET=2000 -Iinclude tests/embed/host.c "$out/lib/day.lib" -o "$work/host-shared.exe" ;;
      *) $cc -O1 -DBUDGET=2000 -Iinclude tests/embed/host.c -L"$out/lib" -lday -Wl,-rpath,"$here/$out/lib" -o "$work/host-shared.exe" ;;
    esac
  fi
  for way in $ways; do
    $run "$work/$way.exe" 2>&1 | tr -d '\r' > "$work/$way.log" || true
    cmp -s "$work/$way.log" tests/embed/host.out || { diff tests/embed/host.out "$work/$way.log" | head; echo "$1: FAILED $way"; return 1; }
  done
  if [ -n "$shared" ]; then
    guest="$here/$out/lib/$shared"; link="-ldl -lpthread -lm"
    case $1 in windows-*) guest=$shared link="-static -lpthread" ;; esac
    $cc -O1 -Iinclude tests/embed/guest.c $link -o "$work/guest.exe"
    (cd "$work" && timeout 100 $run ./guest.exe "$guest") > "$work/guest.log" 2>&1 || { tail -5 "$work/guest.log"; echo "$1: FAILED guest"; return 1; }
    ways="$ways guest"
  fi
  echo "$1: $(tail -1 "$work/smoke.log"), $ways ok"
}

if [ "${DAY_DIST_ONE:-}" ]; then "$DAY_DIST_ONE" "$1"; exit; fi
for t in "$@"; do describe "$t"; done
spread() { printf '%s\n' "$@" | xargs -P "${DAY_JOBS:-3}" -I{} sh tools/dist.sh {}; }
DAY_DIST_ONE=build spread "$@"
[ -z "$check" ] || DAY_DIST_ONE=try spread "$@"
(cd "$dist"; sha256sum day-*.tar.gz day-*.zip libday-*.a 2>/dev/null > SHA256SUMS || true)
for t in "$@"; do (cd "$dist/day-$t"; find . -type f ! -name day.h | sort | while read -r f; do echo "$t ${f#./} $(($(wc -c < "$f")))"; done); done
ls -l "$dist"/day-*.tar.gz "$dist"/day-*.zip 2>/dev/null | awk '{print $NF, $5}'
