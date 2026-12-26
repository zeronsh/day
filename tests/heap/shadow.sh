#!/bin/sh
root=$(cd "$(dirname "$0")/../.." && pwd)
out=$root/build/shadow
if [ "$1" = --one ]; then
	file=$2 name=$(basename "${2%.*}") limit=
	case $name in heap_limit*) limit="--heap-limit 8" ;; esac
	SHADOW_STRESS=$STRESS timeout "$SECONDS_EACH" "$out/day" $limit "$file" >"$out/said/$STRESS.$name" 2>"$out/said/$STRESS.$name.wrong"
	code=$?
	wrong=$(grep -a -m1 "SHADOW\|panic" "$out/said/$STRESS.$name.wrong")
	if [ -n "$wrong" ]; then
		echo "WRONG $name every $STRESS: $wrong"
		grep -a "^AT" "$out/said/$STRESS.$name.wrong" | python3 "$root/tests/heap/shadow.py" --names "$out/day"
	elif [ $code = 124 ]; then
		echo "slow $name"
	elif [ $code != 0 ] || ! cmp -s "${file%.*}.out" "$out/said/$STRESS.$name"; then
		echo "WRONG $name every $STRESS: other output, code $code"
	else
		echo "ok $name"
	fi
	exit 0
fi
. "$root/tools/dream.sh"
rm -rf "$out"
mkdir -p "$out/said" "$out/engine"
cp -R "$root"/engine/[!.]* "$out/engine"
python3 "$root/tests/heap/shadow.py" "$out/engine" || exit 1
clang -O2 -fPIC -c "$root/tests/heap/shadow.c" -o "$out/shadow.o" || exit 1
clang -O2 -fPIC -c "$out/engine/outside.c" -o "$out/own.o" || exit 1
clang -shared "$out/shadow.o" "$out/own.o" -o "$out/libday_own.so" || exit 1
speed=-O
[ "$DEBUG" ] && speed=
(cd "$out/engine" && "$dream" build $speed --accept-assume --library-path="$out" program.dream -o "$out/libday.a") >"$out/log" 2>&1 || { cat "$out/log"; exit 1; }
printf '#include <stddef.h>\nvoid day_program(int, size_t);\nvoid *own_new(void) { return NULL; }\nint main(int n, char **words) { day_program(n, (size_t)words); return 0; }\n' >"$out/main.c"
clang "$out/main.c" "$out/libday.a" "$out/shadow.o" "$out/own.o" -lm -ldl -lpthread -rdynamic -o "$out/day" || exit 1
ulimit -c 0
printf 'let a = []; for (let i = 0; i < 9000; i++) a.push({ i }); a.map(x => x.i)' >"$out/planted.js"
for broken in SHADOW_BREAK SHADOW_CUT; do
	env SHADOW_PLANT=5000 $broken=1 "$out/day" "$out/planted.js" 2>&1 | grep -aq SHADOW || { echo "a planted fault ($broken) is not seen"; exit 1; }
done
cd "$root"
[ $# = 0 ] && set -- tests/smoke/*.js tests/builtins/*.js tests/semantics/*.js tests/modules/*.mjs
failed=0
for STRESS in ${EVERY:-0 50}; do
	export STRESS SECONDS_EACH=${SECONDS_EACH:-20}
	said=$(printf '%s\n' "$@" | xargs -P "${JOBS:-4}" -n 1 sh tests/heap/shadow.sh --one)
	printf '%s\n' "$said" | grep -v "^ok"
	echo "every $STRESS: $(printf '%s\n' "$said" | grep -c ^ok) right, $(printf '%s\n' "$said" | grep -c ^slow) not finished"
	printf '%s\n' "$said" | grep -q "^WRONG" && failed=1
done
exit $failed
