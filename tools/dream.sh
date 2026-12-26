wanted=$(sed -n 's/^version //p' "$root/tools/dream.txt")
dream=${DREAM:-dream}
found=$("$dream" --version 2> /dev/null) || found="no compiler at \"$dream\""
[ "$found" = "dream $wanted" ] || {
  echo "Day is built with Dream $wanted, found: $found." >&2
  echo "tools/setup-dream.sh installs it, DREAM=PATH names another place." >&2
  exit 2
}
case ${target:-$(uname -m)-} in x86_64-*) cpu=--cpu=${DAY_CPU:-x86-64-v2} ;; *) cpu=${DAY_CPU:+--cpu=$DAY_CPU} ;; esac
image_version() {
  sum=$(cd "$root/engine" && export LC_ALL=C && cat [a-z]*.dream | cksum | cut -d' ' -f1)
  perl -pi -e "\$n += s/^pub const VERSION: u32 = \w+/pub const VERSION: u32 = $((sum | 0x80000000))/; END { \$n == 1 or die qq(the version of compiled code is told in another way\n) }" "$1/image.dream"
}
