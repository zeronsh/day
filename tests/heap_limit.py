#!/usr/bin/env python3
import os
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor

LIMIT = 64
ALLOWED = LIMIT * 1.5 + 16
ALLOWED_COMPILING = LIMIT * 2 + 16
MB = 1 << 20

CASES = {
    "dropped_object": """
  let room;
  for (let turn = 0; turn < 3; turn++) {
    (() => { const o = {}; for (let i = 0; i < 2e5; i++) o['k' + i] = i; })();
    keep = [];
    try { for (;;) keep.push(new ArrayBuffer(1 << 18)); } catch { room = keep.length; keep = undefined; }
  }
  if (room < 160) throw 'only ' + room + ' buffers fit';""",
    "split_chars": "keep = latin(M/8).split('')",
    "split_wide": "keep = wide(M/8).split('')",
    "split_regexp": "keep = latin(M/8).split(/(?:)/)",
    "split_separator": "keep = 'a,'.repeat(M/8).split(',')",
    "spread_string": "keep = [...latin(M/8)]",
    "array_from_string": "keep = Array.from(wide(M/8))",
    "object_keys_string": "keep = Object.keys(new String(latin(M/8)))",
    "object_entries_string": "keep = Object.entries(wide(M/8))",
    "own_names_string": "keep = Object.getOwnPropertyNames(latin(M/8))",
    "own_keys_string": "keep = Reflect.ownKeys(new String(latin(M/8)))",
    "descriptors_string": "keep = Object.getOwnPropertyDescriptors(latin(M/8))",
    "assign_string": "keep = Object.assign({}, latin(M/8))",
    "spread_string_object": "keep = {...latin(M/8)}",
    "for_in_string": "keep = []; for (const k in new String(latin(M/8))) keep.push(k)",
    "slice_string": "keep = Array.prototype.slice.call(latin(M/8))",
    "map_string": "keep = Array.prototype.map.call(latin(M/8), c => c)",
    "sort_string_like": "keep = Array.prototype.toSorted.call(latin(M/8))",
    "repeat": "keep = []; for (;;) keep.push('ab'.repeat(M/20))",
    "repeat_once": "keep = 'ab'.repeat(5e8)",
    "pad": "keep = 'ab'.padEnd(5e8, 'xy')",
    "concat_doubling": "keep = 'ab'; for (;;) keep += keep",
    "concat_flatten": "keep = []; let s = 'ab'; while (s.length < M/8) s += s; for (;;) { const t = s + keep.length; t.charCodeAt(0); keep.push(t) }",
    "concat_append": "keep = ''; for (;;) keep += 'abcdefgh'",
    "concat_append_wide": "keep = ''; for (;;) keep += '\\u0436bcdefgh'",
    "join": "keep = new Array(1e6).fill('abcdefghij'.repeat(50)).join('-')",
    "join_wide": "keep = new Array(1e5).fill('\\u0436'.repeat(500)).join('-')",
    "join_nested": "const a = new Array(1000).fill('x'.repeat(1000)); let b = a; for (let i = 0; i < 4; i++) b = new Array(1000).fill(b); keep = b.join()",
    "replace_all": "keep = latin(M/8).replaceAll('a', 'b'.repeat(1000))",
    "replace_regexp": "keep = latin(M/8).replace(/a/g, 'b'.repeat(1000))",
    "replace_callback": "keep = latin(M/8).replace(/a/g, () => 'b'.repeat(1000))",
    "replace_template": "keep = latin(M/16).replace(/a/g, '$`')",
    "match_all": "keep = [...latin(M/8).matchAll(/a/g)]",
    "match_global": "keep = latin(M/8).match(/a/g)",
    "case_mapping": "keep = '\\u0390'.repeat(M/6).toUpperCase() + wide(M/6).toUpperCase()",
    "sharp_s": "keep = '\\u00df'.repeat(M/6).toUpperCase()",
    "normalize": "keep = '\\ufdfa'.repeat(M/16).normalize('NFKD')",
    "normalize_plain": "keep = '\\u0439'.repeat(M/16).normalize('NFD')",
    "well_formed": "keep = []; for (;;) keep.push(('\\ud800' + wide(M/16)).toWellFormed())",
    "escape": "keep = escape(wide(M/8))",
    "encode_uri": "keep = encodeURIComponent(wide(M/8))",
    "decode_uri": "keep = decodeURIComponent('%41'.repeat(M/16))",
    "raw": "keep = String.raw({raw: {length: 1e9}})",
    "from_char_code": "keep = []; const c = new Array(6e4).fill(1e3); for (;;) keep.push(String.fromCharCode(...c))",
    "html": "keep = latin(M/8).replaceAll('a', '\"').anchor(latin(M/8).replaceAll('a', '\"'))",
    "stringify_array": "keep = JSON.stringify(new Array(5e6).fill('abcdefghij'.repeat(10)))",
    "stringify_escapes": "keep = JSON.stringify('\\u0001'.repeat(M/8))",
    "stringify_indent": "let a = []; for (let i = 0; i < 500; i++) a = [a, a.length]; keep = JSON.stringify(new Array(1e5).fill(a), null, 10)",
    "stringify_shared": "let a = ['x'.repeat(100)]; for (let i = 0; i < 40; i++) a = [a, a]; keep = JSON.stringify(a)",
    "stringify_to_json": "keep = JSON.stringify({length: 1, a: {toJSON() { return new Array(5e6).fill(1.5) }}})",
    "parse_numbers": "keep = JSON.parse('[' + '1,'.repeat(M/10) + '1]')",
    "parse_arrays": "keep = JSON.parse('[' + '[],'.repeat(M/16) + '1]')",
    "parse_objects": "keep = JSON.parse('[' + '{\"a\":1},'.repeat(M/32) + '1]')",
    "parse_keys": "let s = '{'; for (let i = 0; i < 6e5; i++) s += '\"k' + i + '\":1,'; keep = JSON.parse(s + '\"z\":1}')",
    "parse_strings": "keep = JSON.parse('[' + '\"abc\",'.repeat(M/24) + '1]')",
    "parse_nested": "keep = JSON.parse('['.repeat(M/16) + ']'.repeat(M/16))",
    "parse_reviver": "keep = JSON.parse('[' + '1,'.repeat(M/16) + '1]', (k, v) => [v])",
    "raw_json": "keep = []; for (;;) keep.push(JSON.rawJSON('\"' + latin(M/16) + '\"'))",
    "push_loop": "keep = []; for (;;) keep.push(1.5)",
    "index_loop": "keep = []; for (let i = 0;; i++) keep[i] = i",
    "object_loop": "keep = {}; for (let i = 0;; i++) keep['p' + i] = i",
    "index_object_loop": "keep = {}; for (let i = 0;; i++) keep[i * 7] = i",
    "sparse_loop": "keep = []; for (let i = 0;; i++) keep[i * 1000 % 4294967291] = i",
    "nested_loop": "keep = null; for (;;) keep = [keep]",
    "closure_loop": "keep = null; for (;;) { const k = keep; keep = () => k }",
    "unshift_loop": "keep = []; const c = new Array(1e5).fill(0); for (;;) keep.unshift(...c)",
    "fill_huge": "keep = new Array(5e7).fill(0)",
    "fill_longest": "keep = new Array(4294967295).fill(0)",
    "fill_like": "keep = Array.prototype.fill.call({length: 2 ** 53 - 1}, 1)",
    "from_like": "keep = Array.from({length: 4294967295}, (_, i) => i)",
    "from_longest": "keep = Array.from(new Array(4294967295))",
    "spread_longest": "keep = [...new Array(4294967295)]",
    "arguments_longest": "keep = Math.max(...new Array(4294967295))",
    "typed_from_longest": "keep = new Uint8Array(new Array(4294967295))",
    "typed_from_from": "keep = Uint8Array.from(new Array(4294967295))",
    "rest_longest": "[...keep] = new Array(4294967295)",
    "slice_holes": "keep = new Array(5e7).toSpliced(0, 1)",
    "to_reversed": "keep = new Array(5e7).toReversed()",
    "to_sorted": "keep = new Array(5e7).toSorted()",
    "array_with": "keep = new Array(5e7).with(0, 1)",
    "array_of": "keep = []; for (;;) keep.push(Array.of(1, 2, 3, 4, 5, 6))",
    "concat_arrays": "keep = [1]; for (;;) keep = keep.concat(keep)",
    "concat_strings": "keep = []; const a = new Array(1e5).fill('x'); for (;;) keep = keep.concat(a)",
    "flat": "const a = new Array(1e4).fill(1); keep = new Array(1e4).fill(a).flat()",
    "flat_deep": "let a = [1, 2]; for (let i = 0; i < 40; i++) a = [a, a]; keep = a.flat(Infinity)",
    "flat_map": "keep = new Array(1e5).fill(0).flatMap(() => new Array(1000).fill(1))",
    "splice_grow": "keep = []; const c = new Array(6e4).fill(0); for (;;) keep.splice(1, 0, ...c)",
    "sort_numbers": "keep = new Array(M/20).fill(1.5).sort()",
    "sort_ropes": "let s = 'ab'; while (s.length < M/8) s += s; keep = []; for (let i = 0; i < 100; i++) keep.push(s + i); keep.sort()",
    "sort_comparator": "keep = []; for (let i = 0; i < M/24; i++) keep.push(i ^ 1e3); keep.sort((a, b) => a < b ? -1 : 1)",
    "index_ropes": "let s = 'ab'; while (s.length < M/8) s += s; keep = []; for (let i = 0; i < 100; i++) keep.push(s + (100 + i)); keep = [keep, keep.indexOf(s + '999')]",
    "set_ropes": "let s = 'ab'; while (s.length < M/8) s += s; const a = []; for (let i = 0; i < 100; i++) a.push(s + (100 + i)); keep = new Set(a)",
    "keys_ropes": "let s = 'ab'; while (s.length < M/8) s += s; const a = []; for (let i = 0; i < 100; i++) a.push([s + (100 + i), 1]); keep = Object.fromEntries(a)",
    "group_by": "let i = 0; keep = Object.groupBy(new Array(2e6).fill(0), () => i++)",
    "map_group_by": "let i = 0; keep = Map.groupBy(new Array(2e6).fill(0), () => i++)",
    "map_loop": "keep = new Map; for (let i = 0;; i++) keep.set(i, i)",
    "set_loop": "keep = new Set; for (let i = 0;; i++) keep.add('s' + i)",
    "weak_map_loop": "const k = []; keep = new WeakMap; for (;;) { const o = {}; k.push(o); keep.set(o, 1) }",
    "set_union": "let s = new Set; for (let i = 0; i < 3e5; i++) s.add(i); keep = []; for (;;) keep.push(s.union(new Set([-1])))",
    "set_copies": "let s = new Set; for (let i = 0; i < 3e5; i++) s.add(i); keep = []; for (;;) keep.push(new Set(s))",
    "map_during_iteration": "const m = new Map([[0, 0]]); keep = []; for (const [k] of m) { m.set(k + 1, k); keep.push(k) }",
    "typed_array": "keep = []; for (;;) keep.push(new Uint8Array(MB))",
    "typed_huge": "keep = new Float64Array(1e8)",
    "typed_copies": "const a = new Float64Array(M/40); keep = []; for (;;) keep.push(a.slice())",
    "typed_sort": "keep = new Float64Array(M/12).sort()",
    "typed_sort_comparator": "keep = new Uint8Array(M/4).sort((a, b) => a - b)",
    "typed_join": "keep = new Float64Array(M/16).fill(1/3).join('0123456789')",
    "typed_spread": "keep = [...new Uint8Array(M/4)]",
    "typed_from_set": "keep = Uint8Array.from({length: 1e9})",
    "buffer_resizable": "keep = new ArrayBuffer(1, {maxByteLength: 1e9}); for (;;) keep.resize(keep.byteLength * 2)",
    "buffer_shared": "keep = []; for (;;) keep.push(new SharedArrayBuffer(MB))",
    "buffer_shared_grow": "keep = new SharedArrayBuffer(1, {maxByteLength: 1e9}); for (let n = 2;; n *= 2) { keep.grow(n); new Uint8Array(keep).fill(1) }",
    "buffer_transfer": "keep = new ArrayBuffer(1); for (let n = 2;; n *= 2) { keep = keep.transfer(n) }",
    "base64": "keep = []; const a = new Uint8Array(M/8); for (;;) keep.push(a.toBase64())",
    "hex": "keep = []; const a = new Uint8Array(M/8); for (;;) keep.push(a.toHex())",
    "from_base64": "keep = []; const s = 'AAAA'.repeat(M/40); for (;;) keep.push(Uint8Array.fromBase64(s))",
    "bigint_shift": "keep = 1n << 1073741823n",
    "bigint_power": "keep = 3n ** 600000000n",
    "bigint_growth": "keep = 3n; for (;;) keep *= keep",
    "bigint_kept": "keep = []; const b = 1n << 4000000n; for (;;) keep.push(b + BigInt(keep.length))",
    "bigint_as_uint": "keep = BigInt.asUintN(1e9, -1n)",
    "bigint_to_string": "keep = (1n << BigInt(M - 10)).toString(2)",
    "bigint_to_strings": "const b = 1n << BigInt(M/2); keep = []; for (;;) keep.push(b.toString(8))",
    "regexp_captures": "keep = []; const r = new RegExp('()'.repeat(5000)); for (;;) keep.push(r.exec(''))",
    "regexp_pattern": "keep = new RegExp('(?:a|b)'.repeat(M/100)); keep.test('a')",
    "regexp_classes": "keep = new RegExp('[\\\\p{L}\\\\p{N}]'.repeat(M/200), 'u'); keep.test('a')",
    "regexp_class": "keep = new RegExp('[' + '\\\\p{L}'.repeat(M/60) + ']', 'u'); keep.test('a')",
    "regexp_ignore_case": "keep = new RegExp('[^\\\\u0436]'.repeat(M/100), 'iu'); keep.test('a')",
    "regexp_groups": "let s = ''; for (let i = 0; i < 3e4; i++) s += '(?<n' + i + '>a)'; keep = new RegExp(s); keep.exec('a')",
    "regexp_sets": "keep = new RegExp('[\\\\p{L}--[a-z]]'.repeat(M/400), 'v'); keep.test('a')",
    "regexp_backtrack": "keep = /^(?:a|b|ab)*c/.exec('ab'.repeat(M/16))",
    "regexp_many": "keep = []; for (;;) { const r = new RegExp('a'.repeat(1000) + keep.length); r.test('b'); keep.push(r) }",
    "function_source": "keep = Function('return [' + '1,'.repeat(M/20) + '1]')()",
    "function_strings": "keep = Function('return [' + '\"abc\",'.repeat(M/50) + '1]')()",
    "function_nested": "keep = Function('return ' + '['.repeat(M/20))()",
    "function_operators": "keep = Function('x', 'return 1' + '+x'.repeat(M/20))(1)",
    "function_declarations": "let s = ''; for (let i = 0; i < 2e5; i++) s += 'function f' + i + '(){}'; keep = Function(s)()",
    "eval_statements": "keep = (0, eval)('var x;' + 'x=1;'.repeat(M/40))",
    "eval_direct": "keep = eval('[' + '{a:1},'.repeat(M/60) + ']')",
    "eval_kept": "keep = []; for (let i = 0;; i++) keep.push((0, eval)('(function f' + i + '() { return ' + i + ' })'))",
    "eval_dropped": "for (let i = 0; i < 3e3; i++) (0, eval)('0;' + ' '.repeat(5e4))",
    "function_dropped": "for (let i = 0; i < 3e3; i++) Function('/*' + 'x'.repeat(5e4) + i + '*/')",
    "promise_reactions": "keep = Promise.withResolvers(); for (;;) keep.promise.then(() => 1)",
    "promise_all": "keep = Promise.all(new Array(2e6).fill(1))",
    "generator_objects": "function* g() { yield 1 } keep = []; for (;;) { const i = g(); i.next(); keep.push(i) }",
    "symbol_loop": "keep = []; for (;;) keep.push(Symbol('s' + keep.length))",
    "symbol_registry": "for (let i = 0; i < 1e5; i++) Symbol.for('s' + i + latin(100))",
    "date_loop": "keep = []; for (;;) keep.push(new Date)",
    "errors": "keep = []; for (;;) keep.push(new Error('e' + keep.length))",
    "bound": "keep = () => 1; for (;;) keep = keep.bind(null, 1, 2, 3)",
    "proxy_loop": "keep = {}; for (;;) keep = new Proxy(keep, {})",
    "define_properties": "keep = Object.defineProperties([], Object.getOwnPropertyDescriptors(new Array(1e6).fill(1)))",
    "from_entries": "keep = Object.fromEntries((function* () { for (let i = 0;; i++) yield ['k' + i, i] })())",
    "iterator_to_array": "keep = (function* () { for (;;) yield {} })().toArray()",
    "iterator_flat_map": "keep = [1].values().flatMap(() => new Array(1e8).values()).toArray()",
    "arguments_object": "function f() { return arguments } keep = []; const a = new Array(1e4).fill(1); for (;;) keep.push(f(...a))",
    "apply_like": "keep = String.fromCharCode.apply(null, {length: 6e4}); keep = Reflect.apply(Array, null, {length: 1e9})",
    "class_fields": "class A { a = [1]; b = {}; c = 1 } keep = []; for (;;) keep.push(new A)",
    "template_objects": "keep = []; for (;;) keep.push(`${keep.length}${latin(1000)}`)",
}

HOSTILE = {
    "captured_scopes": "'{let a=1;()=>a;}'.repeat(1e5)",
    "for_await": "'async function*q(){for await(let x of y)yield*x}'.repeat(1e5)",
    "literal": "'x=[' + '1.5,'.repeat(4e5) + '1]'",
    "concat": "'x=\\'\\'' + '+\\'abcdefgh\\''.repeat(2e5)",
    "functions": "each(1e5, i => 'function f' + i + '(a){return a+' + i + '}')",
    "nest": "'{let a=1;()=>a;'.repeat(3e3) + '}'.repeat(3e3)",
    "nested_functions": "'(function(){let a=1;()=>a;'.repeat(2e3) + '})();'.repeat(2e3)",
    "nested_try": "'try{'.repeat(3e3) + 'try{return 1}finally{}'.repeat(300) + '}finally{}'.repeat(3e3)",
    "labels": "'a:;'.repeat(3e5)",
    "breaks": "'a:{break a}'.repeat(2e5)",
    "jumps": "'return a' + '&&a'.repeat(5e5)",
    "optional": "'return a' + '?.b'.repeat(5e5)",
    "declarations": "'let ' + each(3e5, i => 'a' + i + ',') + 'z'",
    "parameters": "'(function(' + 'a,'.repeat(1e6) + 'a){})'",
    "names": "'if(0){' + each(5e5, i => 'a' + i + ';') + '}'",
    "blocks": "'{let a}'.repeat(4e5)",
    "classes": "'x=[' + 'class{},'.repeat(3e5) + ']'",
    "fields": "'class A{' + '[a]=b;'.repeat(2e5) + '}'",
    "privates": "'class A{' + each(2e5, i => '#m' + i + ';') + '}'",
    "accessors": "'class A{' + each(1e5, i => `get #m${i}(){}set #m${i}(a){}`) + '}'",
    "long_private": "('class A{#' + 'q'.repeat(2e5) + '(){}}').replace(/.*/, c => ('{' + c + '}').repeat(20))",
    "loops": "'for(let i of a){()=>i}'.repeat(1e5)",
    "withs": "'with(o){'.repeat(40) + 'a;'.repeat(2e5) + '}'.repeat(40)",
    "evals": "'eval(a);'.repeat(2e5)",
    "nested_evals": "'{let a=1;eval(b);'.repeat(2e3) + '}'.repeat(2e3)",
    "handlers": "'try{a}catch{}'.repeat(2e5)",
    "exits": "'try{' + 'if(a)return 1;'.repeat(2e5) + '}finally{b}'",
    "bigints": "'x=[' + ('0x' + 'f'.repeat(3e3) + 'n,').repeat(2e3) + ']'",
    "regexps": "'if(0){' + each(2e5, i => '/a' + i + '/;') + '}'",
    "templates": "'if(0){' + 'f`a${b}`;'.repeat(2e5) + '}'",
    "switches": "'switch(a){' + each(2e5, i => 'case \"s' + i + '\":b;') + '}'",
    "globals": "'var ' + each(3e5, i => 'a' + i + ',') + 'z'",
    "constants": "each(3e5, i => 'a=' + i + '.5;')",
    "lines": "'\\na()'.repeat(4e5)",
    "strict": "'\"use strict\";'.repeat(5e5)",
}
WAYS = {
    "function": "keep = Function(source)",
    "eval": "keep = (0, eval)('(function(){' + source + '\\n})')",
    "late": "keep = (0, eval)('(function(){' + '0;'.repeat(3e3) + 'return function(){' + source + '\\n}})')(); try { keep() } catch (e) { if (!(e instanceof ReferenceError)) throw e }",
}
COMPILES = """const each = (n, f) => { const out = []; for (let i = 0; i < n; i++) out.push(f(i)); return out.join('') };
  const source = %s;
  %s"""
for hostile, text in HOSTILE.items():
    for way, step in WAYS.items():
        CASES[f"{way}_{hostile}"] = COMPILES % (text, step)
COMPILING = {f"{way}_{hostile}" for hostile in HOSTILE for way in WAYS} | {"function_operators"}

PRELUDE = """
const MB = %d, M = %d;
const latin = n => 'a'.repeat(n), wide = n => '\\u0436'.repeat(n);
let keep, thrown = 0;
const check = () => {
  const list = [];
  for (let i = 0; i < 1e4; i++) list.push({ i, s: 'k' + i });
  if (JSON.parse(JSON.stringify(list)).length !== 1e4) throw 'damaged';
  if (list.map(x => x.i).sort((a, b) => b - a)[0] !== 9999) throw 'damaged';
  if (new Set('abcabc'.split('')).size !== 3 || !/b+/.test('abc')) throw 'damaged';
  if (Function('return 7')() !== 7) throw 'damaged';
};
const round = () => {
  keep = undefined;
  try { body(); } catch (e) {
    if (!(e instanceof RangeError || e instanceof SyntaxError)) throw e;
    thrown++;
  }
};
function body() {
  %s
}
"""

CLOSING = """
for (let i = 0; i < 2; i++) { round(); keep = undefined; check(); }
for (let i = 0; i < 2; i++) round();
keep = undefined;
check();
console.log('usable', thrown);
"""


def source_of(name):
    return PRELUDE % (MB, LIMIT * MB, CASES[name].strip()) + CLOSING


def allowed(name):
    return ALLOWED_COMPILING if name in COMPILING else ALLOWED


def run(day, name):
    source = source_of(name)
    with tempfile.NamedTemporaryFile("w", suffix=".js", delete=False) as script:
        script.write(source)
    out = tempfile.TemporaryFile()
    started = time.time()
    child = subprocess.Popen(["perl", "-e", "alarm 50; exec @ARGV", day, "--heap-limit", str(LIMIT), script.name], stdout=out, stderr=out, stdin=subprocess.DEVNULL)
    _, status, usage = os.wait4(child.pid, 0)
    child.returncode = os.waitstatus_to_exitcode(status)
    os.unlink(script.name)
    out.seek(0)
    text = out.read(4000).decode(errors="replace").strip()
    peak = usage.ru_maxrss / (MB if sys.platform == "darwin" else 1024)
    return name, child.returncode, peak, time.time() - started, text


def main():
    args = sys.argv[1:]
    if args[:1] in (["-h"], ["--help"]):
        print("usage: tests/heap_limit.py [day-binary] [name...]\n       tests/heap_limit.py --write DIRECTORY")
        print(f"Runs each case four times in one VM at a {LIMIT} MB limit; peak memory must stay under {ALLOWED:.0f} MB ({ALLOWED_COMPILING:.0f} MB while compiling) and the VM must keep working.")
        return 0
    if args[:1] == ["--write"]:
        for name in CASES:
            with open(os.path.join(args[1], name + ".js"), "w") as script:
                script.write(source_of(name))
        return 0
    day = args[0] if args else "build/day-release"
    names = args[1:] or list(CASES)
    failed = 0
    with ThreadPoolExecutor(max(1, (os.cpu_count() or 2) - 2)) as pool:
        for name, code, peak, seconds, text in pool.map(lambda name: run(day, name), names):
            good = code == 0 and text.startswith("usable") and peak <= allowed(name)
            failed += not good
            if not good or args[1:]:
                print(f"{'ok  ' if good else 'FAIL'} {name:24} {peak:5.0f} MB {seconds:5.1f} s exit {code} {text[-200:]!r}")
    print(f"heap limit: {len(names) - failed} / {len(names)} passed")
    return failed != 0


if __name__ == "__main__":
    sys.exit(main())
