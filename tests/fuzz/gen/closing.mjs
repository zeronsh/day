const SOURCE = `var LOG = [];
function L(v) { LOG.push(typeof v === "string" ? v : S(v)); return v; }
function source(n, o, own) {
  return { [Symbol.iterator]() {
    let i = 0;
    const it = {
      next(v) { L("n" + i); if (o.next === i) throw new RangeError; const at = i++; return o.bare === at ? at : { get done() { L("d"); if (o.done === at) throw new URIError; return at >= n; }, get value() { L("v"); if (o.value === at) throw new EvalError; return at; } }; },
      get return() { L("r"); return o.without ? undefined : function (v) { L("r!"); if (o.closing) throw new SyntaxError; return o.answer ?? { value: v, done: true }; }; },
      get throw() { L("t"); return o.throwing === undefined ? undefined : (e) => { L("t!"); if (o.throwing) throw e; return { done: true, value: "caught" }; }; },
    };
    return own ? Object.setPrototypeOf(it, Iterator.prototype) : it;
  } };
}
function R(n, f) { LOG = []; const r = T(f); P(n, r, LOG.join(" ")); }`;

const wrong = (r) => r.pick(["throw new TypeError", "return null", "return {}", "return x", "return x % 2"]);

class Closing {
  constructor(r) { this.r = r; }

  options() {
    const r = this.r;
    return `{ ${r.some(["next", "done", "value", "bare"], 0.12).map((k) => `${k}: ${r.int(4)}`).concat(r.some(["without: true", "closing: true", "answer: 5", "throwing: false", "throwing: true"], 0.15)).join(", ")} }`;
  }

  source() {
    const r = this.r, plain = `source(${r.range(0, 6)}, ${this.options()}, ${r.chance(0.3)})`;
    return r.weighted([[6, plain], [3, `Iterator.from(${plain})`], [1, `(function* () { try { yield* ${plain}; } finally { L("f"); } })()`], [0.5, `{ __proto__: null, [Symbol.iterator]() { return Iterator.from(${plain}); } }`], [0.5, r.pick(["[1, , 3]", "'a\\u{1f600}b'", "new Set([1, 2, 3])", "new Map([[1, 2], [3, 4]])", "new Uint8Array(3)"])]]);
  }

  chain() {
    const r = this.r, f = () => `(x, i) => { L("c" + i); if (i === ${r.int(4)}) { ${wrong(r)}; } return ${r.pick(["x", "[x]", "true", "i"])}; }`;
    let text = `Iterator.from(${this.source()})`;
    for (let i = r.int(4); i > 0; i--) text += r.weighted([[2, () => `.drop(${r.pick([0, 1, 2, 9, "Infinity", "-1", "NaN"])})`], [2, () => `.take(${r.pick([0, 1, 2, 3, "Infinity", "-1"])})`], [1, () => `.map(${f()})`], [1, () => `.filter(${f()})`], [1, () => `.flatMap(${r.chance(0.5) ? f() : `(x) => (${this.source()})`})`]])();
    return text;
  }

  any() { return this.r.chance(0.5) ? this.chain() : this.source(); }

  pattern() {
    const r = this.r, left = ["a", "b", "c"], used = [], name = (or) => { if (!left.length) return or; used.push(left.pop()); return used.at(-1); };
    const items = r.list(r.int(5), () => r.weighted([[4, () => name("")], [3, () => ""], [1, () => `${name("[]")} = L(7)`], [0.6, () => `[${name("")}]`], [0.4, () => "{}"]])());
    if (r.chance(0.3)) items.push(`...${name("[]")}`); else if (items.at(-1) === "") items.push("");
    return [`[${items.join(", ")}]`, used];
  }

  drawn(from) {
    const [pattern, used] = this.pattern(), kind = this.r.pick(["", "var ", "let "]);
    return `{ ${kind || !used.length ? "" : `let ${used.join(", ")}; `}${kind}${pattern} = ${from}; return [${used.join(", ")}]; }`;
  }

  generated(from) {
    const r = this.r, body = r.pick([`return yield* ${from}`, `yield* ${from}`, `for (const x of ${from}) yield x`]), last = r.pick(["", "", " yield 6;", " return 7;"]);
    return `{ function* g() { try { ${body}; } catch (e) { L("c" + E(e)); yield 5; } finally { L("f");${last} } } const h = g(); return [${r.list(r.range(2, 6), () => `T(() => h.${r.pick(["next", "next", "next", "return", "throw"])}(${r.int(9)}))`).join(", ")}]; }`;
  }

  joined(from) {
    const r = this.r, calm = () => `source(${r.range(0, 4)}, {${r.pick(["", "without: true", "answer: 5"])}}, ${r.chance(0.5)})`;
    if (!Iterator.zip || r.chance(0.4)) return `{ const h = Iterator.concat(${r.list(r.int(4), calm).join(", ")}); return [h.next(), h.next(), ${r.pick(["...h", "h.return(), h.next()", "h.next()"])}]; }`;
    return `[...Iterator.zip([${from}, ${this.source()}], { mode: "${r.pick(["shortest", "longest", "strict"])}" })]`;
  }

  use() {
    const r = this.r, from = this.any(), body = `L(x); if (x === ${r.int(4)}) ${r.pick(["break", "continue", "return 'r'", "throw new TypeError", "break q", "continue q"])};`;
    return r.weighted([
      [3, () => this.drawn(from)],
      [3, () => `{ let n = 0; q: for (const y of [1, 2]) for (const x of ${from}) { if (n++ > 9) break; ${body} } }`],
      [1, () => `{ const o = {}; [o.a, o[L("k")], ...o.r] = ${from}; return o; }`], [1, () => `[...${from}, 1, 2]`], [0.5, () => `Math.max(...${from})`], [0.5, () => `new ${r.pick(["Set", "Map", "WeakSet", "Uint8Array"])}(${from})`],
      [1, () => `Array.from(${from}, (x) => { L(x); if (x === 2) ${wrong(r)}; return x; })`], [0.5, () => `Object.groupBy(${from}, (x) => x)`],
      [2, () => `(${this.chain()}).${r.pick(["toArray()", "next()", "reduce((a, b) => { if (b === 2) throw new TypeError; return a + b; })", "some((x) => x === 1)", "every((x) => x < 2)", "find((x) => x === 2)", "forEach((x) => { L(x); })", "map(1)", "take()", "return()"])}`],
      [1.5, () => `{ const h = ${this.chain()}; return [${r.list(r.range(2, 5), () => r.pick(["h.next()", "h.next()", "h.next()", "h.return()", "T(() => h.next())", "T(() => h.return())"])).join(", ")}]; }`],
      [1.5, () => this.generated(from)], [1, () => this.joined(from)],
    ])();
  }
}

export function closing(r) {
  const of = new Closing(r), out = [SOURCE];
  for (let i = 0; i < 40; i++) {
    const text = of.use();
    out.push(`R(${i}, () => ${text.startsWith("{") ? text : `(${text})`});`);
  }
  return out.join("\n");
}
