import { spawn, spawnSync } from "node:child_process";
import { platform } from "node:os";

const mac = platform() === "darwin";
const PERF = ["perf", "stat", "-x,", "-e", "instructions:u,cycles:u"];
const hasPerf = !mac && /\d+,,instructions:u/.test(spawnSync(PERF[0], [...PERF.slice(1), "true"], { encoding: "utf8" }).stderr ?? "");
const MEASURE = [...(hasPerf ? PERF : []), "/usr/bin/time", mac ? "-l" : "-v"];

export function execute(command, env, seconds) {
  return new Promise((done) => {
    const child = spawn(MEASURE[0], [...MEASURE.slice(1), ...command], {
      detached: true,
      env: { ...process.env, ...env },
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
      done({
        out,
        code,
        rss: mac ? number(/(\d+)\s+maximum resident set size/) : number(/Maximum resident set size \(kbytes\): (\d+)/, 1024),
        instructions: number(/(\d+)(?:\s+instructions retired|,,instructions:u)/),
        cycles: number(/(\d+)(?:\s+cycles elapsed|,,cycles:u)/),
        error: timedOut ? `timeout after ${seconds}s` : code !== 0 ? firstError(err, out, code) : undefined,
      });
    });
  });
}

export function firstError(err, out, code) {
  const line = (err + out).split("\n").find((l) => l.trim() && !/^\s+\d/.test(l) && !/^(ms |Command)/.test(l));
  return `${line?.trim().slice(0, 140) ?? "no output"} (exit ${code})`;
}

export function fail(message) {
  console.error(message);
  process.exit(2);
}

export function relockAndRerun(lock) {
  const script = 'open F, ">>", shift or die; flock F, LOCK_EX or die; exec @ARGV';
  const args = ["-MFcntl=:flock", "-e", "$^F = 100; " + script, lock, process.execPath, ...process.argv.slice(1)];
  const r = spawnSync("perl", args, { stdio: "inherit", env: { ...process.env, DAY_BENCH_LOCKED: "1" } });
  process.exit(r.status ?? 1);
}

export const geomean = (list) => (list.length ? Math.exp(list.reduce((a, x) => a + Math.log(x), 0) / list.length) : undefined);
export const fixed = (v, digits = 0) => (v === undefined ? "-" : v.toFixed(digits));
export const mega = (v) => (v === undefined ? "-" : (v / 1048576).toFixed(2));

export function table(header, rows) {
  const all = [header, ...rows];
  const widths = header.map((_, i) => Math.max(...all.map((r) => String(r[i]).length)));
  for (const row of all) console.log(row.map((c, i) => (i ? String(c).padStart(widths[i]) : String(c).padEnd(widths[i]))).join("  "));
}
