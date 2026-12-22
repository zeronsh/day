class Completion {
  constructor(r) { this.r = r; this.n = 0; this.labels = []; this.loops = 0; this.counter = 0; }

  value() { return `${++this.n};`; }
  block(d) { return `{ ${this.list(d)} }`; }
  list(d) { return this.r.list(this.r.int(4), () => this.statement(d - 1)).join(" "); }

  jump() {
    const r = this.r, plain = this.labels.map((l) => l.name), loops = this.labels.filter((l) => l.loop).map((l) => l.name);
    const all = [...(this.loops > 0 ? ["break;", "continue;"] : []), ...plain.map((l) => `break ${l};`), ...loops.map((l) => `continue ${l};`)];
    return all.length ? (r.chance(0.6) ? `if (${this.test()}) ${r.pick(all)}` : r.pick(all)) : this.value();
  }

  test() { return this.r.pick(["true", "false", "x", "!x", "k++ % 2", "k++ > 2", "(9, k++) % 3 == 1"]); }

  loop(d) {
    const r = this.r, i = `i${this.counter++}`;
    this.loops++;
    const body = r.chance(0.85) ? this.block(d) : this.statement(d - 1);
    this.loops--;
    return r.pick([`for (var ${i} = 0; ${i} < 3; ${i}++) ${body}`, `for (var ${i} of [1, 2]) ${body}`, `for (let ${i} in { a: 1, b: 2 }) ${body}`, `var ${i} = 0; while (${i}++ < 2) ${body}`, `var ${i} = 0; do ${body} while (${i}++ < 2);`, `for (const ${i} of []) ${body}`]);
  }

  statement(d) {
    const r = this.r, deep = d > 0 ? 1 : 0;
    return r.weighted([
      [3, () => this.value()], [1, () => r.pick([";", "var v = 5;", "let w = 6;", "function f() {}", "class C {}", "{}", "undefined;", "'s';", "x;"]).replace(/^let w|^class C/, (m) => `${m}${this.counter++}`)],
      [2, () => this.jump()], [2 * deep, () => `if (${this.test()}) ${this.block(d)}${r.chance(0.5) ? ` else ${this.block(d)}` : ""}`], [deep, () => this.block(d)],
      [3 * deep, () => { const at = this.labels.length; if (r.chance(0.4)) this.labels.push({ name: `l${this.counter++}`, loop: true }); const text = this.loop(d); const own = this.labels.splice(at); return own.length ? text.replace(/^(var i\d+ = 0; )?/, (m) => `${m}${own[0].name}: `) : text; }],
      [1.2 * deep, () => { const name = `l${this.counter++}`; this.labels.push({ name, loop: false }); const text = this.block(d); this.labels.pop(); return `${name}: ${text}`; }],
      [2.5 * deep, () => `try { ${this.list(d)}${r.chance(0.35) ? " throw 0;" : ""} } ${r.pick([() => `catch (e) { ${this.value()} ${this.list(d)} }`, () => `finally { ${this.list(d)} }`, () => `catch { ${this.value()} ${this.list(d)} } finally { ${this.list(d)} }`])()}`],
      [1.5 * deep, () => { this.loops++; const loops = this.labels, text = `switch (${r.pick(["1", "2", "x", "k % 3"])}) { ${r.list(r.int(4), (_, j) => `${r.chance(0.2) ? "" : `case ${r.int(3)}: `}${r.chance(0.2) ? "" : ""}`).filter(Boolean).map((c) => c + this.r.list(this.r.int(3), () => (this.r.chance(0.3) ? "break;" : this.value())).join(" ")).join(" ")} ${r.chance(0.5) ? `default: ${this.value()}` : ""} }`; this.loops--; this.labels = loops; return text; }],
      [0.6 * deep, () => `with ({ x: ${r.int(2)} }) ${this.block(d)}`], [0.5 * deep, () => `eval(${JSON.stringify(new Completion(r).list(d))});`],
    ])();
  }
}

class Order {
  constructor(r, mode) { this.r = r; this.mode = mode; this.id = 0; }

  tag() { return `"t${this.id++}"`; }

  pause(text) {
    if (this.mode === "gen" && this.r.chance(0.2)) return `(yield ${text})`;
    if (this.mode === "async" && this.r.chance(0.2)) return `(await ${text})`;
    return text;
  }

  key() { return this.r.pick(["a", "b", "c", () => `[${this.pause(`K(${this.tag()})`)}]`, () => `[${this.pause(`L(${this.tag()}, "a")`)}]`].map((x) => (typeof x === "string" ? x : x()))); }
  target(d) { const r = this.r; return r.weighted([[3, () => `O(${this.tag()}).${r.pick("ab")}`], [2, () => `O(${this.tag()})[${this.pause(`K(${this.tag()})`)}]`], [2, () => r.pick(["x", "y", "z"])], [d > 0 ? 2 : 0, () => this.pattern(d - 1)], [0.4, () => `${this.pause(`O(${this.tag()})`)}.b`], [0.3, () => `N(${this.tag()}).a`]])(); }
  value(d) { const r = this.r; return r.weighted([[2, () => `L(${this.tag()}, ${r.pick(["1", "undefined", "null", "'str'"])})`], [2, () => `I(${this.tag()}, ${r.int(4)}${r.chance(0.2) ? `, "${r.pick(["next", "done", "value", "return", "bad"])}"` : ""})`], [2, () => `O(${this.tag()})`], [d > 0 ? 1 : 0, () => `[${this.value(d - 1)}, ${this.value(d - 1)}]`], [d > 0 ? 1 : 0, () => `{ a: ${this.value(d - 1)}, b: ${this.value(d - 1)} }`]])(); }
  source() { return this.value(1).replace(/^(L\([^,]*, )(undefined|null)/, "$1'st'"); }
  part(d) { return this.target(d) + (this.r.chance(0.35) ? ` = ${this.pause(this.value(0))}` : ""); }

  pattern(d) {
    const r = this.r;
    if (r.chance(0.55)) return `[${r.list(r.int(4), () => (r.chance(0.15) ? "" : this.part(d))).join(", ")}${r.chance(0.2) ? `, ...${this.target(d)}` : ""}]`;
    return `{ ${this.key()}: ${r.pick(["x", "y", "z"])}, ${r.list(r.int(3), () => `${this.key()}: ${this.part(d)}, `).join("")}${r.chance(0.2) ? `...${this.target(0)}` : ""} }`;
  }

  expr(d) {
    const r = this.r, v = () => this.pause(d > 0 && r.chance(0.4) ? this.expr(d - 1) : this.value(0)), ref = () => (r.chance(0.6) ? `O(${this.tag()})[${this.pause(`L(${this.tag()}, "a")`)}]` : `O(${this.tag()}).a`);
    return r.weighted([
      [5, () => `(${this.pattern(2)} = ${this.source()})`], [1.5, () => `(${ref()} ${r.pick(["=", "+=", "??=", "||=", "&&=", "**="])} ${v()})`], [1, () => `${ref()}${r.pick(["++", "--"])}`], [1, () => `${v()} ${r.pick(["+", "-", "<", "==", "in", "instanceof", "**"])} ${v()}`.replace(/^/, "(").replace(/$/, ")")],
      [1.2, () => `O(${this.tag()}).f(${v()}, ...${v()}, ${v()})`], [0.8, () => `new (O(${this.tag()}).C)(${v()}, ...${v()})`], [0.8, () => `{ [${v()}]: ${v()}, ...${v()}, get [${v()}]() {} }`.replace(/^/, "(").replace(/$/, ")")], [0.6, () => `\`\${${v()}}\${${v()}}\``], [0.5, () => `O(${this.tag()})?.[${v()}]?.(${v()})`], [0.5, () => `delete ${ref()}`], [0.5, () => `[...${v()}, , ${v()}]`],
      [0.6, () => `class extends L(${this.tag()}, Object) { [${v()}] = 1; static [${v()}]() {} static z = ${this.value(0)}; }`.replace(/^/, "(").replace(/$/, ")")],
      [0.6, () => `((${this.pattern(1).replace(/O\([^)]*\)(\.\w+|\[(\([^()]*\([^()]*\)\)|[^\][]*)\])|N\([^)]*\)\.a|\((yield|await) O\([^)]*\)\)\.b/g, () => `p${this.id++}`).replace(/\b[xyz]\b(?=[ ,\]}])/g, () => `p${this.id++}`).replace(/\(?(yield|await) (\w\([^()]*\))\)?/g, "$2")}) => 1)(${this.source()})`],
    ])();
  }
}

export function order(r) {
  const out = [
    `var LOG = [];`,
    `function L(t, v) { LOG.push(t); return v; }`,
    `function K(t) { return { [Symbol.toPrimitive]() { LOG.push(t + ".key"); return "a"; } }; }`,
    `function N(t) { LOG.push(t); return null; }`,
    `function O(t) { LOG.push(t); return new Proxy({ a: 1, b: undefined, c: "cc", f(...v) { LOG.push(t + ".f" + v.length); return 1; }, C: class { constructor(...v) { LOG.push(t + ".new" + v.length); } } }, { get(o, k, w) { LOG.push(t + ".get " + String(k)); return Reflect.get(o, k, w); }, set(o, k, v) { LOG.push(t + ".set " + String(k) + "=" + S(v, 1).slice(0, 20)); o[k] = v; return true; }, has(o, k) { LOG.push(t + ".has " + String(k)); return k in o; }, ownKeys(o) { LOG.push(t + ".keys"); return Reflect.ownKeys(o); }, deleteProperty(o, k) { LOG.push(t + ".del " + String(k)); return true; } }); }`,
    `function I(t, n, bad) { LOG.push(t); var i = 0; return { [Symbol.iterator]() { LOG.push(t + ".iter"); return { next() { LOG.push(t + ".next"); if (bad === "next") throw new RangeError("next"); return { get done() { LOG.push(t + ".done"); if (bad === "done") throw new RangeError("done"); return i++ >= n; }, get value() { LOG.push(t + ".value"); if (bad === "value") throw new RangeError("value"); return i; } }; }, return() { LOG.push(t + ".return"); if (bad === "return") throw new RangeError("return"); return bad === "bad" ? 1 : {}; } }; } }; }`,
    `function drive(t, f) { LOG = []; var v = T(() => { var g = f(), o = [], n = 0; for (var s = g.next(); !s.done && n < 30; s = g.next(n % 5 === 4 ? "a" : s.value)) n++; return n + S(s.value, 1); }); P(t, S(v).slice(0, 200), LOG.join().slice(0, 1500)); }`,
    `function finish(t, f, how, at) { LOG = []; var v = T(() => { var g = f(), n = 0; for (var s = g.next(); !s.done && n < at; s = g.next(s.value)) n++; if (s.done) return "early"; s = g[how](new RangeError("in")); return S(s.value, 1) + s.done; }); P(t, S(v).slice(0, 200), LOG.join().slice(0, 1500)); }`,
    `function plain(t, f) { LOG = []; var v = T(f); P(t, S(v, 1).slice(0, 200), LOG.join().slice(0, 1500)); }`,
    `var chain = Promise.resolve();`,
    `function later(t, f) { chain = chain.then(() => { LOG = []; return f().then((v) => P(t, S(v, 1).slice(0, 200), LOG.join().slice(0, 1500)), (e) => P(t, "!" + e.name, LOG.join().slice(0, 1500))); }); }`,
    `function done(t, x, k, text) { P(t, T(() => (0, eval)("var x = " + x + ", k = " + k + "; " + text)), T(() => { var k0 = k; return Function("x", "k", "text", "return eval(text)")(x, k0, text); })); }`,
  ];
  for (let i = 0; i < 14; i++) {
    const kind = r.weighted([[3, "done"], [3, "plain"], [2, "gen"], [1, "finish"], [1.5, "async"]]);
    if (kind === "done") {
      const c = new Completion(r);
      out.push(`done(${i}, ${r.int(2)}, ${r.int(3)}, ${JSON.stringify(c.list(4) || "1;")});`);
      continue;
    }
    const o = new Order(r, kind === "finish" ? "gen" : kind), first = r.chance(0.5) ? `${o.expr(2)}; ` : "", body = `var x, y, z; ${first}var res = ${o.expr(2)}; return [res, x, y, z];`;
    out.push({ plain: `plain(${i}, function () { ${body} });`, gen: `drive(${i}, function* () { ${body} });`, finish: `finish(${i}, function* () { ${body} }, "${r.pick(["return", "throw"])}", ${r.int(4)});`, async: `later(${i}, async function () { ${body} });` }[kind]);
  }
  return out.join("\n");
}
