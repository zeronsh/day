#!/usr/bin/env node
import { spawn } from "node:child_process";
import { mkdirSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "../..");
const HELP = `usage: node tests/fuzz/agents.mjs [options]

Random Atomics.wait, waitAsync, notify and lock programs over several $262.agent threads. Every wake that
notify reports has to be one "ok" of a waiter, a counter behind a lock has to add up, and a waiter on a
buffer nobody else has must time out. Failures are kept in build/fuzz/.

  -d, --day PATH     day binary (default build/day-release)
  -s, --seed N       first seed (default 1)
  -t, --time SEC     run this long (default 50)
  -j, --jobs N       parallel programs (default 2)
      --timeout SEC  limit per program (default 30)
      --emit         print the program of -s and exit`;
const { values: opts } = parseArgs({ options: {
  day: { type: "string", short: "d", default: join(ROOT, "build/day-release") }, seed: { type: "string", short: "s", default: "1" },
  time: { type: "string", short: "t", default: "50" }, jobs: { type: "string", short: "j", default: "2" }, timeout: { type: "string", default: "30" },
  emit: { type: "boolean" }, help: { type: "boolean", short: "h" },
} });
if (opts.help) { console.log(HELP); process.exit(); }

function random(seed) {
  let x = (seed * 0x9e3779b1) >>> 0 || 1;
  const next = (n) => { x ^= x << 13; x ^= x >>> 17; x ^= x << 5; return (x >>> 0) % n; };
  for (let i = 0; i < 8; i++) next(2);
  return next;
}

function run(sab, ops, loops) {
  const a = new Int32Array(sab), b = new BigInt64Array(sab, 128, 4), pending = [], sums = { ok: 0, woken: 0, wrong: 0 };
  const count = (r) => { if (r === "ok") sums.ok++; else if (r !== "timed-out" && r !== "not-equal") sums.wrong++; };
  const notify = (t, i, n) => { sums.woken += Atomics.notify(t, i, n); };
  const lock = () => {
    let c = Atomics.compareExchange(a, 8, 0, 1);
    while (c !== 0) {
      if (c === 2 || Atomics.compareExchange(a, 8, 1, 2) !== 0) count(Atomics.wait(a, 8, 2));
      c = Atomics.compareExchange(a, 8, 0, 2);
    }
  };
  const unlock = () => { if (Atomics.sub(a, 8, 1) !== 1) { Atomics.store(a, 8, 0); notify(a, 8, 1); } };
  for (const [op, i, v, t] of ops) {
    if (op === "wait") count(Atomics.wait(a, i, v, t));
    else if (op === "wait64") count(Atomics.wait(b, i, BigInt(v), t));
    else if (op === "async" || op === "async64") {
      const w = op === "async" ? Atomics.waitAsync(a, i, v, t) : Atomics.waitAsync(b, i, BigInt(v), t);
      if (w.async) pending.push(w.value.then(count)); else count(w.value);
    } else if (op === "notify") notify(a, i, v ? undefined : 1);
    else if (op === "notify64") notify(b, i, v ? undefined : 1);
    else if (op === "store") Atomics.store(a, i, v);
    else if (op === "add") { Atomics.add(a, i, 1); notify(a, i); }
    else if (op === "lock") for (let k = 0; k < loops; k++) { lock(); a[9] = a[9] + 1; unlock(); }
    else if (op === "own") {
      const own = new Int32Array(new SharedArrayBuffer(16 << i));
      const w = Atomics.waitAsync(own, 0, 0, t);
      if (w.async) pending.push(w.value.then((r) => { if (r !== "timed-out") sums.wrong++; }));
    } else if (op === "wake") {
      const own = new Int32Array(new SharedArrayBuffer(16 << i)), w = Atomics.waitAsync(own, 0, 0);
      pending.push(w.value.then((r) => { if (r !== "ok") sums.wrong++; }));
      if (Atomics.notify(own, 0) !== 1) sums.wrong++;
    } else if (op === "churn") { let l = []; for (let k = 0; k < 3000; k++) l.push(new Int32Array(new SharedArrayBuffer(16 << i)), { k }); if (l[2].length !== 4 << i) sums.wrong++; }
    else if (op === "pass") Promise.resolve().then(() => notify(a, i));
  }
  return Promise.all(pending).then(() => sums);
}

function program(seed) {
  const next = random(seed), agents = 1 + next(4), loops = 1 + next(300);
  const kinds = ["wait", "wait", "wait64", "async", "async", "async64", "notify", "notify", "notify", "notify64", "store", "add", "lock", "own", "wake", "churn", "pass"];
  const list = () => Array.from({ length: 5 + next(40) }, () => [kinds[next(kinds.length)], next(4), next(3) ? 0 : 1, next(2) ? next(8) / 4 : 5 + next(25)]);
  const all = Array.from({ length: agents + 1 }, list), locks = all.flat().filter((o) => o[0] === "lock").length;
  return `const run = ${run};
const all = ${JSON.stringify(all)};
for (let i = 1; i <= ${agents}; i++) $262.agent.start("const run = " + run + "; $262.agent.receiveBroadcast(sab => { run(sab, " + JSON.stringify(all[i]) + ", ${loops}).then(s => $262.agent.report(JSON.stringify(s)), e => $262.agent.report(String(e))) })");
const sab = new SharedArrayBuffer(256);
$262.agent.broadcast(sab);
run(sab, all[0], ${loops}).then(total => {
  for (let left = ${agents}; left > 0;) {
    const text = $262.agent.getReport();
    if (text === null) { $262.agent.sleep(1); continue }
    const s = JSON.parse(text);
    for (const k in total) total[k] += s[k];
    left--;
  }
  const counter = new Int32Array(sab)[9];
  if (total.ok !== total.woken || total.wrong || counter !== ${locks * loops}) throw new Error(JSON.stringify(total) + " counter " + counter + " of ${locks * loops}");
});
`;
}
if (opts.emit) { process.stdout.write(program(+opts.seed)); process.exit(); }

const OUT = join(ROOT, "build/fuzz");
mkdirSync(OUT, { recursive: true });
const until = Date.now() + opts.time * 1000;
let seed = +opts.seed, ran = 0, failed = 0;
async function worker() {
  while (Date.now() < until) {
    const n = seed++, file = join(OUT, `agents-${process.pid}-${n}.js`);
    writeFileSync(file, program(n));
    const output = await new Promise((done) => {
      const child = spawn(resolve(opts.day), ["--test262"], { stdio: ["pipe", "pipe", "pipe"] });
      let text = "";
      child.stdout.on("data", (d) => { text += d; });
      child.stderr.on("data", (d) => { text += d; });
      child.on("close", () => done(text));
      child.stdin.end(`${opts.timeout}\tsloppy\t${file}\n`);
    });
    ran++;
    if (output.trim() === "\x1eexit 0") { rmSync(file); continue; }
    failed++;
    console.log(`seed ${n}: ${JSON.stringify(output.slice(0, 1500))}\n  ${file}`);
  }
}
await Promise.all(Array.from({ length: +opts.jobs }, worker));
console.log(`${ran} programs, ${failed} failed`);
process.exit(failed ? 1 : 0);
