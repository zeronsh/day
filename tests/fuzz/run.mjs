#!/usr/bin/env -S node --expose-internals --no-warnings
import { fork, spawnSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { basename, dirname, join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";
import { REFERENCES, runEngine, runModule, runNode, same, signature, unpack } from "./engines.mjs";
import { PROFILES, generate } from "./gen/index.mjs";
import { PRELUDE } from "./gen/common.mjs";
import { reduce } from "./reduce.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
const BUILD = join(HERE, "../../build");
const HELP = `usage: node --expose-internals tests/fuzz/run.mjs [options] [file.js ...]

Runs programs on day and compares the output with node; when they differ, quickjs-ng and jsc have to
back node for it to count. Without files: the corpus, then generated programs. Failures are grouped,
shrunk and written to build/fuzz/. When one of them sides with day instead, the program counts as disputed.

  -d, --day PATH       day binary, repeatable to test several builds (default build/day-release)
  -p, --profile LIST   ${Object.keys(PROFILES).join(",")} (default: all)
  -s, --seed N         first seed (default: random)
  -n, --count N        programs instead of a time limit
  -t, --time SEC       generated programs run this long (default 50)
  -j, --jobs N         worker processes (default 2)
      --timeout MS     limit per run (default 5000)
      --shrink SEC     per failure (default 15, 0 turns it off)
      --max N          distinct failures to shrink per worker (default 6)
      --corpus         only the corpus
      --no-corpus      only generated programs
      --coverage       run build/coverage/day (tools/coverage.py build) and report the code that no
                       program reached since it was built
      --stress PATH    a day that collects all the time: gets the programs the others are quick with, too slow is no failure
  -b, --base PATH      an older day: only programs that it runs otherwise than the new one count
      --references     no day: report programs where neither quickjs-ng nor jsc backs node
      --disputed       print the disputed programs
      --emit           print the program for -p and -s and exit`;

const { values: opts, positionals } = parseArgs({
  allowPositionals: true,
  options: {
    day: { type: "string", short: "d", multiple: true },
    profile: { type: "string", short: "p" },
    seed: { type: "string", short: "s" },
    count: { type: "string", short: "n" },
    time: { type: "string", short: "t", default: "50" },
    jobs: { type: "string", short: "j", default: "2" },
    timeout: { type: "string", default: "5000" },
    shrink: { type: "string", default: "15" },
    max: { type: "string", default: "6" },
    corpus: { type: "boolean" },
    "no-corpus": { type: "boolean" },
    coverage: { type: "boolean" },
    base: { type: "string", short: "b" },
    stress: { type: "string" },
    references: { type: "boolean" },
    disputed: { type: "boolean" },
    emit: { type: "boolean" },
    worker: { type: "string" },
    from: { type: "string" },
    help: { type: "boolean", short: "h" },
  },
});

const OUT = join(BUILD, "fuzz"), QUICK = 60, STRESSED = 2000;
const profiles = opts.profile?.split(",") ?? Object.keys(PROFILES);
const timeout = +opts.timeout;
const unknown = profiles.filter((p) => !PROFILES[p]);
if (opts.help || unknown.length) {
  console.error(unknown.length ? `unknown profile ${unknown}` : HELP);
  process.exit(unknown.length ? 2 : 0);
}
if (opts.emit) {
  process.stdout.write(generate(profiles[0], opts.seed ?? "0"));
  process.exit();
}

const days = (opts.day ?? [join(BUILD, opts.coverage ? "coverage/day" : "day-release")]).map((p) => ({ command: [resolve(p)] }));
const base = opts.base && { command: [resolve(opts.base)] };
if (opts.stress) days.push({ command: [resolve(opts.stress)], stress: true });
const targets = opts.references ? [REFERENCES.ng] : days;
for (const t of base ? [...targets, base] : targets) if (!existsSync(t.command[0])) {
  console.error(`missing ${t.command[0]}`);
  process.exit(2);
}

function firstDifference(a, b) {
  const x = a.split("\n"), y = b.split("\n");
  const i = x.findIndex((l, j) => l !== y[j]);
  const at = i < 0 ? x.length - 1 : i;
  return `line ${at + 1}\n      expected ${x[at]?.slice(0, 300)}\n      actual   ${y[at]?.slice(0, 300)}`;
}

function worker(index) {
  process.on("unhandledRejection", () => {});
  const tmp = join(OUT, `w${process.pid}.js`);
  const buckets = new Map();
  const stats = { runs: 0, skipped: 0, disputed: 0, split: 0, failures: 0 };
  let left = +opts.max;

  const judge = (source) => {
    const modular = source.startsWith("### ");
    const file = modular ? unpack(source, tmp.slice(0, -3)) : tmp;
    if (!modular) writeFileSync(file, source);
    const expected = modular ? runModule(file, timeout) : runNode(source, timeout / 5);
    if (expected.status === "timeout") return { skip: true };
    const started = Date.now();
    for (const target of targets) {
      if (target.stress && Date.now() - started > QUICK) break;
      const actual = runEngine(target, file, target.stress ? STRESSED : timeout, /Promise|async/.test(source));
      if (same(expected, actual)) continue;
      if (actual.status === "timeout" && target.stress) return { skip: true };
      if (opts.references && !same(expected, runEngine(REFERENCES.jsc, file, timeout))) return { expected, actual, target };
      if (opts.references) return { disputed: true, expected, actual, target };
      if (base) {
        const before = runEngine(base, file, timeout, /Promise|async/.test(source));
        return same(before, actual) ? { disputed: true, expected, actual, target } : { expected: same(before, expected) ? expected : before, actual, target };
      }
      if (actual.status === "crash") return { expected, actual, target };
      const others = Object.values(REFERENCES).map((e) => runEngine(e, file, timeout));
      if (others.some((o) => same(expected, o)) && !others.some((o) => o.out === actual.out && o.status === actual.status)) return { expected, actual, target };
      return { disputed: true, split: !others.some((o) => same(actual, o)), expected, actual, target };
    }
    return {};
  };

  const test = (name, source) => {
    stats.runs++;
    const v = judge(source);
    if (v.skip) stats.skipped++;
    if (v.disputed) stats.disputed++;
    if (v.split) stats.split++;
    if (v.disputed && (name.endsWith(".js") || opts.disputed)) process.send({ type: "disputed", name, split: v.split, diff: firstDifference(v.expected.out, v.actual.out) });
    if (!v.actual || v.disputed) return;
    stats.failures++;
    const sig = signature(v.expected, v.actual);
    const profile = name.split("-")[0];
    const key = sig === "output" ? `output ${profile}` : sig;
    buckets.set(key, (buckets.get(key) ?? 0) + 1);
    if (buckets.get(key) > (sig === "output" ? 2 : 1)) return;
    const path = join(OUT, `${basename(name, ".js")}.js`);
    writeFileSync(path, source);
    const report = { type: "failure", name, sig, path, target: relative(process.cwd(), v.target.command[0]), err: v.actual.err, diff: firstDifference(v.expected.out, v.actual.out) };
    if (+opts.shrink && left-- > 0) {
      const prologue = source.includes(PRELUDE) ? source.indexOf(PRELUDE) + PRELUDE.length : 0;
      const small = reduce(source, (s) => {
        const w = judge(s);
        return w.actual !== undefined && !w.disputed && signature(w.expected, w.actual) === sig;
      }, +opts.shrink * 1000, prologue);
      const w = judge(small);
      report.path = join(OUT, `${basename(name, ".js")}.min.js`);
      writeFileSync(report.path, small);
      report.small = small.length - prologue < 1500 ? small.slice(0, prologue).replace(PRELUDE, "") + small.slice(prologue) : undefined;
      if (w.actual) report.diff = firstDifference(w.expected.out, w.actual.out);
    }
    process.send(report);
  };

  const jobs = +opts.jobs;
  const files = positionals.length ? positionals : opts["no-corpus"] ? [] : readdirSync(join(HERE, "corpus")).filter((f) => f.endsWith(".js")).sort().map((f) => join(HERE, "corpus", f));
  for (let i = index; i < files.length && !opts.from; i += jobs) {
    const text = readFileSync(files[i], "utf8");
    test(basename(files[i]), text.includes("function P(") ? text : PRELUDE + text);
  }
  if (!positionals.length && !opts.corpus) {
    const stop = Date.now() + +opts.time * 1000, count = opts.count ? +opts.count : Infinity;
    for (let i = +(opts.from ?? index); i < count && (opts.count || Date.now() < stop); i += jobs) {
      process.send({ type: "at", index: i, stats });
      const profile = profiles[i % profiles.length], seed = +opts.seed + i;
      test(`${profile}-${seed}`, generate(profile, seed));
    }
  }
  process.send({ type: "done", stats, buckets: [...buckets] });
}

if (opts.worker) worker(+opts.worker);
else {
  mkdirSync(OUT, { recursive: true });
  const seed = opts.seed ?? String(Math.floor(Math.random() * 1e12));
  const total = {}, buckets = {};
  const started = Date.now();
  let open = 0;
  const deadline = started + +opts.time * 1000;
  const start = (index, from) => {
    open++;
    const flags = from === undefined ? [] : ["--from", String(from), "--time", String(Math.max(0, (deadline - Date.now()) / 1000))];
    const child = fork(fileURLToPath(import.meta.url), [...process.argv.slice(2), "--worker", String(index), "--seed", seed, ...flags], { execArgv: ["--expose-internals", "--no-warnings", "--stack-size=3900", "--max-old-space-size=2048"] });
    let finished = false, at = null, stats = {};
    const hung = () => child.kill("SIGKILL");
    const grace = 15000 + +opts.shrink * 1000 + +opts.timeout * days.length;
    let watch = setTimeout(hung, grace);
    const collect = (s) => {
      for (const k in s) total[k] = (total[k] ?? 0) + s[k];
    };
    child.on("message", (m) => {
      clearTimeout(watch);
      watch = setTimeout(hung, grace);
      if (m.type === "at") {
        at = m.index;
        stats = m.stats;
      } else if (m.type === "failure") {
        console.log(`FAIL ${m.name}  [${m.sig}]  ${m.target}\n  ${relative(process.cwd(), m.path)}\n    ${m.diff}`);
        if (m.err) console.log("    stderr " + m.err.trim().split("\n").slice(0, 4).join("\n           "));
        if (m.small) console.log(m.small.trimEnd().replace(/^/gm, "    | "));
      } else if (m.type === "disputed") console.log(`${m.split ? "SPLIT" : "DISPUTED"} ${m.name}\n    ${m.diff}`);
      else {
        finished = true;
        collect(m.stats);
        for (const [k, n] of m.buckets) buckets[k] = (buckets[k] ?? 0) + n;
      }
    });
    child.on("exit", (code, signal) => {
      clearTimeout(watch);
      if (!finished) {
        collect(stats);
        const where = at === null ? "" : `${profiles[at % profiles.length]}-${+seed + at}`;
        console.log(`worker ${index} lost (${signal ?? code}) at ${where}: node itself died or hung`);
        if (at === null) process.exitCode = 1;
        else start(index, at + +opts.jobs);
      }
      if (--open) return;
      if (total.failures) process.exitCode = 1;
      console.log(`${total.runs} programs in ${((Date.now() - started) / 1000).toFixed(1)}s, ${total.failures} failures, ${total.disputed} ${base ? "unlike node as before" : `disputed by the references (${total.split} with three answers)`}, ${total.skipped} skipped; seed ${seed}`);
      for (const [k, n] of Object.entries(buckets).sort((a, b) => b[1] - a[1])) console.log(`  ${n}x ${k}`);
      if (opts.coverage) spawnSync("python3", [join(HERE, "../../tools/coverage.py"), "report"], { stdio: "inherit" });
    });
  };
  for (let i = 0; i < +opts.jobs; i++) start(i);
}
