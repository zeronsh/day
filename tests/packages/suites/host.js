(function (G, disk, config, out, realSetImmediate) {
  "use strict";
  var Promise = G.Promise, Date = G.Date, Object = G.Object;
  var ES = "globalThis undefined NaN Infinity Function eval Object Error TypeError RangeError SyntaxError ReferenceError EvalError URIError AggregateError SuppressedError Symbol String Iterator Promise DisposableStack AsyncDisposableStack Boolean Number parseFloat parseInt isFinite isNaN BigInt Math Date Array Map Set WeakMap WeakSet WeakRef FinalizationRegistry ArrayBuffer SharedArrayBuffer Int8Array Uint8Array Uint8ClampedArray Int16Array Uint16Array Int32Array Uint32Array Float16Array Float32Array Float64Array BigInt64Array BigUint64Array DataView Atomics Reflect Proxy JSON encodeURI encodeURIComponent decodeURI decodeURIComponent escape unescape RegExp".split(" ");
  var realClock = G.performance && G.performance.now ? G.performance.now.bind(G.performance) : Date.now;
  Object.getOwnPropertyNames(G).forEach(function (k) { if (ES.indexOf(k) < 0) try { delete G[k]; } catch (e) {} });

  var has = function (o, k) { return Object.prototype.hasOwnProperty.call(o, k); };
  function define(name, value) { Object.defineProperty(G, name, { value: value, writable: true, configurable: true, enumerable: false }); }
  var seed = 1;
  Math.random = function random() { seed = (seed + 0x6D2B79F5) | 0; var t = Math.imul(seed ^ (seed >>> 15), 1 | seed); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };

  var queue = [], immediates = [], serial = 0, now = 0, pumping = false, idle = null, onError = null, idleTurns = 0;
  function guard(f, args) { try { f.apply(G, args); } catch (e) { if (onError) onError(e); else throw e; } }
  function pump() {
    var t;
    if (immediates.length) {
      idleTurns = 0;
      var batch = immediates;
      immediates = [];
      batch.forEach(function (t) { if (!t.dead) guard(t.f, t.a); });
    } else if (queue.length) {
      idleTurns = 0;
      var at = 0;
      for (var i = 1; i < queue.length; i++) if (queue[i].at < queue[at].at || (queue[i].at === queue[at].at && queue[i].id < queue[at].id)) at = i;
      t = queue[at];
      queue.splice(at, 1);
      if (t.at > now) now = t.at;
      if (t.every !== undefined) { t.at = now + t.every; t.id = ++serial; queue.push(t); }
      guard(t.f, t.a);
    } else if (++idleTurns > 3) {
      pumping = false;
      if (idle) idle();
      return;
    }
    realSetImmediate(pump);
  }
  function wake() { idleTurns = 0; if (!pumping) { pumping = true; realSetImmediate(pump); } }
  function Timer(f, a, at, every) { this.f = f; this.a = a; this.at = at; this.every = every; this.id = ++serial; this.dead = false; }
  Timer.prototype = { ref: function () { return this; }, unref: function () { return this; }, hasRef: function () { return true; }, refresh: function () { this.at = now; return this; } };
  Timer.prototype[Symbol.toPrimitive] = function () { return this.id; };
  function delay(ms) { ms = +ms; return ms >= 1 && ms <= 2147483647 ? Math.trunc(ms) : 1; }
  function call(f) { if (typeof f !== "function") throw new TypeError("The \"callback\" argument must be of type function."); return f; }
  var setTimeout = function setTimeout(f, ms) { var t = new Timer(call(f), Array.prototype.slice.call(arguments, 2), now + delay(ms)); queue.push(t); wake(); return t; };
  var setInterval = function setInterval(f, ms) { var t = new Timer(call(f), Array.prototype.slice.call(arguments, 2), now + delay(ms), delay(ms)); queue.push(t); wake(); return t; };
  var setImmediate = function setImmediate(f) { var t = new Timer(call(f), Array.prototype.slice.call(arguments, 1), now); immediates.push(t); wake(); return t; };
  function clear(t) {
    if (t === undefined || t === null) return;
    if (typeof t === "object") t.dead = true;
    for (var i = 0; i < queue.length; i++) if (queue[i] === t || queue[i].id === +t) { queue.splice(i, 1); return; }
  }
  var microtask = function queueMicrotask(f) { call(f); Promise.resolve().then(function () { guard(f, []); }); };
  define("setTimeout", setTimeout);
  define("setInterval", setInterval);
  define("setImmediate", setImmediate);
  define("clearTimeout", function clearTimeout(t) { clear(t); });
  define("clearInterval", function clearInterval(t) { clear(t); });
  define("clearImmediate", function clearImmediate(t) { clear(t); });
  define("queueMicrotask", microtask);
  define("performance", { now: function () { return now; }, mark: function () {}, measure: function () {}, timeOrigin: 0 });
  define("global", G);
  if (config.virtualDate) {
    var start = Date.now(), Real = Date;
    Real.now = function now_() { now += 0.01; return Math.floor(start + now); };
    var Virtual = function Date() { return new.target ? Reflect.construct(Real, arguments.length ? arguments : [Real.now()], new.target) : new Real(Real.now()).toString(); };
    Object.setPrototypeOf(Virtual, Real);
    Object.defineProperty(Virtual, "prototype", { value: Real.prototype, writable: false });
    Object.defineProperty(Virtual, "length", { value: 7 });
    Object.defineProperty(Real.prototype, "constructor", { value: Virtual });
    define("Date", Virtual);
  }
  var quiet = {};
  "log warn error info debug trace dir table group groupCollapsed groupEnd time timeEnd assert count".split(" ").forEach(function (k) { quiet[k] = function () { if (config.console && k !== "groupEnd") out("# " + Array.prototype.map.call(arguments, String).join(" ")); }; });
  define("console", quiet);

  var listeners = {};
  var process = {
    env: Object.assign({ NODE_ENV: "test" }, config.env), argv: ["node", "test"].concat(config.argv || []), execArgv: [], platform: "linux", arch: "x64", pid: 1,
    version: "v24.0.0", versions: { node: "24.0.0", v8: "13" }, release: { name: "node" }, exitCode: undefined, title: "node",
    cwd: function () { return config.root; }, chdir: function () {}, uptime: function () { return now / 1000; },
    hrtime: function (p) { var s = Math.floor(now / 1000), n = Math.round((now % 1000) * 1e6); return p ? [s - p[0], n - p[1]] : [s, n]; },
    memoryUsage: function () { return { heapUsed: 0, rss: 0, heapTotal: 0 }; },
    nextTick: function (f) { var a = Array.prototype.slice.call(arguments, 1); call(f); Promise.resolve().then(function () { guard(f, a); }); },
    on: function (n, f) { (listeners[n] = listeners[n] || []).push(f); return process; },
    once: function (n, f) { return process.on(n, function g() { process.removeListener(n, g); f.apply(process, arguments); }); },
    removeListener: function (n, f) { listeners[n] = (listeners[n] || []).filter(function (g) { return g !== f; }); return process; },
    removeAllListeners: function (n) { if (n) delete listeners[n]; else listeners = {}; return process; },
    listeners: function (n) { return (listeners[n] || []).slice(); }, listenerCount: function (n) { return (listeners[n] || []).length; },
    emit: function (n) { var a = Array.prototype.slice.call(arguments, 1), l = process.listeners(n); l.forEach(function (f) { f.apply(process, a); }); return l.length > 0; },
    emitWarning: function () {}, exit: function (c) { throw new Error("process.exit(" + c + ")"); }, umask: function () { return 18; }, binding: function () { throw new Error("no bindings"); },
    stdout: { write: function (s) { if (config.console) out("# " + s); return true; }, isTTY: false, columns: 80, on: function () {}, once: function () {}, emit: function () {} }, stdin: { isTTY: false },
  };
  process.hrtime.bigint = function () { return BigInt(Math.round(now * 1e6)); };
  process[Symbol.toStringTag] = "process";
  process.off = process.removeListener;
  process.addListener = process.on;
  process.stderr = process.stdout;
  define("process", process);

  var overlay = {}, overlayDirs = {}, modules = {};
  function normalize(p) {
    var parts = [];
    p.split("/").forEach(function (s) { if (s === "..") parts.pop(); else if (s && s !== ".") parts.push(s); });
    return "/" + parts.join("/");
  }
  function absolute(p) { p = typeof p === "object" && p !== null && p.pathname ? decodeURIComponent(p.pathname) : String(p); if (p.slice(0, 7) === "file://") p = decodeURIComponent(p.slice(7)); return normalize(p[0] === "/" ? p : config.root + "/" + p); }
  function dirname(p) { return p.slice(0, p.lastIndexOf("/")) || "/"; }
  function kind(p) { return has(overlay, p) ? overlay[p] === null ? null : "f" : has(overlayDirs, p) ? "d" : disk.type(p); }
  function missing(op, p) { return Object.assign(new Error("ENOENT: no such file or directory, " + op + " '" + p + "'"), { code: "ENOENT", errno: -2, path: p, syscall: op }); }
  function manifest(dir) { var p = dir + "/package.json"; return disk.type(p) === "f" ? JSON.parse(disk.text(p)) : null; }
  function target(t, conditions) {
    if (typeof t === "string" || !t) return t;
    if (Array.isArray(t)) { for (var i = 0; i < t.length; i++) { var r = target(t[i], conditions); if (r) return r; } return null; }
    for (var ks = Object.keys(t), j = 0; j < ks.length; j++) if (ks[j] === "default" || conditions.indexOf(ks[j]) >= 0) { var v = target(t[ks[j]], conditions); if (v) return v; }
    return null;
  }
  function mapped(table, sub) { return choose(table, sub, ["require", "node"]) || choose(table, sub, ["import", "node", "require"]); }
  function choose(table, sub, conditions) {
    if (typeof table === "string" || Array.isArray(table) || !Object.keys(table).some(function (k) { return k[0] === "." || k[0] === "#"; })) return sub === "." ? target(table, conditions) : null;
    if (has(table, sub)) return target(table[sub], conditions);
    var best = null, rest = "";
    Object.keys(table).forEach(function (k) {
      var star = k.indexOf("*");
      if (star < 0 || sub.slice(0, star) !== k.slice(0, star) || sub.slice(sub.length - (k.length - star - 1)) !== k.slice(star + 1) || sub.length < k.length - 1) return;
      if (best === null || star > best.indexOf("*")) { best = k; rest = sub.slice(star, sub.length - (k.length - star - 1)); }
    });
    if (best === null) return null;
    var t = target(table[best], conditions);
    return t && t.split("*").join(rest);
  }
  var EXT = config.extensions || [".js", ".json", ".cjs", ".mjs", ".ts", ".tsx", ".mts", ".jsx"];
  function asFile(p) {
    if (kind(p) === "f") return p;
    for (var i = 0; i < EXT.length; i++) if (kind(p + EXT[i]) === "f") return p + EXT[i];
    var m = /^(.*)\.(js|mjs|cjs|jsx)$/.exec(p);
    if (m) for (var e = [".ts", ".tsx", ".mts", ".cts"], j = 0; j < e.length; j++) if (kind(m[1] + e[j]) === "f") return m[1] + e[j];
    return null;
  }
  function asPath(p) {
    var f = asFile(p);
    if (f || kind(p) !== "d") return f;
    var m = manifest(p);
    if (m && typeof m.main === "string") { f = asFile(normalize(p + "/" + m.main)) || asFile(normalize(p + "/" + m.main + "/index")); if (f) return f; }
    return asFile(p + "/index");
  }
  function scope(dir) { for (; ; dir = dirname(dir)) { if (disk.type(dir + "/package.json") === "f") return dir; if (dir === "/") return null; } }
  function resolve(name, from) {
    var alias = config.alias || {}, base = dirname(from), i, k;
    if (from.slice(0, 6) !== "/deps/") for (var ks = Object.keys(alias), a = 0; a < ks.length; a++) {
      k = ks[a];
      if (k[0] === "^") { var re = new RegExp(k); if (re.test(name)) { name = name.replace(re, alias[k]); break; } }
      else if (name === k) { name = alias[k]; break; }
    }
    name = String(name).replace(/\?.*$/, "");
    if (name.slice(0, 7) === "file://") name = name.slice(7);
    if (name === "inherits") name = "/deps/node_modules/inherits/inherits_browser.js";
    var plain = name.replace(/^node:/, "");
    if (name === "node:test" || (has(builtins, plain) && !(config.shadow && config.shadow.indexOf(plain) >= 0))) return "node:" + plain;
    if (name[0] === "/" || /^\.\.?(\/|$)/.test(name)) { var f = asPath(normalize(name[0] === "/" ? name : base + "/" + name)); if (f) return f; }
    else {
      var own = scope(base), m = own && manifest(own), parts = name.split("/"), n = name[0] === "@" ? 2 : 1, pack = parts.slice(0, n).join("/"), sub = "." + (parts.length > n ? "/" + parts.slice(n).join("/") : "");
      if (name[0] === "#") { var h = m && m.imports && mapped(m.imports, name); if (h) return h[0] === "." ? asPath(normalize(own + "/" + h)) : resolve(h, from); }
      if (m && m.name === pack && m.exports) { var s = mapped(m.exports, sub), sf = s && asPath(normalize(own + "/" + s)); if (sf) return sf; }
      for (var dir = base; ; dir = dirname(dir)) {
        var at = (dir === "/" ? "" : dir) + "/node_modules/" + pack;
        if (dir === "/") at = "/deps/node_modules/" + pack;
        if (kind(at) === "d") {
          var pm = manifest(at), t = pm && pm.exports && mapped(pm.exports, sub);
          var hit = (t && asPath(normalize(at + "/" + t))) || asPath(normalize(at + "/" + sub));
          if (hit) return hit;
        }
        if (dir === "/") break;
      }
    }
    throw Object.assign(new Error("Cannot find module '" + name + "' from '" + from + "'"), { code: "MODULE_NOT_FOUND" });
  }
  function requirer(from) {
    var require = function (name) { return load(resolve(name, from)); };
    require.resolve = function (name) { return resolve(name, from); };
    require.cache = modules;
    require.main = undefined;
    require.extensions = {};
    require.ensure = undefined;
    return require;
  }
  function load(path) {
    if (has(modules, path)) return modules[path].exports;
    if (path.slice(0, 5) === "node:") { var b = modules[path] = { exports: {} }; b.exports = builtins[path.slice(5)](); return b.exports; }
    var m = modules[path] = { exports: {}, id: path, filename: path, loaded: false, children: [], paths: [], parent: null };
    var good = false;
    try {
      if (/\.json$/.test(path)) m.exports = JSON.parse(has(overlay, path) ? overlay[path] : disk.text(path));
      else {
        m.require = requirer(path);
        (has(overlay, path) ? new Function("exports", "require", "module", overlay[path]) : disk.module(path)).call(m.exports, m.exports, m.require, m, path, dirname(path), "file://" + path);
      }
      good = m.loaded = true;
    } finally { if (!good) delete modules[path]; }
    return m.exports;
  }
  var host = load.bind(null);
  function dep(name) { return load(resolve(name, "/deps/index.js")); }

  function bytes(p) { var v = has(overlay, p) ? overlay[p] : disk.bytes(p); return typeof v === "string" ? BufferOf().from(v) : BufferOf().from(v); }
  function BufferOf() { return dep("buffer/").Buffer; }
  function read(p, o) {
    p = absolute(p);
    if (kind(p) !== "f") throw kind(p) === "d" ? Object.assign(new Error("EISDIR: illegal operation on a directory, read"), { code: "EISDIR" }) : missing("open", p);
    var e = typeof o === "string" ? o : o && o.encoding;
    if (!e) return bytes(p);
    if (/^utf-?8$/i.test(e)) return has(overlay, p) && typeof overlay[p] === "string" ? overlay[p] : disk.text(p);
    return bytes(p).toString(e);
  }
  function stat(p) {
    p = absolute(p);
    var k = kind(p);
    if (!k) throw missing("stat", p);
    return { isFile: function () { return k === "f"; }, isDirectory: function () { return k === "d"; }, isSymbolicLink: function () { return false; }, size: 0, mtime: new Date(0), mtimeMs: 0, mode: 33188 };
  }
  function list(p, o) {
    p = absolute(p);
    if (kind(p) !== "d") throw missing("scandir", p);
    var names = disk.type(p) === "d" ? disk.list(p).slice() : [];
    Object.keys(overlay).concat(Object.keys(overlayDirs)).forEach(function (f) { if (dirname(f) === p && names.indexOf(f.slice(f.lastIndexOf("/") + 1)) < 0) names.push(f.slice(f.lastIndexOf("/") + 1)); });
    names = names.filter(function (n) { return kind(p + "/" + n); }).sort();
    if (o && o.recursive) names.slice().forEach(function (n) { if (kind(p + "/" + n) === "d") list(p + "/" + n, { recursive: true }).forEach(function (s) { names.push(n + "/" + s); }); });
    return o && o.withFileTypes ? names.map(function (n) { return Object.assign(stat(p + "/" + n), { name: n, path: p, parentPath: p }); }) : names;
  }
  function makeFs() {
    var fs = {
      readFileSync: read, statSync: stat, lstatSync: stat, readdirSync: list,
      existsSync: function (p) { return !!kind(absolute(p)); }, accessSync: function (p) { stat(p); }, realpathSync: function (p) { return absolute(p); },
      writeFileSync: function (p, d) { p = absolute(p); overlay[p] = d; overlayDirs[dirname(p)] = true; }, appendFileSync: function (p, d) { p = absolute(p); overlay[p] = (kind(p) ? read(p, "utf8") : "") + d; },
      mkdirSync: function (p) { for (p = absolute(p); p !== "/"; p = dirname(p)) overlayDirs[p] = true; }, unlinkSync: function (p) { overlay[absolute(p)] = null; }, rmSync: function (p) { overlay[absolute(p)] = null; delete overlayDirs[absolute(p)]; }, rmdirSync: function (p) { delete overlayDirs[absolute(p)]; },
      constants: {},
    };
    fs.realpathSync.native = fs.realpathSync;
    fs.promises = {};
    Object.keys(fs).forEach(function (k) {
      if (!/Sync$/.test(k)) return;
      var f = fs[k], n = k.slice(0, -4);
      fs.promises[n] = function () { var a = arguments; return Promise.resolve().then(function () { return f.apply(fs, a); }); };
      fs[n] = function () {
        var a = Array.prototype.slice.call(arguments), cb = a.pop();
        setImmediate(function () { var r; try { r = f.apply(fs, a); } catch (e) { return cb(e); } if (n === "exists") cb(r); else cb(null, r); });
      };
    });
    return fs;
  }

  var asserted = 0, trace = 2166136261;
  function note(v) {
    asserted++;
    if (!config.trace || (typeof v === "object" && v !== null) || typeof v === "function" || typeof v === "symbol") return v;
    var s = typeof v + String(v);
    for (var i = 0, n = Math.min(s.length, 200); i < n; i++) trace = Math.imul(trace ^ s.charCodeAt(i), 16777619);
    return v;
  }
  function digest(v) {
    var s = typeof v === "string" ? v : JSON.stringify(v, function (k, x) { return typeof x === "bigint" ? x + "n" : x instanceof RegExp ? String(x) : x; });
    trace = Math.imul(trace ^ parseInt(hash(String(s)), 16), 16777619);
  }
  function counted(f) {
    var g = function () { note(arguments[0]); return f.apply(this, arguments); };
    Object.keys(f).forEach(function (k) { g[k] = typeof f[k] === "function" && !/^[A-Z]/.test(k) ? function () { note(arguments[0]); return f[k].apply(f, arguments); } : f[k]; });
    return g;
  }
  function makeAssert() {
    var a = dep("assert/"), c = counted(a);
    c.AssertionError = a.AssertionError;
    c.strict = counted(a.strict || a);
    c.strict.strict = c.strict;
    return c;
  }
  function makeChai() {
    var chai = dep((config.chai || "chai") + "/");
    var copy = Object.assign({}, chai);
    copy.expect = counted(chai.expect);
    copy.assert = counted(chai.assert);
    copy.should = chai.should;
    var use = chai.use;
    copy.use = function (f) { use.call(chai, f); Object.keys(chai).forEach(function (k) { if (!has(copy, k)) copy[k] = chai[k]; }); return copy; };
    copy.default = copy;
    return copy;
  }

  var hash = function (s) { for (var h = 2166136261, i = 0; i < s.length; i++) h = Math.imul(h ^ s.charCodeAt(i), 16777619); return (h >>> 0).toString(16); };
  var expected;
  function makeExpect() {
    if (expected) return expected;
    var expect = dep("expect/"), format = dep("pretty-format");
    expect = expect.expect || expect.default || expect;
    var show = function (v) { try { return format.format(v, { escapeRegex: true, printFunctionName: false }); } catch (e) { return "unprintable " + e; } };
    var snap = function (v) { note(); digest(show(v)); return { pass: !this.isNot, message: function () { return "snapshot"; } }; };
    var thrown = function (f) { var e; try { if (typeof f === "function") f(); else e = f; } catch (x) { e = x; } return snap.call(this, e && e.message); };
    expect.extend({
      toMatchSnapshot: snap, toMatchInlineSnapshot: snap, toMatchFileSnapshot: snap, toThrowErrorMatchingSnapshot: thrown, toThrowErrorMatchingInlineSnapshot: thrown,
      toBeTrue: function (v) { return { pass: v === true, message: function () { return show(v) + " is not true"; } }; },
      toBeFalse: function (v) { return { pass: v === false, message: function () { return show(v) + " is not false"; } }; },
      toBeTypeOf: function (v, t) { return { pass: typeof v === t, message: function () { return "typeof is " + typeof v; } }; },
      toHaveBeenCalledOnce: function (f) { return { pass: f.mock.calls.length === 1, message: function () { return "called " + f.mock.calls.length + " times"; } }; },
      toSatisfy: function (v, f) { return { pass: !!f(v), message: function () { return show(v) + " does not satisfy"; } }; },
    });
    expected = function (v) { note(v); return expect.apply(this, arguments); };
    Object.keys(expect).forEach(function (k) { expected[k] = expect[k]; });
    expected.addSnapshotSerializer = function () {};
    expected.soft = expected;
    expected.fail = function (m) { throw new Error(m || "expect.fail"); };
    expected.unreachable = expected.fail;
    return expected;
  }

  function Suite(name, parent) { this.name = name; this.parent = parent; this.items = []; this.hooks = { before: [], after: [], beforeEach: [], afterEach: [] }; this.skip = parent ? parent.skip : false; this.only = false; this.ctx = Object.create(parent ? parent.ctx : base); }
  var base = { timeout: function () { return this; }, slow: function () { return this; }, retries: function () { return this; }, skip: function () { throw SKIP; }, currentTest: {}, test: {}, addMatchers: function (m) {
    var all = {};
    Object.keys(m).forEach(function (k) {
      all[k] = function (v) {
        var c = { actual: v, isNot: this.isNot, env: { equals_: this.equals } }, good = m[k].apply(c, Array.prototype.slice.call(arguments, 1));
        return { pass: !!good, message: function () { var t = c.message && c.message(); return String(Array.isArray(t) ? t[good ? 1 : 0] : t || k); } };
      };
    });
    makeExpect().extend(all);
  } };
  var SKIP = { skip: true };
  var root = new Suite("", null), current = root, anyOnly = false, counts = { ok: 0, fail: 0, skip: 0 };
  function title(n) { return typeof n === "function" ? n.name || "anonymous" : String(n); }
  function describe(name, a, b) {
    var fn = typeof a === "function" ? a : b, s = new Suite(title(name), current);
    if ((a && typeof a === "object" && a.skip) || (b && typeof b === "object" && b.skip)) s.skip = true;
    current.items.push(s);
    var saved = current;
    current = s;
    try { if (fn) { var r = fn.call(Object.assign(Object.create(s.ctx), { timeout: base.timeout }), s.ctx); if (r && r.then) s.loading = r; } } finally { current = saved; }
    return s;
  }
  function skipSuite(name, a, b) { var saved = current.skip; current.skip = true; try { return describe(name, a, b); } finally { current.skip = saved; } }
  function it(name, a, b) {
    var fn = typeof a === "function" ? a : b, o = typeof a === "object" ? a : typeof b === "object" ? b : null;
    var t = { test: true, name: title(name), fn: fn, skip: !fn || !!(o && (o.skip || o.todo)), only: false, timeout: base.timeout, slow: base.slow, retries: base.retries, addMatcherResult: function () {}, addExpectationResult: function () {} };
    current.items.push(t);
    return t;
  }
  function only(f) { return function () { anyOnly = true; var r = f.apply(this, arguments); r.only = true; return r; }; }
  function skipped() { var t = it.apply(this, arguments); t.skip = true; return t; }
  function printf(name, args, i) {
    var n = 0;
    name = title(name);
    if (args.length === 1 && args[0] && typeof args[0] === "object") name = name.replace(/\$([\w.]+)/g, function (_, p) { return String(p.split(".").reduce(function (o, k) { return o == null ? o : o[k]; }, args[0])); });
    return name.replace(/%([sdifjop#%])/g, function (m, c) { if (c === "%") return "%"; if (c === "#") return i; if (n >= args.length) return m; var v = args[n++]; try { return c === "j" || c === "o" || c === "p" ? JSON.stringify(v) : c === "s" && typeof v === "object" ? JSON.stringify(v) : String(v); } catch (e) { return "?"; } });
  }
  function each(f) {
    return function (table) {
      if (table && table.raw) {
        var keys = table.raw[0].split("|").map(function (s) { return s.trim(); }), rows = [];
        for (var i = 1; i < arguments.length; i += keys.length) { var r = {}; for (var j = 0; j < keys.length; j++) r[keys[j]] = arguments[i + j]; rows.push(r); }
        table = rows;
      }
      return function (name, a, b) {
        var fn = typeof a === "function" ? a : b;
        table.forEach(function (row, i) { var args = Array.isArray(row) ? row : [row]; f(printf(name, args, i), fn.length > args.length ? function (done) { return fn.apply(this, args.concat(done)); } : function () { return fn.apply(this, args); }); });
      };
    };
  }
  function hook(kind) { return function (a, b) { var f = typeof a === "function" ? a : b; if (f) current.hooks[kind].push(f); }; }
  describe.skip = skipSuite;
  describe.only = only(describe);
  describe.each = each(describe);
  describe.each.skip = each(skipSuite);
  describe.skip.each = each(skipSuite);
  describe.todo = skipSuite;
  describe.skipIf = function (c) { return c ? skipSuite : describe; };
  describe.runIf = function (c) { return c ? describe : skipSuite; };
  describe.concurrent = describe.sequential = describe;
  it.skip = skipped;
  it.only = only(it);
  it.each = each(it);
  it.skip.each = each(skipped);
  it.only.each = each(it.only);
  it.todo = skipped;
  it.fails = it.failing = function (name, a, b) { var fn = typeof a === "function" ? a : b; return it(name, function () { var c = this; return Promise.resolve().then(function () { return fn.call(c); }).then(function () { throw new Error("expected to fail"); }, function () {}); }); };
  it.skipIf = function (c) { return c ? skipped : it; };
  it.runIf = function (c) { return c ? it : skipped; };
  it.concurrent = it.sequential = it;
  it.skip.failing = it.skip.fails = skipped;

  function clean(s) { return String(s).replace(/\d{4}-\d\d-\d\dT\d\d:\d\d:[\d.]+Z/g, "TIME").replace(/[\u0000-\u001f\u007f-\uffff]/g, function (c) { return c === "\n" ? "\\n" : "\\u" + ("0000" + c.charCodeAt(0).toString(16)).slice(-4); }); }
  function text(e) { try { return clean(e && e.message !== undefined && e.name ? e.name + ": " + e.message : e).slice(0, 400); } catch (x) { return "unprintable"; } }
  function report(status, name, e) {
    counts[status]++;
    out(status + "\t" + asserted + "\t" + (trace >>> 0).toString(16) + "\t" + clean(name).slice(0, 300) + (status === "fail" ? "\t" + text(e) + (config.stacks && e && e.stack ? "\n" + e.stack : "") : ""));
    asserted = 0;
    trace = 2166136261;
  }
  var hung = [];
  function invoke(fn, ctx, args, limit) {
    return new Promise(function (resolve, reject) {
      var done = false, timer, savedError = onError;
      function finish(f, v) { if (done) return; done = true; onError = savedError; hung.pop(); clear(timer); f(v); }
      onError = function (e) { if (listeners.uncaughtException && listeners.uncaughtException.length) process.emit("uncaughtException", e); else finish(reject, e); };
      hung.push(function () { finish(reject, new Error("test never finished")); });
      timer = new Timer(function () { finish(reject, new Error("test timed out")); }, [], now + (limit || 120000));
      queue.push(timer);
      wake();
      try {
        var r;
        if (args) r = fn.apply(ctx, args);
        else if (fn.length > 0 && !config.noDone) {
          var cb = function (e) { finish(e ? reject : resolve, e); };
          cb.fail = function (e) { finish(reject, e || new Error("done.fail")); };
          r = fn.call(ctx, cb);
          if (!r || typeof r.then !== "function") return;
        } else r = fn.call(ctx);
        if (r && typeof r.then === "function") r.then(function (v) { finish(resolve, v); }, function (e) { finish(reject, e); });
        else finish(resolve, r);
      } catch (e) { finish(reject, e); }
    });
  }
  idle = function () { if (hung.length) { hung[hung.length - 1](); wake(); } };
  function marks(s) { return s.items.some(function (i) { return i.only || (!i.test && marks(i)); }); }
  async function hooks(list, ctx) { for (var i = 0; i < list.length; i++) await invoke(list[i], ctx); }
  async function runSuite(s, prefix, forced, befores, afters) {
    var name = prefix ? prefix + " > " + s.name : s.name, limited = anyOnly && !forced && marks(s), failed = null;
    if (s.loading) await s.loading;
    if (anyOnly && !forced && !limited) return;
    befores = befores.concat(s.hooks.beforeEach);
    afters = s.hooks.afterEach.concat(afters);
    if (!s.skip) try { await hooks(s.hooks.before, s.ctx); } catch (e) { if (e === SKIP) s.skip = true; else { failed = e; report("fail", name + " > before", e); } }
    for (var i = 0; i < s.items.length; i++) {
      var t = s.items[i];
      if (limited && !t.only && (t.test || !marks(t))) continue;
      if (!t.test) { if (s.skip) t.skip = true; await runSuite(t, name, forced || t.only, befores, afters); continue; }
      var full = name ? name + " > " + t.name : t.name;
      if (t.skip || s.skip || failed || (config.skipTests && config.skipTests.test(full))) { report("skip", full); continue; }
      var status = "ok", error = undefined, ctx = Object.create(s.ctx);
      ctx.test = { title: t.name, fullTitle: function () { return full; }, parent: s, timeout: base.timeout };
      s.ctx.currentTest = ctx.test;
      if (expected) expected.setState({ currentTestName: full, assertionCalls: 0, expectedAssertionsNumber: null, isExpectingAssertions: false });
      try {
        await hooks(befores, s.ctx);
        await invoke(t.fn, config.sharedThis ? s.ctx : ctx, config.context ? [config.context === "expect" ? { expect: makeExpect(), task: ctx.test, skip: base.skip, onTestFinished: function () {} } : {}] : null);
        if (expected) { var st = expected.getState(); if (st.expectedAssertionsNumber !== null && st.expectedAssertionsNumber !== undefined && st.expectedAssertionsNumber !== st.assertionCalls) throw new Error("expected " + st.expectedAssertionsNumber + " assertions, got " + st.assertionCalls); if (st.suppressedErrors && st.suppressedErrors.length) { var se = st.suppressedErrors[0]; expected.setState({ suppressedErrors: [] }); throw se; } }
      } catch (e) { if (e === SKIP) status = "skip"; else { status = "fail"; error = e; } }
      try { await hooks(afters, s.ctx); } catch (e) { if (status === "ok") { status = "fail"; error = e; } }
      if (fw === "jasmine") G.jest.restoreAllMocks();
      report(status, full, error);
    }
    if (!s.skip) try { await hooks(s.hooks.after, s.ctx); } catch (e) { report("fail", name + " > after", e); }
  }

  function Tap(name, tape) { this.name = name; this.first = null; this.planned = null; this.seen = 0; this.tape = tape; this.children = []; this.finished = false; this.wait = null; this.ended = new Promise(function (r) { this.end_ = r; }.bind(this)); this.cleanups = []; this.befores = []; this.afters = []; this.fixtures = {}; }
  Tap.prototype = {
    record: function (good, message, e) {
      asserted++;
      this.seen++;
      if (!good && !this.first) this.first = e || new Error(message || "assertion failed");
      if (this.planned !== null && this.seen >= this.planned && !this.children.length) this.end_();
      return !!good;
    },
    attempt: function (f, message) { try { f(); return this.record(true); } catch (e) { return this.record(false, message, e); } },
    plan: function (n) { this.planned = n; if (n === 0) this.end_(); },
    end: function (e) { if (e) this.record(false, "", e); this.end_(); },
    pass: function () { return this.record(true); },
    fail: function (m) { return this.record(false, m || "fail"); },
    skip: function () {},
    comment: function () {},
    diagnostic: function () {},
    timeout: function () {},
    timeoutAfter: function () {},
    setTimeout: function () {},
    teardown: function (f) { this.cleanups.push(f); },
    beforeEach: function (f) { this.befores.push(f); },
    afterEach: function (f) { this.afters.push(f); },
    before: function (f) { f(); },
    after: function (f) { this.cleanups.push(f); },
    ok: function (v, m) { return this.record(v, m || "not ok"); },
    notOk: function (v, m) { return this.record(!v, m || "expected falsy"); },
    error: function (e, m) { return this.record(!e, m, e); },
    equal: function (a, b, m) { note(a); asserted--; return this.record(Object.is(a, b), m || text(a) + " is not " + text(b)); },
    not: function (a, b, m) { return this.record(!Object.is(a, b), m || "same"); },
    looseEqual: function (a, b, m) { return this.record(a == b, m); },
    same: function (a, b, m) { return this.attempt(function () { dep("assert/").deepEqual(a, b); }, m); },
    strictSame: function (a, b, m) { return this.attempt(function () { dep("assert/").deepStrictEqual(a, b); }, m); },
    notSame: function (a, b, m) { return this.attempt(function () { dep("assert/").notDeepEqual(a, b); }, m); },
    match: function (a, b, m) { return this.attempt(function () { if (b instanceof RegExp) { if (!b.test(a)) throw new Error(text(a) + " does not match " + b); } else dep("expect/").expect(a).toMatchObject(b); }, m); },
    notMatch: function (a, b, m) { return this.record(!(b instanceof RegExp && b.test(a)), m); },
    type: function (v, t, m) { return this.record(typeof t === "string" ? typeof v === t || (v && v.constructor && v.constructor.name === t) || (t === "null" && v === null) : v instanceof t, m || "wrong type"); },
    throws: function (f, a, m) {
      try { f(); } catch (e) {
        var good = true;
        if (a instanceof RegExp) good = a.test(String(e)) || a.test(e && e.message);
        else if (typeof a === "function") good = a.prototype && e instanceof a ? true : a.prototype instanceof Error || a === Error ? false : a.call({}, e) === true;
        else if (a && typeof a === "object") good = Object.keys(a).every(function (k) { return a[k] instanceof RegExp ? a[k].test(e[k]) : e[k] === a[k]; }) && (!(a instanceof Error) || e.message === a.message);
        return this.record(good, typeof m === "string" ? m : "wrong error", good ? undefined : e);
      }
      return this.record(false, typeof m === "string" ? m : "did not throw");
    },
    doesNotThrow: function (f, m) { try { f(); return this.record(true); } catch (e) { return this.record(false, m, e); } },
    rejects: async function (p, a) { try { await (typeof p === "function" ? p() : p); } catch (e) { return this.record(true); } return this.record(false, "did not reject"); },
    resolves: async function (p) { try { await (typeof p === "function" ? p() : p); return this.record(true); } catch (e) { return this.record(false, "", e); } },
    resolveMatch: async function (p, v) { return this.match(await (typeof p === "function" ? p() : p), v); },
    test: function (name, a, b) {
      var t = this, c = new Tap(t.name + " > " + (typeof name === "function" ? name.name || "anonymous" : name), t.tape), fn = typeof name === "function" ? name : typeof a === "function" ? a : b, o = typeof a === "object" ? a : typeof b === "object" ? b : null;
      if (!fn || (o && (o.skip || o.todo))) { report("skip", c.name); return Promise.resolve(); }
      c.parent = t;
      t.tail = (t.tail || Promise.resolve()).then(async function () { for (var f of t.befores) await f(c); await c.run(fn); for (var g of t.afters) await g(c); });
      t.children.push(t.tail);
      return t.tail;
    },
    run: async function (fn) {
      var t = this, r;
      try {
        await invoke(function () {
          r = fn.call(t, t, function (e) { t.end(e); });
          if (r && typeof r.then === "function") return r;
          if ((t.planned !== null && !t.children.length) || config.framework === "tape" || (config.framework === "tap" && !t.children.length && /\.(end|plan)\(/.test(Function.prototype.toString.call(fn)) && fn.length > 0)) return t.ended;
        }, t, []);
      } catch (e) { if (e !== SKIP) t.record(false, "", e); }
      for (var i = 0; i < t.children.length; i++) await t.children[i];
      for (i = 0; i < t.cleanups.length; i++) try { await t.cleanups[i](); } catch (e) { t.record(false, "", e); }
      if (t.planned !== null && t.seen + t.children.length !== t.planned && !t.first) t.first = new Error("planned " + t.planned + ", ran " + (t.seen + t.children.length));
      report(t.first ? "fail" : "ok", t.name, t.first);
    },
  };
  var P = Tap.prototype;
  P.is = P.strictEqual = P.strictEquals = P.equals = P.isEqual = P.equal;
  P.isNot = P.notEqual = P.notEquals = P.notStrictEqual = P.isNotEqual = P.not;
  P.true = P.assert = P.ok;
  P.false = P.notok = P.notOk;
  P.ifError = P.ifErr = P.iferror = P.error;
  P.deepEqual = P.deepEquals = P.isEquivalent = P.strictDeepEqual = P.deepStrictEqual = P.strictSame;
  P.deepLooseEqual = P.looseDeepEqual = P.same;
  P.notDeepEqual = P.notStrictSame = P.notSame;
  P.has = P.hasStrict = P.matchObject = P.match;
  P.matchOnly = P.strictSame;
  P.matchSnapshot = function (v) { makeExpect()(v).toMatchSnapshot(); return this.record(true); };
  P.doesNotMatch = P.notMatch;
  P.throw = P.throws;
  P.notThrow = P.doesNotThrow;
  P.context = { set: function () {} };
  function tapTest(fw) {
    var test = function (name, a, b) {
      var fn = typeof name === "function" ? name : typeof a === "function" ? a : b, o = typeof a === "object" ? a : typeof b === "object" ? b : null;
      var label = typeof name === "function" ? name.name || "anonymous" : String(name);
      var item = it(label, fn && function () {});
      if (!fn || (o && (o.skip || o.todo))) { item.skip = true; return Promise.resolve(); }
      item.tap = fn;
      return Promise.resolve();
    };
    test.skip = skipped;
    test.todo = skipped;
    test.only = test;
    test.onFinish = test.onFailure = function () {};
    test.test = test;
    test.default = test;
    return test;
  }
  var runPlain = runSuite;
  runSuite = async function (s, prefix, forced, befores, afters) {
    var plain = [];
    var name = prefix ? prefix + " > " + s.name : s.name;
    if (!s.items.some(function (t) { return t.tap; })) return runPlain(s, prefix, forced, befores, afters);
    for (var i = 0; i < s.items.length; i++) {
      var t = s.items[i];
      if (t.tap && !t.skip) await new Tap(name ? name + " > " + t.name : t.name).run(t.tap);
      else if (t.test && !t.fn) report("skip", name + " > " + t.name);
      else { plain = new Suite("", null); plain.items = [t]; plain.hooks = s.hooks; await runPlain(plain, name, forced, befores, afters); }
    }
  };

  function rootTap() {
    var t = new Tap("root"), test = tapTest("tap");
    "ok notOk equal not same strictSame notSame match notMatch type throws doesNotThrow pass fail is true false equals notEqual deepEqual rejects resolves matchSnapshot strictEqual".split(" ").forEach(function (k) { test[k] = function () { var a = arguments, p = new Tap("top level " + k), r = p[k].apply(p, a); it("top level " + k, function () { return Promise.resolve(r).then(function () { if (p.first) throw p.first; }); }); return r; }; });
    test.plan = test.end = test.comment = test.teardown = test.jobs = test.setTimeout = test.autoend = test.pragma = function () {};
    test.beforeEach = hook("beforeEach");
    test.afterEach = hook("afterEach");
    test.before = function (f) { f(); };
    test.t = test.tap = test;
    test.fixture = function (k, v) { return { fixture: k, content: v }; };
    test.testdir = function () { return "/tmp/tap"; };
    test.mockImport = test.mock = function () { throw new Error("tap mocks are not supported"); };
    test.intercept = function () { return function () { return []; }; };
    return test;
  }
  function uvu() {
    var make = function (name) {
      var s = new Suite(name || "", null), test = function (n, f) { s.items.push({ test: true, name: String(n), fn: function () { return f.call(this, ctx); }, skip: false }); }, ctx = {};
      test.skip = function (n) { s.items.push({ test: true, name: String(n), skip: true }); };
      test.only = test;
      test.before = function (f) { s.hooks.before.push(function () { return f(ctx); }); };
      test.after = function (f) { s.hooks.after.push(function () { return f(ctx); }); };
      test.before.each = function (f) { s.hooks.beforeEach.push(function () { return f(ctx); }); };
      test.after.each = function (f) { s.hooks.afterEach.push(function () { return f(ctx); }); };
      test.run = function () { current.items.push(s); };
      return test;
    };
    var test = make("");
    return { test: test, suite: make };
  }
  function uvuAssert() {
    var a = dep("assert/"), o = {
      ok: function (v, m) { a.ok(v, m); }, not: function (v, m) { a.ok(!v, m); }, is: function (x, y, m) { if (x !== y) throw new Error(m || text(x) + " is not " + text(y)); }, equal: function (x, y, m) { a.deepStrictEqual(x, y, m); },
      type: function (v, t) { if (typeof v !== t) throw new Error("typeof " + typeof v); }, instance: function (v, t) { if (!(v instanceof t)) throw new Error("not an instance"); },
      match: function (s, r) { if (!(typeof r === "string" ? s.indexOf(r) >= 0 : r.test(s))) throw new Error(text(s) + " does not match " + r); }, unreachable: function (m) { throw new Error(m || "unreachable"); },
      throws: function (f, m) { try { f(); } catch (e) { if (typeof m === "function" ? !m(e) : m instanceof RegExp ? !m.test(e.message) : typeof m === "string" && e.message.indexOf(m) < 0) throw new Error("wrong error " + text(e)); return; } throw new Error("did not throw"); },
      snapshot: function (x, y) { if (String(x) !== String(y)) throw new Error("snapshot differs"); }, fixture: function (x, y) { if (String(x) !== String(y)) throw new Error("fixture differs"); },
    };
    var r = counted(o.ok);
    Object.keys(o).forEach(function (k) { r[k] = function () { note(arguments[0]); return o[k].apply(o, arguments); }; });
    r.is.not = function (x, y) { note(x); if (x === y) throw new Error("same"); };
    r.not.equal = function (x, y) { note(x); a.notDeepStrictEqual(x, y); };
    r.not.throws = function (f) { f(); };
    r.not.match = function (s, x) { if (typeof x === "string" ? s.indexOf(x) >= 0 : x.test(s)) throw new Error("matches"); };
    r.not.type = function (v, t) { if (typeof v === t) throw new Error("type"); };
    r.not.instance = function (v, t) { if (v instanceof t) throw new Error("instance"); };
    return r;
  }
  function should() {
    var test = function (n, f) { return it(n, f); };
    Object.assign(test, it);
    test.should = test;
    test.describe = describe;
    test.run = test.runWhen = test.parallel = test.runParallel = function () {};
    test.beforeEach = hook("beforeEach");
    test.afterEach = hook("afterEach");
    test.it = test;
    test.default = test;
    return test;
  }
  function jestObject() {
    var mock = dep("jest-mock"), moduleMocker = new mock.ModuleMocker(G), clock = null, env = [];
    var j = {
      fn: moduleMocker.fn.bind(moduleMocker), spyOn: moduleMocker.spyOn.bind(moduleMocker), mocked: function (x) { return x; }, genMockFunction: moduleMocker.fn.bind(moduleMocker), isMockFunction: moduleMocker.isMockFunction.bind(moduleMocker),
      clearAllMocks: function () { moduleMocker.clearAllMocks(); return j; }, resetAllMocks: function () { moduleMocker.resetAllMocks(); return j; }, restoreAllMocks: function () { moduleMocker.restoreAllMocks(); return j; },
      setTimeout: function () { return j; }, setConfig: function () { return j; }, resetModules: function () { Object.keys(modules).forEach(function (k) { if (k.slice(0, 5) !== "node:" && k.slice(0, 6) !== "/deps/") delete modules[k]; }); return j; },
      useFakeTimers: function (o) { if (clock) clock.uninstall(); clock = dep("@sinonjs/fake-timers").withGlobal(G).install({ now: o && o.now !== undefined ? o.now : Date.now(), toFake: (o && o.toFake) || ["Date", "setTimeout", "clearTimeout", "setInterval", "clearInterval", "setImmediate", "clearImmediate"] }); return j; },
      useRealTimers: function () { if (clock) clock.uninstall(); clock = null; return j; },
      setSystemTime: function (t) { if (!clock) j.useFakeTimers({ toFake: ["Date"] }); clock.setSystemTime(t); return j; },
      getMockedSystemTime: function () { return clock ? new Date() : null; }, getRealSystemTime: function () { return Date.now(); }, getTimerCount: function () { return clock.countTimers(); }, isFakeTimers: function () { return !!clock; },
      advanceTimersByTime: function (n) { clock.tick(n); return j; }, runAllTimers: function () { clock.runAll(); return j; }, runOnlyPendingTimers: function () { clock.runToLast(); return j; }, advanceTimersToNextTimer: function () { clock.next(); return j; }, clearAllTimers: function () { clock.reset(); },
      advanceTimersByTimeAsync: function (n) { return clock.tickAsync(n); }, runAllTimersAsync: function () { return clock.runAllAsync(); },
      requireActual: function (n) { return host(resolve(n, config.root + "/index.js")); }, mock: function () { return j; }, unmock: function () { return j; }, doMock: function () { return j; },
      stubGlobal: function (k, v) { env.push([k, has(G, k), G[k]]); G[k] = v; return j; }, unstubAllGlobals: function () { env.reverse().forEach(function (e) { if (e[1]) G[e[0]] = e[2]; else delete G[e[0]]; }); env = []; return j; }, stubEnv: function (k, v) { process.env[k] = v; return j; }, unstubAllEnvs: function () { return j; },
      hoisted: function (f) { return f(); }, waitFor: async function (f) { for (var i = 0; ; i++) try { return await f(); } catch (e) { if (i > 50) throw e; await new Promise(function (r) { setTimeout(r, 50); }); } },
    };
    return j;
  }
  function URLShim(input, base) {
    var m = /^([a-z][a-z0-9+.-]*):(?:\/\/([^\/?#]*))?([^?#]*)(\?[^#]*)?(#.*)?$/i.exec(input);
    if (!m) {
      if (base === undefined) throw new TypeError("Invalid URL");
      var b = new URLShim(String(base.href || base)), p = String(input);
      return new URLShim(b.protocol + (b.host || b.protocol === "file:" ? "//" : "") + b.host + (p[0] === "/" ? p : p[0] === "#" ? b.pathname + b.search + p : normalize(b.pathname.replace(/[^\/]*$/, "") + p)));
    }
    this.protocol = m[1].toLowerCase() + ":";
    this.host = this.hostname = m[2] || "";
    this.pathname = m[3] || (m[2] ? "/" : "");
    this.search = m[4] || "";
    this.hash = m[5] || "";
    this.href = this.protocol + (m[2] !== undefined ? "//" : "") + this.host + this.pathname + this.search + this.hash;
    this.origin = this.protocol + "//" + this.host;
  }
  URLShim.prototype.toString = function () { return this.href; };
  function Encoder() {}
  Encoder.prototype.encode = function (s) { return new Uint8Array(BufferOf().from(s === undefined ? "" : String(s), "utf8")); };
  function Decoder(e, o) { this.encoding = String(e || "utf-8").toLowerCase(); this.fatal = !!(o && o.fatal); }
  Decoder.prototype.decode = function (b) {
    if (!b) return "";
    var B = BufferOf(), u = b.buffer ? B.from(b.buffer, b.byteOffset, b.byteLength) : B.from(b), s = u.toString(/^utf-?8$/.test(this.encoding) ? "utf8" : "latin1");
    if (this.fatal && B.from(s, "utf8").compare(u) !== 0) throw new TypeError("The encoded data was not valid");
    return s.charCodeAt(0) === 0xfeff ? s.slice(1) : s;
  };
  var builtins = {
    fs: makeFs,
    "fs/promises": function () { return load("node:fs").promises; },
    path: function () { var p = dep("path-browserify"); p.posix = p; p.win32 = p.win32 || p; return p; },
    "path/posix": function () { return load("node:path"); },
    assert: makeAssert,
    "assert/strict": function () { return load("node:assert").strict; },
    util: function () { return Object.assign({}, dep("util/"), { TextEncoder: G.TextEncoder, TextDecoder: G.TextDecoder, isDeepStrictEqual: function (a, b) { try { dep("assert/").deepStrictEqual(a, b); return true; } catch (e) { return false; } } }); },
    events: function () { return dep("events/"); },
    buffer: function () { return dep("buffer/"); },
    url: function () { return { URL: URLShim, URLSearchParams: G.URLSearchParams, fileURLToPath: absolute, pathToFileURL: function (p) { return new URLShim("file://" + absolute(p)); }, parse: function (s) { try { return new URLShim(s); } catch (e) { return { href: s, pathname: s }; } } }; },
    os: function () { return { EOL: "\n", platform: function () { return "linux"; }, tmpdir: function () { return "/tmp"; }, cpus: function () { return [{}]; }, homedir: function () { return "/home"; }, type: function () { return "Linux"; } }; },
    module: function () { return { createRequire: function (p) { return requirer(absolute(p)); }, builtinModules: Object.keys(builtins) }; },
    timers: function () { return { setTimeout: G.setTimeout, clearTimeout: G.clearTimeout, setInterval: G.setInterval, clearInterval: G.clearInterval, setImmediate: G.setImmediate, clearImmediate: G.clearImmediate }; },
    "timers/promises": function () { return { setTimeout: function (ms, v) { return new Promise(function (r) { setTimeout(r, ms, v); }); }, setImmediate: function (v) { return new Promise(function (r) { setImmediate(r, v); }); } }; },
    perf_hooks: function () { return { performance: G.performance }; },
    crypto: function () { var c = { randomBytes: function (n) { var b = BufferOf().alloc(n); for (var i = 0; i < n; i++) b[i] = Math.floor(Math.random() * 256); return b; }, webcrypto: G.crypto }, pick = function (n) {
        n = n.toLowerCase().replace(/^rsa-/, "");
        var m = /^sha3-(\d+)$/.exec(n);
        if (m) return dep("@noble/hashes/sha3")["sha3_" + m[1]];
        if (n === "sha1") return dep("@noble/hashes/sha1").sha1;
        if (n === "ripemd160" || n === "rmd160") return dep("@noble/hashes/ripemd160").ripemd160;
        if (n === "blake2b512") return dep("@noble/hashes/blake2b").blake2b;
        if (n === "blake2s256") return dep("@noble/hashes/blake2s").blake2s;
        if (/^sha(224|256)$/.test(n)) return dep("@noble/hashes/sha256")[n];
        if (/^sha(384|512|512-224|512-256)$/.test(n)) return dep("@noble/hashes/sha512")[n.replace("-", "_")];
        throw new Error("Digest method not supported");
      }, stream = function (h) { return { update: function (d, e) { h.update(typeof d === "string" ? BufferOf().from(d, e) : new Uint8Array(d.buffer ? d : BufferOf().from(d))); return this; }, digest: function (e) { var b = BufferOf().from(h.digest()); return e ? b.toString(e) : b; } }; };
      c.createHash = function (n) { return stream(pick(n).create()); };
      c.createHmac = function (n, k) { return stream(dep("@noble/hashes/hmac").hmac.create(pick(n), typeof k === "string" ? BufferOf().from(k) : k)); };
      c.getHashes = function () { return ["sha1", "sha256", "sha512"]; };
      c.getCiphers = function () { return []; }; c.randomFillSync = function (b) { b.set(c.randomBytes(b.length)); return b; }; return c; },
    vm: function () { return { runInThisContext: function (s) { return (0, eval)(s); }, runInNewContext: function (s, o) { return Function("sandbox", "code", "with (sandbox) { return eval(code); }")(o || {}, s); }, createContext: function (o) { return o || {}; }, Script: function (s) { new Function(s); return { runInThisContext: function () { return (0, eval)(s); }, runInNewContext: function (o) { return load("node:vm").runInNewContext(s, o); } }; } }; },
    process: function () { return process; },
    tty: function () { return { isatty: function () { return false; } }; },
    constants: function () { return {}; },
    test: function () { var t = tapTest("node"); Object.assign(t, { describe: describe, suite: describe, it: it, test: t, before: hook("before"), after: hook("after"), beforeEach: hook("beforeEach"), afterEach: hook("afterEach"), mock: { method: function (o, k, f) { var s = jestObject().spyOn(o, k); if (f) s.mockImplementation(f); return s; }, fn: function (f) { return jestObject().fn(f); } } }); return t; },
    child_process: function () { return { spawn: noProcess, exec: noProcess, execFile: noProcess, fork: noProcess, execSync: noProcess, spawnSync: noProcess, execFileSync: noProcess }; },
    worker_threads: function () { return { isMainThread: true, parentPort: null, Worker: noProcess }; },
    string_decoder: function () { return dep("string_decoder/"); },
    querystring: function () { return { parse: function () { return {}; }, stringify: function () { return ""; } }; },
    http: function () { return {}; }, https: function () { return {}; }, net: function () { return {}; }, zlib: makeZlib, readline: function () { return {}; }, stream: function () { return dep(config.stream || "readable-stream"); }, v8: function () { return {}; }, async_hooks: function () { return {}; },
    host: function () { return config; },
    "require-from-string": function () { return fromString; },
    "module-from-string": function () { return { requireFromString: fromString, importFromStringSync: fromString }; },
    expect: function () { var e = Object.assign(function () { return makeExpect().apply(this, arguments); }, makeExpect()); e.spyOn = function (o, k) { return jestObject().spyOn(o, k); }; e.createSpy = function (f) { return jestObject().fn(f); }; return e; },
    "glob-promise": function () { return function () { return Promise.resolve([]); }; },
    chai: makeChai,
    esm: function () { return function (m) { return m.require; }; },
    mocha: function () { return G; },
    uvu: uvu,
    "uvu/assert": uvuAssert,
    tape: function () { return tapTest("tape"); },
    tap: rootTap,
    "micro-should": should,
    "@jest/globals": function () { return { describe: describe, it: it, test: it, expect: makeExpect(), jest: G.jest || (G.jest = jestObject()), beforeEach: hook("beforeEach"), afterEach: hook("afterEach"), beforeAll: hook("before"), afterAll: hook("after") }; },
    vitest: function () { var o = Object.assign({}, load("node:@jest/globals")); o.vi = o.vitest = o.jest; o.assert = makeChai().assert; o.expectTypeOf = function () { return new Proxy(function () {}, { get: function (t, k, r) { return r; }, apply: function (t, s, a) { return new Proxy(t, this); } }); }; o.bench = function () {}; o.assertType = function () {}; o.onTestFinished = function () {}; return o; },
    "@hapi/lab": function () { return { script: function () { return { describe: describe, it: it, before: hook("before"), after: hook("after"), beforeEach: hook("beforeEach"), afterEach: hook("afterEach"), test: it, expect: null }; } }; },
  };
  function fromString(code) { var m = { exports: {} }; new Function("exports", "require", "module", code)(m.exports, requirer(config.root + "/index.js"), m); return m.exports; }
  function makeZlib() {
    var p = dep("pako"), z = { constants: {} }, one = { deflateSync: "deflate", deflateRawSync: "deflateRaw", gzipSync: "gzip", inflateSync: "inflate", inflateRawSync: "inflateRaw", gunzipSync: "ungzip", unzipSync: "ungzip" };
    Object.keys(one).forEach(function (k) {
      z[k] = function (d, o) { return BufferOf().from(p[one[k]](typeof d === "string" ? BufferOf().from(d) : d, o)); };
      z[k.slice(0, -4)] = function (d, o, f) { var cb = f || o, r; try { r = z[k](d, f ? o : undefined); } catch (e) { return void setImmediate(cb, e); } setImmediate(cb, null, r); };
    });
    return z;
  }
  function noProcess() { throw Object.assign(new Error("processes are not available"), { code: "ENOSYS" }); }

  define("Buffer", BufferOf());
  define("TextEncoder", Encoder);
  define("TextDecoder", Decoder);
  define("URL", URLShim);
  define("crypto", { getRandomValues: function (a) { for (var i = 0; i < a.length; i++) a[i] = Math.floor(Math.random() * 4294967296); return a; }, randomUUID: function () { return "00000000-0000-4000-8000-000000000000"; } });
  function Abort() { this.signal = { aborted: false, reason: undefined, listeners: [], addEventListener: function (n, f) { this.listeners.push(f); }, removeEventListener: function (n, f) { this.listeners = this.listeners.filter(function (g) { return g !== f; }); }, throwIfAborted: function () { if (this.aborted) throw this.reason; } }; }
  Abort.prototype.abort = function (r) { var s = this.signal; if (s.aborted) return; s.aborted = true; s.reason = r === undefined ? Object.assign(new Error("This operation was aborted"), { name: "AbortError" }) : r; s.listeners.slice().forEach(function (f) { f.call(s, { type: "abort", target: s }); }); if (s.onabort) s.onabort(); };
  define("AbortController", Abort);
  define("structuredClone", function structuredClone(v) {
    var seen = new Map();
    return (function go(v) {
      if (typeof v === "function" || typeof v === "symbol") throw Object.assign(new Error("could not be cloned"), { name: "DataCloneError" });
      if (typeof v !== "object" || v === null) return v;
      if (seen.has(v)) return seen.get(v);
      var r;
      if (v instanceof Date) return new Date(+v);
      if (v instanceof RegExp) return new RegExp(v.source, v.flags);
      if (v instanceof Map) { seen.set(v, r = new Map()); v.forEach(function (x, k) { r.set(go(k), go(x)); }); return r; }
      if (v instanceof Set) { seen.set(v, r = new Set()); v.forEach(function (x) { r.add(go(x)); }); return r; }
      if (ArrayBuffer.isView(v)) return v.slice ? v.slice() : new DataView(v.buffer.slice(0));
      if (v instanceof ArrayBuffer) return v.slice(0);
      if (v instanceof Error) { r = Object.create(Object.getPrototypeOf(v)); Object.defineProperty(r, "message", { value: v.message, writable: true, configurable: true }); return r; }
      seen.set(v, r = Array.isArray(v) ? new Array(v.length) : {});
      Object.keys(v).forEach(function (k) { r[k] = go(v[k]); });
      return r;
    })(v);
  });

  if (config.intl) {
    define("Intl", {});
    ["intl-getcanonicallocales/polyfill-force", "intl-locale/polyfill-force", "intl-pluralrules/polyfill-force", "intl-pluralrules/locale-data/en", "intl-numberformat/polyfill-force", "intl-numberformat/locale-data/en", "intl-listformat/polyfill-force", "intl-listformat/locale-data/en", "intl-relativetimeformat/polyfill-force", "intl-relativetimeformat/locale-data/en", "intl-datetimeformat/polyfill-force", "intl-datetimeformat/locale-data/en", "intl-datetimeformat/add-all-tz"].concat(config.locales || []).forEach(function (n) { dep("@formatjs/" + n + ".js"); });
    G.Intl.DateTimeFormat.__setDefaultTimeZone(config.zone || "UTC");
  }
  if (config.framework === "qunit" || config.laxStack) {
    var stack = Object.getOwnPropertyDescriptor(Error.prototype, "stack");
    if (stack && stack.set) Object.defineProperty(Error.prototype, "stack", { get: stack.get, set: function (v) { if (typeof v === "string") stack.set.call(this, v); else Object.defineProperty(this, "stack", { value: v, writable: true, configurable: true }); }, configurable: true });
  }
  var fw = config.framework || "mocha", qunit;
  if (fw !== "none") {
    define("describe", describe); define("context", describe); define("suite", describe); define("it", it); define("specify", it); define("test", it);
    define("xdescribe", skipSuite); define("xit", skipped); define("xtest", skipped); define("fdescribe", describe.only); define("fit", it.only);
    define("before", hook("before")); define("after", hook("after")); define("beforeAll", hook("before")); define("afterAll", hook("after")); define("setup", hook("beforeEach")); define("teardown", hook("afterEach"));
    define("beforeEach", hook("beforeEach")); define("afterEach", hook("afterEach"));
  }
  if (fw === "jest" || fw === "jasmine") {
    define("expect", makeExpect());
    define("jest", jestObject());
    if (config.vi) define("vi", G.jest);
    define("fail", function (e) { throw e instanceof Error ? e : new Error(e || "fail"); });
  }
  if (fw === "jasmine") {
    define("waitsFor", undefined);
    define("jasmine", { isA_: function (t, v) { return Object.prototype.toString.call(v) === "[object " + t + "]"; }, getEnv: function () { return { it: it, xit: skipped, iit: it.only, fit: it.only, expect: G.expect }; }, Block: function () {}, any: G.expect.any, anything: G.expect.anything, objectContaining: G.expect.objectContaining, arrayContaining: G.expect.arrayContaining, stringMatching: G.expect.stringMatching, addMatchers: function (m) { Object.keys(m).forEach(function (k) { var o = {}; o[k] = function (v) { var r = m[k]({ equals: this.equals }, []).compare.apply(null, arguments); return { pass: r.pass, message: function () { return String(r.message); } }; }; G.expect.extend(o); }); }, createSpy: function () { return G.jest.fn(); }, createSpyObj: function (n, l) { var o = {}; l.forEach(function (k) { o[k] = G.jest.fn(); }); return o; }, pp: function (v) { return dep("pretty-format").format(v); } });
    define("spyOn", function (o, k) { var s = G.jest.spyOn(o, k); s.and = { callThrough: function () { return s; }, returnValue: function (v) { s.mockReturnValue(v); return s; }, callFake: function (f) { s.mockImplementation(f); return s; } }; s.andCallFake = s.and.callFake; s.andReturn = s.and.returnValue; return s; });
  }
  if (fw === "qunit") {
    ["describe", "it", "test", "suite", "before", "after", "context"].forEach(function (k) { delete G[k]; });
    qunit = dep(config.qunit || "qunit");
    qunit.config.autostart = false;
    qunit.config.reorder = false;
    qunit.config.testTimeout = 100000;
    define("QUnit", qunit);
    if (config.qunitGlobals) { define("test", qunit.test); define("module", qunit.module); }
    var messages = [];
    qunit.log(function (d) { note(d.actual); if (!d.result) messages.push((d.message || "") + " expected " + text(d.expected) + " got " + text(d.actual)); });
    qunit.testDone(function (d) { report(d.skipped ? "skip" : d.failed ? "fail" : "ok", (d.module ? d.module + " > " : "") + d.name, messages.join("; ")); messages = []; });
  }
  config.require = requirer(config.root + "/index.js");
  config.it = it;
  config.note = note;
  config.result = function (name, good, message) { report(good ? "ok" : "fail", name, message); };
  config.digest = digest;
  config.define = define;
  config.fs = function () { return load("node:fs"); };
  config.load = load;
  config.resolve = resolve;

  async function main() {
    var began = realClock();
    if (disk.prelude) try { await disk.prelude(config, G); } catch (e) { out("load\t" + "prelude" + "\t" + text(e) + (config.stacks ? "\n" + e.stack : "")); }
    for (var i = 0; i < config.files.length; i++) {
      var file = config.files[i], shown = file.replace(config.root + "/", "");
      try { if (config.each) await config.each(file); else { var x = load(resolve(file, config.root + "/index.js")); if (x && x.__suite_ready) await x.__suite_ready; } } catch (e) { out("load\t" + shown + "\t" + text(e) + (config.stacks ? "\n" + e.stack : "")); }
      if (fw !== "qunit" && root.items.length) { var r = root; if (config.fileNames !== false) r.name = shown; await runSuite(r, "", false, [], []); root.items = []; if (!config.keepHooks) root.hooks = { before: [], after: [], beforeEach: [], afterEach: [] }; else { root.hooks.before = []; root.hooks.after = []; } anyOnly = false; }
    }
    if (qunit) await new Promise(function (r) { qunit.done(function () { r(); }); qunit.start(); });
    out("done\t" + counts.ok + "\t" + counts.fail + "\t" + counts.skip);
    out("time\t" + Math.round(realClock() - began));
  }
  main().catch(function (e) { out("crash\t" + text(e) + "\n" + (e && e.stack)); });
});
