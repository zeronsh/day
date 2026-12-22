#!/bin/sh
set -e
here=$(cd "$(dirname "$0")" && pwd); repo=$(cd "$here/../.." && pwd)
work=${NSH_WORK:-${DAY_ENGINES:-$HOME/.cache/day-engines}/nsh}
ng=${QUICKJS_NG:-$work/quickjs-ng}
commit=b584e5c
ng_commit=664effea99bd2d0dcb22e7359e10c724dedf10f3
crate=quickjs-jit-sys-0.15.2
sum=70dfe86989855c86b122816d700870d5b9be8c074a897726b69e0de17fc2cff2
export RUSTUP_TOOLCHAIN=${RUSTUP_TOOLCHAIN:-stable}
mkdir -p "$work"; cd "$work"

put() { cmp -s "$1" "$2" || cp "$1" "$2"; }

fetch() {
  [ -d nsh/.git ] || git clone -q --no-checkout https://github.com/longbridge/nsh nsh
  git -C nsh checkout -q --detach "$commit"
  if [ ! -f "$ng/quickjs.c" ]; then
    git init -q "$ng"; git -C "$ng" fetch -q --depth 1 https://github.com/quickjs-ng/quickjs "$ng_commit"; git -C "$ng" checkout -q --detach FETCH_HEAD
  fi
  if [ ! -d day/sys ]; then
    curl -sSfL -o "$crate.crate" "https://static.crates.io/crates/quickjs-jit-sys/$crate.crate"
    echo "$sum  $crate.crate" | shasum -a 256 -c - > /dev/null
    mkdir -p day fetched; tar xzf "$crate.crate" -C fetched
    mkdir fetched/headers; mv "fetched/$crate/quickjs/quickjs.h" "fetched/$crate/quickjs/quickjs-atom.h" fetched/headers/
    rm -rf "fetched/$crate/quickjs" "fetched/$crate/patches" "fetched/$crate/build_support"
    mv fetched/headers "fetched/$crate/quickjs"; mv "fetched/$crate" day/sys; rmdir fetched
  fi
  put "$here/build.rs" day/sys/build.rs; put "$here/prefix.c" day/sys/prefix.c
  if [ ! -d ng/sys ]; then
    mkdir -p ng; cp -R day/sys ng/sys
    python3 -I - "$ng/quickjs-atom.h" ng/sys/src/bindings/*.rs <<'P'
import re, sys
numbers = {name: i + 1 for i, name in enumerate(re.findall(r"^DEF\((\w+),", open(sys.argv[1]).read(), re.M))}
numbers["END"] = len(numbers) + 1
for path in sys.argv[2:]:
    text = open(path).read()
    text = re.sub(r"(pub const JS_ATOM_(\w+): _bindgen_ty_\d+ = )\d+;", lambda m: f"{m[1]}{numbers[m[2]]};" if m[2] in numbers else m[0], text)
    open(path, "w").write(text)
P
  fi
  for side in day ng; do
    mkdir -p $side
    if [ ! -d $side/nsh ]; then
      git clone -q --no-checkout nsh $side/nsh; git -C $side/nsh checkout -q --detach "$commit"
      printf '\n[patch.crates-io]\nquickjs-jit-sys = { path = "%s" }\n' "$work/$side/sys" >> $side/nsh/.cargo/config.toml
    fi
  done
  mkdir -p stock; [ -e stock/nsh ] || ln -s ../nsh stock/nsh
  for side in stock day ng; do
    mkdir -p $side/app/src $side/app/.cargo
    put "$here/app/src/main.rs" $side/app/src/main.rs
    { sed "s|NSH/|../nsh/|" "$here/app/Cargo.toml"; awk '/^\[/ { on = /^\[profile\.release/ } on' nsh/Cargo.toml; } > app.toml; put app.toml $side/app/Cargo.toml
    [ -f $side/app/Cargo.lock ] || cp nsh/Cargo.lock $side/app/
    { [ $side = stock ] || printf '[patch.crates-io]\nquickjs-jit-sys = { path = "%s" }\n' "$work/$side/sys"; } > app.toml; put app.toml $side/app/.cargo/config.toml
  done
}

engines() {
  (cd "$repo" && QUICKJS_HEADERS="$work/day/sys/quickjs" ./build.sh quickjs "$work/day/lib") &
  mkdir -p ng/lib
  for f in quickjs libregexp libunicode dtoa; do
    clang -O3 -DNDEBUG -std=gnu11 -DQUICKJS_NG_BUILD -D_GNU_SOURCE -funsigned-char -fPIC -w ${QUICKJS_FLAGS:-} -c "$ng/$f.c" -o ng/lib/$f.o &
  done
  wait
  rm -f ng/lib/libquickjs.a; ar rcs ng/lib/libquickjs.a ng/lib/*.o; rm ng/lib/*.o
}

build() {
  cd "$work/$1"; export DAY_QUICKJS_LIB="$work/$1/lib"
  (cd app && cargo build -q --release --target-dir ../target) > build.log 2>&1 || { cat build.log >&2; exit 1; }
  (cd nsh && cargo test -q --release -p nsh-engine -p nsh-js --test engine --test web --no-run --message-format=json --target-dir "$work/$1/target") 2>> build.log | python3 -c '
import json, os, sys
for line in sys.stdin:
    m = json.loads(line)
    if m.get("executable") and m["target"]["kind"] == ["test"] and m["target"]["name"] in ("engine", "web"):
        path = os.path.join(sys.argv[1], m["target"]["name"])
        if os.path.lexists(path): os.remove(path)
        os.symlink(m["executable"], path)' "$work/$1"
}

case ${1:-all} in
  fetch) fetch ;;
  engines) engines ;;
  build) build "$2" ;;
  report) shift; exec python3 "$here/report.py" "$work" "$@" ;;
  all) fetch; engines; for side in stock day ng; do (build $side); done; shift $(($# > 0)); exec python3 "$here/report.py" "$work" "$@" ;;
  *) echo "usage: run.sh [all|fetch|engines|build stock|day|ng|report] [runs]" >&2; exit 2 ;;
esac
