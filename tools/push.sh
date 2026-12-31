#!/bin/sh
set -eu
cd "$(git rev-parse --show-toplevel)"
if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
  echo "commit or discard these first:" >&2; git status --short --untracked-files=no >&2; exit 1
fi
still=$(git ls-files -s 'tests/*.sh' | awk '$1 != 100755 {print $4}')
[ -z "$still" ] || { echo "nobody can start these, use chmod +x:" $still >&2; exit 1; }
mkdir -p build
attempt=0
while [ $attempt -lt 6 ]; do
  attempt=$((attempt + 1))
  git fetch -q origin main
  git rebase -q origin/main || { git rebase --abort; echo "rebase conflict: run git rebase origin/main and resolve it" >&2; exit 1; }
  [ "$(git rev-parse HEAD)" != "$(git rev-parse origin/main)" ] || { echo "nothing to push"; exit 0; }
  git diff --name-only --no-renames origin/main HEAD > build/push-files
  rolled=
  while IFS= read -r file; do
    case " ${ALLOW_ROLLBACK:-} " in *" $file "*) continue ;; esac
    blob=$(git rev-parse -q --verify "HEAD:$file" || echo gone)
    if [ "$blob" = gone ]; then
      rolled="$rolled
  $file (deleted)"
    elif git log -n 80 --no-renames --format= --raw --no-abbrev origin/main -- "$file" | awk '{print $3}' | grep -qx "$blob"; then
      rolled="$rolled
  $file (identical to an older version)"
    fi
  done < build/push-files
  if [ -n "$rolled" ]; then
    echo "refusing to push, this undoes work already on main:$rolled" >&2
    echo "restore with: git checkout origin/main -- FILE. If intended: ALLOW_ROLLBACK=\"FILE FILE\" tools/push.sh" >&2
    exit 1
  fi
  git diff --stat origin/main HEAD
  ./build.sh debug build/day-push
  root=$PWD; . tools/dream.sh
  for target in x86_64-linux aarch64-linux aarch64-macos x86_64-windows; do
    case $target in *-windows) kind=dll ;; *) kind=a ;; esac
    "$dream" build "--target=$target" src/library.dream -o "build/day-push-$target.$kind"
    "$dream" check "--target=$target" bindings/dream/examples/plugins.dream
  done
  if git push -q origin HEAD:main; then echo "pushed $(git rev-parse --short HEAD)"; exit 0; fi
  sleep $((attempt * 2))
done
echo "main keeps moving, try again" >&2; exit 1
