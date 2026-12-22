#!/usr/bin/env python3
import collections, concurrent.futures, os, re, subprocess, sys

FRAMES = 5
NOISE = re.compile(r"^(raise|abort|__GI|__pthread|__asan|__sanitizer|__interceptor|runtime::|main::|__libc|_start|__restore|asan_|___|\?\?)")

def stack(engine, options, path, limit):
    command = [engine, *options, path]
    asan = "asan" in engine
    if not asan:
        command = ["gdb", "-batch", "-nx", "-ex", "set debuginfod enabled off", "-ex", "handle SIGPROF nostop noprint", "-ex", "run", "-ex", "bt 24", "--args", *command]
    try:
        done = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=limit)
    except subprocess.TimeoutExpired:
        return "timeout", ""
    text = done.stdout.decode("utf8", "replace")
    if asan and done.returncode in (0, 1):
        return "no crash", text
    if not asan and "received signal" not in text:
        return "no crash", text
    reason = ""
    for pattern in (r"heap check: [^\n]*", r"runtime assertion[^\n]*", r"ERROR: AddressSanitizer: (?:SEGV|[\w-]+)", r"Index [^\n]*out of range[^\n]*", r"[^\n]*(?:panic|out of memory)[^\n]*", r"signal SIG\w+"):
        found = re.search(pattern, text)
        if found:
            reason = re.sub(r"0x[0-9a-f]+|\d{3,}", "N", found.group(0))[:120]
            break
    names = [m.group(1) for m in re.finditer(r"^\s*#\d+\s+(?:0x[0-9a-f]+ in )?(.*?)(?: \(| /|$)", text, re.M)]
    names = [re.sub(r"\[[\w.]+\]::", "", n) for n in names if not NOISE.match(n)]
    return reason + " | " + " < ".join(names[:FRAMES]), text

def main():
    if len(sys.argv) < 3:
        sys.exit("usage: triage.py ENGINE [--option...] FILE-OR-DIRECTORY...")
    engine = sys.argv[1]
    options = [a for a in sys.argv[2:] if a.startswith("--")]
    files = []
    for name in sys.argv[2:]:
        if name.startswith("--"):
            continue
        files += [os.path.join(name, f) for f in sorted(os.listdir(name)) if f.endswith(".js")] if os.path.isdir(name) else [name]
    groups = collections.defaultdict(list)
    with concurrent.futures.ThreadPoolExecutor(os.cpu_count() // 2 or 1) as pool:
        for path, (key, _) in zip(files, pool.map(lambda f: stack(engine, options, f, 30), files)):
            groups[key].append(path)
    for key, paths in sorted(groups.items(), key=lambda g: -len(g[1])):
        paths.sort(key=os.path.getsize)
        print(f"{len(paths):4}  {key}\n      {paths[0]} ({os.path.getsize(paths[0])} bytes)")

main()
