#!/bin/sh
cd "$(dirname "$0")/.." || exit 2
usage() {
  echo "usage: [DREAM=PATH] [JOBS=N] [SECONDS_EACH=N] [SEEDS=N] tests/graves.sh [KIND...]"
  echo "Builds engines in which the use of memory after its end shows at once, and runs the smoke tests on them."
  echo "  late[-STRESS]   dead cells are filled, memory given back cannot be touched for 50 collections"
  echo "  alone[-STRESS]  the same, and every cell has blocks of its own"
  echo "  clock           the collector's clock throws dice, SEEDS runs of each test"
  exit 2
}
case ${1:-} in -*) usage ;; esac
[ $# -gt 0 ] || set -- late late-7 late-113 alone-7 alone-113 clock
root=$PWD; . tools/dream.sh
export dream work="$PWD/build/graves" limit="${SECONDS_EACH:-20}"
mkdir -p "$work"
built() {
  kind=$1 copy="$work/$1.d"; late=50 alone=false
  case $kind in late*) ;; alone*) alone=true ;; clock) late=0 ;; *) usage ;; esac
  case $kind in *-1) late=1000 stress=1 ;; *-*) stress=${kind#*-} ;; *) stress=0 ;; esac
  rm -rf "$copy" "$work/$kind"; mkdir -p "$copy"; cp -R build.sh engine tools "$copy"
  perl -pi -e "s/^pub const LATE: u32 = 0/pub const LATE: u32 = $late/; s/^pub const ALONE: bool = false/pub const ALONE: bool = $alone/; s/pub stress: u32 = 0/pub stress: u32 = $stress/" "$copy/engine/heap.dream"
  [ "$kind" != clock ] || { perl -0777 -pi -e '
    s/pub fn clock_nanos\(\) -> u64 \{ sys\.nanos\(Steady\) \}/pub const DICE: u64 = 0x80_0000_0000
pub fn clock_nanos() -> u64 {
    let state = load<u64>(DICE) *% 6364136223846793005 +% 1442695040888963407
    let now = load<u64>(DICE + 8) +% (state >> 20) % (1 << ((state >> 40) % 22) as u32) +% 1
    store_nth<u64>(DICE, 0, state)
    store_nth<u64>(DICE, 1, now)
    now
}
pub fn dice_begin(seed: u64) {
    let _ = pages_open(DICE as usize, page_size())
    store_nth<u64>(DICE, 0, seed *% 0x9e37_79b9_7f4a_7c15)
}/ == 1 or die "the clock is read in another way\n"' "$copy/engine/platform.dream" &&
    perl -0777 -pi -e '
      s/use platform\.write_out/use platform.{dice_begin, write_out}/ == 1 or die;
      s/\n    var vm = vm_new\(\)/\n    dice_begin(numbers[3] as u64)$&/ == 1 or die;
      s/if trial\.epoch != 0 \{ vm\.proto_epoch = trial\.epoch \}// == 1 or die' "$copy/engine/gc_script.dream"; } || return 1
  if [ "$kind" = clock ]; then
    (cd "$copy/engine" && "$dream" build -O $cpu gc_script.dream -o "$work/$kind")
  else
    sh "$copy/build.sh" release "$work/$kind"
  fi > "$work/$kind.log" 2>&1 || { grep -A6 error "$work/$kind.log"; echo "$kind was not built"; return 1; }
  rm -rf "$copy"
}
for kind in "$@"; do built "$kind" & done; wait
for kind in "$@"; do [ -x "$work/$kind" ] || exit 1; done
cat > "$work/one.sh" <<'END'
kind=$1 file=$2 seed=$3; out="$work/$$"
case $file in *heap_limit*) set -- --heap-limit 8 "$file" ;; *) set -- "$file" ;; esac
[ "$kind" != clock ] || set -- "$file" 0 0 0 "$seed" 0
TZ=UTC perl -e 'alarm shift; exec @ARGV' "$limit" "$work/$kind" "$@" > "$out" 2> "$out.err"; code=$?
if [ $code = 142 ]; then echo "late $kind $file"
elif [ $code = 0 ] && cmp -s "${file%.*}.out" "$out"; then echo "ok"
else echo "FAIL $kind $file $seed (exit $code) $(tail -c 200 "$out.err" | tr '\n' ' ')"; fi
rm -f "$out" "$out.err"
END
for kind in "$@"; do
  tests=$(ls tests/smoke/*.js tests/builtins/*.js tests/semantics/*.js tests/modules/*.mjs)
  seeds=1
  case $kind in
    alone*) tests=$(echo "$tests" | grep -v native_depth) ;;
    clock) seeds=${SEEDS:-5}; tests=$(echo "$tests" | grep -vE 'native_depth|heap_limit|registries_with|wait_async|\.mjs') ;;
  esac
  for file in $tests; do
    seed=1; while [ $seed -le $seeds ]; do echo "$kind $file $seed"; seed=$((seed + 1)); done
  done
done | xargs -P "${JOBS:-$(getconf _NPROCESSORS_ONLN)}" -L 1 sh "$work/one.sh" 2> /dev/null > "$work/results"
grep -a '^FAIL' "$work/results"
grep -a '^late' "$work/results" | sort | uniq -c | awk '{print "not finished:", $3, $4, "(" $1 ")"}'
echo "graves: $(grep -ac '^ok' "$work/results") right, $(grep -ac '^late' "$work/results") not finished in $limit s, $(grep -ac '^FAIL' "$work/results") wrong"
! grep -aq '^FAIL' "$work/results"
