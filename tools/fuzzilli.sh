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
  echo "       tools/fuzzilli.sh build fast|check|slice|stress|asan|asan-check|asan-slice..." >&2
  echo "       tools/fuzzilli.sh run VARIANT JOBS MINUTES [fuzzilli options]" >&2
  echo "       tools/fuzzilli.sh mutate VARIANT JOBS MINUTES [mutate.py options]" >&2
  echo "       tools/fuzzilli.sh triage VARIANT FILE-OR-DIRECTORY..." >&2
  exit 2
}

setup() {
  mkdir -p "$work"
  packages=
  command -v clang-20 >/dev/null && command -v opt-20 >/dev/null || packages="clang-20 llvm-20 lld-20 libclang-rt-20-dev"
  if [ -n "$packages" ]; then
    sudo=; [ "$(id -u)" = 0 ] || sudo=sudo
    $sudo apt-get update -qq
    $sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq $packages git curl gnupg gdb libncurses-dev libcurl4-openssl-dev libxml2-dev libedit-dev >/dev/null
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
  (cd "$work/src" && PATH="$work/swift/usr/bin:$PATH" swift build -c release > "$work/build.log" 2>&1) || { grep error: "$work/build.log" | tail -5; exit 1; }
}

build() {
  variant=$1; dir=$root/build/fuzzilli/$variant
  sanitize=
  case $variant in
    fast)       set -- -o:speed ;;
    check)      set -- -o:speed -define:DAY_GC_STRESS="${DAY_GC_STRESS:-100}" ;;
    stress)     set -- -o:speed -define:DAY_GC_STRESS="${DAY_GC_STRESS:-3}" ;;
    slice)      set -- -o:speed -define:DAY_GC_STRESS="${DAY_GC_STRESS:-50}" -define:DAY_GC_SLICE="${DAY_GC_SLICE:-10000}" -define:DAY_GC_VERIFY="${DAY_GC_VERIFY:-10}" ;;
    asan)       sanitize=-fsanitize=address; set -- -o:none -sanitize:address ;;
    asan-check) sanitize=-fsanitize=address; set -- -o:none -sanitize:address -define:DAY_GC_STRESS="${DAY_GC_STRESS:-200}" ;;
    asan-slice) sanitize=-fsanitize=address; set -- -o:none -sanitize:address -define:DAY_GC_STRESS="${DAY_GC_STRESS:-200}" -define:DAY_GC_SLICE="${DAY_GC_SLICE:-20000}" -define:DAY_GC_VERIFY="${DAY_GC_VERIFY:-10}" ;;
    *) usage ;;
  esac
  rm -rf "$dir"; mkdir -p "$dir"
  odin build cmd/day-fuzzilli -out:"$dir" -build-mode:llvm-ir -reloc-mode:pic -use-single-module -debug -define:DAY_COVERAGE=true "$@"
  opt-20 -passes=sancov-module -sanitizer-coverage-level=3 -sanitizer-coverage-trace-pc-guard "$dir/main.ll" -o "$dir/all.bc"
  llvm-split-20 -j "$(nproc)" "$dir/all.bc" -o "$dir/part"
  march=; [ "$(uname -m)" != x86_64 ] || march=-march=x86-64-v2
  ls "$dir"/part* | xargs -P "$(nproc)" -I{} clang-20 -x ir -O1 $march -fPIC -Wno-override-module -c {} -o {}.o
  clang-20 -fuse-ld=lld "$dir"/part*.o -o "$dir/day" $sanitize -lm -ldl -lpthread
  rm "$dir"/part* "$dir"/*.bc "$dir"/*.ll
}

seeds() {
  mkdir -p "$work/seeds"
  parser=$work/src/Sources/Fuzzilli/Compiler/Parser
  [ -d "$parser/node_modules" ] || (cd "$parser" && npm install --ignore-scripts --no-audit --no-fund >/dev/null)
  { ls "$root"/tests/smoke/*.js "$root"/tests/builtins/*.js "$root"/tests/semantics/*.js "$root"/tests/fuzz/corpus/*.js
    find "$tests/built-ins" "$tests/language/expressions" "$tests/language/statements" -name '*.js' | grep -vE 'Temporal|FIXTURE|dstr|module|agent' | sort | awk 'NR % 40 == 0'
  } | xargs -P "$(nproc)" -I{} sh -c '
    name=$(printf %s "$2" | tr -c "A-Za-z0-9\n" _)
    cp "$2" "$1/seeds/$name.js"
    timeout 30 "$1/src/.build/release/FuzzILTool" --compile "$1/seeds/$name.js" >/dev/null 2>&1 || true
    rm "$1/seeds/$name.js"' - "$work" {}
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
