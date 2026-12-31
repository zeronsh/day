#!/bin/sh
cd "$(dirname "$0")/.." || exit 2
usage() {
  echo "usage: tests/fuzz.sh NEW [STRESS]"
  echo "Runs programs of the fuzz profiles for TIME (50) seconds in JOBS (cores, at most 8) processes on the day binary NEW and on STRESS, a build of the same code that collects all the time."
  echo "Fails when one of them crashes or prints something other than both node and BASE, a day binary from before the change; without BASE the commit of origin/main the branch grew from is built and kept."
  echo "SEED repeats a run, PROFILES chooses, SHRINK gives each failure more seconds to become small (5)."
  exit 2
}
case ${1:-} in ""|-*) usage ;; esac
for day in "$@"; do [ -x "$day" ] || { echo "fuzz: missing $day"; exit 2; }; done
node -e 'process.exit(process.versions.node.split(".")[0] < 24 ? 1 : 0)' || { echo "fuzz: needs node 24 or later"; exit 2; }

if [ -z "${BASE:-}" ]; then
  for main in origin/main origin/dream; do
    commit=$(git merge-base HEAD $main 2> /dev/null) && git cat-file -e "$commit:engine/objects.sh" 2> /dev/null && break
    commit=
  done
  [ "$commit" ] || { echo "fuzz: origin/main has no commit to compare with, give BASE"; exit 2; }
  BASE=build/fuzz/base/$commit
  if [ ! -x "$BASE" ]; then
    rm -rf build/fuzz/base; mkdir -p build/fuzz/base/tree
    git archive "$commit" $(git ls-tree --name-only "$commit" build.sh dream.toml src engine tools) | tar x -C build/fuzz/base/tree
    echo "fuzz: building $commit"
    builder=build.sh; [ ! -f build/fuzz/base/tree/engine/build.sh ] || builder=engine/build.sh
    maker=$(sed -n 's/^version //p' build/fuzz/base/tree/tools/dream.txt); maker=${DREAM_PREFIX:-$HOME/.local}/dream-$maker/dream
    [ -x "$maker" ] || maker=${DREAM:-dream}
    DREAM=$maker sh "build/fuzz/base/tree/$builder" release "$PWD/build/fuzz/base/building" > build/fuzz/base/log 2>&1 && mv build/fuzz/base/building "$BASE" || { tail -5 build/fuzz/base/log; exit 2; }
    rm -rf build/fuzz/base/tree
  fi
fi
[ -x "$BASE" ] || { echo "fuzz: missing $BASE"; exit 2; }

jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN)}; [ "$jobs" -le 8 ] || jobs=8
set -- -d "$1" ${2:+--stress "$2"}
exec node --expose-internals --no-warnings tests/fuzz/run.mjs "$@" --base "$BASE" --time "${TIME:-50}" --jobs "$jobs" --shrink "${SHRINK:-5}" --max 2 --no-corpus ${SEED:+--seed "$SEED"} ${PROFILES:+--profile "$PROFILES"}
