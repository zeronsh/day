wanted=$(sed -n 's/^version //p' "$root/tools/dream.txt")
dream=${DREAM:-dream}
found=$("$dream" --version 2> /dev/null) || found="no compiler at \"$dream\""
[ "$found" = "dream $wanted" ] || {
  echo "Day is built with Dream $wanted, found: $found." >&2
  echo "tools/setup-dream.sh installs it, DREAM=PATH names another place." >&2
  exit 2
}
case ${target:-$(uname -m)-} in x86_64-*) cpu=--cpu=${DAY_CPU:-x86-64-v2} ;; *) cpu=${DAY_CPU:+--cpu=$DAY_CPU} ;; esac
copy_source() {
  mkdir -p "$1"; cp -R "$root/src" "$root/engine" "$root/dream.toml" "$1"
  [ ! -f "$root/dream.proofs" ] || cp "$root/dream.proofs" "$1"
}
let_stress() { perl -pi -e "\$n += s/const STRESSES: bool = false/const STRESSES: bool = true/; s/pub stress: u32 = 0/pub stress: u32 = ${2:-0}/; END { \$n == 1 or die qq(the heap is stressed in another way\n) }" "$1/src/day/heap.dream"; }
