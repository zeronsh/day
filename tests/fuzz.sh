#!/bin/sh
cd "$(dirname "$0")/.." || exit 2
usage() {
  echo "usage: tests/fuzz.sh NEW [STRESS]"
  echo "Runs programs of the fuzz profiles for TIME (50) seconds in JOBS (cores, at most 8) processes on the day binary NEW and on STRESS, a build of the same code that collects all the time."
  echo "Fails when one of them crashes or prints something other than both node and BASE, a day binary from before the change; without BASE the origin/dream commit the branch grew from is built and kept."
  echo "SEED repeats a run, PROFILES chooses, SHRINK gives each failure more seconds to become small (5)."
  exit 2
}
case ${1:-} in ""|-*) usage ;; esac
for day in "$@"; do [ -x "$day" ] || { echo "fuzz: missing $day"; exit 2; }; done
node -e 'process.exit(process.versions.node.split(".")[0] < 24 ? 1 : 0)' || { echo "fuzz: needs node 24 or later"; exit 2; }

if [ -z "${BASE:-}" ]; then
  commit=$(git merge-base HEAD origin/dream) || { echo "fuzz: no origin/dream, give BASE"; exit 2; }
  BASE=build/fuzz/base/$commit
  if [ ! -x "$BASE" ]; then
    rm -rf build/fuzz/base; mkdir -p build/fuzz/base/tree
    git archive "$commit" engine tools | tar x -C build/fuzz/base/tree
    echo "fuzz: building $commit"
    (cd build/fuzz/base/tree/engine && sh build.sh release ../../building) > build/fuzz/base/log 2>&1 && mv build/fuzz/base/building "$BASE" || { tail -5 build/fuzz/base/log; exit 2; }
    rm -rf build/fuzz/base/tree
  fi
fi
[ -x "$BASE" ] || { echo "fuzz: missing $BASE"; exit 2; }

jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN)}; [ "$jobs" -le 8 ] || jobs=8
set -- -d "$1" ${2:+--stress "$2"}
exec node --expose-internals --no-warnings tests/fuzz/run.mjs "$@" --base "$BASE" --time "${TIME:-50}" --jobs "$jobs" --shrink "${SHRINK:-5}" --max 2 --no-corpus ${SEED:+--seed "$SEED"} ${PROFILES:+--profile "$PROFILES"}
