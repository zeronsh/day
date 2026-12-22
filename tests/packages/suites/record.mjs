import { existsSync, globSync, readFileSync, readdirSync, rmSync, statSync, writeFileSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import vm from "node:vm";

const HOST = readFileSync(join(dirname(fileURLToPath(import.meta.url)), "host.js"), "utf8");
const quote = (v) => JSON.stringify(v).replace(/\u2028/g, "\\u2028").replace(/\u2029/g, "\\u2029");
const ESM = /^\s*(import\b[\s\w*{},$]*["'({]|export\s*[\w*{]|import\s*\()|\bimport\.meta\b|\bimport\(/m;

export function options(name, suite, files, shard) {
  const { repo, commit, tag, tz, shards, tests, exclude, modules, transform, limit, wide, ...rest } = suite;
  return { ...rest, root: `/${name}`, files, shard, zone: process.env.TZ };
}

export function testFiles(cache, name, suite) {
  const root = join(cache, "src", name), out = [];
  for (const pattern of [suite.tests].flat()) {
    const found = /[*{]/.test(pattern) ? globSync(pattern, { cwd: root }).sort() : [pattern];
    if (!found.length) throw new Error(`${name}: nothing matches ${pattern}`);
    for (const f of found) if (!(suite.exclude ?? []).some((e) => f.includes(e))) out.push(f.startsWith("/") ? f : `/${name}/${f}`);
  }
  return [...new Set(out)];
}

function serialize(v) {
  if (typeof v === "function") return `(${v})`;
  if (v instanceof RegExp) return String(v);
  if (Array.isArray(v)) return `[${v.map(serialize)}]`;
  if (v && typeof v === "object") return `{${Object.entries(v).map(([k, x]) => `${quote(k)}: ${serialize(x)}`)}}`;
  return v === undefined ? "undefined" : quote(v);
}

export async function record(cache, name, suite, files, target, shard) {
  const require = createRequire(join(cache, "deps/index.js")), esbuild = require("esbuild");
  const real = (p) => (p === "/deps" || p.startsWith("/deps/") ? join(cache, p) : p === `/${name}` || p.startsWith(`/${name}/`) ? join(cache, "src", p) : null);
  const types = new Map(), texts = new Map(), binary = new Map(), lists = new Map(), modules = new Map();
  const stat = (p) => { const r = real(p), s = r && statSync(r, { throwIfNoEntry: false }); return !s ? null : s.isDirectory() ? "d" : s.isFile() ? "f" : null; };
  const compile = (p) => {
    let text = readFileSync(real(p), "utf8").replace(/^#!.*/, "");
    if (p.startsWith("/deps/node_modules/testcheck/")) text = text.replaceAll("(new Date).valueOf()", "0");
    if (p.startsWith("/deps/node_modules/fast-check/")) text = text.replace(/Date\.now\(\)|\(0, \w+\.safeDateNow\)\(\)|\bsafeDateNow\(\)/g, "0");
    if (suite.transform) text = suite.transform(text, p, require) ?? text;
    const ts = /\.[cm]?tsx?$/.exec(p) || (p.endsWith(".js") && suite.decorators && /^\s*@\w/m.test(text) && [".ts"]), jsx = p.endsWith(".jsx") || suite.jsx;
    if (ts || jsx || (!suite.raw && ESM.test(text))) {
      const r = esbuild.transformSync(text, {
        loader: ts ? (p.endsWith("x") ? "tsx" : "ts") : jsx ? "jsx" : "js", format: "cjs", target: suite.target ?? "es2024", sourcefile: p, logLevel: "silent",
        supported: { "dynamic-import": false }, define: { "import.meta.url": "__meta_url", "import.meta.dirname": "__dirname", "import.meta.env": "undefined", "import.meta.vitest": "undefined" }, jsx: suite.jsxMode ?? "transform", jsxFactory: suite.jsxFactory, jsxFragment: suite.jsxFragment, keepNames: false,
        tsconfigRaw: { compilerOptions: { experimentalDecorators: true, useDefineForClassFields: suite.defineFields ?? false } },
      });
      text = `"use strict";${r.code.replace(/(__toESM\(require\("[^"]*"\)), 1\)/g, "$1)")}`;
    }
    const own = (n) => (new RegExp(`^\\s*(const|let)\\s+(\\{[^=]*)?\\b${n}\\b`, "m").test(text) ? `_${n}` : n);
    return `function (exports, ${own("require")}, module, ${own("__filename")}, ${own("__dirname")}, __meta_url) {${text}\n}`;
  };
  const disk = {
    type: (p) => { if (!types.has(p)) types.set(p, stat(p)); return types.get(p); },
    list: (p) => { if (!lists.has(p)) lists.set(p, readdirSync(real(p)).filter((f) => f !== ".git" && f !== ".ok").sort()); return lists.get(p); },
    text: (p) => { if (!texts.has(p)) texts.set(p, readFileSync(real(p), "utf8")); return texts.get(p); },
    bytes: (p) => { if (!binary.has(p)) binary.set(p, readFileSync(real(p)).toString("latin1")); return Uint8Array.from(binary.get(p), (c) => c.charCodeAt(0)); },
    module: (p) => { if (!modules.has(p)) modules.set(p, compile(p)); return vm.runInContext(`(${modules.get(p)})`, context, { filename: p }); },
    prelude: suite.prelude,
  };
  const lines = [], config = options(name, suite, files, shard), context = vm.createContext(vm.constants.DONT_CONTEXTIFY);
  process.on("unhandledRejection", () => {});
  let settle;
  const finished = new Promise((r) => { settle = r; });
  const configInside = vm.runInContext(`(${serialize({ ...config, prelude: undefined })})`, context);
  if (suite.prelude) disk.prelude = vm.runInContext(`(${suite.prelude})`, context);
  const uncaught = (e) => { lines.push(`uncaught\t${e?.stack ?? e}`); };
  process.on("uncaughtException", uncaught);
  vm.runInContext(HOST, context, { filename: "host.js" })(vm.runInContext("globalThis", context), disk, configInside, (s) => { lines.push(s); if (process.env.VERBOSE) console.error(s.slice(0, 200)); if (/^(done|crash)\t/.test(s)) settle(); }, setImmediate);
  await Promise.race([finished, new Promise((r) => setTimeout(r, 270000))]);
  for (const p of [...lists.keys()]) for (const f of lists.get(p)) types.set(`${p}/${f}`, stat(`${p}/${f}`));
  const kinds = { d: [], f: [] };
  for (const [p, k] of types) if (k && !modules.has(p) && !texts.has(p) && !binary.has(p) && !lists.has(p)) kinds[k].push(p);
  const table = (m, f) => `{\n${[...m].map(([k, v]) => `${quote(k)}: ${f(v)}`).join(",\n")}\n}`;
  writeFileSync(target, `(${HOST.trim().replace(/;$/, "")})(globalThis, (function (T, B, L, D, F, M, P) {
  function has(o, k) { return Object.prototype.hasOwnProperty.call(o, k); }
  function get(o, k) { if (!has(o, k)) throw new Error("not recorded: " + k); return o[k]; }
  return {
    type: function (p) { return has(T, p) || has(M, p) || has(B, p) || F.indexOf(p) >= 0 ? "f" : has(L, p) || D.indexOf(p) >= 0 ? "d" : null; },
    list: function (p) { return get(L, p); }, text: function (p) { return get(T, p); }, module: function (p) { return get(M, p); },
    bytes: function (p) { var s = get(B, p), a = new Uint8Array(s.length); for (var i = 0; i < s.length; i++) a[i] = s.charCodeAt(i); return a; },
    prelude: P
  };
})(${table(texts, quote)}, ${table(binary, quote)}, ${table(lists, quote)}, ${quote(kinds.d)}, ${quote(kinds.f)}, ${table(modules, (v) => v)}, ${suite.prelude ?? "undefined"}), ${serialize({ ...config, prelude: undefined })}, print, setImmediate);\n`);
  return lines;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const [cache, name, shard, target, extra] = process.argv.slice(2), [i, n] = shard.split("/").map(Number);
  const { suites } = await import("./list.mjs"), suite = { ...suites[name], ...(extra ? JSON.parse(extra) : {}) };
  const files = suite.only ?? testFiles(cache, name, suite).filter((_, k) => k % (suite.sample ?? 1) === 0).filter((_, k) => suite.wide || k % n === i);
  rmSync(target, { force: true });
  try { writeFileSync(`${target}.record`, (await record(cache, name, suite, files, target, [i, n])).join("\n") + "\n"); } catch (e) { console.error(e); }
  process.exit(existsSync(target) ? 0 : 1);
}
