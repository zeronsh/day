#!/bin/sh
set -e
root=$(cd "$(dirname "$0")/.." && pwd)
out=$root/build/windows-check
cc=${CC_WINDOWS:-x86_64-w64-mingw32-gcc}
command -v "$cc" > /dev/null || { echo "tests/windows.sh needs $cc" >&2; exit 2; }
rm -rf "$out"
mkdir -p "$out/tests"
sh "$root/engine/build-windows.sh" "$out"
cd "$root"
for kind in smoke builtins semantics modules; do cp -R "tests/$kind" "$out/tests"; done
for t in api interrupt threads together misuse host nested storm chaos sequence saved hostile guest; do
  case $t in hostile) load=1 ;; *) load=3 ;; esac
  "$cc" -O1 -DSLACK=5000 -DBUDGET=1000 -DLOAD=$load -Iinclude "tests/embed/$t.c" "$out/day.lib" -static -lpthread -o "$out/$t.exe" &
  "$cc" -O1 -DSLACK=5000 -DBUDGET=1000 -DLOAD=$load -Iinclude "tests/embed/$t.c" "$out/libday.a" -static -lpthread -o "$out/static-$t.exe" &
done
"$cc" -O2 tests/windows/check.c -lpsapi -static -o "$out/check.exe"
wait
cp tests/embed/host.out "$out"
echo > "$out/empty.js"
echo 'const all = []; for (let i = 0; i < 300000; i++) all.push({ x: i });' > "$out/objects.js"
{
  for file in tests/smoke/*.js tests/builtins/*.js tests/semantics/*.js tests/modules/*.mjs; do
    case $file in */heap_limit*) limit="--heap-limit 8 " ;; *) limit= ;; esac
    echo "${file%.*}.out|day.exe $limit$file"
  done
  echo "host.out|host.exe"
  echo "host.out|static-host.exe"
  echo "-|guest.exe"
  for t in api misuse threads together interrupt saved hostile; do echo "-|$t.exe"; echo "-|static-$t.exe"; done
  for i in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do echo "-|api.exe $i"; done
  for i in 0 1 2 3 4 5 6 7; do echo "-|nested.exe $i"; echo "-|static-nested.exe $i"; done
  for i in 1 2; do echo "-|chaos.exe $i 5000"; echo "-|sequence.exe $i 10000"; done
  for i in 0 1 2 3 4 5 6 7; do echo "-|interrupt.exe $i 8"; done
  for shard in 0 1 2 3; do
    echo "-|storm.exe $shard 2 $(ls tests/smoke/*.js tests/builtins/*.js tests/semantics/*.js tests/modules/*.mjs | awk "NR % 4 == $shard && !/hostile|heap_limit/" | tr '\n' ' ')"
  done
} > "$out/cases.txt"
(cd "$root/build" && rm -f windows-check.zip && python3 -m zipfile -c windows-check.zip windows-check)
ls -l "$root/build/windows-check.zip"
if command -v wine > /dev/null; then cd "$out" && WINEDEBUG=${WINEDEBUG:--all} wine check.exe; fi
