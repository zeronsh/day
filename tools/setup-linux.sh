#!/bin/sh
set -eu
case $(uname -m) in
  x86_64) archive=odin-linux-amd64-dev-2026-12.tar.gz; sum=ba6a84b22abf05827792352b859a573ddca5c25c7fd1743ca9194609b11fec01 ;;
  aarch64) archive=odin-linux-arm64-dev-2026-12.tar.gz; sum=5355be842234b095c9ba3389f41f269aa8f207046b0027de263fec18f106d935 ;;
esac
cache="$HOME/.cache/day-engines"
prefix="$HOME/.local/odin"
mkdir -p "$cache" "$HOME/.local/bin"
if ! command -v clang >/dev/null || ! command -v cmake >/dev/null || [ ! -x /usr/bin/time ]; then
  root=; [ "$(id -u)" = 0 ] || root=sudo
  $root apt-get update -qq
  $root env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq clang lld cmake make git curl time binutils >/dev/null
fi

odin_setup() {
  [ -x "$prefix/odin" ] || {
    curl -fsSL -o "$cache/odin.tar.gz" "https://github.com/odin-lang/Odin/releases/download/dev-2026-12/$archive"
    echo "$sum  $cache/odin.tar.gz" | sha256sum -c --quiet
    mkdir -p "$prefix"
    tar -xzf "$cache/odin.tar.gz" -C "$prefix" --strip-components 1
    rm "$cache/odin.tar.gz"
  }
  ln -sf "$prefix/odin" "$HOME/.local/bin/odin"
  "$prefix/odin" version
}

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

odin_setup & odin_job=$!
quickjs_setup & quickjs_job=$!
checkout test262 https://github.com/tc39/test262 3bdf15a6e251c469fea90cc613486b84272785a7 & test262_job=$!
wait $odin_job; wait $quickjs_job; wait $test262_job
echo ready
