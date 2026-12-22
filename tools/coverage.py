#!/usr/bin/env python3
import argparse, collections, glob, os, platform, re, struct, subprocess

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DIR = os.path.join(ROOT, "build/coverage")
BINARY = os.path.join(DIR, "day")
SEEN = os.path.join(DIR, "seen")
UNUSED = {"Q_LAST", "Nop", "LoopHint"}
LIMITS = re.compile(r"op_heap_exhausted|stack_low|throw_stack_overflow|heap_refuse")
HANDLERS = "accessor_call call dispatch generator interp intrinsic iteration ops_"

def shell(*args, **options): return subprocess.run(args, cwd=ROOT, check=True, **options)

def build():
    os.makedirs(DIR, exist_ok=True)
    for old in glob.glob(DIR + "/*"): os.remove(old)
    shell("odin", "build", "cmd/day", f"-out:{DIR}/", "-build-mode:llvm-ir", "-reloc-mode:pic", "-use-single-module", "-debug", "-o:none", "-define:DAY_OP_COVERAGE=true")
    shell("opt-20", "-passes=sancov-module", "-sanitizer-coverage-level=3", "-sanitizer-coverage-trace-pc-guard", "-sanitizer-coverage-pc-table", f"{DIR}/main.ll", "-o", f"{DIR}/all.bc")
    jobs = os.cpu_count()
    march = ["-march=x86-64-v2"] if platform.machine() == "x86_64" else []
    shell("llvm-split-20", "-j", str(jobs), f"{DIR}/all.bc", "-o", f"{DIR}/part")
    parts = glob.glob(DIR + "/part*")
    compiles = [subprocess.Popen(["clang-20", "-x", "ir", "-O1", *march, "-Wno-override-module", "-c", p, "-o", p + ".o"]) for p in parts]
    if any(c.wait() for c in compiles): raise SystemExit("compile failed")
    shell("clang-20", "-O1", "-no-pie", "-fuse-ld=lld", "tools/coverage.c", *(p + ".o" for p in parts), "-o", BINARY, "-lm", "-ldl", "-lpthread")
    for old in glob.glob(DIR + "/part*") + glob.glob(DIR + "/main.ll") + glob.glob(DIR + "/all.bc"): os.remove(old)

def op_names():
    body = re.search(r"^Op :: enum u8 \{(.*?)^\}", open(os.path.join(ROOT, "src/bytecode.odin")).read(), re.S | re.M).group(1)
    return re.findall(r"\w+", body)

def blocks():
    sections = subprocess.run(["readelf", "-SW", BINARY], capture_output=True, text=True, check=True).stdout
    offset, size = (int(x, 16) for x in re.search(r"__sancov_pcs\s+PROGBITS\s+\w+\s+(\w+)\s+(\w+)", sections).groups())
    with open(BINARY, "rb") as f:
        f.seek(offset)
        table = f.read(size)
    pcs = [struct.unpack_from("<Q", table, at)[0] for at in range(0, size, 16)]
    text = subprocess.run(["llvm-symbolizer-20", "--obj=" + BINARY, "--no-inlines", "--output-style=GNU"], input="".join(f"{pc:#x}\n" for pc in pcs), capture_output=True, text=True, check=True).stdout.splitlines()
    for i in range(len(pcs)):
        path, line = re.match(r"(.*?):(\d+|\?)", text[2 * i + 1]).groups()
        name = re.sub(r"\$anon-.*|->\(:day::\w+\)|day::", "", text[2 * i])
        yield name, os.path.relpath(path, ROOT + "/src") if path.startswith("/") else path, int(line) if line != "?" else 0

def report(options):
    seen = open(options.seen, "rb").read()
    names = [n for n in op_names() if n not in UNUSED]
    missing = [n for i, n in enumerate(op_names()) if not seen[i] and n not in UNUSED]
    print(f"{len(names) - len(missing)} of {len(names)} opcodes executed{'; never: ' + ' '.join(missing) if missing else ''}")
    if options.ops: return
    chosen = re.compile(options.filter) if options.filter else None
    prefixes = tuple(HANDLERS.split())
    functions = collections.defaultdict(lambda: [0, set(), set()])
    for (name, path, line), hit in zip(blocks(), seen[256:]):
        if chosen and not chosen.search(name) and not chosen.search(path): continue
        if not chosen and not path.startswith(prefixes): continue
        f = functions[path, name]
        f[0] += 1
        f[1 if hit else 2].add(line)
    total = sum(f[0] for f in functions.values())
    sources = {}
    dark = 0
    for (path, name), (_, hit, cold) in sorted(functions.items(), key=lambda x: (x[0][0], min(x[1][1] | x[1][2]))):
        full = os.path.join(ROOT, "src", path)
        if full not in sources: sources[full] = open(full).read().splitlines() if os.path.exists(full) else []
        text = lambda line: sources[full][line - 1].strip()[:150] if 0 < line <= len(sources[full]) else ""
        cold = {line for line in cold - hit if line and (options.limits or not LIMITS.search(text(line)))}
        if not cold: continue
        dark += len(cold)
        if not hit:
            print(f"\n{path}:{min(cold)} {name}: never entered")
            continue
        print(f"\n{path} {name}")
        for line in sorted(cold): print(f"  {line:5} {text(line)}")
    print(f"\n{dark} lines never reached in {len(functions)} functions of {total} blocks")

def main():
    parser = argparse.ArgumentParser(description="Builds day with a coverage map (needs clang-20, llvm-20 and lld-20) and reports the opcodes and lines that no run with DAY_COVERAGE=FILE reached.")
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("build")
    show = commands.add_parser("report")
    show.add_argument("seen", nargs="?", default=SEEN)
    show.add_argument("--ops", action="store_true", help="only the opcodes")
    show.add_argument("--limits", action="store_true", help="also lines that need an exhausted heap or stack")
    show.add_argument("-f", "--filter", help="functions or files matching this expression; default the interpreter")
    options = parser.parse_args()
    if options.command == "build": build()
    else: report(options)

main()
