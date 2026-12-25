#!/usr/bin/env python3
import base64, io, json, os, re, shlex, shutil, subprocess, sys, tarfile

TARGETS = {
    "ubuntu-xeon": ("x86_64-linux", "x86_64-linux-gnu.2.17"),
    "m1-laptop": ("aarch64-macos", "aarch64-macos.11.0"),
}
USAGE = """usage: remote-bench.py ubuntu-xeon|m1-laptop [--ref OLD_REF] [--suites] [bench options]

Run from a Day worktree. Compiles the working tree for that machine here, sends only the compiled
engine and bench/, runs bench/run.mjs there under a machine-wide lock, prints its output.
--suites runs bench/suites.mjs instead: the V8, Octane and Are We Fast Yet suites.
--ref OLD_REF also builds that git ref and runs --compare OLD NEW.
Needs zig, tools/setup-cross.sh installs it.
Benchmarks only: do not use these machines for anything else."""

if len(sys.argv) < 2 or sys.argv[1] not in TARGETS:
    sys.exit(USAGE)
device, args = sys.argv[1], sys.argv[2:]
target, compiler = TARGETS[device]
ref = None
if "--ref" in args:
    at = args.index("--ref")
    ref = args[at + 1]
    del args[at:at + 2]

script_name = "bench/run.mjs"
if "--suites" in args:
    args.remove("--suites")
    script_name = "bench/suites.mjs"

root = subprocess.check_output(["git", "rev-parse", "--show-toplevel"], text=True).strip()
out = os.path.join(root, "build", "remote", device)
os.makedirs(out, exist_ok=True)
marker = os.path.join(root, "build", "remote", "name")
if not os.path.exists(marker):
    with open(marker, "w") as f:
        f.write(re.sub(r"[^A-Za-z0-9_-]", "-", os.path.basename(root)) + "-" + os.urandom(4).hex())
with open(marker) as f:
    name = f.read()


def build(tree, label):
    path = os.path.join(out, label + ".d")
    shutil.rmtree(path, ignore_errors=True)
    script = os.path.join(tree, "engine/objects.sh")
    with open(script) as text:
        kind = "day" if " day|lib" in text.read() else "release"
    subprocess.run(["sh", script, kind, target, path], env={**os.environ, "CC": "zig cc -target " + compiler}, check=True)
    return path


def remote(command, timeout=120):
    r = subprocess.run(["zeron", "tool", "call", "run_command", "--stdin"], text=True, capture_output=True,
                       input=json.dumps({"device": device, "command": command, "timeout_secs": timeout}))
    try:
        reply = json.loads(r.stdout)
        return reply["exitCode"], reply["output"], reply["timedOut"]
    except (ValueError, KeyError):
        sys.exit("remote call failed: " + (r.stdout + r.stderr)[:2000])


builds = [("day-new", build(root, "day-new"))]
if ref:
    old = os.path.join(out, "old-tree")
    subprocess.run(["git", "-C", root, "worktree", "add", "-q", "--detach", old, ref], check=True)
    try:
        builds.append(("day-old", build(old, "day-old")))
    finally:
        subprocess.run(["git", "-C", root, "worktree", "remove", "--force", old], check=True)

blob = io.BytesIO()
with tarfile.open(fileobj=blob, mode="w:xz") as tar:
    tar.add(os.path.join(root, "bench"), "bench")
    tar.add(os.path.join(root, "tools/no-unwind.ld"), "tools/no-unwind.ld")
    for label, path in builds:
        tar.add(path, os.path.basename(path))
data = base64.b64encode(blob.getvalue()).decode()

where = f"$HOME/.cache/day-bench/run/{name}"
code, text, _ = remote(f'mkdir -p "{where}" && : > "{where}/in.b64"')
if code:
    sys.exit(text)
for i in range(0, len(data), 90000):
    code, text, _ = remote(f'printf %s {data[i:i + 90000]} >> "{where}/in.b64"')
    if code:
        sys.exit(text)

steps = [f'cd "{where}"', f'[ "$(wc -c < in.b64)" -eq {len(data)} ]', "rm -rf bench tools day-new.d day-old.d", "base64 -d < in.b64 | tar -xJf -", "rm in.b64"]
if target.endswith("linux"):
    flags = "-pie -Wl,--as-needed -lm -ldl -lpthread -Wl,-z,now -Wl,-z,relro -Wl,-z,pack-relative-relocs -Wl,-T,tools/no-unwind.ld -Wl,--no-eh-frame-hdr"
else:
    flags = "-Wl,-dead_strip"
steps += [f"cc {label}.d/day.o {label}.d/main.o {label}.d/older.o -o {label} {flags}" for label, _ in builds]
which = ["--compare", "day-old", "day-new"] if ref else ["--day", "day-new"]
run = " ".join(shlex.quote(a) for a in ["node", script_name, *which, *args])
lock = """perl -MFcntl=:flock -e 'open F,">>","$ENV{HOME}/.cache/day-bench/lock"; flock F,LOCK_EX; exit(system(@ARGV)>>8)'"""
steps.append(f'DAY_ENGINES="$HOME/.cache/day-bench/engines" {lock} {run}')
code, text, late = remote(" && ".join(steps) + " 2>&1", 590)
print(text)
if late:
    print("timed out")
sys.exit(code or late)
