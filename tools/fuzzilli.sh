#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
root=$PWD
work=${DAY_FUZZ:-$HOME/.cache/day-fuzzilli}
revision=9fbc96c72bdb871f225cc8e0832453a43ce5fd0b
swift=swift-6.4.4-RELEASE
tests=${DAY_ENGINES:-$HOME/.cache/day-engines}/test262/test
usage() {
  echo "usage: tools/fuzzilli.sh setup" >&2
  echo "       tools/fuzzilli.sh build fast|check|stress|slice|late|alone..." >&2
  echo "       tools/fuzzilli.sh run VARIANT JOBS MINUTES [fuzzilli options]" >&2
  echo "       tools/fuzzilli.sh mutate VARIANT JOBS MINUTES [mutate.py options]" >&2
  echo "       tools/fuzzilli.sh triage VARIANT FILE-OR-DIRECTORY..." >&2
  exit 2
}

setup() {
  mkdir -p "$work"
  if ! command -v clang > /dev/null || ! command -v gdb > /dev/null || ! command -v npm > /dev/null; then
    sudo=; [ "$(id -u)" = 0 ] || sudo=sudo
    $sudo apt-get update -qq
    $sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq clang lld llvm npm git curl gnupg gdb libncurses-dev libcurl4-openssl-dev libxml2-dev libedit-dev >/dev/null
  fi
  if [ ! -x "$work/swift/usr/bin/swift" ]; then
    . /etc/os-release
    case $(uname -m) in aarch64) arch=-aarch64 ;; *) arch= ;; esac
    url=https://download.swift.org/$(echo $swift | tr A-Z a-z)/ubuntu$(echo "$VERSION_ID" | tr -d .)$arch/$swift/$swift-ubuntu$VERSION_ID$arch.tar.gz
    curl -fsSL -o "$work/swift.tgz" "$url"
    curl -fsSL -o "$work/swift.sig" "$url.sig"
    curl -fsSL -o "$work/swift.asc" https://www.swift.org/keys/release-key-swift-6.x.asc
    mkdir -p "$work/keys"; chmod 700 "$work/keys"
    gpg --homedir "$work/keys" -q --import "$work/swift.asc"
    gpg --homedir "$work/keys" -q --verify "$work/swift.sig" "$work/swift.tgz"
    mkdir -p "$work/swift"
    tar -xzf "$work/swift.tgz" -C "$work/swift" --strip-components 1
    rm "$work/swift.tgz"
  fi
  if [ "$(git -C "$work/src" rev-parse -q --verify HEAD 2>/dev/null || true)" != $revision ]; then
    [ -d "$work/src/.git" ] || git init -q "$work/src"
    git -C "$work/src" fetch -q --depth 1 https://github.com/googleprojectzero/fuzzilli $revision
    git -C "$work/src" checkout -q -f FETCH_HEAD
  fi
  profiles=$work/src/Sources/Fuzzilli/Profiles
  cp tests/fuzz/fuzzilli/DayProfile.swift "$profiles/"
  grep -q '"day": dayProfile' "$profiles/Profile.swift" || sed -i 's/^public let profiles = \[/&\n    "day": dayProfile,/' "$profiles/Profile.swift"
  parser=$work/src/Sources/Fuzzilli/Compiler/Parser
  [ -d "$parser/node_modules" ] || (cd "$parser" && npm install --ignore-scripts --no-audit --no-fund >/dev/null)
  (cd "$work/src" && PATH="$work/swift/usr/bin:$PATH" swift build -c release > "$work/build.log" 2>&1) || { grep error: "$work/build.log" | tail -5; exit 1; }
}

build() {
  variant=$1; dir=$root/build/fuzzilli/$variant; tree=$dir/tree
  kind=lib-stress; stress=1 late=0 alone=false slice=0 gap=0
  case $variant in
    fast)   kind=lib ;;
    check)  stress=100 ;;
    stress) stress=3 ;;
    slice)  stress=50 slice=10000 gap=10 ;;
    late)   stress=20 late=50 ;;
    alone)  stress=20 late=50 alone=true ;;
    *) usage ;;
  esac
  rm -rf "$dir"; mkdir -p "$tree"; cp -R src engine tools dream.toml "$tree"
  perl -pi -e "s/^pub const LATE: u32 = 0/pub const LATE: u32 = $late/; s/^pub const ALONE: bool = false/pub const ALONE: bool = $alone/; s/pub slice_most: i64 = 0/pub slice_most: i64 = $slice/; s/pub watch_gap: u32 = 1/pub watch_gap: u32 = $gap/" "$tree/src/day/heap.dream"
  [ $gap = 0 ] || perl -0777 -pi -e 's/pub foreign fn day_new\(\) -> usize \{ embed_new\(\) \}/use day.watch.watch\n\npub foreign fn day_new() -> usize {\n    let home = embed_new()\n    if home == 0 { return 0 }\n    let vm = mut vm_at(home)\n    vm.heap.watcher = Some(watch)\n    home\n}/ == 1 or die "the library begins a VM in another way\n"; s/\n\nuse day\.watch\.watch\n/\n/; s/^\@trusted\n/\@trusted\n\nuse day.watch.watch/' "$tree/src/library.dream"
  DAY_GC_STRESS=${DAY_GC_STRESS:-$stress} sh "$tree/engine/objects.sh" $kind "$(uname -m)-linux" "$dir/objects"
  clang -O2 -no-pie -Iinclude tests/fuzz/fuzzilli/driver.c "$dir/objects/lib.o" -o "$dir/day" -lm -ldl -lpthread -Wl,-T,tools/no-unwind.ld -Wl,--no-eh-frame-hdr
  python3 tools/coverage.py plan "$dir/day"
  rm -rf "$tree" "$dir/objects"
}

seeds() {
  rm -rf "$work/seeding"; mkdir -p "$work/seeding"
  { ls "$root"/tests/smoke/*.js "$root"/tests/builtins/*.js "$root"/tests/semantics/*.js "$root"/tests/fuzz/corpus/*.js
    find "$tests/built-ins" "$tests/language/expressions" "$tests/language/statements" -name '*.js' | grep -vE 'Temporal|FIXTURE|dstr|module|agent' | sort | awk 'NR % 40 == 0'
  } | xargs -P "$(nproc)" -I{} sh -c '
    name=$(printf %s "$2" | tr -c "A-Za-z0-9\n" _)
    cp "$2" "$1/seeding/$name.js"
    timeout 30 "$1/src/.build/release/FuzzILTool" --compile "$1/seeding/$name.js" >/dev/null 2>&1 || true
    rm "$1/seeding/$name.js"' - "$work" {}
  [ "$(ls -A "$work/seeding")" ] || { echo "no script became a seed" >&2; exit 1; }
  mv "$work/seeding" "$work/seeds"
}

run() {
  variant=$1; jobs=$2; minutes=$3; shift 3
  storage=$work/out-$variant
  if [ -d "$storage/old_corpus" ]; then
    mkdir -p "$storage/corpus"
    find "$storage/old_corpus" -type f -exec mv -n -t "$storage/corpus" {} +
    rm -r "$storage/old_corpus"
  fi
  if [ -d "$storage/corpus" ]; then set -- --resume "$@"; else
    [ -d "$work/seeds" ] || seeds
    set -- --importCorpus="$work/seeds" --corpusImportMode=unminimized "$@"
  fi
  "$work/src/.build/release/FuzzilliCli" --profile=day --jobs="$jobs" --maxRuntime="${minutes}m" --storagePath="$storage" --workerDelay=1 "$@" "$root/build/fuzzilli/$variant/day"
}

mutate() {
  variant=$1; jobs=$2; minutes=$3; shift 3
  mkdir -p "$work"
  cat tests/fuzz/fuzzilli/preload.js > "$work/preload-$variant.js"
  for name in assert sta compareArray propertyHelper deepEqual detachArrayBuffer testTypedArray isConstructor fnGlobalObject nativeFunctionMatcher asyncHelpers wellKnownIntrinsicObjects promiseHelper proxyTrapsHelper regExpUtils tcoHelper dateConstants decimalToHexString iteratorZipUtils resizableArrayBufferUtils compareIterator; do
    cat "$tests/../harness/$name.js" >> "$work/preload-$variant.js"
  done
  cat tests/fuzz/fuzzilli/reenter.js tests/fuzz/fuzzilli/texts.js >> "$work/preload-$variant.js"
  python3 tests/fuzz/fuzzilli/mutate.py "$root/build/fuzzilli/$variant/day" "$tests" --out "$work/mutate-$variant" --jobs "$jobs" --seconds $((minutes * 60)) --seed "$(date +%s)" --template "reenter(SEED);" --template "texts(SEED);" --option=--preload="$work/preload-$variant.js" "$@"
}

[ $# -ge 1 ] || usage
command=$1; shift
case $command in
  setup) setup ;;
  build) [ $# -ge 1 ] || usage; for variant; do build "$variant"; done ;;
  run) [ $# -ge 3 ] || usage; run "$@" ;;
  mutate) [ $# -ge 3 ] || usage; mutate "$@" ;;
  triage) [ $# -ge 2 ] || usage; variant=$1; shift; exec python3 tests/fuzz/fuzzilli/triage.py "$root/build/fuzzilli/$variant/day" "$@" ;;
  *) usage ;;
esac
