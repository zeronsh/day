#!/usr/bin/env node
import { spawn, spawnSync } from "node:child_process";
import { copyFileSync, existsSync, mkdirSync, readFileSync, readdirSync, statSync, writeFileSync } from "node:fs";
import { cpus, homedir, loadavg, platform, release } from "node:os";
import { basename, dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = dirname(HERE);
const BUILD = join(ROOT, "build");
const CACHE = process.env.DAY_ENGINES ?? join(homedir(), ".cache/day-engines");
const JSC = "/System/Library/Frameworks/JavaScriptCore.framework/Versions/Current/Helpers/jsc";
const QUICK = [
  "loop_int", "prop_mono", "prop_mega", "method_call", "closure", "fib", "array_index", "array_hof", "string_concat",
  "map_set", "object_alloc", "regexp", "richards", "raytrace", "navier_stokes", "splay", "js_parser", "csv",
];

const UNITS = {
  ms: { scale: 1, label: "ms" },
  cycles: { scale: 1e6, label: "Mcycles" },
  instructions: { scale: 1e6, label: "Minstructions" },
};

const HELP = `usage: node bench/run.mjs [options]
       node bench/run.mjs --compare OLD_DAY NEW_DAY [options]

Runs every bench/{micro,macro}/*.js on each engine, interleaved, and keeps the best of N runs.
Prints milliseconds measured inside the script, day's speedup over every other engine, geometric
means, and the frontier table: stripped binary size, startup time and peak memory.

  -e, --engines LIST   comma separated: day,ng,bellard,jsc,node (default: day,ng)
      --all            every engine
  -f, --filter TEXT    only tests whose path contains TEXT; repeat or separate with commas
  -q, --quick          ${QUICK.length} representative tests, best of 2
  -n, --reps N         runs per test and engine (default 3)
  -m, --metric NAME    compare ms (default), cycles or instructions; the last two hold up under load
  -t, --timeout SEC    limit for one run (default 20)
      --day PATH       day binary (default build/day-release)
      --json PATH      write all measurements; - prints them as the last line
      --baseline PATH  take the other engines from a results file instead of running them
      --compare        interleave two day binaries; reports time and retired instructions
      --profile        loop each selected test on day for 3 s and print its hottest functions (macOS sample)
      --rss            add a peak memory table per test
      --bless          recompute the expected value of the selected tests with node
      --list           list tests

Reference engines are looked up in $DAY_ENGINES (default ~/.cache/day-engines). Runs wait for the
machine-wide lock bench.lock there, so concurrent benchmarks never overlap.`;

const { values: opts, positionals } = parseArgs({
  allowPositionals: true,
  options: {
    engines: { type: "string", short: "e", default: "day,ng" },
    all: { type: "boolean" },
    filter: { type: "string", short: "f", multiple: true, default: [] },
    quick: { type: "boolean", short: "q" },
    reps: { type: "string", short: "n" },
    metric: { type: "string", short: "m", default: "ms" },
    timeout: { type: "string", short: "t", default: "20" },
    day: { type: "string", default: join(BUILD, "day-release") },
    json: { type: "string" },
    baseline: { type: "string" },
    compare: { type: "boolean" },
    profile: { type: "boolean" },
    rss: { type: "boolean" },
    bless: { type: "boolean" },
    list: { type: "boolean" },
    help: { type: "boolean", short: "h" },
  },
});

const ENGINES = {
  day: { command: [resolve(opts.day)] },
  ng: { command: [join(CACHE, "quickjs-ng/build/qjs")] },
  bellard: { command: [join(CACHE, "quickjs-bellard/qjs")] },
  jsc: { command: [JSC], env: { JSC_useJIT: "false" }, sizeless: true },
  node: { command: [process.execPath, "--jitless"], sizeless: true },
};

function fail(message) {
  console.error(message);
  process.exit(2);
}

function findTests() {
  const wanted = opts.filter.flatMap((f) => f.split(",")).filter(Boolean);
  return ["micro", "macro"].flatMap((group) =>
    readdirSync(join(HERE, group))
      .filter((f) => f.endsWith(".js"))
      .sort()
      .map((f) => ({ id: `${group}/${f.slice(0, -3)}`, name: f.slice(0, -3), group, path: join(HERE, group, f) })),
  ).filter((t) => (!wanted.length || wanted.some((w) => t.id.includes(w))) && (!opts.quick || QUICK.includes(t.name)));
}

const mac = platform() === "darwin";
const PERF = ["perf", "stat", "-x,", "-e", "instructions:u,cycles:u"];
const hasPerf = !mac && /\d+,,instructions:u/.test(spawnSync(PERF[0], [...PERF.slice(1), "true"], { encoding: "utf8" }).stderr ?? "");
const MEASURE = [...(hasPerf ? PERF : []), "/usr/bin/time", mac ? "-l" : "-v"];

function execute(engine, file, seconds) {
  return new Promise((done) => {
    const child = spawn(MEASURE[0], [...MEASURE.slice(1), ...engine.command, file], {
      detached: true,
      env: { ...process.env, ...engine.env },
      stdio: ["ignore", "pipe", "pipe"],
    });
    let out = "", err = "", timedOut = false;
    child.stdout.on("data", (d) => (out += d));
    child.stderr.on("data", (d) => (err += d));
    const timer = setTimeout(() => {
      timedOut = true;
      try {
        process.kill(-child.pid, "SIGKILL");
      } catch {}
    }, seconds * 1000);
    child.on("close", (code) => {
      clearTimeout(timer);
      const number = (re, scale = 1) => {
        const m = re.exec(err);
        return m ? Number(m[1]) * scale : undefined;
      };
      const ms = /^ms ([\d.]+)/m.exec(out);
      done({
        ms: ms && code === 0 ? Number(ms[1]) : undefined,
        rss: mac ? number(/(\d+)\s+maximum resident set size/) : number(/Maximum resident set size \(kbytes\): (\d+)/, 1024),
        instructions: number(/(\d+)(?:\s+instructions retired|,,instructions:u)/),
        cycles: number(/(\d+)(?:\s+cycles elapsed|,,cycles:u)/),
        code,
        error: timedOut ? `timeout after ${seconds}s` : code !== 0 || (!ms && out) ? firstError(err, out, code) : undefined,
      });
    });
  });
}

function firstError(err, out, code) {
  const line = (err + out).split("\n").find((l) => l.trim() && !/^\s+\d/.test(l) && !/^(ms |Command)/.test(l));
  return `${line?.trim().slice(0, 140) ?? "no output"} (exit ${code})`;
}

const minimum = (list) => (list.length ? Math.min(...list) : undefined);
const geomean = (list) => (list.length ? Math.exp(list.reduce((a, x) => a + Math.log(x), 0) / list.length) : undefined);

function summarize(runs) {
  const pick = (key) => minimum(runs.map((r) => r[key]).filter((v) => v !== undefined));
  const error = runs.find((r) => r.ms === undefined)?.error;
  return { ms: error ? undefined : pick("ms"), rss: pick("rss"), instructions: pick("instructions"), cycles: pick("cycles"), error, samples: runs.map((r) => r.ms) };
}

async function measure(engines, tests, reps) {
  const runs = new Map(engines.flatMap(([name]) => tests.map((t) => [`${name} ${t.id}`, []])));
  const started = Date.now();
  for (let rep = 0; rep < reps; rep++) {
    for (const test of tests) {
      const order = rep % 2 ? [...engines].reverse() : engines;
      for (const [name, engine] of order) {
        const list = runs.get(`${name} ${test.id}`);
        if (list.some((r) => r.ms === undefined)) continue;
        if (process.stderr.isTTY) process.stderr.write(`\r\x1b[K${rep + 1}/${reps} ${test.id} ${name}`);
        list.push(await execute(engine, test.path, Number(opts.timeout)));
      }
    }
  }
  if (process.stderr.isTTY) process.stderr.write("\r\x1b[K");
  const results = {};
  for (const [name] of engines) {
    results[name] = Object.fromEntries(tests.map((t) => [t.id, summarize(runs.get(`${name} ${t.id}`))]));
  }
  return { results, seconds: (Date.now() - started) / 1000 };
}

function startup(engine) {
  const empty = join(BUILD, "empty.js");

  const time = (command) => {
    const samples = [];
    for (let i = 0; i < 40; i++) {
      const from = process.hrtime.bigint();
      const r = spawnSync(command[0], command.slice(1), { env: { ...process.env, ...engine.env }, stdio: "ignore" });
      if (r.status !== 0) return undefined;
      samples.push(Number(process.hrtime.bigint() - from) / 1e6);
    }
    return minimum(samples);
  };
  const total = time([...engine.command, empty]);
  return total === undefined ? undefined : Math.max(0, total - time(["/usr/bin/true"]));
}

function strippedSize(path) {
  const copy = join(BUILD, `stripped-${basename(path)}`);
  copyFileSync(path, copy);
  const r = spawnSync("strip", platform() === "darwin" ? ["-x", copy] : [copy], { stdio: "ignore" });
  return r.status === 0 ? statSync(copy).size : undefined;
}

async function footprint(engine) {
  const idle = await execute(engine, join(BUILD, "empty.js"), 5);
  const size = engine.sizeless ? {} : { bytes: statSync(engine.command[0]).size, stripped: strippedSize(engine.command[0]) };
  return { startup: startup(engine), idleRss: idle.code === 0 ? idle.rss : undefined, ...size };
}

const fixed = (v, digits = 0) => (v === undefined ? "-" : v.toFixed(digits));
const mega = (v) => (v === undefined ? "-" : (v / 1048576).toFixed(2));

function table(header, rows) {
  const all = [header, ...rows];
  const widths = header.map((_, i) => Math.max(...all.map((r) => String(r[i]).length)));
  for (const row of all) console.log(row.map((c, i) => (i ? String(c).padStart(widths[i]) : String(c).padEnd(widths[i]))).join("  "));
}

function reportSpeed(results, tests, names) {
  const subject = names[0];
  const unit = UNITS[opts.metric] ?? fail(`unknown metric ${opts.metric}`);
  const others = names.slice(1);
  const ratio = (id, other) => {
    const a = results[subject][id]?.[opts.metric], b = results[other][id]?.[opts.metric];
    return a && b ? b / a : undefined;
  };
  const rows = tests.map((t) => [
    t.id,
    ...names.map((n) => (results[n][t.id]?.error ? "FAIL" : fixed(results[n][t.id]?.[opts.metric] / unit.scale, 1))),
    ...others.map((o) => fixed(ratio(t.id, o), 2)),
  ]);
  const mean = (label, subset) => {
    const cells = others.map((o) => subset.map((t) => ratio(t.id, o)).filter(Boolean));
    if (subset.length) rows.push([label, ...names.map(() => ""), ...cells.map((c) => (c.length ? `${fixed(geomean(c), 2)}` : "-"))]);
  };
  mean("geomean micro", tests.filter((t) => t.group === "micro"));
  mean("geomean macro", tests.filter((t) => t.group === "macro"));
  mean("geomean all", tests);
  table([`test (best ${unit.label})`, ...names, ...others.map((o) => `${subject}/${o}`)], rows);
  for (const name of names) {
    for (const t of tests) {
      const error = results[name][t.id]?.error;
      if (error) console.log(`FAIL ${name} ${t.id}: ${error}`);
    }
  }
}

function reportFrontier(footprints, results, tests, names) {
  const common = tests.filter((t) => names.every((n) => results[n][t.id]?.ms && results[n][t.id]?.rss));
  console.log("");
  table(
    ["engine", "binary KB", "stripped KB", "startup ms", "idle RSS MB", "geomean peak RSS MB", "passed"],
    names.map((n) => {
      const f = footprints[n] ?? {};
      return [
        n, fixed(f.bytes / 1000, 0), fixed(f.stripped / 1000, 0), fixed(f.startup, 2), mega(f.idleRss),
        mega(geomean(common.map((t) => results[n][t.id].rss))),
        `${tests.filter((t) => results[n][t.id]?.ms !== undefined).length}/${tests.length}`,
      ];
    }),
  );
}

function reportMemory(results, tests, names) {
  console.log("");
  table(["test (peak RSS MB)", ...names], tests.map((t) => [t.id, ...names.map((n) => mega(results[n][t.id]?.rss))]));
}

function reportComparison(results, tests, [a, b]) {
  const cell = (id, key) => {
    const x = results[a][id][key], y = results[b][id][key];
    return x && y ? x / y : undefined;
  };
  const percent = (r) => (r === undefined ? "-" : `${r >= 1 ? "+" : ""}${((r - 1) * 100).toFixed(1)}%`);
  const rows = tests.map((t) => [
    t.id, fixed(results[a][t.id].ms, 1), fixed(results[b][t.id].ms, 1),
    percent(cell(t.id, "ms")), percent(cell(t.id, "cycles")), percent(cell(t.id, "instructions")), percent(cell(t.id, "rss")),
  ]);
  const mean = (key) => percent(geomean(tests.map((t) => cell(t.id, key)).filter(Boolean)));
  rows.push(["geomean", "", "", mean("ms"), mean("cycles"), mean("instructions"), mean("rss")]);
  table(["test (best ms)", "old", "new", "speed", "fewer cycles", "fewer instructions", "less memory"], rows);
  for (const name of [a, b]) for (const t of tests) if (results[name][t.id].error) console.log(`FAIL ${name} ${t.id}: ${results[name][t.id].error}`);
}

function save(data) {
  if (opts.json === "-") console.log(JSON.stringify(data));
  else writeFileSync(opts.json, JSON.stringify(data, null, 1) + "\n");
}

function profile(tests) {
  for (const t of tests) {
    const source = readFileSync(t.path, "utf8").replace(/^const expected =[\s\S]*$/m, "for (;;) main();\n");
    if (/async function main/.test(source)) {
      console.log(`${t.id}: asynchronous, skipped`);
      continue;
    }
    const file = join(BUILD, `profile-${t.name}.js`), report = join(BUILD, `profile-${t.name}.txt`);
    writeFileSync(file, source);
    const child = spawn(ENGINES.day.command[0], [file], { stdio: "ignore" });
    const r = spawnSync("sample", [String(child.pid), "3", "1", "-mayDie", "-file", report], { encoding: "utf8" });
    child.kill("SIGKILL");
    if (r.status !== 0 || !existsSync(report)) fail(`sample failed: ${r.stderr}`);
    const top = /Sort by top of stack[^\n]*\n([\s\S]*?)\n\n/.exec(readFileSync(report, "utf8"));
    console.log(`${t.id} (call graph in ${report})\n${top?.[1].split("\n").slice(0, 25).join("\n") ?? "no samples"}\n`);
  }
}

function bless(tests) {
  for (const t of tests) {
    const source = readFileSync(t.path, "utf8");
    const reveal = source.replace(/^const clock =[\s\S]*$/m, "Promise.resolve(main()).then((v) => console.log(JSON.stringify(v)));");
    const file = join(BUILD, "bless.js");
    writeFileSync(file, reveal);
    const r = spawnSync(process.execPath, [file], { encoding: "utf8" });
    if (r.status !== 0) fail(`${t.id}: ${r.stderr}`);
    writeFileSync(t.path, source.replace(/^const expected = .*;$/m, () => `const expected = ${r.stdout.trim()};`));
    console.log(t.id, r.stdout.trim());
  }
}

function rerunUnderLock() {
  const script = 'open F, ">>", shift or die; flock F, LOCK_EX or die; exec @ARGV';
  const args = ["-MFcntl=:flock", "-e", "$^F = 100; " + script, join(CACHE, "bench.lock"), process.execPath, ...process.argv.slice(1)];
  const r = spawnSync("perl", args, { stdio: "inherit", env: { ...process.env, DAY_BENCH_LOCKED: "1" } });
  process.exit(r.status ?? 1);
}

async function main() {
  if (opts.help) return console.log(HELP);
  mkdirSync(BUILD, { recursive: true });
  writeFileSync(join(BUILD, "empty.js"), "");
  const tests = findTests();
  if (!tests.length) fail("no test matches");
  if (opts.list) return console.log(tests.map((t) => t.id).join("\n"));
  if (opts.bless) return bless(tests);
  if (opts.profile) return profile(tests);
  if (!process.env.DAY_BENCH_LOCKED && existsSync(CACHE)) rerunUnderLock();
  const reps = Number(opts.reps ?? (opts.quick ? 2 : 3));

  if (opts.compare) {
    if (positionals.length !== 2) fail("--compare needs two day binaries");
    for (const p of positionals) if (!existsSync(p)) fail(`missing binary ${p}`);
    const engines = positionals.map((p, i) => [i ? "new" : "old", { command: [resolve(p)] }]);
    const { results, seconds } = await measure(engines, tests, reps);
    reportComparison(results, tests, ["old", "new"]);
    console.log(`\nbest of ${reps}, ${seconds.toFixed(0)}s, load ${loadavg()[0].toFixed(1)}`);
    if (opts.json) save({ binaries: positionals, reps, results });
    return;
  }

  let names = opts.all ? Object.keys(ENGINES) : opts.engines.split(",");
  for (const n of names) if (!ENGINES[n]) fail(`unknown engine ${n}; known: ${Object.keys(ENGINES).join(", ")}`);
  const recorded = opts.baseline ? JSON.parse(readFileSync(opts.baseline, "utf8")) : { results: {}, footprints: {} };
  const live = names.filter((n) => n === "day" || !recorded.results[n]);
  for (const n of live) if (!existsSync(ENGINES[n].command[0])) fail(`${n}: missing ${ENGINES[n].command[0]}`);
  if (opts.baseline) names = [...new Set([...names, ...Object.keys(recorded.results)])];

  const { results, seconds } = await measure(live.map((n) => [n, ENGINES[n]]), tests, reps);
  const footprints = { ...recorded.footprints };
  for (const n of live) footprints[n] = await footprint(ENGINES[n]);
  const merged = { ...recorded.results, ...results };
  reportSpeed(merged, tests, names);
  reportFrontier(footprints, merged, tests, names);
  if (opts.rss) reportMemory(merged, tests, names);
  console.log(`\nbest of ${reps}, ${seconds.toFixed(0)}s, load ${loadavg()[0].toFixed(1)}, ${cpus()[0].model}`);
  if (opts.json) {
    const environment = { cpu: cpus()[0].model, os: `${platform()} ${release()}`, date: new Date().toISOString(), node: process.version, reps };
    save({ environment, footprints: Object.fromEntries(live.map((n) => [n, footprints[n]])), results });
  }
}

await main();
