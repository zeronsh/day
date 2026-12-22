#!/usr/bin/env node
import { spawn, spawnSync } from "node:child_process";
import { closeSync, mkdirSync, openSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { basename, dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = dirname(HERE);
const WORK = join(ROOT, "build/pauses");
const KINDS = ["objects", "linked", "strings", "maps", "bigmap", "closures", "arrays", "table"];
const HELP = `usage: node bench/pauses.mjs [options] [day binary...]

Builds a heap of a given size, then replaces parts of it while making garbage, and prints how long
the collector stopped the program: stops, median, 99th percentile and longest in ms, collector and
run time in ms, peak memory in MB. The binaries need -define:DAY_GC_LOG=true.

  -k, --kinds LIST   ${KINDS.join(",")} (default: all)
  -s, --sizes LIST   live megabytes (default 0.1,1,10,100)
  -j, --jobs N       runs at once (default 1)
  -f, --file PATH    run this program instead, repeatable
      --build PATH   build the working tree with the log into PATH and measure it`;
const { values: opts, positionals: binaries } = parseArgs({
  allowPositionals: true,
  options: {
    kinds: { type: "string", short: "k", default: KINDS.join(",") },
    sizes: { type: "string", short: "s", default: "0.1,1,10,100" },
    jobs: { type: "string", short: "j", default: "1" },
    file: { type: "string", short: "f", multiple: true, default: [] },
    build: { type: "string" },
    help: { type: "boolean", short: "h" },
  },
});
if (opts.help) {
  console.log(HELP);
  process.exit(0);
}
mkdirSync(WORK, { recursive: true });
if (opts.build) {
  const flags = ["-o:size", "-no-bounds-check", "-disable-assert", "-no-type-assert", "-microarch:native", "-define:DAY_GC_LOG=true"];
  if (spawnSync("odin", ["build", "cmd/day", "-out:" + resolve(opts.build), ...flags], { cwd: ROOT, stdio: "inherit" }).status !== 0) process.exit(1);
  binaries.push(opts.build);
}
if (!binaries.length) binaries.push(join(ROOT, "build/day-pauses"));

const tests = opts.file.map((path) => ({ name: basename(path), path }));
if (!tests.length) {
  const source = readFileSync(join(HERE, "pauses/churn.js"), "utf8");
  for (const size of opts.sizes.split(",")) {
    for (const kind of opts.kinds.split(",")) {
      const path = join(WORK, `${kind}-${size}.js`);
      writeFileSync(path, `const KIND = "${kind}", MB = ${size};\n${source}`);
      tests.push({ name: `${kind} ${size}`, path });
    }
  }
}

const MAC = process.platform === "darwin";

function macUsage(text) {
  const times = /([\d.]+) real\s+([\d.]+) user\s+([\d.]+) sys/.exec(text);
  const size = /(\d+)\s+maximum resident set size/.exec(text);
  return times && size ? [text, Number(size[1]) / 1024, times[2], times[3]] : null;
}

function run(binary, test, id) {
  return new Promise((done) => {
    const log = join(WORK, `log-${process.pid}-${id}`);
    const fd = openSync(log, "w");
    const child = spawn("/usr/bin/time", [...(MAC ? ["-l"] : ["-f", "%M %U %S"]), resolve(binary), test.path], { stdio: ["ignore", "pipe", "pipe", fd], timeout: 60000 });
    closeSync(fd);
    let out = "", err = "";
    child.stdout.on("data", (d) => (out += d));
    child.stderr.on("data", (d) => (err += d));
    child.on("close", (code) => {
      const bytes = readFileSync(log);
      rmSync(log);
      const words = new BigUint64Array(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength));
      const pauses = [];
      for (let i = 0; i + 2 < words.length; i += 3) pauses.push(Number(words[i + 1]) / 1e6);
      const usage = MAC ? macUsage(err) : /^(\d+) ([\d.]+) ([\d.]+)$/m.exec(err);
      if (code !== 0 || !usage) return done({ error: (err + out).trim().split("\n")[0].slice(0, 100) });
      const sorted = pauses.slice().sort((a, b) => a - b);
      const at = (q) => sorted[Math.min(sorted.length - 1, Math.floor(q * sorted.length))] ?? 0;
      done({ n: sorted.length, p50: at(0.5), p99: at(0.99), max: at(1), gc: pauses.reduce((a, x) => a + x, 0), cpu: (Number(usage[2]) + Number(usage[3])) * 1000, rss: Number(usage[1]) / 1024 });
    });
  });
}

const cells = tests.flatMap((test) => binaries.map((binary) => ({ test, binary })));
const results = new Array(cells.length);
let next = 0, shown = 0;
const wide = Math.max(12, ...tests.map((t) => t.name.length));
console.log(`${"".padEnd(wide)} ${"stops".padStart(7)} ${"p50".padStart(7)} ${"p99".padStart(7)} ${"max".padStart(7)} ${"gc ms".padStart(7)} ${"cpu ms".padStart(7)} ${"MB".padStart(7)}`);
await Promise.all(Array.from({ length: Number(opts.jobs) }, async () => {
  while (next < cells.length) {
    const i = next++;
    results[i] = await run(cells[i].binary, cells[i].test, i);
    for (; shown < cells.length && results[shown]; shown++) {
      const r = results[shown], { test, binary } = cells[shown];
      const name = shown % binaries.length ? "" : test.name;
      const numbers = r.error ? r.error : [r.n, r.p50.toFixed(2), r.p99.toFixed(2), r.max.toFixed(2), r.gc.toFixed(0), r.cpu.toFixed(0), r.rss.toFixed(1)].map((x) => String(x).padStart(7)).join(" ");
      console.log(`${name.padEnd(wide)} ${numbers}${binaries.length > 1 ? "  " + basename(binary) : ""}`);
    }
  }
}));
