import { execFile } from "node:child_process";
import { mkdtempSync, readFileSync, readdirSync, rmSync, statSync, writeFileSync } from "node:fs";
import { availableParallelism, tmpdir } from "node:os";
import { join } from "node:path";
import { NODE_DECIDES, REFERENCE } from "./reference.mjs";

const [day = "build/day-release", count = "1500", seed = "1"] = process.argv.slice(2);
const folder = "/usr/share/zoneinfo";
const scratch = mkdtempSync(join(tmpdir(), "day-dates-"));

let state = BigInt(seed) * 0x9e3779b97f4a7c15n;
const random = () => {
  state = BigInt.asUintN(64, state + 0x9e3779b97f4a7c15n);
  let z = state;
  z = BigInt.asUintN(64, (z ^ (z >> 30n)) * 0xbf58476d1ce4e5b9n);
  z = BigInt.asUintN(64, (z ^ (z >> 27n)) * 0x94d049bb133111ebn);
  return Number((z ^ (z >> 31n)) >> 11n) / 2 ** 53;
};
const between = (low, high) => Math.floor(low + random() * (high - low));
const pick = (list) => list[between(0, list.length)];

const zonesIn = (path, name = "") =>
  readdirSync(path).flatMap((entry) => {
    const at = join(path, entry);
    if (statSync(at).isDirectory()) return zonesIn(at, `${name}${entry}/`);
    return readFileSync(at).subarray(0, 4).toString("latin1") === "TZif" ? [name + entry] : [];
  });

const changesOf = (zone) => {
  const bytes = readFileSync(join(folder, zone));
  const count = (at, i) => bytes.readUInt32BE(at + 20 + i * 4);
  const start = 44 + count(0, 3) * 5 + count(0, 4) * 6 + count(0, 5) + count(0, 2) * 8 + count(0, 1) + count(0, 0);
  return Array.from({ length: count(start, 3) }, (_, i) => Number(bytes.readBigInt64BE(start + 44 + i * 8)) * 1000);
};

const timesFor = (changes) => {
  const near = [0, 1, -1, 1000, -1000, 3599999, 3600000, 7200000, -3600000, 86400000, -86400000];
  const times = [0, -1, 8.64e15, -8.64e15, 8.64e15 + 1, NaN, 8.64e15 - 1, -8.64e15 + 1];
  for (const change of changes) if (Math.abs(change) < 8e15) for (const away of near) times.push(change + away);
  for (let i = 0; i < Number(count); i++) {
    times.push(between(-8.64e15, 8.64e15), between(-6e12, -1.5e12), between(2.1e12, 9e12), between(-2e12, 4e12));
    const year = between(1850, 2500);
    times.push(Date.UTC(year, pick([2, 3, 8, 9, 10]), between(1, 31), between(0, 24), between(0, 60)));
  }
  return NODE_DECIDES ? times.filter((t) => t > 946e9 && t < 1609e9) : times;
};

const MONTHS = ["Jan", "feb", "MARCH", "Apr", "May", "Jun", "jul", "Aug", "Sept", "Oct", "Nov", "December"];
const two = (n) => String(n).padStart(2, "0");
const textsFor = () => {
  const texts = ["", " ", "z", "Z", "+", "-", "(", "2020", "2020-", "2020-02", "2020-02-30", "-000000", "+275760-09-13T00:00:00Z", "12", "1 2 3 4", "\u0000", "(a(b)c) 1 2 2003"];
  const ends = ["", "Z", "z", "+01:00", "-0530", "+24:00", " GMT", " UTC+2", " EST", " pdt", "+5", "-123", " (CET)", " GMT+0100 (CET)", "x", " PM", " am"];
  const pieces = ["1", "12", "31", "2020", "99", "-", "+", ":", "/", ".", ",", " ", "T", "Z", "GMT", "Jan", "december", "PM", "am", "(", ")", "00", "59", "60", "0", "24", "100", "\t", "x", "é"];
  for (let i = 0; i < Number(count) * 3; i++) {
    const [y, mo, d, h, mi, s] = [between(0, 2400), between(0, 14), between(0, 33), between(0, 26), between(0, 62), between(0, 62)];
    const year = String(y).padStart(4, "0");
    const month = MONTHS[between(0, 12)];
    const fraction = pick(["", ".1", ".123", ".123456", "."]);
    const clock = pick([`${two(h)}:${two(mi)}`, `${two(h)}:${two(mi)}:${two(s)}${fraction}`, `${h}:${mi}:${s}`]);
    texts.push(`${pick(["", "+00", "-00", "+27", "-12"])}${year}-${two(mo)}-${two(d)}${pick(["", "T", "t", " "])}${pick(["", clock])}${pick(ends)}`);
    texts.push(`${pick(["", "Sat ", "Sunday, "])}${month} ${d}${pick([" ", ", ", "-"])}${y} ${pick(["", clock])}${pick(ends)}`);
    texts.push(`${d} ${month} ${y} ${clock}${pick(ends)}`, `${mo}/${d}/${y} ${clock}${pick(ends)}`, `${y}/${mo}/${d}`);
    let mixed = "";
    for (let k = between(1, 12); k > 0; k--) mixed += pick(pieces);
    texts.push(mixed);
  }
  return texts.filter((text) => (NODE_DECIDES ? /^(?!.*6[01]\.)[ -~\t]*[ -9;-~\t]$/ : /^[^\n\r]*$/).test(text));
};

const ORACLE = `
const show = (t) => " " + t;
for (const ms of times) {
  const t = new Date(ms);
  if (isNaN(t)) { console.log("NaN"); continue }
  let line = [t.toString(), t.toDateString(), t.toTimeString(),${NODE_DECIDES ? "" : " t.toLocaleString(), t.toLocaleDateString(), t.toLocaleTimeString(),"} t.toUTCString(), t.toISOString(), ""].join("|");
  for (const f of ["FullYear", "Month", "Date", "Hours", "Minutes", "Seconds", "Milliseconds", "Day"]) line += t["getUTC" + f]() + " " + t["get" + f]() + " ";
  line += t.getTimezoneOffset();
  line += show(Date.parse(t.toISOString().slice(0, -1)));
  const x = ms % 97;
  const copy = () => new Date(ms);
  line += show(copy().setFullYear(${NODE_DECIDES ? 2000 : 1900} + x % ${NODE_DECIDES ? 20 : 100}, x, -x)) + show(copy().setMonth(x - 40)) + show(copy().setUTCDate(x)) + show(copy().setHours(x, x * 7));
  line += show(copy().setMinutes(x * 31, x, -x)) + show(copy().setUTCSeconds(x + 0.7)) + show(copy().setMilliseconds(x * 1e6)) + show(Date.UTC(x, x, x, x, x));
  console.log(line);
}`;
const PARSE_ORACLE = `for (const text of texts) { const t = Date.parse(text); console.log(" " + t) }`;

const run = ([program, ...args], path, zone) =>
  new Promise((resolve) => {
    const env = zone === undefined ? {} : { TZ: zone };
    execFile(program, [...args, path], { env, maxBuffer: 1 << 28, encoding: "latin1" }, (error, out) => resolve(error ? `${error}` : out));
  });

const failures = [];
let compared = 0;
const compare = async (zone, what, script, inputs) => {
  const path = join(scratch, `${String(zone).replace(/[^a-z0-9]/gi, "_")}-${what}.js`);
  writeFileSync(path, script);
  const [expected, found] = await Promise.all([run(REFERENCE, path, zone), run([day], path, zone)]);
  rmSync(path);
  const [a, b] = [expected.split("\n"), found.split("\n")];
  compared += inputs.length;
  if (a.length !== b.length || a.length !== inputs.length + 1) failures.push(`${zone} ${what}: ${a.length} and ${b.length} lines for ${inputs.length}: ${a[0]} ${b[0]}`);
  const bare = (line) => (NODE_DECIDES ? line?.replace(/ \([^|]*\)/g, "") : line);
  const seen = (text, line = bare(text)) => (what === "times" && settings.includes(zone) ? line?.split(" ").slice(0, -9).join(" ") : line);
  for (let i = 0; i < inputs.length; i++) if (seen(a[i]) !== seen(b[i]) && !(what === "texts" && settings.includes(zone) && parseFloat(a[i]) < 33e9)) failures.push(`${zone} ${what} ${JSON.stringify(inputs[i])}\n  reference ${a[i]}\n  day       ${b[i]}`);
};

const settings = [undefined, ":Europe/Paris", `${folder}/Asia/Tokyo`, "Foo/Bar", "XYZ5", "<+03>-3", "EST5EDT4,M3.2.0/2,M11.1.0", "AAA3BBB,J60/2,J300", "CCC-1DDD,59/2,299/25:30:10", "NZX-12NZD,M10.1.0,M3.3.0/3"];
const zones = zonesIn(folder);
const jobs = [
  ...zones.filter((zone) => !NODE_DECIDES || zone !== "posixrules").map((zone) => ({ zone, changes: changesOf(zone) })),
  ...(NODE_DECIDES ? [] : settings).map((zone) => ({ zone, changes: [] })),
];
const work = async () => {
  for (let job = jobs.pop(); job; job = jobs.pop()) {
    const times = timesFor(job.changes).filter((t) => !settings.includes(job.zone) || !(t < 33e9));
    await compare(job.zone, "times", `const times = [${times}];${ORACLE}`, times);
    if (NODE_DECIDES ? job.zone === "UTC" : random() < 0.2 || job.changes.length === 0) {
      const texts = textsFor();
      const quoted = JSON.stringify(texts).replace(/[^\x20-\x7e]/g, (c) => `\\u${c.charCodeAt(0).toString(16).padStart(4, "0")}`);
      await compare(job.zone, "texts", `const texts = ${quoted};${PARSE_ORACLE}`, texts);
    }
  }
};
await Promise.all(Array.from({ length: Math.max(1, availableParallelism() >> 1) }, work));
rmSync(scratch, { recursive: true });
for (const failure of failures.slice(0, 20)) console.log(failure);
console.log(`${zones.length} zones, ${compared} inputs, ${failures.length} differences`);
process.exit(failures.length ? 1 : 0);
