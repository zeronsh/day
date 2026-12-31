#!/usr/bin/env python3
import argparse, bisect, collections, os, re, shutil, struct, subprocess

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DIR = os.path.join(ROOT, "build/coverage")
TRACED = os.path.join(DIR, "traced")
ENDS = re.compile(r"(j\w+|ret|repz ret|ud2|hlt|int3|notrack jmp)\b")
JUMP = re.compile(r"j\w+\s+([0-9a-f]+)\b")
FILLS = re.compile(r"(int3|nop\w*|data16|xchg\s+%ax,%ax|cs nop\w*)\b")

def shell(*args, **options): return subprocess.run(args, check=True, **options)

def build():
    shutil.rmtree(DIR, ignore_errors=True)
    os.makedirs(DIR)
    shell(os.environ.get("DREAM", "dream"), "build", "-O", "--small", "-g", "src/main.dream", "-o", TRACED, cwd=ROOT, stderr=subprocess.DEVNULL)
    source = os.path.join(ROOT, "tools/coverage.c")
    shell("cc", "-O2", "-shared", "-fPIC", source, "-o", DIR + "/traps.so")
    shell("cc", "-O2", "-DLAUNCHER", source, "-o", DIR + "/day")
    blocks = write_plan(TRACED, DIR + "/plan")
    with open(DIR + "/seen", "wb") as f: f.write(bytes(blocks))

def code(program):
    sections = subprocess.run(["readelf", "-SW", program], capture_output=True, text=True, check=True).stdout
    start, offset, size = (int(x, 16) for x in re.search(r"\.text\s+PROGBITS\s+(\w+)\s+(\w+)\s+(\w+)", sections).groups())
    with open(program, "rb") as f:
        f.seek(offset)
        return start, f.read(size)

def write_plan(program, plan):
    start, text = code(program)
    listing = subprocess.run(["objdump", "-d", "--no-show-raw-insn", program], capture_output=True, text=True, check=True).stdout
    leaders, places, first, traps = set(), {}, True, set()
    for line in listing.splitlines():
        if line.endswith(">:"):
            first = True
            continue
        parts = line.split("\t")
        if len(parts) < 2 or not parts[0].strip(): continue
        at, words = int(parts[0].strip(" :"), 16), parts[1].strip()
        if FILLS.match(words):
            first = True
            continue
        places[at] = words
        if first: leaders.add(at)
        first = bool(ENDS.match(words))
        target = JUMP.match(words)
        if target: leaders.add(int(target.group(1), 16))
        if words.startswith("ud2"): traps.add(at)
    chosen = sorted(at - start for at in leaders if at in places and at not in traps and start <= at < start + len(text))
    with open(plan, "wb") as f:
        f.write(struct.pack("<QQQ", start, start + len(text), len(chosen)))
        f.write(struct.pack(f"<{len(chosen)}I", *chosen))
        f.write(bytes(text[at] for at in chosen))
    print(f"{len(chosen)} blocks")
    return len(chosen)

def blocks():
    with open(DIR + "/plan", "rb") as f:
        start, end, count = struct.unpack("<QQQ", f.read(24))
        return end, [start + at for at in struct.unpack(f"<{count}I", f.read(4 * count))]

def functions():
    lines = subprocess.run(["nm", "-n", TRACED], capture_output=True, text=True, check=True).stdout.splitlines()
    pairs = [(int(l[:16], 16), l[19:]) for l in lines if l[17] in "tT"]
    return [p[0] for p in pairs], [p[1] for p in pairs]

def lines_of_code():
    dump = subprocess.run(["llvm-dwarfdump", "--debug-line", TRACED], capture_output=True, text=True, check=True).stdout
    files = dict((int(n), name) for n, name in re.findall(r'file_names\[\s*(\d+)\]:\s*name: "([^"]*)"', dump))
    rows = [(int(a, 16), int(line), files.get(int(file), "?")) for a, line, file in re.findall(r"^0x(\w+)\s+(\d+)\s+\d+\s+(\d+)\s", dump, re.M)]
    rows.sort(key=lambda r: r[0])
    return [r[0] for r in rows], rows

def report(options):
    seen = bytearray(open(DIR + "/seen", "rb").read())
    end, starts = blocks()
    places, names = functions()
    marks, rows = lines_of_code()
    chosen, left = re.compile(options.filter or "."), re.compile(options.without) if options.without else None
    table = collections.OrderedDict()
    for i, at in enumerate(starts):
        name = names[bisect.bisect_right(places, at) - 1].removesuffix(".link")
        if name.startswith(("std.", "core.")) or not chosen.search(name): continue
        stop = starts[i + 1] if i + 1 < len(starts) else end
        low, high = bisect.bisect_right(marks, at) - 1, bisect.bisect_left(marks, stop)
        f = table.setdefault(name, [0, 0, []])
        f[0] += 1
        f[1] += seen[i] != 0
        if not seen[i]: f[2].append((at, [(r[2], r[1]) for r in rows[max(low, 0):high]]))
    total, hit = sum(f[0] for f in table.values()), sum(f[1] for f in table.values())
    sources = {}
    def text(file, line):
        if file not in sources:
            path = next((p for p in (os.path.join(ROOT, d, file) for d in ("", "src", "src/day")) if os.path.exists(p)), file)
            sources[file] = open(path).read().splitlines() if os.path.exists(path) else []
        return sources[file][line - 1].strip() if 0 < line <= len(sources[file]) else ""
    dark = [name for name, f in table.items() if not f[1]]
    if options.brief:
        for name in dark: print(name)
    else:
        for name, (count, met, missed) in table.items():
            if not missed: continue
            print(f"\n{name}: {met} of {count}" if met else f"\n{name}: never entered, {count} blocks")
            told = set()
            for at, where in missed if met else missed[:1]:
                own = [w for w in dict.fromkeys(where) if not w[0].startswith("std/")]
                shown = [w for w in own if not (left and left.search(text(*w)))]
                if not shown or tuple(own) in told: continue
                told.add(tuple(own))
                print(f"  {at:x}", " | ".join(f"{file}:{line} {text(file, line)[:100]}" for file, line in shown[:options.width]))
    handlers = [n for n in table if re.search(r"\bop_\w+", n)]
    print(f"\n{hit} of {total} blocks reached, {len(dark)} of {len(table)} functions never entered, {sum(n in dark for n in handlers)} of {len(handlers)} operator functions")

def main():
    parser = argparse.ArgumentParser(description="Builds the engine for x86-64 Linux with a trap before each piece of code; every run of build/coverage/day takes away the traps it meets. Then reports the code no run reached.")
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("build", help="needs cc, objdump and llvm-dwarfdump")
    show = commands.add_parser("report")
    show.add_argument("-f", "--filter", help="only functions matching this expression")
    show.add_argument("-x", "--without", help="leave out lines matching this expression")
    show.add_argument("-w", "--width", type=int, default=3, help="lines shown for a piece of code (default 3)")
    show.add_argument("-b", "--brief", action="store_true", help="only the names of functions never entered")
    plan = commands.add_parser("plan", help="only the list of traps for another program")
    plan.add_argument("program")
    options = parser.parse_args()
    if options.command == "build": build()
    elif options.command == "plan": write_plan(options.program, options.program + ".plan")
    else: report(options)

main()
