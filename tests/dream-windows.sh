#!/bin/sh
set -e
root=$(cd "$(dirname "$0")/.." && pwd); . "$root/tools/dream.sh"
out=$root/build/dream-windows; at=$root/bindings/dream
rm -rf "$out"
mkdir -p "$out"
for_windows() {
  command=$1 name=$2; shift 2
  "$dream" $command --target=x86_64-windows -o "$out/$name.exe" "$@" > "$out/$name.log" 2>&1 || { grep -A6 "error" "$out/$name.log"; exit 1; }
  ! grep "the compiler made a mistake" "$out/$name.log" || exit 1
  rm "$out/$name.log"
}
for_windows "test --no-run" tests "$at/tests/main.dream"
for_windows "test --no-run" tests-fast -O "$at/tests/main.dream"
for_windows build ends "$at/tests/ends.dream"
for_windows build stacks "$at/tests/stacks.dream"
for_windows build stacks-fast -O "$at/tests/stacks.dream"
for_windows build plugins -O "$at/examples/plugins.dream"
printf '@echo off\r\ncd /d "%%~dp0"\r\ndel errors.txt result.txt 2> nul\r\n' > "$out/run.cmd"
case_of() {
  printf '%b' "$3" >> "$out/expected.txt"
  printf '%s ended with %s\r\n' "$1" "$2" >> "$out/expected.txt"
  printf '%s.exe %s >> result.txt 2>> errors.txt\r\n>> result.txt call echo %s ended with %%%%errorlevel%%%%\r\n' "${1%% *}" "$(expr "$1 " : '[^ ]* \(.*\)')" "$1" >> "$out/run.cmd"
}
case_of tests 0 ''
case_of tests-fast 0 ''
case_of "ends none" 0 'one\ntwo\nthree\n'
case_of "ends panic" 101 'one\ntwo\n'
case_of "ends exit" 7 'one\ntwo\n'
case_of "ends fail" 1 'one\ntwo\n'
for end in lent nested waits; do case_of "ends $end" 101 'one\n'; done
case_of "stacks deep" 0 '6\n'
case_of "stacks-fast deep" 0 '6\n'
case_of plugins 0 "$(cat "$at/examples/plugins.txt")\n"
printf 'fc /b expected.txt result.txt > nul && echo all as expected || (type errors.txt & fc expected.txt result.txt)\r\n' >> "$out/run.cmd"
(cd "$root/build" && rm -f dream-windows.zip && python3 -m zipfile -c dream-windows.zip dream-windows)
ls -l "$root/build/dream-windows.zip"
if command -v wine > /dev/null; then
  rm -rf "$out-wine"
  cp -R "$out" "$out-wine"
  cd "$out-wine"
  perl -0777 -pi -e 's/NtCreateWaitCompletionPacket/"NtListenPort" . "\0" x 16/ge' ends.exe stacks.exe stacks-fast.exe
  WINEDEBUG=${WINEDEBUG:--all} wine cmd /c run.cmd || true
  cmp expected.txt result.txt
fi
