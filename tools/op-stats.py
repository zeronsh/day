#!/usr/bin/env python3
import array, collections, os, re, shutil, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WORK = os.path.join(ROOT, "build/op-stats")
BINARY = os.path.join(WORK, "day")
USAGE = "usage: [DREAM=PATH] tools/op-stats.py [--no-build] FILE.js...\nCounts executed opcodes, pairs and triples; every file has the same weight."
COUNTS = "0x90_0000_0000"
BYTES = "0x800_0008"

def op_names():
    source = open(os.path.join(ROOT, "src/day/bytecode.dream")).read()
    return re.findall(r"\w+", re.search(r"^pub enum Op \{(.*?)^\}", source, re.S | re.M).group(1))

def build():
    tree = os.path.join(WORK, "tree")
    shutil.rmtree(tree, ignore_errors=True)
    shutil.copytree(os.path.join(ROOT, "src"), os.path.join(tree, "src"))
    shutil.copy(os.path.join(ROOT, "dream.toml"), tree)
    def change(name, pattern, by, times):
        path = os.path.join(tree, "src", name)
        text, n = re.subn(pattern, by, open(path).read())
        if n != times: sys.exit(f"op-stats: {name} is written in another way: {pattern} found {n} times")
        open(path, "w").write(text)
    count = "    let seen = (raw.load<u64>(OP_COUNTS) % 0x1_0000) *% 256 +% n.op_byte() as u64\n    raw.store(OP_COUNTS, seen)\n    raw.store(OP_COUNTS + 8 + seen * 8, raw.load<u64>(OP_COUNTS + 8 + seen * 8) +% 1)\n"
    change("day/step.dream", r"(let n = pc\.ins\(\)\n)", r"\1" + count, 3)
    change("day/step.dream", r"\Ause ", f"use day.raw\nuse ", 1)
    change("day/step.dream", r"\npub type Run ", f"\npub const OP_COUNTS: u64 = {COUNTS}\n\npub type Run ", 1)
    change("day/calls.dream", r"(?=    become d\.entry\(plain_row\(n\)\)\.run\(n, to\.)", count, 1)
    change("day/calls.dream", r"\Ause ", "use day.raw\nuse day.step.OP_COUNTS\nuse ", 1)
    change("day/system.dream", r"pub fn leave\(code: usize\) \{", f"pub fn leave(code: usize) {{\n    var told = 0usize\n    while told < {BYTES} {{\n        let n = sys.write(3, {COUNTS} + told, {BYTES} - told)\n        if n <= 0 {{ break }}\n        told += n as usize\n    }}\n   ", 1)
    change("main.dream", r"    program\(args\)\n", f"    let _ = pages_open({COUNTS}, {BYTES})\n    program(args)\n    leave(0)\n", 1)
    change("main.dream", r"\A", "use day.platform.pages_open\nuse day.system.leave\n", 1)
    made = subprocess.run([os.environ.get("DREAM", "dream"), "build", "-O", "src/main.dream", "-o", BINARY], cwd=tree, capture_output=True, text=True)
    if made.returncode: sys.exit(made.stderr[-3000:] + made.stdout[-3000:])

def run(path):
    with tempfile.TemporaryFile() as out:
        os.dup2(out.fileno(), 3)
        subprocess.run([BINARY, path], pass_fds=[3], stdout=subprocess.DEVNULL, timeout=60, check=True)
        out.seek(0)
        counts = array.array("Q", out.read())[1:]
    total = sum(counts)
    print(f"{total:>14,}  {path}")
    return {i: n / total for i, n in enumerate(counts) if n}

def report(title, table, names, width, limit):
    print(f"\n{title}")
    for key, share in table.most_common(limit):
        ops = [names[key >> 8 * i & 255] if key >> 8 * i & 255 < len(names) else "?" for i in reversed(range(width))]
        print(f"{100 * share:6.2f}%  {' '.join(ops)}")

def main():
    args = sys.argv[1:]
    files = [a for a in args if not a.startswith("-")]
    if not files: sys.exit(USAGE)
    if "--no-build" not in args: build()
    singles, pairs, triples = (collections.Counter() for _ in range(3))
    for path in files:
        for key, share in run(path).items():
            share /= len(files)
            singles[key & 0xFF] += share
            pairs[key & 0xFFFF] += share
            triples[key] += share
    names = op_names()
    report("opcodes", singles, names, 1, 45)
    report("pairs", pairs, names, 2, 60)
    report("triples", triples, names, 3, 40)

main()
