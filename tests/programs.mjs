#!/usr/bin/env -S node --expose-internals --no-warnings
import { execFile } from "node:child_process";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { PROFILES, generate } from "./fuzz/gen/index.mjs";
import { unpack } from "./fuzz/engines.mjs";
import { NODE_DECIDES, REFERENCE, seen } from "./reference.mjs";

const [day, first, last, names, ...flags] = process.argv.slice(2);
if (!last) {
  console.error("usage: node --expose-internals tests/programs.mjs DAY FIRST LAST [PROFILES|all] [flags for DAY]");
  process.exit(2);
}
const profiles = !names || names === "all" ? Object.keys(PROFILES) : names.split(",");
const failing = join(dirname(fileURLToPath(import.meta.url)), "../build/programs");
const room = mkdtempSync(join(tmpdir(), "day-programs-"));
const jobs = +(process.env.JOBS ?? 6), wait = +(process.env.WAIT ?? 10000);
const limited = flags.includes("--heap-limit");

const run = (exe, args) => new Promise((done) => {
  execFile(resolve(exe), args, { timeout: wait, killSignal: "SIGKILL", maxBuffer: 1 << 26, env: { ...process.env, TZ: "UTC" } }, (e, out, err) => {
    const end = e?.killed ? "timeout" : e?.signal ?? (e ? e.code : 0);
    done({ end, out, err });
  });
});
const text = (s) => seen(s).replace(/\ufffd+/g, "\ufffd").replace(/^\s+at .*\n?/gm, "");
const same = (a, b) => a.end === b.end && text(a.out) === text(b.out) && (NODE_DECIDES || text(a.err) === text(b.err));
const broken = (r) => r.end !== 0 && r.end !== 1;
const spent = (r) => /out of memory|memory limit|InternalError|RangeError/i.test(r.out + r.err);

const work = [];
for (let seed = +first; seed <= +last; seed++) for (const p of profiles) work.push([p, seed]);
const count = { programs: 0, same: 0, spent: 0, slow: 0, different: 0 };
let at = 0;
async function worker(n) {
  while (at < work.length) {
    const [profile, seed] = work[at++];
    const source = generate(profile, String(seed));
    const dir = join(room, String(n));
    mkdirSync(dir, { recursive: true });
    let file = join(dir, "program.js");
    if (/^### /m.test(source)) file = unpack(source, dir); else writeFileSync(file, source);
    const [a, b] = await Promise.all([run(day, [...flags, file]), run(REFERENCE[0], [...REFERENCE.slice(1), ...(limited && !NODE_DECIDES ? flags.slice(flags.indexOf("--heap-limit")) : []), file])]);
    count.programs++;
    if (same(a, b)) count.same++;
    else if (a.end === "timeout" && b.end === "timeout") count.slow++;
    else if (limited && !broken(a) && (spent(a) || spent(b))) count.spent++;
    else {
      count.different++;
      mkdirSync(failing, { recursive: true });
      const kept = join(failing, `${profile}-${seed}`);
      writeFileSync(kept + ".js", source);
      writeFileSync(kept + ".day", `${a.end}\n${a.out}\n${a.err}`);
      writeFileSync(kept + ".reference", `${b.end}\n${b.out}\n${b.err}`);
      console.log(`different ${profile} ${seed}: ${a.end} / ${b.end}`);
    }
  }
}
await Promise.all(Array.from({ length: jobs }, (_, n) => worker(n)));
rmSync(room, { recursive: true });
console.log(JSON.stringify(count));
process.exit(count.different ? 1 : 0);
