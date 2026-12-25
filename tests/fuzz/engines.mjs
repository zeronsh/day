import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import vm from "node:vm";

const CACHE = process.env.DAY_ENGINES ?? join(homedir(), ".cache/day-engines");
const JSC = "/System/Library/Frameworks/JavaScriptCore.framework/Versions/Current/Helpers/jsc";
const LIMIT = 4 << 20;
process.env.TZ = "UTC";

export const REFERENCES = {
  ng: { command: [join(CACHE, "quickjs-ng/build/qjs"), "--script", "--stack-size", "4000"], module: ["-m", "--stack-size", "4000"] },
  jsc: { command: [JSC], module: ["-m"], env: { JSC_useJIT: "false" } },
};
if (process.env.DAY_REFERENCE) REFERENCES.other = { command: [process.env.DAY_REFERENCE] };
for (const k in REFERENCES) if (!existsSync(REFERENCES[k].command[0])) delete REFERENCES[k];

export function runNode(source, timeout = 1000) {
  const context = vm.createContext(vm.constants.DONT_CONTEXTIFY, { microtaskMode: "afterEvaluate" });
  let out = "";
  context.print = (s) => {
    out += s + "\n";
    if (out.length > LIMIT) throw new Error("output limit");
  };
  try {
    new vm.Script(source, { filename: "program.js" }).runInContext(context, { timeout });
  } catch (e) {
    if (e?.code === "ERR_SCRIPT_EXECUTION_TIMEOUT" || out.length > LIMIT) return { status: "timeout", out };
    return { status: "error", out, err: String(e?.stack ?? e).slice(0, 2000) };
  }
  return { status: out.length > LIMIT ? "timeout" : "ok", out };
}

const NODE = { command: [process.execPath] };

export function unpack(source, dir) {
  mkdirSync(dir, { recursive: true });
  for (const part of source.split(/^### /m).slice(1)) {
    const end = part.indexOf("\n");
    writeFileSync(join(dir, part.slice(0, end)), part.slice(end + 1));
  }
  return join(dir, "main.mjs");
}

export const runModule = (file, timeout) => runEngine(NODE, file, timeout);

export function runEngine(engine, file, timeout = 5000, rejections = false) {
  const [exe, ...script] = engine.command, args = file.endsWith(".mjs") ? engine.module ?? script : script;
  const p = spawnSync("sh", ["-c", `ulimit -t ${Math.ceil(timeout / 250)}; exec "$0" "$@"`, exe, ...args, file], { timeout, killSignal: "SIGKILL", maxBuffer: 2 * LIMIT, env: { ...process.env, ...engine.env }, encoding: "utf8" });
  const err = (p.stderr ?? "").slice(0, 4000);
  if (p.error?.code === "ETIMEDOUT") return { status: "timeout", out: p.stdout, err };
  if (p.signal) return { status: "crash", signal: p.signal, out: p.stdout ?? "", err };
  if (p.error) throw p.error;
  return { status: p.status === 0 || /unhandled promise/i.test(err) ? "ok" : "error", out: p.stdout, err, rejections };
}

const plain = (s) => s.replace(/\ufffd+/g, "\ufffd");
const rejected = (a, b) => a.status === "ok" && b.status === "error" && /^Uncaught /.test(b.err) && b.rejections;
export const same = (a, b) => (a.status === b.status || rejected(a, b)) && (a.out === b.out || plain(a.out) === plain(b.out));

export function signature(expected, actual) {
  if (actual.status === "crash" || /runtime assertion|Invalid|panic|out of bounds|out of range|out of memory/i.test(actual.err)) {
    const where = actual.err.match(/([\w-]+\.dream)[(:](\d+)/) ?? [];
    const what = actual.err.split("\n").find((l) => l.trim()) ?? "";
    return `crash ${actual.signal ?? ""} ${where[1] ?? ""}:${where[2] ?? ""} ${where[1] ? "" : what.slice(0, 80)}`.trim();
  }
  if (actual.status === "timeout") return "timeout";
  if (actual.status !== expected.status) return `${actual.status} ${actual.err.split("\n")[0].replace(/\d+/g, "N").slice(0, 80)}`;
  return "output";
}
