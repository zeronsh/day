#!/bin/sh
cd "$(dirname "$0")/.." || exit 2
usage() {
  echo "usage: [JOBS=N] [BITS=N] [SEED=N] tests/saved.sh [day-binary] [FILE...]"
  echo "Compiles each program, saves it, loads it in another process and runs it: the output has to stay the same, without the source and without lines too unless it shows them."
  echo "Then turns one bit of each saved file, BITS (8) times: it has to be refused."
  exit 2
}
case ${1:-} in -*) usage ;; esac
day=build/day-release
case ${1:-} in ""|*.js|*.mjs) ;; *) day=$1; shift ;; esac
[ -x "$day" ] || { echo "missing $day; run ./build.sh release"; exit 2; }
[ $# -gt 0 ] || set -- tests/smoke/*.js tests/builtins/*.js tests/semantics/*.js tests/modules/*.mjs
work=build/saved; rm -rf "$work"; mkdir -p "$work"
export day work bits="${BITS:-8}" seed="${SEED:-1}"
cat > "$work/one.sh" <<'R'
file=$1; name=$(basename "$file"); limit=
shows_source=" object.js arguments_length.js constructor_positions.js eval_scopes.js generators_are_no_constructors.js error_messages.js inspect_all.js known_variables.js "
shows_lines=" errors.js columns_in_long_lines.js error_prepare_stack.js "
case $name in heap_limit*) limit="--heap-limit 8" ;; esac
for keep in "" --strip --strip-all; do
  saved=$work/$name$keep.day said=$work/$name$keep
  "$day" --compile $keep "$file" > "$saved" 2> "$said.err" || { echo "FAILED $file $keep is not saved: $(head -1 "$said.err")"; continue; }
  TZ=UTC perl -e 'alarm 60; exec @ARGV' "$day" $limit "$saved" > "$said.out" 2> "$said.err"; code=$?
  if [ $code -eq 0 ] && cmp -s "${file%.*}.out" "$said.out"; then echo "ok $file $keep"; continue; fi
  case "$keep $shows_source" in --*" $name "*) echo "shown $file $keep"; continue ;; esac
  case "$keep $shows_lines" in --strip-all*" $name "*) echo "shown $file $keep"; continue ;; esac
  echo "FAILED $file $keep, code $code: $(diff "${file%.*}.out" "$said.out" | head -3 | tr '\n' ' ' | cut -c1-200) $(head -1 "$said.err" | cut -c1-200)"
done
perl -e '
  my ($day, $file, $saved, $bits, $seed) = @ARGV;
  open my $in, "<:raw", $saved or die; local $/; my $all = <$in>; my $wrong = 0;
  srand($seed + unpack("%32C*", $file));
  for my $n (1 .. $bits) {
    my $bit = 32 + int(rand(8 * length($all) - 32));
    my $one = $all; vec($one, $bit, 1) ^= 1;
    open my $out, ">:raw", "$saved.bad" or die; print $out $one; close $out;
    my $said = qx("$day" "$saved.bad" 2>&1); my $code = $?;
    next if $code == 256 && $said =~ /^Uncaught SyntaxError: Cannot load compiled code: it is (cut off or damaged|from another version of the engine)\n/;
    $wrong = 1; print "FAILED $file is not refused with bit $bit turned: code $code ", substr($said, 0, 150), "\n";
  }
  print "ok $file damaged\n" unless $wrong;
' "$day" "$file" "$work/$name.day" "$bits" "$seed"
R
printf '%s\n' "$@" | xargs -P "${JOBS:-$(getconf _NPROCESSORS_ONLN)}" -I {} sh "$work/one.sh" {} > "$work/told"
grep "^FAILED" "$work/told"
echo "saved: $(grep -c "^ok.*js \(--.*\)*$" "$work/told") the same, $(grep -c "^shown" "$work/told") show what was left out, $(grep -c "^ok.* damaged$" "$work/told") refused when damaged"
! grep -q "^FAILED" "$work/told"
