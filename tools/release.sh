#!/bin/sh
set -eu
cd "$(git rev-parse --show-toplevel)"
version=$(sed -n 's/^version = "\(.*\)"/\1/p' bindings/rust/Cargo.toml)
list=bindings/rust/prebuilt.txt; dist=build/dist; repo=zeronsh/day
stop() { echo "release: $*" >&2; exit 1; }
sums() { sed -n -e 's/^\([0-9a-f]*\)  libday-\(.*\)\.a$/\2 \1/p' -e 's/^\([0-9a-f]*\)  libday-\(.*\.lib\)$/\2 \1/p' -e 's/^\([0-9a-f]*\)  libday-\(.*\.dll\)$/\2 \1/p' "$dist/SHA256SUMS"; }
case ${1:-} in
  build)
    rm -rf "$dist"
    sh tools/dist.sh
    [ "$(sums | wc -l)" -eq 7 ] || stop "not every target was built"
    {
      [ "${DAY_ENGINE:-odin}" = odin ] || echo "engine $DAY_ENGINE"
      echo "source $(python3 tools/source-hash.py)"
      sums
    } > "$list"
    echo "built $version, now test it, commit $list and run tools/release.sh publish" ;;
  publish)
    [ -z "$(git status --porcelain --untracked-files=no)" ] || stop "commit your changes first"
    git fetch -q origin main
    [ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || stop "push main first"
    (cd "$dist" && sha256sum -c --quiet SHA256SUMS) || stop "the files in $dist changed since they were built"
    sums | while read -r line; do grep -qx "$line" "$list" || stop "$list does not list the files in $dist"; done
    set -- "$dist"/libday-*.a
    ! grep -q '^windows-amd64\.lib ' "$list" || set -- "$@" "$dist"/libday-*.lib "$dist"/libday-*.dll
    git tag -a "v$version" -m "Day $version"
    git push -q origin "v$version"
    gh release create "v$version" -R "$repo" --title "Day $version" --notes "${NOTES:-Day $version}" "$dist"/day-*.tar.gz "$dist"/day-*.zip "$@" "$dist/SHA256SUMS" ;;
  *) echo "usage: tools/release.sh build|publish"; exit 2 ;;
esac
