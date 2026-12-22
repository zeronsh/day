const PRIVATE = ["#a", "#b"], KEYS = ["a", "b", "c", "constructor", "prototype", "name", "length", "0", "'x y'", "toString"], CLASSES = ["A", "B", "C"];

class Members {
  constructor(r) { this.r = r; this.id = 0; this.level = 0; this.inMethod = false; this.loose = r.chance(0.15); }

  mark() { return `"m${this.id++}"`; }
  key() { const r = this.r; return r.weighted([[6, () => r.pick(KEYS.slice(0, 3))], [1, () => r.pick(this.loose ? KEYS : KEYS.slice(5))], [2, () => `[L(${r.pick(KEYS.slice(0, 3).map((k) => `"${k}"`).concat("Symbol.iterator", "Symbol.toPrimitive", "Symbol.toStringTag"))})]`], [0.7, () => `[${this.expr(1)}]`]])(); }

  target() { const r = this.r; return r.weighted([[6, () => "this"], [2, () => "o"], [1, () => r.pick(CLASSES)], [0.5, () => "new.target"], [0.5, () => `new ${r.pick(CLASSES)}()`], [0.4, () => "super"]])(); }

  place() {
    const r = this.r;
    return r.weighted([[4, () => `${this.target().replace("super", "this")}.${r.pick(PRIVATE)}`], [3, () => `${this.target()}.${r.pick(KEYS.slice(0, 3))}`], [3, () => `super.${r.pick(KEYS.slice(0, 5))}`], [1, () => `super[${this.expr(0)}]`], [0.5, () => `this[${this.expr(0)}]`]])();
  }

  expr(d) {
    const r = this.r, e = () => this.expr(d - 1);
    return r.weighted([
      [3, () => this.mark()], [5, () => this.place()], [1, () => "this"], [0.6, () => r.pick(CLASSES)], [0.6, () => "typeof new.target"], [0.5, () => `typeof ${r.pick(CLASSES)}`],
      [d > 0 ? 3 : 0, () => `(${this.place()} ${r.pick(["=", "=", "+=", "??=", "||=", "&&="])} ${e()})`],
      [0.8, () => `${this.place()}++`], [2, () => `${this.place()}(${d > 0 ? e() : ""})`], [0.8, () => `${this.place()}?.(${this.mark()})`], [0.7, () => `(${this.target().replace("super", "this")})?.${r.pick(PRIVATE)}`],
      [1.5, () => `(${r.pick(PRIVATE)} in ${this.target().replace("super", "this")})`], [0.6, () => `delete ${this.loose ? this.place() : `${this.target().replace("super", "this")}.${r.pick(KEYS.slice(0, 3))}`}`],
      [d > 0 ? 1 : 0, () => `(() => ${e()})()`], [d > 0 ? 1 : 0, () => `L(${e()})`], [d > 0 ? 0.8 : 0, () => `T(() => ${e()})`], [0.8, () => `eval(${JSON.stringify(this.expr(0))})`],
      [d > 0 ? 0.5 : 0, () => `new ${r.pick(CLASSES)}(${e()})`], [this.inMethod || this.loose ? 0.4 : 0, () => "arguments.length"], [this.loose ? 0.3 : 0, () => "super()"],
      [d > 0 ? 0.4 : 0, () => `[${this.place()}, ${this.place()}] = [${e()}, ${e()}]`.replace(/.*/s, "($&)")],
      [d > 0 && this.level < 2 ? 0.7 : 0, () => `(${this.klass("", d - 1)})`], [d > 0 ? 0.4 : 0, () => `({ __proto__: ${e()}, m() { return ${e()}; } }).m()`],
      [d > 0 ? 0.3 : 0, () => `[...(function* (o) { yield ${e()}; }).call(this, this)]`],
    ])();
  }

  safe(d) { return this.r.chance(0.7) ? `T(() => ${this.expr(d)})` : this.expr(d); }

  field(d) { const text = this.safe(d); return /^\(class|^"/.test(text) ? text : `(D(), ${text})`; }

  method(f) { const was = this.inMethod; this.inMethod = true; const text = f(); this.inMethod = was; return text; }

  body(d) { return this.r.list(this.r.int(3), () => `L(${this.safe(d)});`).join(" "); }

  member(d, derived) {
    const r = this.r, st = r.chance(0.35) ? "static " : "", name = () => (r.chance(0.4) ? r.pick(PRIVATE) : this.key());
    return r.weighted([
      [5, () => `${st}${name()} = ${this.field(d)};`], [1, () => `${st}${name()};`],
      [4, () => this.method(() => `${st}${r.pick(["", "", "", "*", "async "])}${name()}(${r.pick(["", "o", "o, p = " + this.expr(0), "...o"])}) { D(); ${this.body(d)} return ${this.safe(d)}; }`)],
      [2, () => `${st}get ${name()}() { D(); ${this.body(0)} return ${this.expr(0)}; }`], [2, () => `${st}set ${name()}(o) { D(); L(o); ${this.body(0)} }`],
      [1.2, () => `static { ${this.body(d)} }`],
      [1.5, () => this.method(() => derived ? `constructor(o) { D(); ${r.chance(0.2) ? this.body(0) : ""} ${r.weighted([[6, "super(o);"], [1, `L(typeof super(${this.expr(0)}));`], [1, "(() => super(o))();"], [0.5, ""], [0.7, "try { super(o); } finally { L('fin'); }"], [0.5, "eval('super(o)');"]])} ${this.body(d)} ${r.chance(0.15) ? `return ${this.expr(0)};` : ""} }` : `constructor(o) { D(); ${this.body(d)} ${r.chance(0.2) ? `return ${r.pick(["o", "{}", "this", "1", "{ __proto__: new.target.prototype }"])};` : ""} }`)],
    ])();
  }

  klass(name, d) {
    const r = this.r;
    this.level++;
    const heritage = r.weighted([[4, () => ""], [4, () => ` extends ${r.pick(CLASSES)}`], [0.5, () => " extends null"], [0.4, () => ` extends H(${this.expr(d).replaceAll("eval(", "L(")})`], [0.8, () => " extends Base"], [0.4, () => ` extends ${r.pick(["Array", "Map", "Object", "Function", "Error"])}`]])();
    const seen = new Set();
    const members = r.list(r.range(1, 6), () => this.member(d, heritage !== "")).filter((m) => {
      const [, kind, name] = /^(?:static )?(?:(get|set) |async |\*)*(#\w|constructor(?=\())?/.exec(m), half = m.startsWith("static ") ? "static" : "";
      if (!name || this.loose) return true;
      const own = [...seen].filter((k) => k.startsWith(name));
      if (own.length && !(kind && own.length === 1 && own[0] === name + (kind === "get" ? "set" : "get") + half)) return false;
      return seen.add(name + (kind ?? "") + half);
    });
    if (!this.loose || r.chance(0.5)) for (const p of PRIVATE) if (![...seen].some((k) => k.startsWith(p))) members.splice(r.int(members.length + 1), 0, `${r.chance(0.2) ? "static " : ""}${r.pick([`${p} = ${this.mark()};`, `${p}() { return ${this.mark()}; }`, `get ${p}() { return ${this.mark()}; }`])}`);
    this.level--;
    return `class ${name}${heritage} {\n${members.join("\n")}\n}`;
  }
}

export function members(r) {
  const out = [
    `var LOG = [];`,
    `function L(...v) { if (LOG.length < 40) LOG.push(...v.map((x) => S(x, 1))); return v[0]; }`,
    `function H(v) { try { Reflect.construct(Object, [], v); if (Object(v.prototype) === v.prototype) return v; } catch {} return Object; }`,
    `var calls = 0;`,
    `function D() { if (++calls > 60) throw new RangeError("calls"); }`,
    `function run(t, make) { LOG = []; calls = 0; var v = T(() => make(L)); P(t, S(v).slice(0, 400), LOG.join().slice(0, 700)); }`,
  ];
  for (let i = r.range(6, 12); i > 0; i--) {
    const m = new Members(r), names = CLASSES.slice(0, r.range(1, 3));
    const lines = [`class Base { constructor(q) { L("base", typeof q); if (typeof q === "object" && q) return q; } a = "base a"; b(o) { return "base b"; } get c() { return "base c"; } set c(v) { L("base set", v); } static a() { return "static a"; } static b = 1; }`];
    for (const n of names) lines.push(r.chance(0.85) ? m.klass(n, 1) : `const ${n} = ${m.klass(r.pick(["", n, "Inner"]), 1)};`);
    for (const n of names) {
      const v = `v${n}`;
      lines.push(`const ${v} = T(() => new ${n}(${r.pick(["", "1", `T(() => new ${r.pick(names)}())`, "{}"])}));`, `L(${v}, T(() => Reflect.ownKeys(${n}).map(String).join()), T(() => Reflect.ownKeys(${n}.prototype).map(String).join()));`);
      for (const k of r.some(["a", "b", "c"], 0.7)) lines.push(r.pick([`L(T(() => ${v}.${k}(${v})));`, `L(T(() => ${v}.${k}));`, `L(T(() => { ${v}.${k} = 1; return ${v}.${k}; }));`, `L(T(() => ${n}.${k}(${v})));`, `L(T(() => ${n}.${k}));`, `L(T(() => ${n}.prototype.${k}.call(${r.pick(["{}", "1", "undefined", n])}, ${v})));`]));
    }
    out.push(`run(${i}, (L) => Function("L", "T", "H", "D", ${JSON.stringify(lines.join("\n"))}).call({ a: 1 }, L, T, H, D));`);
  }
  return out.join("\n");
}
