#!/bin/sh
set -eu
cd "$(git rev-parse --show-toplevel)"
version=$(sed -n 's/^version = "\(.*\)"/\1/p' bindings/rust/Cargo.toml)
list=bindings/rust/prebuilt.txt; dist=build/dist; repo=zeronsh/day
stop() { echo "release: $*" >&2; exit 1; }
sums() { sed -n 's/^\([0-9a-f]*\)  libday-\(.*\)\.a$/\2 \1/p' "$dist/SHA256SUMS"; }
case ${1:-} in
  build)
    rm -rf "$dist"
    sh tools/dist.sh
    [ "$(sums | wc -l)" -eq 6 ] || stop "not every target was built"
    {
      echo "source $(python3 tools/source-hash.py)"
      sums
    } > "$list"
    echo "built $version, now test it, commit $list, run tools/release.sh try and then publish" ;;
  try|publish)
    run() { "$@"; }
    if [ "$1" = try ]; then run() { echo "would run: $*"; }; fi
    [ -z "$(git status --porcelain --untracked-files=no)" ] || stop "commit your changes first"
    git fetch -q origin main --tags
    [ -z "$(git tag -l "v$version")" ] || stop "$version is released already, raise the version in bindings/rust/Cargo.toml"
    if [ "$(git rev-parse HEAD)" != "$(git rev-parse origin/main)" ]; then
      [ "$1" = try ] || stop "push main first"
      echo "main is another commit, publish would stop here"
    fi
    (cd "$dist" && sha256sum -c --quiet SHA256SUMS) || stop "the files in $dist changed since they were built"
    [ "$(sums | wc -l)" -eq 6 ] || stop "not every target was built"
    sums | while read -r line; do grep -qx "$line" "$list" || stop "$list does not list the files in $dist"; done
    grep -qx "source $(python3 tools/source-hash.py)" "$list" || stop "the engine changed since $list was written"
    DAY_DOWNLOAD="file://$PWD/$dist" CARGO_TARGET_DIR="$PWD/build/release" cargo test -q --all-features --manifest-path bindings/rust/Cargo.toml > build/release.log 2>&1 || { tail -20 build/release.log; stop "the crate fails with the built library"; }
    run git tag -a "v$version" -m "Day $version"
    run git push -q origin "v$version"
    run gh release create "v$version" -R "$repo" --title "Day $version" --notes "${NOTES:-Day $version}" "$dist"/day-*.tar.gz "$dist"/day-*.zip "$dist"/libday-*.a "$dist/SHA256SUMS" ;;
  *) echo "usage: tools/release.sh build|try|publish"; exit 2 ;;
esac
