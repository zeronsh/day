#!/usr/bin/env node
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const OUT = join(HERE, "../../build/packages");
const SKIP = ["*.map", "*.d.ts", "*.d.mts", "*.d.cts", "*.md", "package/umd", "package/es", "package/esm*", "package/dist/esm*", "package/locale", "package/_lib/*", "package/cdn*", "package/ast", "package/examples", "package/lib/esm"];

const pinned = JSON.parse(readFileSync(join(HERE, "packages.json"), "utf8"));
for (const [spec, integrity] of Object.entries(pinned)) {
  const at = spec.lastIndexOf("@"), name = spec.slice(0, at), version = spec.slice(at + 1);
  const target = join(OUT, "node_modules", name), stamp = join(target, ".pinned");
  if (existsSync(stamp) && readFileSync(stamp, "utf8") === spec) continue;
  const reply = await fetch(`https://registry.npmjs.org/${name}/-/${name.split("/").at(-1)}-${version}.tgz`);
  if (!reply.ok) throw new Error(`${spec}: HTTP ${reply.status}`);
  const bytes = Buffer.from(await reply.arrayBuffer());
  if (`sha512-${createHash("sha512").update(bytes).digest("base64")}` !== integrity) throw new Error(`${spec}: integrity mismatch`);
  const tmp = join(OUT, "tmp");
  rmSync(tmp, { recursive: true, force: true });
  mkdirSync(tmp, { recursive: true });
  const keep = { "date-fns": /locale|_lib/, typescript: /\.d\.ts/ }[name];
  const skip = keep ? SKIP.filter((s) => !keep.test(s)) : SKIP;
  const r = spawnSync("tar", ["-xzf", "-", "-C", tmp, "--strip-components", "1", ...skip.flatMap((s) => ["--exclude", s])], { input: bytes });
  if (r.status !== 0) throw new Error(`${spec}: ${r.stderr}`);
  rmSync(target, { recursive: true, force: true });
  mkdirSync(dirname(target), { recursive: true });
  renameSync(tmp, target);
  writeFileSync(stamp, spec);
  console.log(spec);
}
