import { spawn } from "node:child_process";
import { mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { availableParallelism } from "node:os";
import vm from "node:vm";

const HERE = new URL(".", import.meta.url).pathname, OUT = "build/matrix", PARTS = 6, LIMIT = +(process.env.LIMIT ?? (process.env.ALL ? 900 : 120)) * 1000;
const SWEEPS = { applied: ["values", "methods", "applied"], called: ["values", "methods", "called"], forms: ["values", "forms"] };

if (process.argv[2] === "--node") {
  process.on("unhandledRejection", () => {});
  globalThis.print = (s) => process.stdout.write(s + "\n");
  vm.runInThisContext(readFileSync(process.argv[3], "utf8"));
} else await main(process.argv.slice(2));

function source(sweep, part, only) {
  const file = `${OUT}/${sweep}-${only ? "only" : part}.js`;
  writeFileSync(file, `const PART = ${part}, PARTS = ${only ? 1 : PARTS}, ONLY = ${JSON.stringify(only ?? "")}, ALL = ${!!process.env.ALL};\n` + SWEEPS[sweep].map((n) => readFileSync(`${HERE}${n}.js`, "utf8")).join(""));
  return file;
}

function run(engine, file) {
  const [exe, args] = engine === "node" ? [process.execPath, ["--stack-size=3900", process.argv[1], "--node", file]] : [engine, [file]];
  return new Promise((done) => {
    const child = spawn(exe, args, { stdio: ["ignore", "pipe", "pipe"] }), out = [], timer = setTimeout(() => child.kill("SIGKILL"), LIMIT);
    child.stdout.on("data", (d) => out.push(d)); child.stderr.resume();
    child.on("close", (code, signal) => {
      clearTimeout(timer);
      const rows = new Map();
      for (const line of Buffer.concat(out).toString().split("\n")) { const at = line.lastIndexOf("\t"); if (at > 0) rows.set(line.slice(0, at), line.slice(at + 1)); }
      done({ rows, died: signal });
    });
  });
}

async function main(engines) {
  mkdirSync(OUT, { recursive: true });
  const jobs = [], results = {};
  for (const sweep of Object.keys(SWEEPS)) for (let part = 0; part < PARTS; part++) { const file = source(sweep, part); for (const engine of ["node", ...engines]) jobs.push([sweep, part, engine, file]); }
  let failed = 0, calls = 0;
  const work = async () => { for (let job; (job = jobs.shift());) { const [sweep, part, engine, file] = job; results[`${sweep} ${part} ${engine}`] = await run(engine, file); } };
  await Promise.all(Array.from({ length: Math.min(8, availableParallelism()) }, work));
  const shown = new Map();
  for (const sweep of Object.keys(SWEEPS)) for (let part = 0; part < PARTS; part++) {
    const right = results[`${sweep} ${part} node`];
    if (right.died || right.rows.size === 0) { console.log(`matrix: node ended early on ${sweep} ${part}`); process.exitCode = 2; }
    for (const engine of engines) {
      const { rows, died } = results[`${sweep} ${part} ${engine}`];
      if (died) { failed++; console.log(`FAIL ${sweep} ${part} ended by ${died} after ${[...rows.keys()].at(-1)?.trim() ?? "nothing"}  ${engine}`); }
      for (const [key, value] of rows) {
        if (!right.rows.has(key)) continue;
        calls++;
        if (right.rows.get(key) === value) continue;
        failed++;
        const group = `${sweep} ${key.split("\t")[0]} ${engine}`;
        if (!shown.has(group)) shown.set(group, { sweep, engine, key: key.trimEnd(), more: 0 }); else shown.get(group).more++;
      }
    }
  }
  for (const { sweep, engine, key, more } of [...shown.values()].slice(0, 12)) {
    const file = source(sweep, 0, key), [right, wrong] = await Promise.all([run("node", file), run(engine, file)]);
    const lines = [...right.rows].filter(([k, v]) => wrong.rows.get(k) !== v);
    console.log(`FAIL ${key.replace("\t", "  on ")}  ${engine}${more ? `, and on ${more} more` : ""}`);
    for (const [k, v] of lines.slice(0, 3)) console.log(`  with ${k.split("\t")[2] || "nothing"}\n    expected ${v.slice(0, 200)}\n    actual   ${wrong.rows.get(k)?.slice(0, 200)}`);
    if (!lines.length) console.log("  alone it is right: what ran before it matters");
  }
  if (shown.size > 12) console.log(`and ${shown.size - 12} more methods or forms`);
  console.log(`matrix: ${calls} rows, ${failed} unlike node`);
  if (failed && !process.exitCode) process.exitCode = 1;
  rmSync(OUT, { recursive: true, force: true });
}
