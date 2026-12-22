#!/bin/sh
set -eu
sum=02aa270f183da276e5b5920b1dac44a63f1a49e55050ebde3aecc9eb82f93239
prefix="$HOME/.local/zig"
root=; [ "$(id -u)" = 0 ] || root=sudo
$root env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq clang lld llvm qemu-user-static libc6-arm64-cross wine wine64 >/dev/null
[ -x "$prefix/zig" ] || {
  mkdir -p "$prefix"
  curl -fsSL -o "$prefix/zig.tar.xz" https://ziglang.org/download/0.15.2/zig-x86_64-linux-0.15.2.tar.xz
  echo "$sum  $prefix/zig.tar.xz" | sha256sum -c --quiet
  tar -xJf "$prefix/zig.tar.xz" -C "$prefix" --strip-components 1
  rm "$prefix/zig.tar.xz"
}
ln -sf "$prefix/zig" "$HOME/.local/bin/zig"
zig version
echo ready
