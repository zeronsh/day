wanted=$(sed -n 's/^version //p' "$root/tools/dream.txt")
dream=${DREAM:-dream}
found=$("$dream" --version 2> /dev/null) || found="no compiler at \"$dream\""
[ "$found" = "dream $wanted" ] || {
  echo "Day is built with Dream $wanted, found: $found." >&2
  echo "tools/setup-dream.sh installs it, DREAM=PATH names another place." >&2
  exit 2
}
