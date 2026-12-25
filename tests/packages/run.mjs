#!/usr/bin/env node
import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, readdirSync, writeFileSync } from "node:fs";
import { createRequire } from "node:module";
import { homedir } from "node:os";
import { dirname, join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";
import { PACKAGES, PROGRAMS, bundle } from "./bundle.mjs";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "../..");
const OUT = join(PACKAGES, "bundles");
const CACHE = process.env.DAY_ENGINES ?? join(homedir(), ".cache/day-engines");
const HELP = `usage: node tests/packages/run.mjs [options] [name ...]

Runs the programs in tests/packages/programs, each bundled with real npm packages into one script,
and compares the output with node. Run tests/packages/fetch.mjs first.

  -d, --day PATH      day binary (default build/day-release)
  -m, --measure       time and peak memory of day, quickjs-ng and node --jitless instead
  -r, --reps N        runs per engine when measuring, best counts (default 3)
  -t, --timeout SEC   limit per run (default 60)
      --full          print whole values instead of hashes, to locate a difference
      --bench DIR     only write the bundles there, as pkg_NAME.js for bench/run.mjs`;

const { values: opts, positionals } = parseArgs({
  allowPositionals: true,
  options: {
    day: { type: "string", short: "d", default: join(ROOT, "build/day-release") },
    measure: { type: "boolean", short: "m" },
    reps: { type: "string", short: "r", default: "3" },
    timeout: { type: "string", short: "t", default: "60" },
    full: { type: "boolean" },
    bench: { type: "string" },
    help: { type: "boolean", short: "h" },
  },
});
if (opts.help) {
  console.log(HELP);
  process.exit();
}
if (!existsSync(join(PACKAGES, "node_modules"))) {
  console.error("run tests/packages/fetch.mjs first");
  process.exit(2);
}

const require = createRequire(join(PACKAGES, "index.js"));
async function toES5(text) {
  const { code } = require("@babel/standalone").transform(text, { presets: [["env", { targets: { ie: "11" }, modules: false }]], sourceType: "script", compact: true });
  return (await require("terser").minify(code, { ecma: 5 })).code;
}

const all = [...readdirSync(PROGRAMS).map((f) => f.slice(0, -3)), "app-es5"].sort();
const names = positionals.length ? positionals : all;
mkdirSync(OUT, { recursive: true });

async function build(name) {
  const es5 = name.endsWith("-es5"), file = join(PROGRAMS, `${name.replace(/-es5$/, "")}.js`);
  const text = bundle(file, { full: opts.full });
  const path = opts.bench ? join(resolve(opts.bench), `pkg_${name.replace(/\W/g, "_")}.js`) : join(OUT, `${name}.js`);
  writeFileSync(path, es5 ? await toES5(text) : text);
  return path;
}

const env = { ...process.env, TZ: "UTC" };
const TIME = process.platform === "darwin" ? ["-l"] : ["-f", "%e real %M maximum resident"];
function run(command, file) {
  const r = spawnSync("/usr/bin/time", [...TIME, ...command, file], { env, encoding: "utf8", timeout: +opts.timeout * 1000, killSignal: "SIGKILL", detached: true, maxBuffer: 1 << 28 });
  if (r.error && r.pid) try { process.kill(-r.pid, "SIGKILL"); } catch {}
  const out = r.stdout ?? "", err = r.stderr ?? "", number = (re) => Number(re.exec(err)?.[1]);
  const ms = /^ms ([\d.]+) load ([\d.]+)$/m.exec(out);
  return {
    out: out.replace(/^ms .*\n/gm, ""), err, code: r.error ? "timeout" : r.status, work: Number(ms?.[1]), load: Number(ms?.[2]),
    real: number(/([\d.]+) real/) * 1000, rss: number(/(\d+)\s+maximum resident/) / (process.platform === "darwin" ? 1048576 : 1024), instructions: number(/(\d+)\s+instructions retired/) / 1e6,
  };
}

const engines = { day: [resolve(opts.day)], ng: [join(CACHE, "quickjs-ng/build/qjs"), "--script", "--stack-size", "8000"], jitless: [process.execPath, "--jitless", "--stack-size=4000"] };
const rows = [];
let failed = 0;
for (const name of names) {
  const file = await build(name);
  if (opts.bench) continue;
  if (opts.measure) {
    const best = {};
    for (let i = 0; i < +opts.reps; i++) for (const e in engines) {
      const r = run(engines[e], file);
      const old = best[e];
      const ok = !Number.isNaN(r.work);
      best[e] = !old ? { ...r, ok } : { ok: ok && old.ok, ...Object.fromEntries(["work", "load", "real", "rss", "instructions"].map((k) => [k, Math.min(old[k], r[k])])) };
    }
    rows.push([name, best]);
    continue;
  }
  const again = join(OUT, `${name}.again`);
  writeFileSync(again, `const text = ${JSON.stringify(readFileSync(file, "utf8"))};\nfor (let i = 0; i < 3; i++) Function(text)();\n`);
  const agree = (a, b) => a.code === 0 && b.code === 0 && a.out === b.out && !/^FAILED/m.test(a.out);
  const node = [process.execPath, "--stack-size=4000"];
  let expected = run(node, file), actual = run(engines.day, file), good = agree(expected, actual);
  if (good) {
    expected = run(node, again);
    actual = run(engines.day, again);
    for (const r of [expected, actual]) r.out = r.out.split("\n").sort().join("\n");
    good = agree(expected, actual);
    if (!good) console.log(`  ${name} is loaded three times`);
  }
  if (!good) failed++;
  console.log(`${good ? "ok  " : "FAIL"} ${name.padEnd(12)} ${actual.real.toFixed(0)} ms, ${actual.rss.toFixed(0)} MB`);
  if (good) continue;
  if (/^FAILED/m.test(expected.out) || expected.code !== 0) console.log("  node: " + (expected.out.match(/^FAILED.*/m)?.[0] ?? expected.err.slice(0, 600)));
  writeFileSync(join(OUT, `${name}.expected`), expected.out);
  writeFileSync(join(OUT, `${name}.actual`), actual.out);
  const a = expected.out.split("\n"), b = actual.out.split("\n"), i = a.findIndex((l, j) => l !== b[j]);
  if (i >= 0) console.log(`  line ${i + 1}\n    expected ${a[i]?.slice(0, 300)}\n    actual   ${b[i]?.slice(0, 300)}`);
  if (actual.code !== 0) console.log(`  exit ${actual.code}: ${actual.err.split("\n").slice(0, 6).join("\n    ").slice(0, 900)}`);
  if (/^FAILED/m.test(actual.out)) console.log("  " + actual.out.slice(actual.out.search(/^FAILED/m)).split("\n").slice(0, 10).join("\n    ").slice(0, 1200));
}

if (opts.measure) {
  const f = (x, d = 0) => (Number.isNaN(x) ? "-" : x.toFixed(d));
  const table = [["program", "real ms: day", "ng", "jitless", "ng/day", "jitless/day", "script ms: day", "ng", "ng/day", "instr M: day", "ng", "ng/day", "peak MB: day", "ng", "jitless", "day/ng"]];
  for (const [name, { day, ng, jitless: v }] of rows) table.push([name + (day.ok ? "" : " FAILED") + (ng.ok ? "" : " (ng failed)"), f(day.real), f(ng.real), f(v.real), f(ng.real / day.real, 2), f(v.real / day.real, 2), f(day.work), f(ng.work), f(ng.work / day.work, 2), f(day.instructions), f(ng.instructions), f(ng.instructions / day.instructions, 2), f(day.rss), f(ng.rss), f(v.rss), f(day.rss / ng.rss, 2)]);
  const widths = table[0].map((_, i) => Math.max(...table.map((r) => r[i].length)));
  for (const r of table) console.log(r.map((c, i) => (i ? c.padStart(widths[i]) : c.padEnd(widths[i]))).join("  "));
} else if (!opts.bench) console.log(`${names.length - failed} / ${names.length} programs match node (${relative(process.cwd(), opts.day)})`);
process.exitCode = failed ? 1 : 0;
