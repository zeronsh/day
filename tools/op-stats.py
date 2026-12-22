#!/usr/bin/env python3
import array, collections, os, re, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BINARY = os.path.join(ROOT, "build/day-stats")
USAGE = "usage: tools/op-stats.py [--no-build] FILE.js...\nCounts executed opcodes, pairs and triples; every file has the same weight."

def op_names():
    source = open(os.path.join(ROOT, "src/bytecode.odin")).read()
    body = re.search(r"^Op :: enum u8 \{(.*?)^\}", source, re.S | re.M).group(1)
    return [name for name in re.findall(r"\w+", re.sub(r"//.*", "", body))]

def run(path):
    with tempfile.TemporaryFile() as out:
        os.dup2(out.fileno(), 3)
        subprocess.run([BINARY, path], pass_fds=[3], stdout=subprocess.DEVNULL, timeout=60, check=True)
        out.seek(0)
        counts = array.array("Q", out.read())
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
    build = "--no-build" not in args
    files = [a for a in args if not a.startswith("-")]
    if not files: sys.exit(USAGE)
    if build:
        subprocess.run(["odin", "build", "cmd/day", "-out:" + BINARY, "-o:speed", "-no-bounds-check", "-disable-assert", "-define:DAY_OP_STATS=true"], cwd=ROOT, check=True)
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
