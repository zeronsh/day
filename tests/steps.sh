#!/bin/sh
cd "$(dirname "$0")/.." || exit 2
case ${1:-} in -*)
  echo "usage: [DREAM=PATH] [JOBS=N] [EVERY=\"0 50\"] tests/steps.sh [FILE...]"
  echo "Runs programs with an onlooker between every two instructions: it checks the registers, the constants and the caches, and takes away what the instruction before saved."
  exit 2 ;;
esac
root=$PWD; . tools/dream.sh; export dream cpu root
work=$root/build/steps; export work; rm -rf "$work"; mkdir -p "$work"
[ $# -gt 0 ] || set -- tests/smoke/*.js tests/builtins/*.js tests/semantics/*.js tests/modules/*.mjs
ulimit -c 0

cat > "$work/build.sh" <<'R'
name=$1 file=$2 line=$3; at=$work/$name.d; . "$root/tools/dream.sh"; copy_source "$at"; let_stress "$at"
perl -pi -e '$n += s/^pub fn keeps_row\(\) -> bool \{ on_arm\(\) \}/pub fn keeps_row() -> bool { true }/; END { $n == 1 or die "the row of real results is kept in another way\n" }' "$at/src/day/step.dream" || exit 1
if [ "$file" != - ]; then
  perl -0777 -pi -e "s/(\\nfn $line\\(\\) \\{(?:(?!\\n\\}).)*?)\\n    sync\\(mut vm, pc, r, k\\)/\$1/s or s/(\\npub fn $line\\(\\) \\{(?:(?!\\n\\}).)*?)\\n    sync\\(mut vm, pc, r, k\\)/\$1/s" "$at/src/day/$file"
  ! cmp -s "src/day/$file" "$at/src/day/$file" || { echo "FAILED $name: $line no longer saves"; exit 1; }
fi
cd "$at" && "$dream" build -O $cpu --accept-assume src/run_check.dream -o "$work/$name" > "$work/$name.log" 2>&1 || { echo "FAILED $name"; grep -A5 error "$work/$name.log"; exit 1; }
rm -rf "$at"
R
cat > "$work/one.sh" <<'R'
day=$1 stress=$2 file=$3; said=$work/said.$day.$stress.$(basename "$file")
limit=; case $file in *heap_limit*) limit=8 ;; esac
TZ=UTC perl -e 'alarm 100; exec @ARGV' "$work/$day" "$file" "$stress" watched $limit > "$said" 2> "$said.err"; code=$?
if [ $code = 0 ] && sed '$d' "$said" | cmp -s - "${file%.*}.out"; then
  tail -1 "$said" | grep -q "^given.*inside [1-9]" && echo "ok $day" && exit
  echo "WRONG $file every $stress: nobody looked on"; exit
fi
echo "WRONG $file every $stress, code $code: $(grep -a -A1 panic "$said.err" | tr '\n' ' ' | cut -c1-200)"
R
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN)}
hidden=tests/semantics/calls_hidden_in_instructions.js
mistakes="property.dream op_call_native_setter 0 tests/smoke/error_stack_values.js
quick_map.dream op_grow 0 tests/builtins/collections.js
dynamic.dream op_jump_no_dyn 1 $hidden
semantic.dream op_switch_text 1 $hidden
async_generator.dream op_async_gen_call 1 $hidden"
{ printf 'steps\0-\0-\0'; echo "$mistakes" | while read -r file line _; do printf '%s\0%s\0%s\0' "$line" "$file" "$line"; done; } |
  xargs -0 -P 3 -n 3 sh "$work/build.sh" || exit 1
failed=0
for stress in ${EVERY:-0 50}; do
  printf '%s\n' "$@" | xargs -P "$jobs" -I {} sh "$work/one.sh" steps "$stress" {} > "$work/told"
  grep -v "^ok" "$work/told" && failed=1
  echo "steps: $(grep -c "^ok" "$work/told") / $# right, a collection every $stress"
done
echo "$mistakes" > "$work/mistakes"
while read -r _ line stress file; do
  case $(perl -e 'alarm 10; exec @ARGV' sh "$work/one.sh" "$line" "$stress" "$file") in
    ok*) echo "FAILED $line does not save, and nobody notices"; failed=1 ;;
    *) echo "ok $line has to save" ;;
  esac
done < "$work/mistakes"
exit $failed
