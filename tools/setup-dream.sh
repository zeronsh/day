#!/bin/sh
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
told() { sed -n "s/^$1 //p" "$root/tools/dream.txt"; }
version=$(told version)
case $(uname -sm) in
  "Linux x86_64") machine=x86_64-linux ;;
  "Linux aarch64") machine=aarch64-linux ;;
  "Darwin arm64") machine=aarch64-macos ;;
  *) echo "Dream has no compiler for $(uname -sm)" >&2; exit 1 ;;
esac
prefix=${DREAM_PREFIX:-$HOME/.local}
home=$prefix/dream-$version
[ -x "$home/dream" ] || {
  work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
  curl -fsSL -o "$work/dream.tar.gz" "https://github.com/zeronsh/dream/releases/download/v$version/dream-$machine.tar.gz"
  if command -v sha256sum > /dev/null; then sum=sha256sum; else sum="shasum -a 256"; fi
  echo "$(told $machine)  $work/dream.tar.gz" | $sum -c - > /dev/null
  rm -rf "$home.part"; mkdir -p "$home.part"
  tar -xzf "$work/dream.tar.gz" -C "$home.part"
  rm -rf "$home"; mv "$home.part" "$home"
}
mkdir -p "$prefix/bin"
ln -sf "$home/dream" "$prefix/bin/dream"
"$prefix/bin/dream" --version
