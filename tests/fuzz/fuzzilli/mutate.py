#!/usr/bin/env python3
import argparse, hashlib, json, mmap, os, random, re, select, struct, subprocess, sys, time

TOKEN = re.compile(r"""\s+|//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|`(?:\\.|[^`\\])*`|(?<=[=(,:;!&|?{}\n+ ])/(?:\\.|\[(?:\\.|[^\]\\\n])*\]|[^/\\\n\[*])(?:\\.|\[(?:\\.|[^\]\\\n])*\]|[^/\\\n\[])*/[a-z]*|[\w$#\\]+|=>|\.\.\.|\*\*=?|[<>=!]=?=?|&&=?|\|\|=?|\?\?=?|\?\.|\+\+|--|.""", re.S)
VALUES = """0 -0 1 -1 2 3 16 255 256 65535 65536 2147483647 -2147483648 4294967295 4294967296 9007199254740991 1e308 5e-324 NaN Infinity 0.5 0n 1n -1n (2n**64n) (2n**4096n)
null undefined true false "" "a" "\\u0100" "\\ud800" "length" "constructor" "__proto__" [] [,] [1,,3] [1.5] {} (()=>{}) (class{}) /a/g Symbol.iterator Symbol.species Symbol.toPrimitive
new\\ Map new\\ Set new\\ Proxy({},{}) new\\ Uint8Array(8) new\\ Float64Array(4) new\\ Date(0) new\\ ArrayBuffer(8,{maxByteLength:64}) "x".repeat(40000) "\u0100y".repeat(9000) (3n**9000n) (-7n**30000n) Array(100).fill(7) arguments this new.target""".replace("\\ ", "\0").split()
VALUES = [v.replace("\0", " ") for v in VALUES]
STATEMENTS = ["gc();", "gc(false);", "return;", "break;", "continue;", "debugger;", "yield;", "await 0;", "throw 1;", "eval('1');", "delete this.x;", "arguments.length=0;", "[].length=5;",
    "Array.prototype[1]=1;", "Object.prototype.z=1;", "Object.freeze(this);", "for(;;)break;", "try{}finally{}", "var x;", "let x;", "Array.prototype[Symbol.iterator]=function*(){yield 1};",
    "Object.defineProperty(Object.prototype,'0',{get(){gc();return 1},set(v){},configurable:true});"]
PATTERN_PARTS = ["(?=", "(?!", "(?<=", "(?<!", "(?:", "(?<a>", "(", ")", "|", "*", "+?", "{2,3}", "{0}", "{1,}", "\\1", "\\k<a>", "[^a-z]", "[", "]", ".", "^", "$", "\\b", "\\p{L}", "\\u{1f600}", "(?i:", "(?-i:", "\\w", "\\S", "\\cA", "\\0", "[a&&b]", "[\\q{ab|c}]"]

def tokens(text):
    return TOKEN.findall(text)

def group(rng, parts):
    openers = [i for i, t in enumerate(parts) if t in ("(", "[", "{")]
    if not openers:
        return None
    start = rng.choice(openers)
    depth = 0
    for i in range(start, len(parts)):
        depth += parts[i] in ("(", "[", "{")
        depth -= parts[i] in (")", "]", "}")
        if depth == 0:
            return start, i + 1
    return None

def inside(rng, token):
    body = token[1:]
    at = rng.randrange(len(body) + 1)
    pick = rng.random()
    if token[0] == "/" and pick < 0.6:
        insert = rng.choice(PATTERN_PARTS)
    elif pick < 0.8:
        insert = chr(rng.choice([rng.randrange(32, 127), rng.randrange(256), rng.randrange(0x10000), 0x1F600]))
    else:
        cut = rng.randrange(1, 5)
        return token[0] + body[:at] + body[at + cut:]
    return token[0] + body[:at] + insert + body[at:]

def mutate(rng, text, other):
    parts = tokens(text)
    donor = tokens(other)
    for _ in range(rng.choice((1, 1, 2, 3, 5, 9))):
        if not parts:
            parts = list(donor)
        if not parts:
            return ""
        at = rng.randrange(len(parts))
        kind = rng.randrange(13)
        if kind == 0:
            del parts[at:at + rng.choice((1, 1, 2, 4, 12))]
        elif kind == 1:
            end = at + rng.choice((1, 2, 5, 20))
            parts[at:at] = parts[at:end]
        elif kind == 2:
            to = rng.randrange(len(parts))
            parts[at], parts[to] = parts[to], parts[at]
        elif kind == 3 and donor:
            parts[at] = rng.choice(donor)
        elif kind == 4 and donor:
            a, b = group(rng, parts), group(rng, donor)
            if a and b:
                parts[a[0]:a[1]] = donor[b[0]:b[1]]
        elif kind == 5 and donor:
            start = rng.randrange(len(donor))
            parts[at:at] = donor[start:start + rng.choice((2, 6, 20, 60))]
        elif kind in (6, 7):
            words = [i for i, t in enumerate(parts) if t[0].isdigit() or t[0] in "\"'"] or [at]
            parts[rng.choice(words)] = rng.choice(VALUES)
        elif kind == 8:
            names = [i for i, t in enumerate(parts) if t[0].isalpha()]
            if names:
                parts[rng.choice(names)] = parts[rng.choice(names)] if rng.random() < 0.7 else rng.choice(VALUES)
        elif kind == 9:
            ends = [i for i, t in enumerate(parts) if t in (";", "{", "}")] or [at]
            parts.insert(rng.choice(ends) + 1, " " + rng.choice(STATEMENTS))
        elif kind in (10, 11):
            texts = [i for i, t in enumerate(parts) if len(t) > 1 and t[0] in "/\"'`" and t[:2] not in ("//", "/*")]
            if texts:
                i = rng.choice(texts)
                parts[i] = inside(rng, parts[i])
        elif kind == 12:
            found = group(rng, parts)
            if found:
                parts[found[0]:found[1]] = rng.choice((["(", *parts[found[0]:found[1]], ")"], ["[", *parts[found[0]:found[1]], "]"], ["(...", *parts[found[0]:found[1]], ")"]))
    return "".join(parts)

class Engine:
    def __init__(self, command, timeout):
        self.command, self.timeout, self.child = command, timeout, None
        self.name = f"/dayfuzz{os.getpid()}"
        with open("/dev/shm" + self.name, "wb") as file:
            file.truncate(0x200000)
        fd = os.open("/dev/shm" + self.name, os.O_RDWR)
        self.shared = mmap.mmap(fd, 0x200000)
        self.script, self.out = os.memfd_create("script"), os.memfd_create("out")
        os.ftruncate(self.script, 16 << 20)
        self.errors = open(f"/tmp/dayfuzz{os.getpid()}.err", "w+b")

    def start(self):
        control_in, self.write = os.pipe()
        self.read, control_out = os.pipe()
        for source, target in ((control_in, 100), (control_out, 101), (self.script, 102), (self.out, 103)):
            os.dup2(source, target)
            os.set_inheritable(target, True)
        self.child = subprocess.Popen([*self.command, "--reprl"], pass_fds=(100, 101, 102, 103), env={**os.environ, "SHM_ID": self.name}, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=self.errors)
        for fd in (control_in, control_out, 100, 101, 102, 103):
            os.close(fd)
        if os.read(self.read, 4) != b"HELO":
            sys.exit("the engine did not start")
        os.write(self.write, b"HELO")
        self.bytes = struct.unpack("<I", self.shared[:4])[0] // 8 + 1
        self.runs = 0

    def stop(self):
        self.child.kill()
        self.child.wait()
        os.close(self.read)
        os.close(self.write)
        self.child = None

    def run(self, text):
        if self.child and self.runs > 20000:
            self.stop()
        if not self.child:
            self.start()
        self.runs += 1
        data = text.encode("utf8", "surrogatepass")
        self.shared[4:4 + self.bytes] = bytes(self.bytes)
        self.errors.seek(0)
        self.errors.truncate()
        os.ftruncate(self.out, 0)
        os.pwrite(self.script, data, 0)
        os.lseek(self.script, 0, 0)
        os.write(self.write, b"exec" + struct.pack("<Q", len(data)))
        if not select.select([self.read], [], [], self.timeout)[0]:
            self.stop()
            return "timeout", 0
        status = os.read(self.read, 4)
        if len(status) == 4:
            return "ok" if status == b"\0\0\0\0" else "threw", int.from_bytes(self.shared[4:4 + self.bytes], "little")
        number = -self.child.wait()
        self.stop()
        return f"signal{number}", 0

def body(text):
    prefix = '"use module";\n' if re.search(r"^flags: .*\bmodule\b", text, re.M) else ""
    return prefix + re.sub(r"/\*---.*?---\*/", "", re.sub(r"^//.*\n", "", text, flags=re.M), flags=re.S).strip()

def work(index, args, files, until):
    rng = random.Random(args.seed * 1000 + index)
    engine = Engine([args.engine, *args.option], args.timeout / 1000)
    seen, corpus, clean, counts = 0, [], [], {}
    shared_dir = os.path.join(args.out, "corpus")
    imported = set()
    runs = 0
    templates = args.template
    starts = tuple(t.split("SEED")[0] for t in templates)
    said = started = time.time()

    def attempt(text, keep):
        nonlocal seen, runs
        runs += 1
        outcome, edges = engine.run(text)
        counts[outcome] = counts.get(outcome, 0) + 1
        if outcome.startswith("signal"):
            digest = hashlib.sha1(text.encode("utf8", "surrogatepass")).hexdigest()[:12]
            engine.errors.seek(0)
            why = engine.errors.read()[:4000]
            with open(os.path.join(args.out, "crashes", f"{outcome}-{digest}.js"), "wb") as file:
                file.write(text.encode("utf8", "surrogatepass"))
            with open(os.path.join(args.out, "crashes", f"{outcome}-{digest}.txt"), "wb") as file:
                file.write(why)
            return
        if outcome == "timeout" and counts[outcome] <= 40:
            with open(os.path.join(args.out, "timeouts", f"{index}-{counts[outcome]}.js"), "wb") as file:
                file.write(text.encode("utf8", "surrogatepass"))
        if edges & ~seen:
            seen |= edges
            if starts and text.startswith(starts):
                return
            corpus.append(text)
            if outcome == "ok":
                clean.append(text)
            if keep:
                digest = hashlib.sha1(text.encode("utf8", "surrogatepass")).hexdigest()[:16]
                imported.add(digest)
                with open(os.path.join(shared_dir, digest), "wb") as file:
                    file.write(text.encode("utf8", "surrogatepass"))

    def report():
        print(f"[{index}] {time.time() - started:.0f}s runs {runs} edges {bin(seen).count('1')} corpus {len(corpus)} {counts}", flush=True)

    def sync():
        fresh = [name for name in os.listdir(shared_dir) if name not in imported]
        rng.shuffle(fresh)
        for name in fresh[:200]:
            imported.add(name)
            with open(os.path.join(shared_dir, name), "rb") as file:
                attempt(file.read().decode("utf8", "surrogatepass"), False)

    for name in files[index::args.jobs]:
        if time.time() > until:
            break
        with open(name, encoding="utf8", errors="replace") as file:
            text = body(file.read())
        if len(text) < args.longest:
            attempt(text, True)
    report()
    synced = 0
    while time.time() < until:
        if time.time() - synced > 60:
            sync()
            synced = time.time()
        if time.time() - said > args.report:
            report()
            said = time.time()
        if templates and (not corpus or rng.random() < args.share):
            template = rng.choice(templates)
            for _ in range(8):
                attempt(template.replace("SEED", str(rng.getrandbits(31))), False)
            continue
        if rng.random() < 0.06:
            parts = [rng.choice(corpus) for _ in range(12)]
            scripts = [mutate(rng, t, parts[0]) if rng.random() < 0.7 else t[:rng.randrange(len(t) + 1)] if rng.random() < 0.5 else t for t in parts]
            calls = ("(0,eval)(s)", "eval(s)", "Function(s)()", "Function('a','b',s)", "Function('return '+s)()", "new Function(s)")
            attempt("for(const s of " + json.dumps(scripts) + "){try{" + rng.choice(calls) + "}catch{}}", False)
            continue
        pool = clean if clean and rng.random() < 0.85 else corpus
        text = rng.choice(pool[-400:]) if rng.random() < 0.3 else rng.choice(pool)
        for _ in range(8):
            attempt(mutate(rng, text, rng.choice(corpus)), True)
    report()
    if engine.child:
        engine.stop()
    os.unlink("/dev/shm" + engine.name)

def main():
    parser = argparse.ArgumentParser(description="Coverage-guided token mutation over a corpus of scripts, through the driver's REPRL protocol")
    parser.add_argument("engine")
    parser.add_argument("corpus", nargs="*")
    parser.add_argument("--out", required=True)
    parser.add_argument("--jobs", type=int, default=os.cpu_count())
    parser.add_argument("--seconds", type=int, default=60)
    parser.add_argument("--timeout", type=int, default=400, help="milliseconds per script")
    parser.add_argument("--longest", type=int, default=8000, help="longest seed script, in characters")
    parser.add_argument("--template", action="append", default=[], help="a program in which SEED is replaced by a random number")
    parser.add_argument("--share", type=float, default=0.3, help="part of the runs that use the template")
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--report", type=int, default=30)
    parser.add_argument("--option", action="append", default=[], help="passed on to the engine")
    args = parser.parse_args()
    for name in ("corpus", "crashes", "timeouts"):
        os.makedirs(os.path.join(args.out, name), exist_ok=True)
    files = []
    for root in args.corpus:
        files += [root] if os.path.isfile(root) else [os.path.join(d, f) for d, _, names in os.walk(root) for f in names if f.endswith((".js", ".mjs")) and "_FIXTURE" not in f] or [os.path.join(root, f) for f in os.listdir(root)]
    files.sort(key=lambda f: hashlib.sha1(f.encode()).digest())
    until = time.time() + args.seconds
    children = []
    for index in range(args.jobs):
        pid = os.fork()
        if pid == 0:
            work(index, args, files, until)
            os._exit(0)
        children.append(pid)
    failed = [pid for pid in children if os.waitpid(pid, 0)[1] != 0]
    sys.exit(1 if failed else 0)

main()
