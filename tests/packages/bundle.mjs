import { readFileSync, readdirSync, statSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname, join, relative } from "node:path";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
export const PACKAGES = join(HERE, "../../build/packages");
export const PROGRAMS = join(HERE, "programs");
const REQUIRE = /\brequire\(\s*(["'])([^"'\n]+)\1\s*\)/g;
const HIDDEN = "process, Buffer, console, MessageChannel, TextEncoder, TextDecoder, window, self, navigator, document, setImmediate, global, __filename, __dirname, setTimeout, clearTimeout, structuredClone";

const RUNTIME = `var out = typeof print === "function" ? print : function (s) { console.log(s); };
  function hash(s) { var h = 2166136261; for (var i = 0; i < s.length; i++) h = Math.imul(h ^ s.charCodeAt(i), 16777619); return (h >>> 0).toString(16); }
  function show(name, value) {
    var s = typeof value === "string" ? value : JSON.stringify(value);
    if (s === undefined) s = String(value);
    out(name + ": " + (FULL || s.length < 160 ? s : s.length + " chars, hash " + hash(s) + ", " + JSON.stringify(s.slice(0, 60))));
  }
  var log = function () { out("console: " + Array.prototype.map.call(arguments, String).join(" ")); };
  var quiet = { log: log, warn: log, error: log, info: log, debug: log, trace: log, group: log, groupCollapsed: log, groupEnd: function () {} };
  var node = { env: { NODE_ENV: "production" }, argv: [], cwd: function () { return "/"; } };
  function Encoder() {}
  Encoder.prototype.encode = function (s) { s = unescape(encodeURIComponent(s)); var a = new Uint8Array(s.length); for (var i = 0; i < s.length; i++) a[i] = s.charCodeAt(i); return a; };
  var timers = [], now = 0, serial = 0, pumping = false;
  function pump() {
    if (!timers.length) { pumping = false; return; }
    timers.sort(function (a, b) { return a.at - b.at || a.id - b.id; });
    var t = timers.shift();
    now = t.at;
    t.f.apply(undefined, t.a);
    Promise.resolve().then(pump);
  }
  function later(f, ms) {
    timers.push({ id: ++serial, at: now + (ms > 0 ? +ms : 0), f: f, a: Array.prototype.slice.call(arguments, 2) });
    if (!pumping) { pumping = true; Promise.resolve().then(pump); }
    return serial;
  }
  function cancel(id) { timers = timers.filter(function (t) { return t.id !== id; }); }
  function clone(v) {
    if (typeof v !== "object" || v === null) return v;
    var r = Array.isArray(v) ? [] : {};
    Object.keys(v).forEach(function (k) { r[k] = clone(v[k]); });
    return r;
  }
  var cache = {};
  function load(id) {
    if (cache[id]) return cache[id].exports;
    var m = cache[id] = { exports: {}, id: id };
    var map = links[id];
    modules[id].call(m.exports, m, m.exports, function (name) {
      if (!Object.prototype.hasOwnProperty.call(map, name)) throw new Error("Cannot find module '" + name + "'");
      return load(map[name]);
    }, show, node, undefined, quiet, undefined, Encoder, undefined, undefined, undefined, undefined, undefined, undefined, globalThis, undefined, undefined, later, cancel, clone);
    return m.exports;
  }
  var clock = typeof performance === "undefined" ? Date : performance;
  var t0 = clock.now(), main = load(0), t1 = clock.now();
  Promise.resolve(main()).then(function () {
    var t2 = clock.now();
    out("ms " + (t2 - t0) + " load " + (t1 - t0));
  }, function (e) { out("FAILED " + e + "\\n" + (e && e.stack)); });`;

export function bundle(entry, { full = false, transform = (s) => s } = {}) {
  const ids = new Map(), modules = [], links = [];
  const add = (key, text, from) => {
    if (ids.has(key)) return ids.get(key);
    const id = modules.length;
    ids.set(key, id);
    modules.push("");
    links.push({});
    const resolver = createRequire(from ?? join(PACKAGES, "index.js"));
    for (const [, , name] of text.matchAll(REQUIRE)) {
      try {
        if (/^(text|tree):/.test(name)) {
          const at = join(PACKAGES, "node_modules", name.slice(5));
          const data = name.startsWith("text:") ? readFileSync(at, "utf8") : Object.fromEntries(readdirSync(at, { recursive: true }).filter((f) => /\.tsx?$/.test(f)).sort().map((f) => [f, readFileSync(join(at, f), "utf8")]));
          links[id][name] = add(name, `module.exports = ${JSON.stringify(data).replace(/\u2028|\u2029/g, (c) => (c === "\u2028" ? "\\u2028" : "\\u2029"))};`);
        } else {
          const direct = join(PACKAGES, "node_modules", name);
          const path = !name.startsWith(".") && statSync(direct, { throwIfNoEntry: false })?.isFile() ? direct : resolver.resolve(name);
          if (!path.startsWith("/")) continue;
          const source = readFileSync(path, "utf8");
          links[id][name] = add(path, path.endsWith(".json") ? `module.exports = ${source};` : source, path);
        }
      } catch (e) {
        if (e.code !== "MODULE_NOT_FOUND" && e.code !== "ERR_PACKAGE_PATH_NOT_EXPORTED") throw e;
      }
    }
    const label = key.startsWith("/") ? relative(PACKAGES, key) : key;
    modules[id] = `/* ${label} */ function (module, exports, require, show, ${HIDDEN}) {\n${text}\n}`;
    return id;
  };
  add(entry, readFileSync(entry, "utf8"));
  const text = `(function (modules, links, FULL) {\n  ${RUNTIME}\n})([\n${modules.join(",\n")}\n], ${JSON.stringify(links)}, ${full});\n`;
  return transform(text);
}
