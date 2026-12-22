import json, os, re, statistics, subprocess, sys

work, runs = sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else 5
only = sys.argv[3].split(",") if len(sys.argv) > 3 else None
sides = [s for s in ("stock", "ng", "day") if os.path.exists(f"{work}/{s}/engine")]
BENCHES = {
    "list": ("engine", "list_bench::bench_gallery_scroll"),
    "components": ("engine", "component_bench::bench_components"),
    "handles": ("engine", "handle_bench::bench_handles"),
    "calls": ("engine", "class_bench::bench_calls"),
    "pump": ("engine", "pump_bench::bench_local_pump"),
    "gc": ("engine", "gc_bench::bench_gc_animation"),
    "startup": ("web", "bench_host_startup"),
    "web": ("web", "bench_first_web_global"),
}
CRATES = {"engine": "nsh-engine", "web": "nsh-js"}
APPS = {"tasks": "tasks/App.tsx", "gallery": "gallery/App.tsx", "photos": "gallery/Bench.tsx", "grid": "bench/GridTs.tsx"}
NUMBER = re.compile(r"(?<![\w.])(\d+(?:\.\d+)?)(ns|µs|us|ms|s|%|)(?![\w.])")
SCALE = {"ns": 1e-6, "µs": 1e-3, "us": 1e-3, "ms": 1, "s": 1e3}
env = dict(os.environ, NSH_GC_BENCH_SECS=os.environ.get("NSH_GC_BENCH_SECS", "6"))
lines, order = {}, []

def text(value):
    return f"{value:.3g}" if value < 100 else f"{value:.0f}"

def spread(values):
    return f"{text(statistics.median(values))} ({text(min(values))}-{text(max(values))})"

def bench(name, side):
    binary, test = BENCHES[name]
    listed = subprocess.run([f"{work}/{side}/{binary}", "--list", "--ignored"], capture_output=True, text=True).stdout
    full = next(l.rsplit(":", 1)[0] for l in listed.splitlines() if l.rsplit(":", 1)[0].endswith(test))
    r = subprocess.run([f"{work}/{side}/{binary}", "--exact", full, "--ignored", "--nocapture"], capture_output=True, text=True, timeout=120, env=env, cwd=f"{work}/{side}/nsh/crates/{CRATES[binary]}")
    if r.returncode:
        sys.exit(f"{side} {name}: {r.stdout[-2000:]}{r.stderr[-2000:]}")
    for line in (r.stdout + r.stderr).splitlines():
        if not re.search(r"\d ?(ns|µs|ms|s)\b", line) or line.startswith("test result"):
            continue
        found = NUMBER.findall(line)
        key = (name, NUMBER.sub(lambda m: "#" if m[2] in SCALE else m[1] if m[2] == "" and name != "gc" else "#", line.strip()))
        if key not in lines:
            lines[key] = {}
            order.append(key)
        lines[key].setdefault(side, []).append([float(v) * SCALE[u] if u in SCALE else float(v) for v, u in found if u in SCALE or name == "gc"])

def app(name, side):
    out = f"{work}/{side}/{name}"
    if not os.path.exists(f"{work}/{name}.js"):
        subprocess.run([f"{work}/stock/target/release/nsh-measure", "bundle", f"{work}/nsh/examples/{APPS[name]}", f"{work}/{name}.js"], check=True)
    made = json.loads(subprocess.check_output([f"{work}/{side}/target/release/nsh-measure", "compile", f"{work}/{name}.js", out]))
    ran = json.loads(subprocess.check_output([f"{work}/{side}/target/release/nsh-measure", "run", out, "1", "300"], timeout=60))
    apps.setdefault((name, side), []).append(made | ran)

apps = {}
for i in range(runs):
    turn = sides[i % len(sides):] + sides[:i % len(sides)]
    for name in APPS:
        if not only or name in only:
            for side in turn: app(name, side)
    for name in BENCHES:
        if not only or name in only:
            for side in turn: bench(name, side)

print(f"{runs} interleaved runs, median (lowest-highest), ms and MB")
fields = [("first", "first frame"), ("firstCpu", "CPU to first frame"), ("compile", "compile bundle"), ("p50", "scroll frame"), ("p99", "scroll p99"), ("worst", "scroll worst"), ("scrollCpu", "CPU of 300 frames"), ("private", "private MB, idle"), ("afterPrivate", "private MB, after scroll"), ("resident", "resident MB, idle"), ("peak", "peak MB"), ("stored", "stored code, bytes")]
for name in APPS:
    if (name, sides[0]) in apps:
        print(f"\n{name}")
        for key, label in fields:
            print("  " + label.ljust(26) + "".join(f"{side} {spread([r[key] for r in apps[name, side]])}".ljust(34) for side in sides).rstrip())
for name, key in order:
    print(f"\n{name}: {key}")
    for side, rows in lines[name, key].items():
        print("  " + side.ljust(8) + "  ".join(spread([r[i] for r in rows if len(r) > i]) for i in range(len(rows[0]))))
print("\nstripped size of nsh-measure, bytes")
for side in sides:
    path = f"{work}/{side}/target/release/nsh-measure"
    subprocess.run(["strip", "-o", path + ".stripped", path], check=True)
    print(f"  {side.ljust(8)}{os.path.getsize(path + '.stripped')}")
