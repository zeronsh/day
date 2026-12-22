#!/usr/bin/env node
import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { cpus, homedir, loadavg } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";
import { execute, fail, fixed, geomean, mega, relockAndRerun, table } from "./process.mjs";

const ROOT = dirname(dirname(fileURLToPath(import.meta.url)));
const BUILD = join(ROOT, "build", "suites");
const CACHE = process.env.DAY_ENGINES ?? join(homedir(), ".cache/day-engines");
const JSC = "/System/Library/Frameworks/JavaScriptCore.framework/Versions/Current/Helpers/jsc";

const SOURCES = {
  v8: { dir: "v8-v7", url: "https://github.com/v8/v8", commit: "cd697a038d173b960e8a1b3c8867fb2b19cd80bf", paths: ["benchmarks"] },
  octane: { dir: "octane", url: "https://github.com/chromium/octane", commit: "570ad1ccfe86e3eecba0636c8f932ac08edec517" },
  awfy: { dir: "awfy", url: "https://github.com/smarr/are-we-fast-yet", commit: "18be3568b637d26f84fb6b2d2aa108436cd7cfb9", paths: ["benchmarks"] },
};

const V8 = ["richards", "deltablue", "crypto", "raytrace", "earley-boyer", "regexp", "splay", "navier-stokes"];
const OCTANE = {
  ...Object.fromEntries(V8.map((name) => [name, [name]])),
  pdfjs: ["pdfjs"],
  mandreel: ["mandreel"],
  gbemu: ["gbemu-part1", "gbemu-part2"],
  "code-load": ["code-load"],
  box2d: ["box2d"],
  zlib: ["zlib", "zlib-data"],
  typescript: ["typescript", "typescript-input", "typescript-compiler"],
};
const AWFY = {
  DeltaBlue: 12000, Richards: 100, Json: 100, CD: 250, Havlak: 1500, Bounce: 1500, List: 1500, Mandelbrot: 500,
  NBody: 250000, Permute: 1000, Queens: 1000, Sieve: 3000, Storage: 1000, Towers: 600,
};

const HELP = `usage: node bench/suites.mjs [options]
       node bench/suites.mjs --compare OLD_DAY NEW_DAY [options]

Runs benchmark suites written by others, unmodified, from pinned upstream commits:
  v8      V8 benchmark suite version 7 (score, higher is better)
  octane  Octane 2, each program in its own process (score, higher is better)
  awfy    Are We Fast Yet, 14 programs in JavaScript and in Lua for Luau (ms, lower is better)
Every run is a fresh process, engines are interleaved, the median of the rounds is reported.
Sources and engines are looked up in $DAY_ENGINES (default ~/.cache/day-engines); missing sources
are fetched there.

  -s, --suites LIST    v8,octane,awfy (default: all)
  -f, --filter TEXT    only programs whose id contains TEXT; repeat or separate with commas
  -e, --engines LIST   ENGINES (default: every one present)
  -n, --rounds N       rounds (default 3)
  -m, --metric NAME    score (default), instructions or rss; instructions counts a fixed amount of work
  -t, --timeout SEC    limit for one run (default 90)
      --day PATH       day binary (default build/day-release)
      --json PATH      write all samples
      --compare        interleave two day binaries
      --list           list programs`;

const { values: opts, positionals } = parseArgs({
  allowPositionals: true,
  options: {
    suites: { type: "string", short: "s", default: "v8,octane,awfy" },
    filter: { type: "string", short: "f", multiple: true, default: [] },
    engines: { type: "string", short: "e" },
    rounds: { type: "string", short: "n", default: "3" },
    metric: { type: "string", short: "m", default: "score" },
    timeout: { type: "string", short: "t", default: "90" },
    day: { type: "string", default: join(ROOT, "build/day-release") },
    json: { type: "string" },
    compare: { type: "boolean" },
    list: { type: "boolean" },
    help: { type: "boolean", short: "h" },
  },
});

const cached = (...path) => join(CACHE, ...path);
const NODE = "require('node:vm').runInThisContext(require('node:fs').readFileSync(process.argv[1], 'utf8'), process.argv[1])";
const ENGINES = {
  day: { binary: resolve(opts.day) },
  ng: { binary: cached("quickjs-ng/build/qjs"), args: ["--script"] },
  bellard: { binary: cached("quickjs-bellard/qjs"), args: ["--script"] },
  hermes: { binary: cached("hermes/build/bin/hermes"), bytecode: true },
  brimstone: { binary: cached("brimstone/target/release/bs") },
  ibex: { binary: cached("ibex/target/release/ibex"), args: ["--allow-all", "--no-lockdown"], extension: "cjs", wrap: (path) => `(0, eval)(require("node:fs").readFileSync(${JSON.stringify(path)}, "utf8"));` },
  jsc: { binary: JSC, env: { JSC_useJIT: "false" } },
  node: { binary: process.execPath, args: ["--jitless", "-e", NODE] },
  luau: { binary: cached("luau/luau"), args: ["-O2"], extension: "lua" },
};

const PRELUDE = `var global = (0, eval)("this");
if (typeof print === "undefined") global.print = function (text) { console.log(text); };
if (typeof read === "undefined") global.read = function () { throw new Error("no files"); };
`;
const FIXED_CLOCK = `(function (Real) {
  var now = 1e12;
  function Fake() { return new Real(now += 250); }
  Fake.now = function () { return now += 250; };
  Fake.prototype = Real.prototype;
  global.Date = Fake;
})(Date);
if (typeof performance !== "undefined") global.performance = { now: Date.now };
`;
const DRIVER = `
BenchmarkSuite.RunSuites({
  NotifyResult: function (name, result) { print("result " + name + " " + result); },
  NotifyError: function (name, error) { print("failed " + name + " " + error); },
});
`;

function sourceDir(suite) {
  const { dir, url, commit, paths } = SOURCES[suite];
  const path = cached("suites", dir);
  const git = (...args) => spawnSync("git", ["-C", path, ...args], { encoding: "utf8" });
  if (existsSync(path) && git("rev-parse", "HEAD").stdout.trim() === commit) return path;
  mkdirSync(path, { recursive: true });
  const steps = [["init", "-q"], ...(paths ? [["sparse-checkout", "set", ...paths]] : []),
    ["fetch", "-q", "--depth", "1", "--filter=blob:none", url, commit],
    ["-c", `remote.origin.url=${url}`, "-c", "remote.origin.promisor=true", "checkout", "-q", commit]];
  for (const step of steps) {
    const r = git(...step);
    if (r.status !== 0) fail(`git ${step.join(" ")}: ${r.stderr}`);
  }
  return path;
}

const classic = (suite, dir, files) => {
  const text = ["base", ...files].map((f) => readFileSync(join(dir, `${f}.js`), "utf8"));
  return { js: [PRELUDE, opts.metric === "instructions" ? FIXED_CLOCK : "", ...text, DRIVER].join("\n") };
};

function awfyJS(dir, name, count) {
  const modules = new Map();
  const visit = (file) => {
    if (modules.has(file)) return;
    const text = readFileSync(join(dir, `${file}.js`), "utf8");
    modules.set(file, text);
    for (const m of text.matchAll(/require\('\.\/([\w-]+)'\)/g)) visit(m[1]);
  };
  visit(name.toLowerCase());
  const bodies = [...modules].map(([file, text]) => `"./${file}": function (exports, module, require) {${text}\n},`);
  return `${PRELUDE}(function () {
var loaded = {}, sources = {${bodies.join("\n")}};
function require(name) {
  if (!loaded[name]) {
    loaded[name] = { exports: {} };
    sources[name](loaded[name].exports, loaded[name], require);
  }
  return loaded[name].exports;
}
var benchmark = require("./${name.toLowerCase()}").newInstance();
var start = Date.now();
var correct = benchmark.innerBenchmarkLoop(${count});
print((correct ? "result" : "failed") + " ${name} " + (Date.now() - start));
})();
`;
}

function awfyLua(dir, name, count) {
  const modules = new Map();
  const visit = (file) => {
    if (modules.has(file) || file.endsWith("-53") || !existsSync(join(dir, `${file}.lua`))) return;
    const text = readFileSync(join(dir, `${file}.lua`), "utf8");
    modules.set(file, text);
    for (const m of text.matchAll(/require\s*\(?'([\w-]+)'/g)) visit(m[1]);
  };
  visit(name.toLowerCase());
  const bodies = [...modules].map(([file, text]) => `sources["${file}"] = function(...)\n${text}\nend`);
  return `local _VERSION = "Lua 5.1"
local loaded, sources = {}, {}
local function require(name)
  if not sources[name] then error("no module " .. name) end
  if loaded[name] == nil then loaded[name] = sources[name](name) end
  return loaded[name]
end
${bodies.join("\n")}
local benchmark = require("${name.toLowerCase()}")
local start = os.clock()
local correct = benchmark:inner_benchmark_loop(${count})
print((correct and "result" or "failed") .. " ${name} " .. (os.clock() - start) * 1000)
`;
}

function programs(suite) {
  if (suite === "v8") return V8.map((name) => ({ id: `v8/${name}`, suite, build: (dir) => classic(suite, join(dir, "benchmarks"), [name]) }));
  if (suite === "octane") return Object.entries(OCTANE).map(([name, files]) => ({ id: `octane/${name}`, suite, build: (dir) => classic(suite, dir, files) }));
  return Object.entries(AWFY).map(([name, count]) => ({
    id: `awfy/${name.toLowerCase()}`,
    suite,
    build: (dir) => ({ js: awfyJS(join(dir, "benchmarks/JavaScript"), name, count), lua: awfyLua(join(dir, "benchmarks/Lua"), name, count) }),
  }));
}

function prepare(program, engines) {
  const base = join(BUILD, program.id.replace("/", "-"));
  const text = program.build(sourceDir(program.suite));
  const paths = new Map();
  writeFileSync(`${base}.js`, text.js);
  for (const [name, engine] of engines) {
    const source = engine.extension === "lua" ? text.lua : text.js;
    if (!source) continue;
    const path = `${base}.${engine.extension ?? "js"}`;
    if (engine.extension) writeFileSync(path, engine.wrap?.(`${base}.js`) ?? source);
    if (engine.bytecode) {
      const r = spawnSync(engine.binary, ["-O", "-w", "-emit-binary", "-out", `${base}.hbc`, path], { encoding: "utf8" });
      if (r.status !== 0) fail(`${name} ${program.id}: ${r.stderr.slice(0, 500)}`);
    }
    paths.set(name, engine.bytecode ? `${base}.hbc` : path);
  }
  return paths;
}

const median = (list) => {
  const sorted = [...list].sort((a, b) => a - b);
  const middle = sorted.length >> 1;
  return sorted.length % 2 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2;
};

async function main() {
  if (opts.help) return console.log(HELP.replace("ENGINES", Object.keys(ENGINES).join(",")));
  if (!["score", "instructions", "rss"].includes(opts.metric)) fail(`unknown metric ${opts.metric}`);
  const wanted = opts.filter.flatMap((f) => f.split(",")).filter(Boolean);
  const suites = opts.suites.split(",");
  for (const s of suites) if (!SOURCES[s]) fail(`unknown suite ${s}; known: ${Object.keys(SOURCES).join(", ")}`);
  const selected = suites.flatMap(programs).filter((p) => !wanted.length || wanted.some((w) => p.id.includes(w)));
  if (!selected.length) fail("no program matches");
  if (opts.list) return console.log(selected.map((p) => p.id).join("\n"));
  let engines;
  if (opts.compare) {
    if (positionals.length !== 2) fail("--compare needs two day binaries");
    engines = positionals.map((p, i) => [i ? "new" : "old", { binary: resolve(p) }]);
  } else {
    const names = opts.engines?.split(",") ?? Object.keys(ENGINES).filter((n) => existsSync(ENGINES[n].binary));
    for (const n of names) if (!ENGINES[n]) fail(`unknown engine ${n}; known: ${Object.keys(ENGINES).join(", ")}`);
    engines = names.map((n) => [n, ENGINES[n]]);
  }
  for (const [name, e] of engines) if (!existsSync(e.binary)) fail(`${name}: missing ${e.binary}`);
  if (!process.env.DAY_BENCH_LOCKED && existsSync(CACHE)) relockAndRerun(cached("bench.lock"));

  mkdirSync(BUILD, { recursive: true });
  const files = new Map(selected.map((p) => [p, prepare(p, engines)]));
  const samples = new Map();
  const errors = new Map();
  const started = Date.now();
  for (let round = 0; round < Number(opts.rounds); round++) {
    for (const program of selected) {
      for (const [name, engine] of round % 2 ? [...engines].reverse() : engines) {
        const file = files.get(program).get(name);
        const key = `${program.id} ${name}`;
        if (!file || errors.has(key)) continue;
        if (process.stderr.isTTY) process.stderr.write(`\r\x1b[K${round + 1}/${opts.rounds} ${key}`);
        const r = await execute([engine.binary, ...(engine.args ?? []), file], engine.env, Number(opts.timeout));
        const results = [...r.out.matchAll(/^result (\S+) ([\d.e+-]+)\s*$/gm)];
        if (r.error || !results.length || /^failed /m.test(r.out)) {
          errors.set(key, r.error ?? /^failed .{0,140}/m.exec(r.out)?.[0].replace(/[^ -~]/g, "?") ?? "no result");
          continue;
        }
        const values = opts.metric === "score" ? results.map(([, label, v]) => [label, Number(v)]) : [[results[0][1], r[opts.metric]]];
        for (const [label, value] of values) {
          const row = `${program.suite} ${label}`;
          if (!samples.has(row)) samples.set(row, { suite: program.suite, label, by: {} });
          (samples.get(row).by[name] ??= []).push(value);
        }
      }
    }
  }
  if (process.stderr.isTTY) process.stderr.write("\r\x1b[K");
  report([...samples.values()], engines.map(([n]) => n));
  for (const [key, error] of errors) console.log(`FAIL ${key}: ${error}`);
  console.log(`\nmedian of ${opts.rounds}, ${((Date.now() - started) / 1000).toFixed(0)}s, load ${loadavg()[0].toFixed(1)}, ${cpus()[0].model}`);
  if (opts.json) writeFileSync(opts.json, JSON.stringify([...samples.values()], null, 1));
}

function report(rows, names) {
  const show = { score: (v) => fixed(v, v < 100 ? 1 : 0), instructions: (v) => fixed(v / 1e6), rss: mega }[opts.metric];
  const subject = opts.compare ? names[1] : names[0];
  for (const suite of new Set(rows.map((r) => r.suite))) {
    const higher = opts.metric === "score" && suite !== "awfy";
    const lead = (by) => {
      const others = names.filter((n) => n !== subject && by[n]);
      if (!by[subject] || !others.length) return "-";
      const best = others.reduce((a, b) => (higher ? by[a] >= by[b] : by[a] <= by[b]) ? a : b);
      const ratio = higher ? by[subject] / by[best] : by[best] / by[subject];
      return `${ratio.toFixed(2)} ${best}`;
    };
    const lines = rows.filter((r) => r.suite === suite).map((r) => ({ label: r.label, by: Object.fromEntries(Object.entries(r.by).map(([n, v]) => [n, median(v)])) }));
    const total = {};
    for (const n of names) if (lines.every((l) => l.by[n])) total[n] = geomean(lines.map((l) => l.by[n]));
    if (lines.length > 1) lines.push({ label: opts.metric === "score" ? "score" : "geomean", by: total });
    const unit = opts.metric === "score" ? (higher ? "score" : "ms") : opts.metric === "rss" ? "MB" : "Minstructions";
    table([`${suite} (${unit})`, ...names, `${subject} against best`], lines.map((l) => [l.label, ...names.map((n) => (l.by[n] ? show(l.by[n]) : "-")), lead(l.by)]));
    console.log();
  }
}

await main();
