#!/usr/bin/env node
import { spawn, spawnSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";

const ROOT = dirname(dirname(fileURLToPath(import.meta.url)));
const BUILD = join(ROOT, "build");
const CACHE = process.env.DAY_ENGINES ?? join(homedir(), ".cache/day-engines");

const HELP = `usage: node tests/test262.mjs [options]
       node tests/test262.mjs --compare OLD.json NEW.json

  -e, --engine NAME     day or ng (quickjs-ng, to validate this runner); default day
      --day PATH        day binary (default build/day-release)
      --test262 PATH    checkout (default $DAY_ENGINES/test262)
  -f, --filter TEXT     path must contain TEXT; repeat or separate with commas
  -x, --exclude TEXT    path must not contain TEXT
  -j, --jobs N          worker processes (default 2)
  -s, --shard I/N       run part I of N, for example 1/4
  -t, --timeout SEC     limit per test (default 10)
  -m, --mode MODE       only sloppy, strict, module, raw or raw-module
      --with FEATURE    run a feature that is on the skip list
      --skips           print the skip list with reasons and counts
  -l, --list            print every failure
  -g, --group N         print the N most common failure messages
  -d, --depth N         directory depth of the summary (default 2)
      --json PATH       write results
      --baseline PATH   compare with earlier results; exit 1 on regressions
      --compare         compare two result files`;

const { values: opts, positionals } = parseArgs({
  allowPositionals: true,
  options: {
    engine: { type: "string", short: "e", default: "day" },
    day: { type: "string", default: join(BUILD, "day-release") },
    test262: { type: "string", default: join(CACHE, "test262") },
    filter: { type: "string", short: "f", multiple: true, default: [] },
    exclude: { type: "string", short: "x", multiple: true, default: [] },
    jobs: { type: "string", short: "j", default: "2" },
    shard: { type: "string", short: "s", default: "1/1" },
    timeout: { type: "string", short: "t", default: "10" },
    mode: { type: "string", short: "m" },
    with: { type: "string", multiple: true, default: [] },
    skips: { type: "boolean" },
    list: { type: "boolean", short: "l" },
    group: { type: "string", short: "g" },
    depth: { type: "string", short: "d", default: "2" },
    json: { type: "string" },
    baseline: { type: "string" },
    compare: { type: "boolean" },
    help: { type: "boolean", short: "h" },
  },
});

const PROPOSAL = "proposal below stage 4";
const SKIPPED_FEATURES = {
  Temporal: "large standalone library, out of scope for a lightweight engine",
  "tail-call-optimization": "not shipped by V8, SpiderMonkey or quickjs",
  "cross-realm": "one realm per VM",
  IsHTMLDDA: "browser-only document.all emulation",
  "canonical-tz": "Intl",
  "intl-normative-optional": "Intl",
};

const FUNCTION_CALLER_TESTS = [
  "Function/function-caller-restrictions",
  "extensions/arguments-property-access-in-function",
  "extensions/censor-strict-caller",
  "extensions/function-caller-skips-eval-frames",
  "extensions/function-properties",
  "regress/regress-577648-1",
  "regress/regress-577648-2",
  "regress/regress-584355",
  "regress/regress-586482-1",
  "regress/regress-586482-2",
  "regress/regress-586482-3",
  "regress/regress-586482-4",
].map((name) => `test/staging/sm/${name}.js`);

const TIMEOUT_SIGNAL = 14;
const HARNESS = ["assert.js", "sta.js"];

function fail(message) {
  console.error(message);
  process.exit(2);
}

const commas = (list) => list.flatMap((f) => f.split(",")).filter(Boolean);

function walk(dir, out) {
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    const path = join(dir, entry.name);
    if (entry.isDirectory()) walk(path, out);
    else if (entry.name.endsWith(".js") && !entry.name.includes("_FIXTURE")) out.push(path);
  }
  return out;
}

function yamlList(meta, key) {
  const inline = new RegExp(`^${key}:\\s*\\[([^\\]]*)\\]`, "m").exec(meta);
  if (inline) return inline[1].split(",").map((s) => s.trim()).filter(Boolean);
  const block = new RegExp(`^${key}:\\s*\\n((?:[ \\t]+-.*\\n?)+)`, "m").exec(meta);
  return block ? block[1].split("\n").map((s) => s.replace(/^\s*-\s*/, "").trim()).filter(Boolean) : [];
}

function describe(root, path) {
  const source = readFileSync(path, "utf8");
  const meta = (/\/\*---([\s\S]*?)---\*\//.exec(source)?.[1] ?? "").replace(/\r\n?/g, "\n");
  const negative = /^negative:\s*\n((?:[ \t]+.*\n?)+)/m.exec(meta)?.[1];
  const test = { path: relative(root, path).replaceAll("\\", "/"), flags: yamlList(meta, "flags"), features: yamlList(meta, "features"), includes: yamlList(meta, "includes") };
  if (negative) test.negative = { phase: /phase:\s*(\w+)/.exec(negative)[1], type: /type:\s*(\w+)/.exec(negative)[1] };
  if (/\$262\.agent/.test(source) || test.includes.includes("atomicsHelper.js")) test.features.push("agents");
  if (/createRealm/.test(source)) test.features.push("cross-realm");
  return test;
}

function loadIndex(root) {
  const revision = spawnSync("git", ["-C", root, "rev-parse", "HEAD"], { encoding: "utf8" }).stdout.trim();
  const file = join(BUILD, "test262-index.json");
  if (revision && existsSync(file)) {
    const cached = JSON.parse(readFileSync(file, "utf8"));
    if (cached.revision === revision) return cached;
  }
  const tests = walk(join(root, "test"), []).sort().map((p) => describe(root, p));
  const features = readFileSync(join(root, "features.txt"), "utf8");
  const proposals = features.slice(0, features.indexOf("## Standard language features")).split("\n").map((l) => l.replace(/#.*/, "").trim()).filter(Boolean);
  const index = { revision, proposals, tests };
  writeFileSync(file, JSON.stringify(index));
  return index;
}

function skipReason(test, reasons) {
  if (test.path.startsWith("test/intl402/")) return "Intl";
  if (FUNCTION_CALLER_TESTS.includes(test.path)) return "function.caller and function.arguments: poisoned accessors in the standard, live values only in SpiderMonkey and V8";
  for (const f of test.features) {
    if (Object.hasOwn(reasons, f)) return `${f}: ${reasons[f]}`;
    if (f.startsWith("Intl")) return "Intl";
  }
  if (test.flags.includes("CanBlockIsFalse")) return "agent that cannot block";
  return undefined;
}

function modesOf(test) {
  const { flags } = test;
  if (flags.includes("raw")) return [flags.includes("module") ? "raw-module" : "raw"];
  if (flags.includes("module")) return ["module"];
  if (flags.includes("onlyStrict")) return ["strict"];
  if (flags.includes("noStrict")) return ["sloppy"];
  return ["sloppy", "strict"];
}

function judge(test, run) {
  if (run.signal === TIMEOUT_SIGNAL) return "timeout";
  if (run.signal) return `crash (signal ${run.signal}): ${lastLine(run.output)}`;
  const { failure } = run;
  if (test.negative) {
    const { phase, type } = test.negative;
    if (!failure) return `expected ${type} in ${phase} phase, but nothing was thrown`;
    if (failure.phase && failure.phase !== phase) return `expected ${type} in ${phase} phase, got ${failure.name || failure.message} in ${failure.phase} phase`;
    return failure.name === type ? undefined : `expected ${type}, got ${failure.name || failure.message}`;
  }
  if (failure) return failure.message;
  if (run.exit !== 0) return `exit ${run.exit}: ${lastLine(run.output)}`;
  if (test.flags.includes("async")) {
    const bad = /Test262:AsyncTestFailure:(.*)/.exec(run.output);
    if (bad) return bad[1];
    if (!run.output.includes("Test262:AsyncTestComplete")) return "$DONE was not called";
  }
  return undefined;
}

const lastLine = (text) => text.trim().split("\n").at(-1).slice(0, 200);

class DayWorker {
  constructor(root) {
    this.root = root;
  }
  start() {
    this.buffer = "";
    this.child = spawn(resolve(opts.day), ["--test262", ...HARNESS.map((h) => join("harness", h))], { cwd: this.root, stdio: ["pipe", "pipe", "pipe"] });
    this.child.stdout.setEncoding("utf8");
    this.child.stderr.setEncoding("utf8");
    this.child.stdout.on("data", (d) => this.receive(d));
    this.child.stderr.on("data", (d) => (this.errors = (this.errors + d).slice(-2000)));
    this.child.stdin.on("error", () => {});
    this.errors = "";
    const child = this.child;
    child.on("close", (code, signal) => {
      if (this.child === child) this.child = null;
      if (this.current && this.owner === child) this.finish({ exit: code, signal: this.expired ? TIMEOUT_SIGNAL : signal, output: this.buffer + this.errors });
    });
  }
  receive(data) {
    this.buffer += data;
    const mark = this.buffer.lastIndexOf("\x1e");
    if (mark < 0 || !this.buffer.endsWith("\n")) return;
    const [kind, number] = this.buffer.slice(mark + 1).trim().split(" ");
    const output = this.buffer.slice(0, mark);
    this.buffer = "";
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
    const done = this.current;
    this.current = null;
    done?.(run);
  }
  run(test, mode) {
    return new Promise((done) => {
      if (!this.child) this.start();
      this.current = done;
      this.owner = this.child;
      this.expired = false;
      const includes = mode.startsWith("raw") ? [] : [...(test.flags.includes("async") ? ["doneprintHandle.js"] : []), ...test.includes.filter((i) => !HARNESS.includes(i))];
      this.child.stdin.write([opts.timeout, mode, test.path, ...includes.map((i) => join("harness", i))].join("\t") + "\n");
      this.timer = setTimeout(() => {
        this.expired = true;
        this.owner.kill("SIGKILL");
      }, Number(opts.timeout) * 1000 + 5000);
    });
  }
  stop() {
    this.child?.stdin.end();
  }
}

const NG_HOST = `globalThis.$262 = {
  global: globalThis,
  gc: std.gc,
  evalScript: (source) => std.evalScript(source),
  detachArrayBuffer(buffer) { ArrayBuffer.prototype.transfer.call(buffer); return null; },
};`;

class NgWorker {
  constructor(root, id) {
    this.root = root;
    this.id = id;
    this.directory = join(BUILD, "test262-ng");
    mkdirSync(this.directory, { recursive: true });
    this.host = join(this.directory, `host-${id}.js`);
    writeFileSync(this.host, NG_HOST);
  }
  run(test, mode) {
    const includes = mode.startsWith("raw") ? [] : [...HARNESS, ...(test.flags.includes("async") ? ["doneprintHandle.js"] : []), ...test.includes];
    let file = join(this.root, test.path);
    if (mode === "strict") {
      const copy = join(this.directory, `strict-${this.id}.js`);
      const source = readFileSync(file, "utf8").replace(/(['"])\.\/(?=[^'"]*_FIXTURE)/g, (_, quote) => `${quote}${dirname(file)}/`);
      writeFileSync(copy, `"use strict";\n${source}`);
      file = copy;
    }
    const args = ["--std", mode.endsWith("module") ? "-m" : "-C", "-I", this.host, ...includes.flatMap((i) => ["-I", join(this.root, "harness", i)]), file];
    return new Promise((done) => {
      const child = spawn(join(CACHE, "quickjs-ng/build/qjs"), args, { stdio: ["ignore", "pipe", "pipe"] });
      let output = "", errors = "", expired = false;
      child.stdout.on("data", (d) => (output += d));
      child.stderr.on("data", (d) => (errors += d));
      const timer = setTimeout(() => {
        expired = true;
        child.kill("SIGKILL");
      }, Number(opts.timeout) * 1000);
      child.on("close", (code, signal) => {
        clearTimeout(timer);
        const run = { output, exit: code, signal: expired ? TIMEOUT_SIGNAL : signal };
        if (code !== 0 && !/^Possibly unhandled promise rejection/.test(errors)) {
          const message = errors.trim().split("\n")[0];
          run.failure = { name: /^(?:Uncaught )?(\w+)/.exec(message)?.[1], message };
        } else run.exit = signal ? code : 0;
        done(run);
      });
    });
  }
  stop() {
    rmSync(this.host, { force: true });
  }
}

const percent = (passed, total) => (total ? `${((100 * passed) / total).toFixed(2)}%` : "-");

function summarize(outcomes) {
  const depth = Number(opts.depth);
  const groups = new Map();
  for (const { test, error } of outcomes) {
    const key = test.path.split("/").slice(1, -1).slice(0, depth).join("/");
    const g = groups.get(key) ?? { passed: 0, total: 0 };
    g.total++;
    if (!error) g.passed++;
    groups.set(key, g);
  }
  const width = Math.max(...[...groups.keys()].map((k) => k.length));
  for (const [key, g] of [...groups].sort(([a], [b]) => (a < b ? -1 : 1))) {
    console.log(`${key.padEnd(width)}  ${String(g.passed).padStart(6)} / ${String(g.total).padEnd(6)} ${percent(g.passed, g.total).padStart(8)}`);
  }
}

function commonMessages(failures, count) {
  const groups = new Map();
  for (const [key, message] of Object.entries(failures)) {
    const shape = message.replace(/[«"'`][^»"'`]*[»"'`]/g, "«»").replace(/\d+/g, "N").slice(0, 110);
    const g = groups.get(shape) ?? { count: 0, example: key };
    g.count++;
    groups.set(shape, g);
  }
  console.log("");
  for (const [shape, g] of [...groups].sort((a, b) => b[1].count - a[1].count).slice(0, count)) {
    console.log(`${String(g.count).padStart(6)}  ${shape}\n        ${g.example}`);
  }
}

function matches(path, filters, excludes) {
  return (!filters.length || filters.some((f) => path.includes(f))) && !excludes.some((f) => path.includes(f));
}

function compare(before, after) {
  const covered = (r, key) => matches(key.split(" ")[0], r.filter, r.exclude) && r.shard === "1/1" && (!r.mode || key.endsWith(" " + r.mode));
  const regressions = Object.keys(after.failures).filter((k) => !(k in before.failures) && covered(before, k));
  const fixed = Object.keys(before.failures).filter((k) => !(k in after.failures) && covered(after, k));
  console.log(`\n${fixed.length} fixed, ${regressions.length} regressed`);
  for (const k of regressions) console.log(`REGRESSED ${k}: ${after.failures[k]}`);
  return regressions.length;
}

function printSkips(skipped) {
  for (const [reason, count] of Object.entries(skipped).sort((a, b) => b[1] - a[1])) console.log(`${String(count).padStart(6)}  ${reason}`);
}

async function main() {
  if (opts.help) return console.log(HELP);
  const load = (p) => JSON.parse(readFileSync(p, "utf8"));
  if (opts.compare) {
    if (positionals.length !== 2) fail("--compare needs two result files");
    process.exit(compare(load(positionals[0]), load(positionals[1])) ? 1 : 0);
  }
  mkdirSync(BUILD, { recursive: true });
  if (!existsSync(join(opts.test262, "harness/assert.js"))) fail(`no test262 checkout at ${opts.test262}`);
  const Worker = { day: DayWorker, ng: NgWorker }[opts.engine] ?? fail(`unknown engine ${opts.engine}`);
  if (opts.engine === "day" && !existsSync(opts.day)) fail(`missing ${opts.day}; run ./build.sh release`);

  const started = Date.now();
  const index = loadIndex(opts.test262);
  const reasons = { ...Object.fromEntries(index.proposals.map((p) => [p, PROPOSAL])), ...SKIPPED_FEATURES };
  for (const f of commas(opts.with)) delete reasons[f];
  const filter = commas(opts.filter), exclude = commas(opts.exclude);
  const [part, parts] = opts.shard.split("/").map(Number);
  const skipped = {};
  const queue = [];
  index.tests.filter((t) => matches(t.path, filter, exclude)).forEach((test, i) => {
    if (i % parts !== part - 1) return;
    const reason = skipReason(test, reasons);
    if (reason) skipped[reason] = (skipped[reason] ?? 0) + 1;
    else for (const mode of modesOf(test)) if (!opts.mode || mode === opts.mode) queue.push({ test, mode });
  });
  if (opts.skips) return printSkips(skipped);
  if (!queue.length) fail("no test matches");

  let next = 0, failed = 0;
  const outcomes = new Array(queue.length);
  const report = setInterval(() => process.stderr.isTTY && process.stderr.write(`\r\x1b[K${next}/${queue.length}, ${failed} failed`), 200);
  await Promise.all(
    Array.from({ length: Math.min(Number(opts.jobs), queue.length) }, async (_, id) => {
      const worker = new Worker(opts.test262, `${process.pid}-${id}`);
      while (next < queue.length) {
        const at = next++;
        const { test, mode } = queue[at];
        const error = judge(test, await worker.run(test, mode));
        if (error !== undefined) failed++;
        outcomes[at] = { test, mode, error };
      }
      worker.stop();
    }),
  );
  clearInterval(report);
  if (process.stderr.isTTY) process.stderr.write("\r\x1b[K");

  const failures = {};
  for (const { test, mode, error } of outcomes) if (error !== undefined) failures[`${test.path} ${mode}`] = error;
  const total = queue.length, passed = total - failed;
  const skips = Object.values(skipped).reduce((a, b) => a + b, 0);
  summarize(outcomes);
  if (opts.list) for (const [key, message] of Object.entries(failures)) console.log(`FAIL ${key}: ${message}`);
  if (opts.group) commonMessages(failures, Number(opts.group));
  console.log(`\n${opts.engine}: ${passed} / ${total} passed (${percent(passed, total)}), ${skips} files skipped, ${((Date.now() - started) / 1000).toFixed(0)}s`);

  const result = { engine: opts.engine, test262: index.revision, filter, exclude, shard: opts.shard, mode: opts.mode, passed, total, skipped, failures };
  if (opts.json) writeFileSync(opts.json, JSON.stringify(result, null, 1) + "\n");
  if (opts.baseline && compare(load(opts.baseline), result)) process.exitCode = 1;
}

await main();
