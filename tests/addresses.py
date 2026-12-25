#!/usr/bin/env python3
import os, resource, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor

sys.dont_write_bytecode = True
from heap_limit import COMPILES, HOSTILE, WAYS

MB = 1 << 20
LIMITS = [150, 200, 400, 1000, 4000]
BIG = "var o = [];\n" + "".join("function f%d(a, b) { let x = a * %d + b; if (x > 3) return [x, { a: x }]; return a }\n" % (i, i) for i in range(12000))

CASES = {
    "empty": ("", ""),
    "churn": ("let s = 0; for (let i = 0; i < 100; i++) s += new Array(20000).fill(0).map((_, j) => ({ j, t: 'x' + j })).length; console.log(s)", "2000000"),
    "leak": ("const keep = []; let m; try { for (;;) keep.push(new Array(1000).fill(1.5)) } catch (e) { keep.length = 0; m = e.name } let t = 0; for (let i = 0; i < 50; i++) t += new Array(100000).fill(i).length; console.log(m, t)", "RangeError 5000000"),
    "buffers": ("const keep = []; let m; try { for (;;) keep.push(new Uint8Array(1 << 22)) } catch (e) { m = e.name } const n = keep.length; keep.length = 0; console.log(m, n > 5, 'x'.repeat(1 << 20).length)", "RangeError true 1048576"),
    "nested": ("function f(n) { return n ? eval('f(' + (n - 1) + ')') : 0 } let d = 0; (function g() { d++; try { new Function('g', 'return g()')(g) } catch {} })(); console.log(f(8), d > 10)", "0 true"),
    "bigint": ("let x = 3n ** 400000n; let t = '7'.repeat(300000); console.log(x.toString().length, (x * x / (x + 1n)).toString(16).length, String(BigInt(t) % 1000007n).length > 0)", "190849 158497 true"),
    "pattern": ("let r = new RegExp('(a|b)?c'.repeat(3000)); console.log(r.test('c'.repeat(3000)), /(a|aa)*$/.exec('a'.repeat(200000))[0].length)", "True 200000".lower()),
    "emoji": ("console.log(/^\\p{RGI_Emoji}$/v.test('\\u2764\\ufe0f'), /^[\\p{RGI_Emoji}--\\q{a|b}]+$/iv.test('\\u{1f469}a'), (() => { try { return new RegExp('\\\\p{RGI_Emoji}'.repeat(400), 'v').test('a') } catch (e) { return e.name } })(), /(?:\\p{RGI_Emoji}|\\p{Basic_Emoji})/v.test('x'))", "true false SyntaxError false"),
    "classes": ("const s = '/\\\\p{L}/v,/[^\\\\p{Script=Greek}]/iu,'.repeat(3000); console.log(eval('[' + s + ']').length)", "6000"),
    "json": ("console.log(JSON.stringify({ a: 'q'.repeat(3e6) }).length, 'A\\u030a'.repeat(200000).normalize('NFC').length)", "3000008 200000"),
    "message": ("const s = 'v'.repeat(6e6); console.log([s].join().length); console.log(s)", "6000000\n" + "v" * 6000000),
    "source": (BIG + "console.log(f7(1, 2)[0])", "9"),
}

HOSTILE_LIMITS = [(150, 0), (180, 0), (215, 0), (260, 0), (310, 0), (370, 0), (450, 0), (600, 0), (260, 32), (0, 4), (0, 16), (0, 32), (0, 64)]
WORKS = """
const list = [];
for (let i = 0; i < 2e4; i++) list.push({ i });
if (eval('list.map(x => x.i * 2)')[19999] !== 39998 || !new Function('return /a+b/.test("aab")')()) throw 'damaged';
console.log('usable');
"""
CAUGHT = """
let keep;
try { %s } catch (e) { if (!(e instanceof RangeError || /too many/.test(e))) throw e }
keep = undefined;
""" + WORKS
MODULES = {
    "specifiers": "let a = 1; export {" + "".join("a as b%d," % i for i in range(300000)) + "}",
    "variables": "".join("export let a%d = 1;" % i for i in range(250000)),
    "functions": "".join("export function f%d() {}" % i for i in range(150000)),
    "scopes": "{ let a = 1; () => a; }" * 100000 + "export {}",
    "imports": "import {" + "".join("a as b%d," % i for i in range(200000)) + "} from './other.mjs'",
}
for hostile, text in HOSTILE.items():
    for way, step in WAYS.items():
        CASES[f"{way}_{hostile}"] = (CAUGHT % (COMPILES % (text, step)), "usable")
for name in MODULES:
    CASES["module_" + name] = (CAUGHT % ("await import('./%s.mjs')" % name), "usable")


def run(day, name, limit, heap=0):
    source, expected = CASES[name]
    module = name.startswith("module_")
    with tempfile.NamedTemporaryFile("w", suffix=".mjs" if module else ".js", dir=PLACE, delete=False) as script:
        script.write(source)
    limits = lambda: limit and resource.setrlimit(resource.RLIMIT_AS, (limit * MB, limit * MB))
    try:
        done = subprocess.run([day] + ["--heap-limit", str(heap)] * (heap != 0) + [script.name], capture_output=True, text=True, timeout=60, preexec_fn=limits)
        code, said = done.returncode, done.stdout + done.stderr
    except subprocess.TimeoutExpired:
        code, said = "late", ""
    os.unlink(script.name)
    return name, limit or heap, code == 0 and said.strip() == expected, code, said


def main():
    day = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else "build/day-release")
    names = sys.argv[2:] or list(CASES)
    hostile = [name for name in names if name.startswith((*WAYS, "module_"))]
    jobs = [(name, limit) for name in names if name not in hostile for limit in LIMITS]
    jobs += [(name, *limit) for name in hostile for limit in HOSTILE_LIMITS]
    for name, text in {**MODULES, "other": "export let a = 1"}.items():
        with open(os.path.join(PLACE, name + ".mjs"), "w") as module:
            module.write(text)
    failed = 0
    with ThreadPoolExecutor(max(1, (os.cpu_count() or 2) - 2)) as pool:
        for name, limit, good, code, said in pool.map(lambda job: run(day, *job), jobs):
            if not good:
                failed += 1
                print(f"FAIL {name} in {limit} MB of memory: exit {code} {said[-200:]!r}")
    print(f"addresses: {len(jobs) - failed} / {len(jobs)} passed")
    return failed != 0


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as PLACE:
        sys.exit(main())
