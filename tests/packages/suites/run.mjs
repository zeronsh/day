#!/usr/bin/env node
import { spawn, spawnSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { availableParallelism, homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";
import { deps, date, suites } from "./list.mjs";

const HERE = dirname(fileURLToPath(import.meta.url)), ROOT = join(HERE, "../../..");
const HELP = `usage: node tests/packages/suites/run.mjs [options] [suite ...]

Runs the test suites of real packages, fetched at pinned commits. Each suite is recorded once in node
into one script that carries its files and a small host, then runs in node and in day; every test must
end the same way in both, with the same number of assertions.

  -d, --day PATH     day binary (default build/day-release)
  -j, --jobs N       parallel runs (default: number of cores)
  -t, --timeout SEC  limit per run (default 60)
  -v, --verbose      list every difference, not only the first five of each suite
  -r, --record       record again even if a bundle exists
      --args ARGS    extra arguments for day, separated by spaces
      --stacks       record with stack traces of failures
      --trace        also compare the primitive values given to assertions
      --messages     also compare the messages of failing tests
      --list         print the suites
Sources and bundles live in $DAY_SUITES (default ~/.cache/day-suites).`;
const { values: opts, positionals } = parseArgs({
  allowPositionals: true,
  options: {
    day: { type: "string", short: "d", default: join(ROOT, "build/day-release") }, jobs: { type: "string", short: "j", default: String(availableParallelism()) },
    timeout: { type: "string", short: "t", default: "60" }, verbose: { type: "boolean", short: "v" }, record: { type: "boolean", short: "r" }, args: { type: "string", default: "" },
    stacks: { type: "boolean" }, trace: { type: "boolean" }, messages: { type: "boolean" }, list: { type: "boolean" }, help: { type: "boolean", short: "h" },
  },
});
if (opts.help) { console.log(HELP); process.exit(); }
const names = positionals.length ? positionals : Object.keys(suites);
if (opts.list) { console.log(names.join("\n")); process.exit(); }
for (const n of names) if (!suites[n]) { console.error(`no suite ${n}`); process.exit(2); }

const CACHE = process.env.DAY_SUITES ?? join(homedir(), ".cache/day-suites"), OUT = join(CACHE, "bundles");
mkdirSync(OUT, { recursive: true });

function start(command, args, { env, timeout = 110, ...rest } = {}) {
  return new Promise((done) => {
    const p = spawn(command, args, { env: { ...process.env, ...env }, stdio: ["ignore", "pipe", "pipe"], ...rest }), out = [], err = [];
    const began = performance.now(), timer = setTimeout(() => p.kill("SIGKILL"), timeout * 1000);
    p.stdout.on("data", (b) => out.push(b));
    p.stderr.on("data", (b) => err.push(b));
    p.on("close", (code, signal) => { clearTimeout(timer); done({ code: signal ?? code, out: Buffer.concat(out).toString(), err: Buffer.concat(err).toString(), ms: performance.now() - began }); });
  });
}
async function pool(items, jobs, f) {
  const it = items.entries();
  await Promise.all(Array.from({ length: Math.min(jobs, items.length) }, async () => { for (const [i, x] of it) await f(x, i); }));
}

const manifest = JSON.stringify({ private: true, dependencies: deps }, null, 1), installed = join(CACHE, "deps/package.json");
if (!existsSync(installed) || readFileSync(installed, "utf8") !== manifest || !existsSync(join(CACHE, "deps/.ok"))) {
  mkdirSync(join(CACHE, "deps"), { recursive: true });
  rmSync(join(CACHE, "deps/.ok"), { force: true });
  writeFileSync(installed, manifest);
  const r = spawnSync("npm", ["install", "--no-audit", "--no-fund", "--ignore-scripts", "--legacy-peer-deps", "--before", date, "--loglevel", "error"], { cwd: join(CACHE, "deps"), stdio: "inherit" });
  if (r.status !== 0) process.exit(2);
  writeFileSync(join(CACHE, "deps/.ok"), "");
}
await pool(names, 8, async (name) => {
  await checkout(name, join(CACHE, "src", name), suites[name]);
  for (const [path, [repo, commit]] of Object.entries(suites[name].modules ?? {})) await checkout(`${name}/${path}`, join(CACHE, "src", name, path), { repo, commit });
});
async function checkout(name, dir, { repo, commit, sparse }) {
  const ok = join(dir, ".ok");
  if (existsSync(ok) && [commit, ""].includes(readFileSync(ok, "utf8"))) return;
  mkdirSync(dir, { recursive: true });
  const git = async (...a) => { const r = await start("git", ["-C", dir, ...a]); if (r.code !== 0) throw new Error(`${name}: ${r.err}`); };
  await git("init", "-q", ".");
  if (sparse) {
    await git("remote", "add", "origin", `https://github.com/${repo}`);
    await git("sparse-checkout", "set", "--no-cone", ...sparse);
  }
  await git("fetch", "-q", "--depth", "1", ...(sparse ? ["--filter=blob:none", "origin"] : [`https://github.com/${repo}`]), commit);
  await git("checkout", "-q", "-f", "FETCH_HEAD");
  writeFileSync(ok, commit);
}

const jobs = names.flatMap((name) => { const n = suites[name].shards ?? 1, zones = [suites[name].tz ?? "UTC"].flat(); return Array.from({ length: n }, (_, i) => zones.map((tz) => ({ name, i, n, tz }))).flat(); });
const label = (j) => j.name + (j.n > 1 ? `.${j.i + 1}` : "") + ([suites[j.name].tz].flat().length > 1 ? `@${j.tz.replace(/\W/g, "_")}` : "");
const parse = (text) => {
  const tests = [], seen = new Map();
  let time = NaN, done = false;
  for (const line of text.split("\n")) {
    const [status, count, trace, name, message] = line.split("\t");
    if (status === "time") time = +count;
    else if (status === "done") done = true;
    else if (/^(ok|fail|skip)$/.test(status)) { const k = seen.get(name) ?? 0; seen.set(name, k + 1); tests.push({ key: k ? `${name} #${k + 1}` : name, status, count, trace, message }); }
    else if (/^(load|crash|uncaught)$/.test(status)) tests.push({ key: `${status} ${count}`, status, count: "0", message: trace });
  }
  return { tests, time, done };
};

const recorded = new Map();
const extra = JSON.stringify({ stacks: opts.stacks, trace: opts.trace });
const totals = {};
const split = (diffs, known = {}) => { const names = Object.keys(known), hit = (d) => names.some((n) => d.includes(n)); return [diffs.filter((d) => !hit(d)), diffs.filter(hit)]; };
let bad = 0;
function report({ id, note, result: r }) {
  if (note) { bad++; console.log(`FAIL ${id}: ${note}`); return; }
  for (const k of ["total", "ok", "assertions", "reference"]) totals[k] = (totals[k] ?? 0) + r[k];
  totals.diffs = (totals.diffs ?? 0) + r.diffs.length;
  totals.known = (totals.known ?? 0) + r.known.length;
  if (r.diffs.length) bad++;
  console.log(`${r.diffs.length ? "FAIL" : "ok  "} ${id.padEnd(18)} ${String(r.total).padStart(6)} tests ${String(r.ok).padStart(6)} pass in node ${String(r.reference).padStart(5)} fail in node ${String(r.assertions).padStart(8)} assertions ${String(r.diffs.length).padStart(5)} differ ${r.known.length ? `(+${r.known.length} known) ` : ""} node ${r.node} ms  day ${r.day} ms`);
  for (const d of opts.verbose ? r.diffs : r.diffs.slice(0, 5)) console.log(`      ${d}`);
}
await pool(jobs, +opts.jobs, async (job) => { await compare(job); report(job); });
async function compare(job) {
  const id = label(job), suite = suites[job.name], bundle = join(OUT, `${suite.intl ? id : job.name + (job.n > 1 ? `.${job.i + 1}` : "")}.js`), limit = suite.limit ?? +opts.timeout, env = { TZ: job.tz };
  job.id = id;
  if (opts.record || opts.stacks || opts.trace || !existsSync(bundle)) {
    if (!recorded.has(bundle)) recorded.set(bundle, start(process.execPath, ["--stack-size=3900", "--max-old-space-size=4000", join(HERE, "record.mjs"), CACHE, job.name, `${job.i}/${job.n}`, bundle, extra], { env, timeout: 280 }));
    const r = await recorded.get(bundle);
    if (r.code !== 0) { job.note = `cannot record: ${(r.err || r.out).slice(0, 1500)}`; return; }
  }
  const [node, day] = [await start(process.execPath, ["--stack-size=3900", join(HERE, "reference.mjs"), bundle], { env, timeout: limit }), await start(resolve(opts.day), ["--ignore-rejections", ...opts.args.split(" ").filter(Boolean), bundle], { env, timeout: limit })];
  writeFileSync(join(OUT, `${id}.expected`), node.out + node.err);
  writeFileSync(join(OUT, `${id}.actual`), day.out + day.err);
  const a = parse(node.out), b = parse(day.out), other = new Map(b.tests.map((t) => [t.key, t]));
  job.result = { total: a.tests.length, ok: a.tests.filter((t) => t.status === "ok").length, assertions: a.tests.reduce((n, t) => n + +t.count, 0), reference: a.tests.filter((t) => t.status === "fail" || t.status === "load").length, node: a.time, day: b.time, diffs: [] };
  const diff = (s) => job.result.diffs.push(s);
  if (!a.done) diff(`node did not finish (${node.code}): ${node.err.slice(0, 400)}`);
  for (const t of a.tests) {
    const u = other.get(t.key);
    other.delete(t.key);
    if (!u) { if (b.done) diff(`missing: ${t.key}`); } else if (u.status !== t.status) diff(`${t.key}: node ${t.status}, day ${u.status} ${u.message ?? t.message ?? ""}`);
    else if (suite.counts !== false && u.count !== t.count) diff(`${t.key}: ${t.count} assertions in node, ${u.count} in day`);
    else if (u.trace !== t.trace) diff(`${t.key}: values differ`);
    else if (opts.messages && u.message !== t.message) diff(`${t.key}: messages differ\n      node ${t.message}\n      day  ${u.message}`);
  }
  for (const [k, u] of other) (u.status === "load" ? (s) => job.result.diffs.unshift(s) : diff)(`only in day: ${k} ${u.message ?? ""}`);
  [job.result.diffs, job.result.known] = split(job.result.diffs, suite.known);
  if (!b.done) diff(`day did not finish (${day.code}) after ${b.tests.length} of ${a.tests.length} tests, last ${b.tests.at(-1)?.key}: ${day.err.slice(0, 400)}`);
}

console.log(`${jobs.length - bad} / ${jobs.length} bundles agree with node: ${totals.total} tests, ${totals.ok} pass in node, ${totals.assertions} counted assertions, ${totals.diffs} differences, ${totals.known} known`);
process.exitCode = bad ? 1 : 0;
