#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
cache="$HOME/.cache/day-engines"
mkdir -p "$cache"
if ! command -v clang >/dev/null || ! command -v cmake >/dev/null || [ ! -x /usr/bin/time ]; then
  root=; [ "$(id -u)" = 0 ] || root=sudo
  $root apt-get update -qq
  $root env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq clang lld llvm python3 cmake make git curl time binutils >/dev/null
fi

checkout() {
  [ -d "$cache/$1/.git" ] || git init -q "$cache/$1"
  [ "$(git -C "$cache/$1" rev-parse -q --verify HEAD || true)" = "$3" ] || {
    git -C "$cache/$1" fetch -q --depth 1 "$2" "$3"
    git -C "$cache/$1" checkout -q FETCH_HEAD
  }
}

quickjs_setup() {
  checkout quickjs-ng https://github.com/quickjs-ng/quickjs 664effea99bd2d0dcb22e7359e10c724dedf10f3
  cmake -S "$cache/quickjs-ng" -B "$cache/quickjs-ng/build" -DCMAKE_BUILD_TYPE=Release >/dev/null
  cmake --build "$cache/quickjs-ng/build" -j 4 --target qjs_exe >/dev/null
}

tools/setup-dream.sh & dream_job=$!
quickjs_setup & quickjs_job=$!
checkout test262 https://github.com/tc39/test262 3bdf15a6e251c469fea90cc613486b84272785a7 & test262_job=$!
wait $dream_job; wait $quickjs_job; wait $test262_job
echo ready
