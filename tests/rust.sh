#!/bin/sh
set -e
cd "$(dirname "$0")/.."
work=$PWD/build/rust; variants=${1:-"debug release clippy asan tsan miri miri-tree"}
mkdir -p "$work"
export RUSTUP_AUTO_INSTALL=0 ASAN_OPTIONS=detect_stack_use_after_return=0:detect_leaks=1 TSAN_OPTIONS=halt_on_error=1
target=$(rustc -vV | sed -n 's/^host: //p')
asan=$work/lib-asan tsan=$work/lib-tsan stress=
weighed=0
[ "${DAY_ENGINE:-odin}" != dream ] || { asan=$work/lib tsan=$work/lib stress=stress weighed=1; }
[ $# -gt 0 ] || variants="$variants $stress"
for v in $variants; do
  case $v in
    debug)  ./build.sh lib "$work/lib" & ;;
    stress) ./build.sh lib-stress "$work/lib-stress" & ;;
    asan)   [ "$asan" = "$work/lib" ] || ./build.sh lib-asan "$asan" & ;;
    tsan)   [ "$tsan" = "$work/lib" ] || ./build.sh lib-tsan "$tsan" & ;;
  esac
done; wait
[ -f "$work/lib/libday.a" ] || ./build.sh lib "$work/lib"
run() {
  export CARGO_TARGET_DIR="$work/$1" DAY_LIB_DIR="$work/lib"
  cd bindings/rust
  case $1 in
    debug)     DAY_HOST_WEIGHED=$weighed GLIBC_TUNABLES=glibc.malloc.arena_max=1 cargo test --all-features ;;
    release)   DAY_HOST_WEIGHED=$weighed GLIBC_TUNABLES=glibc.malloc.arena_max=1 cargo test --all-features --release ;;
    stress)    DAY_LIB_DIR="$work/lib-stress" cargo test --all-features ;;
    clippy)    cargo clippy --all-features --all-targets -- -D warnings ;;
    asan)      DAY_LIB_DIR="$asan" RUSTFLAGS=-Zsanitizer=address cargo +nightly test --all-features --target "$target" --tests --examples -- --skip misuse_does_not_compile ;;
    tsan)      DAY_LIB_DIR="$tsan" RUSTFLAGS=-Zsanitizer=thread cargo +nightly test --all-features --target "$target" -Zbuild-std --tests --examples -- --skip misuse_does_not_compile --skip deep_recursion ;;
    miri)      cargo +nightly miri test --test unsafe_code ;;
    miri-tree) MIRIFLAGS="-Zmiri-tree-borrows -Zmiri-many-seeds=0..4" cargo +nightly miri test --test unsafe_code ;;
  esac
}
for v in $variants; do
  { (run "$v") > "$work/$v.log" 2>&1 && echo "ok $v" || { echo "FAILED $v"; tail -40 "$work/$v.log"; echo "$v" >> "$work/failed"; }; } &
done
wait
[ ! -f "$work/failed" ] || { rm "$work/failed"; exit 1; }
echo "rust: $(cat "$work"/*.log | grep -c '^test .* ok$') passed"
