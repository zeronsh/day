import { NUMS, PRIMS, block, small } from "./common.mjs";

const KEYS = ["a", "b", "c", "d", "x", "y"];
const ARITH = ["+", "-", "*", "/", "%", "&", "|", "^", "<<", ">>", ">>>"];
const CMP = ["<", "<=", ">", ">=", "==", "!=", "===", "!=="];
const BUDGET = 4000;

const FOCI = {
  capture: ["closure", "loop", "tdz", "assignExpr", "nested"],
  control: ["try", "loop", "switch", "label", "nested", "gen", "assignExpr"],
  calls: ["call", "args", "closure", "class", "spread", "nested", "destruct"],
  classes: ["class", "call", "try", "closure", "args"],
  gens: ["gen", "try", "async", "loop", "spread", "destruct"],
  mixed: null,
};
const FEATURES = ["closure", "loop", "tdz", "assignExpr", "nested", "try", "switch", "label", "gen", "async", "call", "args", "class", "spread", "destruct", "object", "array", "string"];

export class Lang {
  constructor(r, focus = "mixed") {
    this.r = r;
    this.n = 0;
    this.vars = [];
    this.fns = [];
    this.classes = [];
    this.ctx = { kind: "top", cost: 0, mult: 1, loops: [], depth: 0 };
    const f = FOCI[focus];
    this.on = new Set(f ?? r.some(FEATURES, 0.6));
    if (f) for (const x of r.some(FEATURES, 0.2)) this.on.add(x);
  }

  name(p) { return p + this.n++; }
  has(f) { return this.on.has(f); }

  scoped(f) {
    const v = this.vars.length, fn = this.fns.length, c = this.classes.length;
    const out = f();
    this.vars.length = v;
    this.fns.length = fn;
    this.classes.length = c;
    return out;
  }

  inFunction(ctx, f) {
    const saved = this.ctx;
    this.ctx = { kind: "fn", cost: 1, mult: 1, loops: [], depth: saved.depth + 1, ...ctx };
    const out = this.scoped(f);
    const cost = this.ctx.cost;
    this.ctx = saved;
    return [out, cost];
  }

  spend(n) { this.ctx.cost += this.ctx.mult * n; }
  afford(n) { return this.ctx.cost + this.ctx.mult * n < BUDGET; }

  readable(t) { return this.vars.filter((v) => t === undefined || v.t === t); }
  writable(t) { return this.vars.filter((v) => v.w && (t === undefined || v.t === t)); }

  lit() { return small(this.r); }
  key() { return this.r.pick(KEYS); }

  num(d = 3) {
    const r = this.r;
    this.spend(0.1);
    if (d <= 0) {
      const vs = this.readable("num");
      return vs.length && r.chance(0.75) ? r.pick(vs).n : this.lit();
    }
    const w = this.writable("num"), fs = this.fns.filter((f) => !f.gen && !f.async && this.afford(f.cost));
    const arrs = this.readable("arr"), objs = this.readable("obj"), strs = this.readable("str");
    return r.weighted([
      [3, () => this.num(0)],
      [5, () => `(${this.num(d - 1)} ${r.pick(ARITH)} ${this.num(d - 1)})`],
      [2, () => `(${this.num(d - 1)} ${r.pick(ARITH)} ${this.lit().replace(/^-/, " -")})`],
      [1, () => `(${r.pick(["-", "+", "~"])}(${this.num(d - 1)}))`],
      [1, () => `(${this.cond(d - 1)} ? ${this.num(d - 1)} : ${this.num(d - 1)})`],
      [0.6, () => `(${this.num(d - 1)} ${r.pick(["&&", "||"])} ${this.num(d - 1)})`],
      [0.3, () => `(${this.any(d - 1)} ?? ${this.num(d - 1)})`],
      [0.4, () => `(${this.num(d - 1)}, ${this.num(d - 1)})`],
      [0.4, () => `(+${this.cond(d - 1)})`],
      [w.length && this.has("assignExpr") ? 4 : 0.2, () => (w.length ? this.assignExpr(d) : this.num(d - 1))],
      [fs.length ? (this.has("call") ? 4 : 1) : 0, () => this.callFn(r.pick(fs), d - 1)],
      [this.has("closure") ? 1.5 : 0.1, () => this.inline(d - 1)],
      [arrs.length ? 1.2 : 0, () => { const a = r.pick(arrs).n; return r.pick([`${a}.length`, `${a}[${this.num(d - 1)}]`, `${a}[${r.range(0, 4)}]`, `${a}.at(${r.range(-2, 2)})`]); }],
      [objs.length ? 1.2 : 0, () => `${r.pick(objs).n}.${this.key()}`],
      [strs.length ? 0.5 : 0, () => r.pick([`${r.pick(strs).n}.length`, `${r.pick(strs).n}.charCodeAt(${this.num(d - 1)})`])],
      [this.ctx.self ? 2 : 0, () => `this.${this.key()}`],
      [this.ctx.priv ? 2 : 0, () => `this.#p`],
      [this.ctx.sup ? 1.5 : 0, () => r.pick([`super.${this.key()}`, `(super.m?.(${this.num(d - 1)}))`])],
      [this.ctx.args ? 2 : 0, () => r.pick([`arguments.length`, `arguments[${r.range(0, 4)}]`, `(arguments[${r.range(0, 2)}] = ${this.num(d - 1)})`])],
      [this.ctx.gen ? 1.5 : 0, () => `(yield ${this.num(d - 1)})`],
      [this.ctx.async ? 1.5 : 0, () => `(await ${this.num(d - 1)})`],
      [0.2, () => `Math.${r.pick(["floor", "trunc", "abs", "round", "sign", "ceil", "fround", "clz32"])}(${this.num(d - 1)})`],
      [0.2, () => `Math.${r.pick(["max", "min", "imul"])}(${this.num(d - 1)}, ${this.num(d - 1)})`],
    ])();
  }

  assignExpr(d) {
    const r = this.r, v = r.pick(this.writable("num")).n;
    return r.weighted([
      [2, () => r.pick([`${v}++`, `${v}--`, `++${v}`, `--${v}`]).replace(/.*/, "($&)")],
      [2, () => `(${v} = ${this.num(d - 1)})`],
      [2, () => `(${v} ${r.pick([...ARITH, "**"].slice(0, 11))}= ${this.num(d - 1)})`],
      [0.7, () => `(${v} ${r.pick(["&&=", "||=", "??="])} ${this.num(d - 1)})`],
      [1.5, () => `(${v} + (${v} = ${this.num(d - 1)}) + ${v})`],
      [1, () => `(${v} ${r.pick(ARITH)} ${v}++)`],
      [1, () => { const u = r.pick(this.writable("num")).n; return `([${v}, ${u}] = [${this.num(d - 1)}, ${v}], ${u})`; }],
      [0.6, () => { const u = r.pick(this.writable("num")).n; return `({ a: ${v} = ${this.num(d - 1)}, b: ${u} } = { ${r.chance(0.5) ? `a: ${this.num(d - 1)}, ` : ""}b: ${v} }, ${v})`; }],
    ])();
  }

  inline(d) {
    const r = this.r, p = this.name("p");
    const args = r.list(r.range(0, 2), () => this.num(d - 1)).join(", ");
    const [body] = this.inFunction({ ...this.arrowCtx() }, () => {
      this.vars.push({ n: p, t: "num", w: true });
      return this.num(d);
    });
    const bare = args || "undefined";
    return r.pick([
      () => `((${p}) => ${body})(${args})`,
      () => `((${p} = ${this.arrow(() => this.num(d - 1))}) => ${body})(${bare})`,
      () => `(function (${p}) { return ${body.includes("this") || body.includes("super") || body.includes("arguments") ? p : body}; })(${args})`,
      () => `[${bare}].map((${p}) => ${body})[0]`,
    ])();
  }

  without(flags, f) {
    const saved = this.ctx, inner = Object.create(saved);
    for (const k of flags) inner[k] = false;
    this.ctx = inner;
    const out = f();
    saved.cost = inner.cost;
    this.ctx = saved;
    return out;
  }
  arrow(f) { return this.without(["gen", "async"], f); }
  field(f) { return this.without(["gen", "async", "args", "sup"], f); }
  bare(f) { return this.without(["gen", "async", "args", "sup", "self", "priv"], f); }

  arrowCtx() {
    const { self, priv, sup, args } = this.ctx;
    return { self, priv, sup, args };
  }

  cond(d = 2) {
    const r = this.r;
    if (d <= 0) return r.pick(["true", "false", `${this.num(0)} < ${this.num(0)}`]).replace(/.* .*/, "($&)");
    return r.weighted([
      [6, () => `(${this.num(d - 1)} ${r.pick(CMP)} ${this.num(d - 1)})`],
      [2, () => `(${this.num(d - 1)} ${r.pick(CMP)} ${this.lit()})`],
      [1.5, () => `!${this.cond(d - 1)}`],
      [1.5, () => `(${this.cond(d - 1)} ${r.pick(["&&", "||"])} ${this.cond(d - 1)})`],
      [1, () => `(${this.any(d - 1)} ${r.pick(["===", "!==", "==", "!="])} ${this.any(d - 1)})`],
      [0.5, () => `(typeof ${this.any(d - 1)} === ${r.pick(["'number'", "'undefined'", "'string'", "'object'"])})`],
      [0.5, () => `(${this.any(d - 1)} == null)`],
      [this.readable("obj").length ? 0.7 : 0, () => `("${this.key()}" in ${r.pick(this.readable("obj")).n})`],
      [0.7, () => `(!!${this.num(d - 1)})`],
    ])();
  }

  str(d = 2) {
    const r = this.r, vs = this.readable("str");
    if (d <= 0) return vs.length && r.chance(0.6) ? r.pick(vs).n : `"${r.pick(["", "a", "bc", "xyz", "7", "é", "0"])}"`;
    return r.weighted([
      [2, () => this.str(0)],
      [2, () => `(${this.str(d - 1)} + ${this.num(d - 1)})`],
      [1, () => `(${this.num(d - 1)} + ${this.str(d - 1)})`],
      [2, () => `\`${r.pick(["", "<"])}\${${this.num(d - 1)}}${r.pick(["", ",", ">"])}\${${this.str(d - 1)}}\``],
      [1, () => `${this.str(d - 1)}.slice(${r.range(-3, 3)})`],
      [0.5, () => `(typeof ${this.num(d - 1)})`],
    ])();
  }

  any(d = 2) {
    const r = this.r;
    return r.weighted([
      [3, () => this.num(d)],
      [1, () => this.str(d)],
      [0.7, () => this.cond(d)],
      [1, () => r.pick(PRIMS.filter((p) => !p.endsWith("n")))],
      [this.vars.length ? 2 : 0, () => r.pick(this.vars).n],
      [this.has("object") ? 0.8 : 0.2, () => this.obj(d - 1)],
      [this.has("array") ? 0.8 : 0.2, () => this.arr(d - 1)],
      [this.readable("obj").length ? 0.5 : 0, () => `${r.pick(this.readable("obj")).n}?.${this.key()}`],
    ])();
  }

  obj(d = 2) {
    const r = this.r;
    let props = r.list(r.range(0, 4), () => r.weighted([
      [6, () => `${this.key()}: ${this.num(d - 1)}`],
      [1, () => `["${this.key()}"]: ${this.num(d - 1)}`],
      [1, () => `[${this.num(0)}]: ${this.num(d - 1)}`],
      [1, () => `get ${this.key()}() { return ${this.lit()}; }`],
      [0.5, () => `set ${this.key()}(v) { P("set", v); }`],
      [this.has("spread") ? 1 : 0.1, () => `...${this.readable("obj").length ? r.pick(this.readable("obj")).n : "{ x: 1 }"}`],
      [0.6, () => { const vs = this.readable("num"); return vs.length ? r.pick(vs).n : "a: 1"; }],
    ])());
    if (props.some((p) => p.startsWith("..."))) {
      const seen = new Set();
      props = props.filter((p) => {
        const k = p.match(/^\["(\w)"|^(\w):/)?.slice(1).join("");
        return p.startsWith("...") || (k && !seen.has(k) && seen.add(k));
      });
    }
    return props.length ? `({ ${props.join(", ")} })` : "({})";
  }

  arr(d = 2) {
    const r = this.r, vs = this.readable("arr");
    return `[${r.list(r.range(0, 4), () => r.weighted([
      [6, () => this.num(d - 1)],
      [0.3, () => ""],
      [0.5, () => this.str(d - 1)],
      [this.has("spread") && vs.length ? 1 : 0, () => `...${r.pick(vs).n}.slice(0, 6)`],
    ])()).join(", ")}]`;
  }

  callFn(f, d) {
    const r = this.r;
    this.spend(f.cost);
    const n = Math.max(0, f.params + r.weighted([[6, 0], [1, -1], [1, 1], [0.5, 3], [0.3, -9]]));
    const args = r.list(n, () => (r.chance(0.85) ? this.num(d) : this.any(d)));
    if (this.has("spread") && r.chance(0.25)) args.splice(r.int(args.length + 1), 0, `...${this.arr(d)}`);
    const a = args.join(", ");
    return r.weighted([
      [8, `${f.n}(${a})`],
      [0.5, `${f.n}.call(${a ? "null, " + a : ""})`],
      [0.4, `${f.n}.apply(null, [${a}])`],
      [0.3, `${f.n}.bind(null${a ? ", " + a : ""})()`],
      [0.2, `Reflect.apply(${f.n}, 1, [${a}])`],
    ]);
  }

  params(n) {
    const r = this.r;
    let simple = true;
    const out = r.list(n, (i) => {
      const p = this.name("p");
      const d = this.has("destruct");
      const form = r.weighted([[6, 0], [1.5, 1], [d ? 1.2 : 0.1, 2], [d ? 1.2 : 0.1, 3], [i === n - 1 ? 1 : 0, 4]]);
      if (form) simple = false;
      const val = form === 1 || form === 2 ? this.num(1) : "";
      this.vars.push({ n: p, t: form === 4 ? "arr" : "num", w: true });
      return [p, `${p} = ${val}`, `{ a: ${p} = ${val} } = {}`, `[${p}] = [${this.lit()}]`, `...${p}`][form];
    });
    return [out, simple];
  }

  fnDecl(depth) {
    const r = this.r, n = this.name("f"), np = r.range(0, 4);
    const kind = r.weighted([[6, "fn"], [this.has("closure") ? 3 : 1, "arrow"], [this.has("gen") ? 3 : 0, "gen"], [this.has("async") ? 2 : 0, "async"], [this.has("async") && this.has("gen") ? 1 : 0, "asyncgen"]]);
    const gen = kind.endsWith("gen"), async = kind.startsWith("async"), arrow = kind === "arrow";
    const args = !arrow && this.has("args") && r.chance(0.5);
    const base = arrow ? this.arrowCtx() : {};
    const [[head, body], cost] = this.inFunction({ ...base, args: args || base.args }, () => {
      const [ps, simple] = this.params(np);
      const strict = simple && r.chance(0.15) ? [`"use strict";`] : [];
      this.ctx.gen = gen;
      this.ctx.async = async;
      return [ps.join(", "), [...strict, ...this.stmts(r.range(1, 5), depth - 1), `return ${this.num(2)};`]];
    });
    this.fns.push({ n, params: np, cost: cost + 1, gen, async });
    if (arrow) return `const ${n} = (${head}) => ${block(body)};`;
    const f = `${async ? "async " : ""}function${gen ? "*" : ""} ${n}(${head}) ${block(body)}`;
    return f;
  }

  classDecl(depth) {
    const r = this.r, n = this.name("C"), base = this.classes.length && r.chance(0.7) ? r.pick(this.classes) : null;
    const priv = r.chance(0.6), parts = [];
    const method = (head, ctx, body, extra = {}) => {
      const [b] = this.inFunction({ self: true, priv, sup: true, ...ctx }, () => {
        const p = this.name("p");
        this.vars.push({ n: p, t: "num", w: true });
        return [head.replace("$", p), body(p)];
      });
      return `${b[0]} ${block(b[1])}`;
    };
    if (priv) parts.push(`#p = ${this.field(() => this.num(1))};`);
    if (r.chance(0.5)) parts.push(`${this.key()} = ${this.field(() => this.num(1))};`);
    if (r.chance(0.3)) parts.push(`h = (q) => this.${this.key()} + q;`);
    if (r.chance(0.2)) parts.push(`static ${this.key()} = ${this.field(() => this.num(1))};`);
    if (r.chance(0.2)) parts.push(`static { this.y = ${this.lit()}; }`);
    if (r.chance(0.75)) {
      parts.push(method("constructor($)", {}, (p) => [
        ...(base ? [r.chance(0.1) ? `if (${p} === 3) this.x = 1;` : null, `super(${r.pick([p, this.lit(), `${p}, 1`, ""])});`].filter(Boolean) : []),
        `this.${this.key()} = ${p};`,
        ...r.list(r.range(0, 2), () => `this.${this.key()} = ${this.num(1)};`),
        ...(r.chance(0.12) ? [`if (${p} > 5) return { a: ${p} };`] : []),
      ]));
    }
    for (const m of r.some(["m", "k"], 0.8)) parts.push(method(`${r.chance(0.15) ? "static " : ""}${m}($)`, {}, (p) => [...this.stmts(r.range(0, 2), depth - 1), `return ${this.num(2)};`]));
    if (r.chance(0.35)) parts.push(method(`get ${this.key()}()`, {}, () => [`return ${this.num(1)};`]));
    if (r.chance(0.3)) parts.push(method(`set ${this.key()}($)`, {}, (p) => [`${priv ? "this.#p" : "this.z"} = ${p};`]));
    if (r.chance(0.25)) parts.push(method(`*g($)`, {}, (p) => [`yield ${p};`, `yield* [this.a, ${this.num(1)}];`, `return 1;`]));
    if (priv && r.chance(0.4)) parts.push(`static has(o) { return #p in o; }`);
    this.classes.push(n);
    return `class ${n}${base ? ` extends ${base}` : ""} ${block(parts)}`;
  }

  useClass() { return this.arrow(() => this.useClassIn()); }

  useClassIn() {
    const r = this.r, c = r.pick(this.classes), o = this.name("o");
    this.vars.push({ n: o, t: "obj", w: false });
    this.spend(20);
    return `const ${o} = T(() => new ${c}(${r.list(r.range(0, 2), () => this.num(1)).join(", ")}));\n` +
      r.list(r.range(1, 3), () => `P(T(() => ${r.pick([`${o}.m(${this.num(1)})`, `${o}.k(${this.num(1)})`, `${o}`, `[...${o}.g(${this.lit()})]`, `${o} instanceof ${r.pick(this.classes)}`, `${c}.has(${o})`, `${c}.y`, `(${o}.${this.key()} = ${this.num(1)}, ${o})`, `${o}.h(1)`, `Object.keys(${o}).join()`])}));`).join("\n");
  }

  decl() {
    const r = this.r;
    const t = r.weighted([[5, "num"], [1, "str"], [this.has("object") ? 2 : 0.7, "obj"], [this.has("array") ? 2 : 0.7, "arr"], [this.has("destruct") ? 2 : 0.2, "pat"]]);
    const kw = r.weighted([[4, "let"], [2, "const"], [1.5, "var"]]);
    const w = kw !== "const";
    if (t === "pat") {
      const a = this.name("v"), b = this.name("v"), c = this.name("v");
      const s = r.pick([
        () => `[${a}, ${b} = ${this.num(1)}, ...${c}] = ${this.arr(2)}`,
        () => `{ a: ${a}, b: ${b} = ${this.num(1)}, ...${c} } = ${this.obj(2)}`,
        () => `{ a: [${a}, ${b}] = [${this.num(1)}, ${this.num(1)}], ["x"]: ${c} } = ${this.obj(1)}`,
        () => `[${a}, { x: ${b} } = { x: ${this.num(1)} }, , ${c}] = "${r.pick(["xyzw", "a", "ab"])}"`,
      ])();
      this.vars.push({ n: a, t: "num", w }, { n: b, t: "num", w });
      return `${kw} ${s};\nP(${a}, ${b}, ${c});`;
    }
    const e = { num: () => this.num(3), str: () => this.str(2), obj: () => this.obj(2), arr: () => this.arr(2) }[t]();
    const n = this.name("v");
    this.vars.push({ n, t, w });
    return `${kw} ${n} = ${e};`;
  }

  body(n, depth) { return this.scoped(() => block(this.stmts(n, depth))); }

  loop(depth) {
    const r = this.r, i = this.name("i"), n = r.range(1, 5);
    const label = this.has("label") && r.chance(0.5) ? this.name("L") : null;
    const kind = r.weighted([[5, "for"], [1.5, "while"], [1, "do"], [2, "of"], [1, "in"], [this.has("gen") ? 1.5 : 0, "gen"]]);
    const save = this.ctx.mult;
    if (this.ctx.cost + save * n * 10 > BUDGET) return this.show();
    this.ctx.mult *= kind === "of" || kind === "in" || kind === "gen" ? 6 : n;
    this.ctx.loops.push({ label, loop: true });
    const fns = this.has("closure") && r.chance(0.6) ? this.name("cs") : null;
    const out = this.scoped(() => {
      let head, tail = "", pre = "";
      const inner = (w) => {
        this.vars.push({ n: i, t: kind === "in" ? "str" : "num", w });
        const lines = this.stmts(r.range(1, 4), depth - 1);
        if (fns) {
          const vs = [i, ...this.writable("num").slice(-2).map((v) => v.n)];
          lines.splice(r.int(lines.length + 1), 0, `${fns}.push(() => ${r.chance(0.3) && w && kind !== "in" ? `${i}++, () => ${i}` : r.pick([i, r.pick(vs), `(${r.pick(vs)}, ${i})`])});`);
        }
        return lines;
      };
      if (kind === "for") {
        const kw = r.weighted([[6, "let"], [1.5, "var"]]);
        const init = r.chance(0.2) ? `${kw} ${i} = 0, ${i}_ = ${this.num(1)}` : `${kw} ${i} = ${r.pick(["0", "0", "1", "-1"])}`;
        const step = r.weighted([[5, `${i}++`], [1, `${i} += 2`], [1, `++${i}`], [this.has("closure") ? 1 : 0, `${fns ?? "[]"}.push(() => ${i}), ${i}++`]]);
        head = `for (${init}; ${i} < ${n}; ${step}) `;
        return head + block(inner(false));
      }
      if (kind === "while" || kind === "do") {
        pre = `let ${i} = 0;\n`;
        const lines = [`${i}++;`, ...inner(false)];
        return pre + (label ? `${label}: ` : "") + (kind === "while" ? `while (${i} < ${n}) ${block(lines)}` : `do ${block(lines)} while (${i} < ${n});`);
      }
      const kw = r.pick(["let", "const", "var"]);
      if (kind === "in") return `for (${kw} ${i} in ${r.chance(0.5) ? this.obj(1) : this.arr(1)}) ` + block(inner(false));
      if (kind === "gen") {
        const gs = this.fns.filter((f) => f.gen && !f.async && this.afford(f.cost));
        if (gs.length) {
          this.spend(gs[0].cost);
          return `for (${kw} ${i} of ${gs[0].n}(${this.num(1)})) ` + block(inner(kw !== "const"));
        }
      }
      return `for (${kw} ${i} of ${this.arr(2)}) ` + block(inner(kw !== "const"));
    });
    this.ctx.loops.pop();
    this.ctx.mult = save;
    const labelled = label && !out.includes(`${label}: `) ? `${label}: ${out}` : out;
    return (fns ? `const ${fns} = [];\n` : "") + labelled + (fns ? `\nP(${fns}.map((f) => T(f)));` : "");
  }

  jump() {
    const r = this.r, ls = this.ctx.loops, opts = [];
    if (ls.length) {
      const inLoop = ls.some((l) => l.loop);
      opts.push("break;");
      if (inLoop) opts.push("continue;");
      for (const l of ls) if (l.label) opts.push(`break ${l.label};`, ...(l.loop ? [`continue ${l.label};`] : []));
    }
    if (this.ctx.kind === "fn") opts.push(`return ${this.num(1)};`);
    if (this.has("try") || !opts.length) opts.push(`throw ${this.num(1)};`);
    return r.pick(opts);
  }

  tryStmt(depth) {
    const r = this.r, e = this.name("e");
    const body = this.body(r.range(1, 3), depth - 1);
    const thrower = r.chance(0.6) ? `\n  if (${this.cond(1)}) ${this.jump()}` : "";
    let s = `try ${body.slice(0, -2)}${thrower}\n}`;
    const form = r.weighted([[3, "c"], [2, "f"], [4, "cf"]]);
    if (form.includes("c")) {
      s += this.scoped(() => {
        const lines = this.stmts(r.range(0, 2), depth - 1);
        if (r.chance(0.35)) lines.push(`if (${this.cond(1)}) ${this.jump()}`);
        return ` catch (${e}) ${block([`P("c", E(${e}));`, ...lines])}`;
      });
    }
    if (form.includes("f")) {
      s += this.scoped(() => {
        const lines = [`P("f${this.n++}");`, ...this.stmts(r.range(0, 2), depth - 1)];
        if (r.chance(0.3)) lines.push(`if (${this.cond(1)}) ${this.jump()}`);
        return ` finally ${block(lines)}`;
      });
    }
    return s;
  }

  switchStmt(depth) {
    const r = this.r, n = r.range(1, 6);
    this.ctx.loops.push({ label: null });
    const out = this.scoped(() => {
      const cases = r.list(n, (i) => {
        const c = r.weighted([[6, () => `case ${r.chance(0.7) ? i : this.lit()}:`], [1, () => `case ${this.num(1)}:`], [0.7, () => `case "${i}":`]])();
        return `${c}\n${this.scoped(() => [...this.stmts(r.range(0, 2), depth - 1).map((s) => (/^(let|const|class|function|async)/.test(s) ? `{ ${s} }` : s)), ...(r.chance(0.6) ? ["break;"] : [])].map((s) => "  " + s.replace(/\n/g, "\n  ")).join("\n"))}`;
      });
      if (r.chance(0.6)) cases.splice(r.int(cases.length + 1), 0, `default:\n  P("d");${r.chance(0.5) ? "\n  break;" : ""}`);
      return `switch (${r.pick([this.num(2), `${this.num(1)} & 7`])}) ${block(cases)}`;
    });
    this.ctx.loops.pop();
    return out;
  }

  tdz() { return this.bare(() => this.tdzIn()); }

  tdzIn() {
    const r = this.r, v = this.name("t"), f = this.name("tf");
    this.spend(5);
    return r.pick([
      () => block([`P(T(() => ${v}));`, `let ${v} = ${this.num(1)};`, `P(T(() => ${v}));`]),
      () => block([`const ${f} = () => ${v}++;`, `P(T(${f}));`, `let ${v} = ${this.num(1)};`, `P(T(${f}), ${v});`]),
      () => block([`function ${f}(z) { return z ? (${v} = z) : ${v}; }`, `P(T(() => ${f}(1)), T(() => ${f}(0)));`, `${r.pick(["let", "let", "const"])} ${v} = ${this.num(1)};`, `P(T(() => ${f}(1)), T(() => ${f}(0)));`]),
      () => `P(T(() => { let ${v} = ${v} + 1; return ${v}; }));`,
      () => `P(T(() => { P(typeof ${v}); let ${v}; }));`,
      () => `P(T(((${v} = ${v}_, ${v}_ = 1) => ${v}).bind(null, ${r.pick(["undefined", "2"])})));`,
      () => `P(T(() => { for (let ${v} of [${v}]) return 1; }));`,
      () => `P(T(() => { switch (${this.lit()}) { case 0: let ${v} = 1; default: ${v} = 2; return ${v}; } }));`,
      () => `P(T(() => { class ${v} { static q = ${v}.name; static [${r.pick([`"z"`, `${v}.name`])}] = 2; } return ${v}.q + ${v}.z; }));`,
      () => `P(T(() => { try { ${v}; } finally { ${v} = 3; let ${v}; } }));`,
      () => `for (let k = 0; k < 3; k++) { const g = () => ${v}; if (k === 1) P(T(g)); let ${v} = k; P(T(g)); }`,
    ])();
  }

  genUse() { return this.bare(() => this.genUseIn()); }

  genUseIn() {
    const r = this.r, gs = this.fns.filter((f) => f.gen && !f.async && this.afford(f.cost * 2));
    if (!gs.length) return this.show();
    const f = r.pick(gs), g = this.name("g");
    this.spend(f.cost + 30);
    const step = () => r.weighted([[5, `${g}.next(${this.num(1)})`], [1.5, `${g}.throw(${this.lit()})`], [1.5, `${g}.return(${this.lit()})`]]);
    return r.pick([
      () => block([`const ${g} = ${f.n}(${r.list(f.params, () => this.num(1)).join(", ")});`, ...r.list(r.range(2, 6), () => `P(T(() => ${step()}));`)]),
      () => `P(T(() => [...${f.n}(${this.num(1)})].slice(0, 20)));`,
      () => `P(T(() => { const [a, b] = ${f.n}(${this.num(1)}); return [a, b]; }));`,
      () => `P(T(() => { function* w() { const r = yield* ${f.n}(${this.num(1)}); yield r; } return [...w()].slice(0, 20); }));`,
    ])();
  }

  asyncUse() { return this.bare(() => this.asyncUseIn()); }

  asyncUseIn() {
    const r = this.r, fs = this.fns.filter((f) => f.async && this.afford(f.cost * 2));
    if (!fs.length) return this.show();
    const f = r.pick(fs), tag = `"${this.name("A")}"`;
    this.spend(f.cost + 10);
    const args = r.list(f.params, () => this.num(1)).join(", ");
    if (f.gen) return `(async () => { try { for await (const x of ${f.n}(${args})) { P(${tag}, x); if (x === ${this.lit()}) break; } } catch (e) { P(${tag}, E(e)); } })();`;
    return r.pick([
      `${f.n}(${args}).then((x) => P(${tag}, x), (e) => P(${tag}, E(e)));`,
      `Promise.${r.pick(["all", "allSettled", "race"])}([${f.n}(${args}), ${this.num(1)}]).then((x) => P(${tag}, x), (e) => P(${tag}, E(e)));`,
    ]);
  }

  show() {
    const r = this.r;
    this.spend(3);
    return `P(${r.list(r.range(1, 3), () => this.any(3)).join(", ")});`;
  }

  mutate() {
    const r = this.r, nums = this.writable("num"), strs = this.writable("str"), objs = this.readable("obj"), arrs = this.readable("arr");
    this.spend(1);
    return r.weighted([
      [nums.length ? 5 : 0, () => `${this.assignExpr(3)};`.replace(/^\((.*)\);$/, (m, s) => (s.startsWith("{") || s.includes(") + ") ? m : `${s};`))],
      [strs.length ? 1 : 0, () => `${r.pick(strs).n} += ${r.pick([`"${r.pick(["q", "-"])}"`, this.num(1)])};`],
      [objs.length ? 2 : 0, () => { const o = r.pick(objs).n, k = this.key(); return r.pick([`${o}.${k} = ${this.num(2)};`, `${o}["${k}"] = ${this.num(2)};`, `${o}.${k}${r.pick(["++", "--", " += 1", " ??= 5"])};`, `delete ${o}.${k};`]); }],
      [arrs.length ? 2 : 0, () => { const a = r.pick(arrs).n; return r.pick([`${a}[${r.range(0, 5)}] = ${this.num(2)};`, `if (${a}.length < 20) ${a}.push(${this.num(2)});`, `${a}.pop();`, `${a}[${r.range(0, 3)}]++;`, `${a}.length = ${r.range(0, 4)};`]); }],
      [this.ctx.self ? 2 : 0, () => `this.${this.key()} ${r.pick(["", "+", "-"])}= ${this.num(1)};`],
      [this.ctx.priv ? 1 : 0, () => `this.#p ${r.pick(["", "+", "-"])}= ${this.num(1)};`],
      [0.3, () => this.show()],
    ])();
  }

  stmt(depth) {
    const r = this.r;
    this.spend(1);
    const deep = depth > 0;
    return r.weighted([
      [4, () => this.decl()],
      [5, () => this.mutate()],
      [3, () => this.show()],
      [deep ? 1.5 : 0, () => `if (${this.cond(2)}) ${this.body(r.range(1, 2), depth - 1)}${r.chance(0.5) ? ` else ${this.body(r.range(1, 2), depth - 1)}` : ""}`],
      [deep && this.has("loop") ? 4 : 0.2, () => (deep ? this.loop(depth) : this.show())],
      [deep && this.has("try") ? 4 : 0, () => this.tryStmt(depth)],
      [deep && this.has("switch") ? 1.5 : 0, () => this.switchStmt(depth)],
      [this.has("tdz") ? 1.5 : 0, () => this.tdz()],
      [deep && this.has("nested") && this.ctx.depth < 3 ? 1.5 : 0, () => this.fnDecl(depth)],
      [deep ? 0.4 : 0, () => this.body(r.range(1, 3), depth - 1)],
      [this.ctx.loops.length || this.ctx.kind === "fn" ? 0.8 : 0, () => `if (${this.cond(1)}) ${this.jump()}`],
      [this.has("gen") ? 1.5 : 0, () => this.genUse()],
      [this.has("async") ? 1.2 : 0, () => this.asyncUse()],
      [this.classes.length ? 1.5 : 0, () => this.useClass()],
      [deep && this.has("class") && this.ctx.depth < 2 ? 0.7 : 0, () => this.classDecl(depth)],
    ])();
  }

  stmts(n, depth) { return this.r.list(n, () => this.stmt(depth)); }

  program() {
    const r = this.r, out = [];
    if (r.chance(0.35)) out.push(`"use strict";`);
    const n = r.range(2, 4);
    for (let i = 0; i < n; i++) out.push(this.fnDecl(3));
    if (this.has("class")) for (let i = r.range(1, 3); i > 0; i--) out.push(`${this.classDecl(2)}`);
    for (let i = r.range(0, 3); i > 0; i--) out.push(this.decl());
    for (let i = r.range(3, 7); i > 0; i--) {
      this.ctx.cost = 0;
      const [body] = this.inFunction({}, () => block(this.stmts(r.range(1, 5), 3)));
      out.push(`P("#${i}", T(() => ${body}));`);
    }
    for (const f of this.fns) if (!f.gen && !f.async) out.push(`for (let i = 0; i < 3; i++) P("${f.n}", T(() => ${f.n}(${r.list(r.range(0, f.params + 1), () => r.pick(["i", "i", ...NUMS])).join(", ")})));`);
    return out.join("\n");
  }
}

export const focused = (focus) => (r) => new Lang(r, focus).program();
