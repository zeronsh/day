import json, os, statistics, subprocess, sys

out, runs = sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else 5
engines = [e for e in ("day", "layer", "quickjs-ng", "quickjs-fork") if os.path.exists(os.path.join(out, e))]
told = "day, told"
frames = {"tree": 3000, "list": 300, "rebuild": 1500, "calls": 800, "images": 200}
only = sys.argv[3].split(",") if len(sys.argv) > 3 else list(frames)
app = os.path.join(os.path.dirname(os.path.abspath(__file__)), "app.js")
results = {}

def run(engine, scene, split):
    text = subprocess.run([os.path.join(out, engine.split(",")[0]), app, scene, str(frames[scene]), str(int(split)), str(int(engine == told))], capture_output=True, text=True, timeout=60)
    if text.returncode:
        sys.exit(f"{engine} {scene}: {text.stderr or text.returncode}")
    results.setdefault((scene, engine, split), []).append(json.loads(text.stdout))

def shown(scene):
    return engines + [told] if scene == "images" else engines

for i in range(runs):
    for scene in only:
        for split in (False, True):
            for engine in shown(scene)[i % len(engines):] + shown(scene)[: i % len(engines)]:
                run(engine, scene, split)

def middle(scene, engine, key, split=False):
    return statistics.median(r[key] for r in results[scene, engine, split])

def spread(scene, engine, key):
    values = [r[key] for r in results[scene, engine, False]]
    return f"{statistics.median(values):.3f} ({min(values):.3f}-{max(values):.3f})"

def table(title, head, rows):
    rows = [head] + rows
    widths = [max(len(str(r[i])) for r in rows) for i in range(len(head))]
    print(f"\n{title}")
    for r in rows:
        print("  ".join(str(c).ljust(w) for c, w in zip(r, widths)).rstrip())

print(f"{runs} interleaved runs, medians (fastest-slowest run)")
table("time per frame, ms", ["scene", "engine", "median", "p99", "worst", "in engine", "in host"], [
    [s, e, spread(s, e, "p50"), spread(s, e, "p99"), spread(s, e, "worst"), f'{middle(s, e, "engine", True):.3f}', f'{middle(s, e, "host", True):.3f}']
    for s in only for e in shown(s)])
table("collections and frame budgets, per run", ["scene", "engine", "frames", "with GC", "GC ms total", "longest ms", "over 8.3", "over 8.3 by GC", "over 16.7"], [
    [s, e, frames[s]] + [f"{middle(s, e, k):g}" for k in ("gcFrames", "gcTotal", "gcWorst", "over8", "gcOver8", "over16")]
    for s in only for e in shown(s)])
table("memory, MB resident", ["scene", "engine", "start ms", "peak", "after last frame", "after a collection"], [
    [s, e] + [f"{middle(s, e, k):g}" for k in ("ready", "peak", "running", "settled")]
    for s in only for e in shown(s)])
table("host objects kept after their last use", ["scene", "engine", "nodes in use", "most nodes", "most image MB", "wait ms median", "p99", "longest", "frames median", "longest"], [
    [s, e] + [f"{middle(s, e, k):g}" for k in ("nodesSettled", "nodesPeak", "imagesPeak", "delay50", "delay99", "delayMax", "delayFrames50", "delayFramesMax")]
    for s in only if s in ("rebuild", "images") for e in shown(s)])
