#!/usr/bin/env node
import { spawn, spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, readdirSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { availableParallelism, homedir } from "node:os";
import { dirname, join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";
import { known } from "./known.mjs";
import { SUITES } from "./suites.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, "../..");
const CACHE = process.env.DAY_ENGINES ?? join(homedir(), ".cache/day-engines");
const NG = join(CACHE, "quickjs-ng/build/qjs");
const TIMEOUT_SIGNAL = 14;

const HELP = `usage: node tests/suites/run.mjs [options] [suite...]

Fetches public test suites at pinned commits into ${join(CACHE, "suites")} and runs them with day.
Suites: ${Object.keys(SUITES).join(" ")}

  -d, --day BINARY    binary to test (build/day-release)
  -f, --filter TEXT   only tests whose path contains TEXT
  -j, --jobs N        parallel workers (all cores)
  -t, --timeout SEC   seconds per test (10)
  -s, --shard I/N     only the Ith of N parts
  -r, --retry         only the tests that failed in earlier runs
  -v, --verbose       list skipped and disputed tests too
      --no-witness    do not run failures with node and quickjs-ng
      --fetch         fetch and prepare only`;

const { values: opts, positionals } = parseArgs({
  allowPositionals: true,
  options: {
    day: { type: "string", short: "d", default: join(ROOT, "build/day-release") },
    filter: { type: "string", short: "f", default: "" },
    jobs: { type: "string", short: "j", default: String(availableParallelism()) },
    timeout: { type: "string", short: "t", default: "10" },
    shard: { type: "string", short: "s", default: "1/1" },
    retry: { type: "boolean", short: "r", default: false },
    verbose: { type: "boolean", short: "v", default: false },
    "no-witness": { type: "boolean", default: false },
    fetch: { type: "boolean", default: false },
    help: { type: "boolean", short: "h", default: false },
  },
});
if (opts.help) { console.log(HELP); process.exit(0); }

function git(dir, ...args) {
  const r = spawnSync("git", ["-C", dir, ...args], { encoding: "utf8" });
  if (r.status !== 0) throw new Error(`git ${args.join(" ")}: ${r.stderr}`);
  return r.stdout.trim();
}

function fetchSuite(name, suite) {
  const dir = join(CACHE, "suites", name);
  if (existsSync(join(dir, ".git")) && spawnSync("git", ["-C", dir, "rev-parse", "HEAD"], { encoding: "utf8" }).stdout.trim() === suite.commit) {
    if (git(dir, "sparse-checkout", "list").split("\n").sort().join() !== suite.paths.toSorted().join()) git(dir, "sparse-checkout", "set", "--no-cone", ...suite.paths);
    return dir;
  }
  mkdirSync(dir, { recursive: true });
  git(dir, "init", "-q");
  git(dir, "sparse-checkout", "set", "--no-cone", ...suite.paths);
  git(dir, "fetch", "-q", "--depth", "1", "--filter=blob:none", suite.url, suite.commit);
  git(dir, "remote", "add", "origin", suite.url);
  git(dir, "config", "remote.origin.promisor", "true");
  git(dir, "config", "remote.origin.partialclonefilter", "blob:none");
  git(dir, "checkout", "-q", suite.commit);
  return dir;
}

function prepare(name, suite) {
  const source = fetchSuite(name, suite);
  const target = join(CACHE, "suites", ".run", name);
  const hash = createHash("sha256").update(suite.commit);
  for (const f of readdirSync(HERE).sort()) hash.update(readFileSync(join(HERE, f)));
  const stamp = hash.digest("hex"), index = join(target, "index.json");
  if (existsSync(index)) {
    const cached = JSON.parse(readFileSync(index, "utf8"));
    if (cached.stamp === stamp) return cached;
  }
  const building = `${target}.${process.pid}`;
  const write = (path, text) => {
    const file = join(building, path);
    mkdirSync(dirname(file), { recursive: true });
    writeFileSync(file, text);
    return join(target, path);
  };
  const { tests, preload } = suite.prepare(source, write, HERE);
  const result = { stamp, target, tests, preload };
  writeFileSync(join(building, "index.json"), JSON.stringify(result));
  const old = `${building}.old`;
  try {
    if (existsSync(target)) renameSync(target, old);
    renameSync(building, target);
  } catch (error) {
    rmSync(building, { recursive: true, force: true });
    if (!existsSync(index) || JSON.parse(readFileSync(index, "utf8")).stamp !== stamp) throw error;
  }
  rmSync(old, { recursive: true, force: true });
  return result;
}

class Worker {
  constructor(preload) { this.preload = preload; }
  start() {
    this.output = "";
    const child = this.child = spawn("sh", ["-c", `ulimit -v 6000000; exec "$0" "$@"`, resolve(opts.day), "--test262", ...this.preload], { stdio: ["pipe", "pipe", "pipe"] });
    child.stdout.setEncoding("latin1");
    child.stdout.on("data", (d) => this.receive(d));
    child.stderr.on("data", (d) => (this.output += d));
    child.stdin.on("error", () => {});
    child.on("close", (code, signal) => {
      if (this.child !== child) return;
      this.child = null;
      this.finish({ exit: code, signal: this.expired ? TIMEOUT_SIGNAL : signal, output: this.output });
    });
  }
  receive(data) {
    this.output = (this.output + data).slice(-20000);
    const mark = this.output.lastIndexOf("\x1e");
    if (mark < 0 || !this.output.endsWith("\n")) return;
    const [kind, number] = this.output.slice(mark + 1).trim().split(" ");
    const output = this.output.slice(0, mark);
    this.output = "";
    const run = { output, [kind]: Number(number) };
    const at = output.lastIndexOf("\x1f");
    if (at >= 0) {
      const [phase, name, message] = output.slice(at + 1).trimEnd().split("\t");
      run.failure = { phase, name, message };
    }
    this.finish(run);
  }
  finish(run) {
    clearTimeout(this.timer);
    const done = this.done;
    this.done = null;
    done?.(run);
  }
  run(test) {
    if (!this.child) this.start();
    this.expired = false;
    return new Promise((done) => {
      this.done = done;
      const seconds = test.seconds ?? Number(opts.timeout);
      this.child.stdin.write([seconds, test.mode, test.file, ...(test.includes ?? [])].join("\t") + "\n");
      const child = this.child;
      this.timer = setTimeout(() => { this.expired = true; child.kill("SIGKILL"); }, seconds * 1000 + 5000);
    });
  }
  stop() { this.child?.stdin.end(); }
}

function launch(command, args) {
  return new Promise((done) => {
    const child = spawn("sh", ["-c", `ulimit -t ${4 * Number(opts.timeout)}; exec "$0" "$@"`, command, ...args], { stdio: ["ignore", "pipe", "pipe"] });
    let output = "";
    child.stdout.on("data", (d) => (output = (output + d).slice(-20000)));
    child.stderr.on("data", (d) => (output = (output + d).slice(-20000)));
    const timer = setTimeout(() => child.kill("SIGKILL"), 2000 * Number(opts.timeout));
    child.on("close", (code, signal) => { clearTimeout(timer); done({ code, signal, output }); });
  });
}

async function witness(kind, test, preload) {
  const files = [...preload, ...(test.includes ?? []), test.file];
  if (kind === "node") {
    const r = await launch(process.execPath, ["--expose-gc", "--allow-natives-syntax", "--stack-size=900", join(HERE, "node-host.mjs"), test.mode, ...files]);
    const at = r.output.lastIndexOf("\x1f");
    if (at < 0) return r.code === 0 ? {} : { signal: r.signal ?? r.code, output: r.output };
    const [phase, name, message] = r.output.slice(at + 1).trimEnd().split("\t");
    return { failure: { phase, name, message } };
  }
  const r = await launch(NG, ["--std", test.mode === "module" ? "-m" : "-C", ...[join(HERE, "ng-host.js"), ...files.slice(0, -1)].flatMap((f) => ["-I", f]), test.file]);
  if (r.code === 0) return {};
  const line = r.output.split("\n").find((l) => /^\w*(Error|Exception|Test262Error)\b|\$quit|\$skip/.test(l)) ?? r.output.trim().split("\n")[0];
  const [, name, message] = /^(\w+)(?:: (.*))?/.exec(line) ?? [, "", line];
  return { failure: { phase: "runtime", name, message: line.includes("$quit") || line.includes("$skip") ? line : `${name}: ${message ?? ""}` } };
}

function verdict(test, run) {
  const { failure } = run;
  const message = failure?.message ?? "";
  const quit = /\$quit (-?\d+)/.exec(message);
  if (/\$skip/.test(message)) return { skip: message.replace(/.*\$skip ?/, "") || "skip-if" };
  if (run.signal === TIMEOUT_SIGNAL) return test.expect === "parse" ? {} : { why: "timeout" };
  if (run.signal) return { why: `signal ${run.signal}` };
  if (test.expect === "syntax-error") return failure?.phase === "parse" ? {} : { why: "no SyntaxError" };
  if (test.expect === "parse") return failure?.phase === "parse" ? { why: message } : {};
  if (test.throws) {
    if (!failure) return { why: `expected ${test.throws}` };
    const wanted = test.throws.split(":")[0].trim();
    return failure.name === wanted || message.includes(wanted) ? {} : { why: `expected ${test.throws}, got ${message}` };
  }
  if (quit) return quit[1] === "0" ? {} : { why: `quit ${quit[1]}` };
  if (failure) return { why: message || failure.name };
  if (run.exit) return { why: `exit ${run.exit}` };
  return {};
}

async function pool(items, jobs, make) {
  let next = 0;
  await Promise.all(Array.from({ length: jobs }, async () => {
    const worker = make();
    while (next < items.length) await worker.each(items[next++]);
    worker.stop?.();
  }));
}

async function runSuite(name, suite) {
  const started = Date.now();
  const { tests, preload } = prepare(name, suite);
  if (opts.fetch) return 0;
  const [part, parts] = opts.shard.split("/").map(Number);
  const excused = known(name);
  const results = join(ROOT, "build/suites");
  mkdirSync(results, { recursive: true });
  const earlier = opts.retry && new Set(readdirSync(results).filter((f) => f.startsWith(`${name}.`)).flatMap((f) => JSON.parse(readFileSync(join(results, f), "utf8")).only.map((x) => x.test.path)));
  const chosen = tests.filter((t) => t.path.includes(opts.filter) && (!earlier || earlier.has(t.path))).filter((_, i) => i % parts === part - 1);
  const skipped = new Map(), failures = [];
  const skip = (t, why) => { if (!skipped.has(why)) skipped.set(why, []); skipped.get(why).push(t.path); };
  const runnable = [];
  for (const t of chosen) {
    if (t.skip) skip(t, t.skip);
    else if (excused[t.path]) skip(t, excused[t.path]);
    else runnable.push(t);
  }
  let passed = 0;
  await pool(runnable, Number(opts.jobs), () => {
    const worker = new Worker(preload);
    return {
      stop: () => worker.stop(),
      async each(test) {
        const run = await worker.run(test);
        const v = verdict(test, run);
        if (v.skip) skip(test, v.skip);
        else if (v.why) failures.push({ test, why: v.why, run });
        else passed++;
      },
    };
  });
  if (!opts["no-witness"]) await pool(failures, Number(opts.jobs), () => ({
    async each(f) {
      f.node = verdict(f.test, await witness("node", f.test, preload));
      if (existsSync(NG)) f.ng = verdict(f.test, await witness("ng", f.test, preload));
    },
  }));
  const state = (v) => (v === undefined ? "-" : v.why ? "fails" : v.skip ? "skips" : "passes");
  failures.sort((a, b) => (a.test.path < b.test.path ? -1 : 1));
  const missing = (f) => /^ReferenceError: (\$n\.|\$vm\.|d8\.)?\S+ is not defined/.test(f.why) && f.node?.why === f.why;
  const real = [];
  for (const f of failures) {
    if (missing(f)) skip(f.test, `needs ${f.why.split(" ")[1]}, missing in node too`);
    else real.push(f);
  }
  const disputed = real.filter((f) => f.node?.why && f.ng?.why), only = real.filter((f) => !disputed.includes(f));
  const line = (f) => `  ${f.test.path}\n      ${f.why.slice(0, 220)}\n      node ${state(f.node)}${f.node?.why ? `: ${f.node.why.slice(0, 120)}` : ""}; ng ${state(f.ng)}${f.ng?.why ? `: ${f.ng.why.slice(0, 120)}` : ""}`;
  for (const f of only) console.log(line(f));
  if (opts.verbose && disputed.length) console.log(`${name}: node and quickjs-ng fail these too:\n${disputed.map(line).join("\n")}`);
  const reasons = [...skipped].sort((a, b) => b[1].length - a[1].length);
  const count = reasons.reduce((n, [, l]) => n + l.length, 0);
  if (!opts.filter && !opts.retry) writeFileSync(join(results, `${name}.${part}-${parts}.json`), JSON.stringify({ passed, only, disputed, skipped: Object.fromEntries(reasons) }, null, 1));
  if (opts.verbose) for (const [why, list] of reasons) console.log(`  skipped ${String(list.length).padStart(5)}  ${why}`);
  console.log(`${name}: ${passed} passed, ${only.length} failed, ${disputed.length} fail in node and quickjs-ng too, ${count} skipped, ${((Date.now() - started) / 1000).toFixed(0)}s`);
  return only.length;
}

let failed = 0;
for (const name of positionals.length ? positionals : Object.keys(SUITES)) {
  if (!SUITES[name]) { console.error(`unknown suite ${name}`); process.exit(2); }
  failed += await runSuite(name, SUITES[name]);
}
process.exit(failed ? 1 : 0);
