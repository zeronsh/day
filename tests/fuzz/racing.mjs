#!/usr/bin/env node
import { spawn } from "node:child_process";
import { mkdirSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "../..");
const HELP = `usage: node tests/fuzz/racing.mjs [options]

Agents write a SharedArrayBuffer without any order while others read, sort, search, copy and print it. Whatever
the bytes are, an element has to be a number of its type, a text has to be made of its letters, and nothing may crash.
Failures are kept in build/fuzz/.

  -d, --day PATH     day binary (default build/day-release)
  -s, --seed N       first seed (default 1)
  -t, --time SEC     run this long (default 50)
  -j, --jobs N       parallel programs (default 2)
      --emit         print the program of -s and exit`;
const { values: opts } = parseArgs({ options: {
  day: { type: "string", short: "d", default: join(ROOT, "build/day-release") }, seed: { type: "string", short: "s", default: "1" },
  time: { type: "string", short: "t", default: "50" }, jobs: { type: "string", short: "j", default: "2" },
  emit: { type: "boolean" }, help: { type: "boolean", short: "h" },
} });
if (opts.help) { console.log(HELP); process.exit(); }

function randomly(seed) {
  let x = (seed * 0x9e3779b1) >>> 0 || 1;
  const next = (n) => { x ^= x << 13; x ^= x >>> 17; x ^= x << 5; return (x >>> 0) % n; };
  for (let i = 0; i < 8; i++) next(2);
  return next;
}

function disturb(sab, seed) {
  const random = randomly(seed), words = new BigUint64Array(sab), bytes = new Uint8Array(sab), flag = new Int32Array(sab, 0, 1);
  const hard = [0xffffffffffffffffn, 0xfff8000000000001n, 0x7ff0000000000001n, 0xfffe000012345678n, 0x0000700000001000n, 0n, 0x8000000000000000n, 0x7fffffffffffffffn];
  const from = 1, n = words.length - 1;
  while (Atomics.load(flag, 0) === 0) {
    const way = random(6), a = hard[random(8)], b = hard[random(8)];
    if (way === 0) for (let i = from; i <= n; i++) words[i] = i & 1 ? a : b;
    else if (way === 1) words.fill(a, from);
    else if (way === 2) for (let i = 8; i < bytes.length; i++) bytes[i] = i * 7 + way;
    else if (way === 3) words.subarray(from).sort();
    else if (way === 4) words.subarray(from).reverse();
    else for (let i = 0; i < 500; i++) words[from + random(n)] = a;
  }
}

function look(sab, seed, millis, now) {
  const random = randomly(seed), kinds = [Int8Array, Uint8Array, Uint8ClampedArray, Int16Array, Uint16Array, Int32Array, Uint32Array, Float32Array, Float64Array, BigInt64Array, BigUint64Array];
  if (typeof Float16Array === "function") kinds.push(Float16Array);
  const sound = (kind, v) => {
    const big = kind === BigInt64Array || kind === BigUint64Array;
    if (typeof v !== (big ? "bigint" : "number")) throw new Error(`${kind.name} held a ${typeof v}`);
    if (v === v && new kind([v])[0] !== v) throw new Error(`${kind.name} held ${v}`);
  };
  const all = (kind, list) => { for (let i = 0; i < list.length; i++) sound(kind, list[i]); };
  const lettered = (text, letters) => { if (!letters.test(text)) throw new Error("a text of other letters: " + text.slice(0, 80)); };
  const end = now() + millis;
  let runs = 0;
  while (now() < end) {
    const kind = kinds[random(kinds.length)], room = (sab.byteLength - 8) / kind.BYTES_PER_ELEMENT;
    const n = 1 + random(random(3) ? Math.min(200, room) : room), at = random(room - n + 1);
    const view = new kind(sab, 8 + at * kind.BYTES_PER_ELEMENT, n), own = new kind(n), big = own[0] === 0n;
    const less = (a, b) => (a < b ? -1 : a > b ? 1 : 0);
    const ways = [
      () => all(kind, view), () => all(kind, [...view]), () => all(kind, Array.from(view)), () => all(kind, view.slice()),
      () => { view.sort(); }, () => all(kind, view.toSorted()), () => all(kind, view.toSorted(less)), () => { view.sort(less); },
      () => all(kind, view.toReversed()), () => { view.reverse(); view.copyWithin(random(n), random(n)); },
      () => { own.set(view); all(kind, own); view.set(own); }, () => all(kind, new kind(view)),
      () => { if (!big) all(Float64Array, new Float64Array(view)); }, () => { if (!big) all(Uint8Array, Uint8Array.from(view)); },
      () => { const i = view.indexOf(view[random(n)]); if (i < -1 || i >= n) throw new Error("found at " + i); },
      () => { view.includes(NaN); view.lastIndexOf(view[0]); view.find((x) => x === 1); },
      () => lettered(view.join(), /^[-+.,\dnNaIfity e]*$/), () => { view.fill(view[random(n)]); },
      () => { const s = new Set(view), m = new Map([...view].map((v) => [v, 1])); if (s.size > n || m.size > n) throw new Error("more than there is"); },
      () => all(kind, view.map((x) => x)), () => { const f = view.filter(() => true); all(kind, f); if (f.length !== n) throw new Error("filtered " + f.length); },
      () => { const bytes = new Uint8Array(view.buffer, view.byteOffset, view.byteLength); lettered(bytes.toHex(), /^[0-9a-f]+$/); lettered(bytes.toBase64(), /^[\w+/]+={0,2}$/); },
      () => { new Uint8Array(view.buffer, view.byteOffset, view.byteLength).setFromHex("00ff7f80".repeat(random(20))); },
      () => { if (kind === Uint16Array || kind === Uint8Array) { const s = String.fromCharCode.apply(null, view.subarray(0, 5000)); if (s.length !== Math.min(n, 5000)) throw new Error("a text of " + s.length); for (const c of s) s.indexOf(c); `${s}${s}`.normalize(); } },
      () => { const d = new DataView(sab, 8), i = random(sab.byteLength - 16); sound(Float64Array, d.getFloat64(i, !!random(2))); sound(BigInt64Array, d.getBigInt64(i)); sound(Uint32Array, d.getUint32(i)); d.setFloat64(i, d.getFloat64(i)); },
      () => { if (!big) { const m = Math.max(...view.subarray(0, 1000)); if (typeof m !== "number") throw new Error("the greatest is " + m); JSON.stringify(view); } },
      () => { if (!/Float|Clamped/.test(kind.name)) { sound(kind, Atomics.add(view, 0, view[0])); sound(kind, Atomics.compareExchange(view, 0, view[0], view[n - 1])); } },
    ];
    ways[random(ways.length)]();
    runs++;
  }
  return runs;
}

const crowd = `${randomly}\n${disturb}\n${look}\n`;
const program = (seed) => {
  const random = randomly(seed), words = [65, 512, 4096][random(3)], disturbing = 1 + random(2), looking = 1 + random(2);
  const agent = (body) => `$262.agent.start(${JSON.stringify(`${crowd}\n$262.agent.receiveBroadcast((sab) => { let told; try { told = "ok " + (${body}) } catch (e) { told = "wrong " + e.stack } $262.agent.report(told); $262.agent.leaving(); })`)});\n`;
  let text = `${crowd}\nconst sab = new SharedArrayBuffer(${words * 8});\n`;
  for (let i = 0; i < disturbing; i++) text += agent(`disturb(sab, ${seed * 10 + i})`);
  for (let i = 0; i < looking; i++) text += agent(`look(sab, ${seed * 10 + 5 + i}, 1200, $262.agent.monotonicNow)`);
  return `${text}$262.agent.broadcast(sab);
const told = []; let own;
try { own = "ok " + look(sab, ${seed * 10 + 9}, 1200, $262.agent.monotonicNow) } catch (e) { own = "wrong " + e.stack }
const next = () => { for (;;) { const r = $262.agent.getReport(); if (r !== null) return r; $262.agent.sleep(1); } };
for (let i = 0; i < ${looking}; i++) told.push(next());
Atomics.store(new Int32Array(sab, 0, 1), 0, 1);
for (let i = 0; i < ${disturbing}; i++) told.push(next());
const wrong = [own, ...told].filter((r) => !r.startsWith("ok"));
if (wrong.length) throw new Error(wrong.join("\\n"));
`;
};
if (opts.emit) { console.log(program(+opts.seed)); process.exit(); }

const OUT = join(ROOT, "build/fuzz");
mkdirSync(OUT, { recursive: true });
const until = Date.now() + opts.time * 1000;
let seed = +opts.seed, ran = 0, failed = 0;
async function worker() {
  while (Date.now() < until) {
    const n = seed++, file = join(OUT, `racing-${process.pid}-${n}.js`);
    writeFileSync(file, program(n));
    const output = await new Promise((done) => {
      const child = spawn(resolve(opts.day), ["--test262"], { stdio: ["pipe", "pipe", "pipe"] });
      let text = "";
      child.stdout.on("data", (d) => { text += d; });
      child.stderr.on("data", (d) => { text += d; });
      child.on("close", () => done(text));
      child.stdin.end(`30\tsloppy\t${file}\n`);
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
