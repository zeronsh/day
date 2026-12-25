const WORDS = ["a", "b", "if", "$_", "x1", "name", "constructor", "length", "0", "7", "12", "4294967295", "\"a b\"", "'q\"'", "\"\"", "'\\u00e9'", "\"ж\"", "é", "toString"];
const ODD = ["-0", "1e400", "5.", "0x1f", "1_000", "0b11", "3n", "undefined", "NaN", "`t`", "[,1]", "[...[1]]", "1 + 1", "-x", "x", "/r/g", "() => 1", "{ get a() { return 1; } }", "{ m() { return 2; } }", "{ __proto__: null, a: 1 }", "{ \"__proto__\": { up: 1 } }", "{ ['c' + 1]: 1 }", "{ x }", "'\\x41\\0'", "'\\\n'", "/* c */ 1", "(2)", "!0", "!1", "!2", "-1", "- 1", "+1", "\"\\u{61}\"", "'\\v'", "010", "09.5", "[1, 2, ]", "{ 1.5: 1 }", "{ 010: 1 }", "{ 1e3: 1 }", "{ \"\\u0061\": 1 }", "true", "{ a: 1, a: 2 }"];

const text = (r) => r.pick(["\"abc\"", "'it'", "\"it's\"", "'say \"hi\"'", "'a\\'b\\\\'", "\"\\n\\t\\\"\"", "\"\\u0041\\ud83d\"", "\"ж\u{1f600}\"", "'\u2028'", "\"\\/\"", "'\\b\\f\\r'", "\"\"", "''", "\"0123456789012345678901234567890123\""]);

class Literal {
  constructor(r, odd) { this.r = r; this.odd = odd; }

  gap() { return this.r.pick(["", "", "", " ", "\n", "  ", "\t"]); }

  leaf() {
    const r = this.r;
    return r.weighted([[5, () => String(r.range(-5, 300))], [2, () => r.pick(["0.5", ".5", "-.25", "1e3", "-2.5E-3", "123456789012345678901", "0", "1e21", "4294967296", "2147483648", "0.1e-400"])], [4, () => text(r)], [2, () => r.pick(["true", "false", "null", "!0", "!1"])], [this.odd, () => r.pick(ODD)]])();
  }

  value(d) {
    const r = this.r, more = () => this.value(d - 1);
    if (d === 0 || r.chance(0.3)) return this.leaf();
    if (r.chance(0.5)) return `[${this.gap()}${this.items(r.int(7), more)}]`;
    const names = r.some(WORDS, 0.25), shape = r.chance(0.5) ? names : r.list(r.int(5), () => r.pick(WORDS));
    return `{${this.gap()}${this.items(shape.length, (i) => `${this.gap()}${shape[i]}${this.gap()}:${this.gap()}${more()}`)}}`;
  }

  items(n, f) { return this.r.list(n, (_, i) => `${f(i)}${this.gap()}`).join("," + this.gap()) + (n && this.r.chance(0.1) ? "," : ""); }

  large(most) {
    const parts = [], same = this.r.chance(0.3) ? this.value(2) : null;
    for (let size = 0; size < most;) { const v = same && this.r.chance(0.9) ? same : this.value(this.r.range(0, 3)); parts.push(v); size += v.length + 1; }
    if (this.r.chance(0.5)) return `[${parts.join(",")}]`;
    return `{${parts.map((v, i) => `${this.r.pick(["k", "", "'z ", "w"])}${i}`.replace(/^'.*/, "$&'") + `:${v}`).join(",\n")}}`;
  }
}

export function literals(r) {
  const out = ["var x = 5;", "function H(v) { let h = 0, n = 0; (function walk(v, k) { const t = typeof v === 'object' && v ? '' : S(v); for (let i = 0; i < t.length; i++) h = (Math.imul(h, 31) + t.charCodeAt(i)) | 0; if (t === '' && n++ < 1e5) for (const q of Reflect.ownKeys(v)) { h = (h * 7 + String(q).length) | 0; if (typeof v[q] !== 'function') walk(v[q], q); } })(v); return [h, n]; }"];
  for (let i = 0; i < 3; i++) {
    const l = new Literal(r, r.pick([0, 0, 0, 0.02])), often = r.chance(0.3), v = l.large(often ? 66000 : r.pick([4000, 4200, 9000]));
    out.push(r.pick([
      () => `{ const v = ${v}; P(${i}, H(v), S(v).slice(0, 900)); }`,
      () => `P(${i}, H([${v}, 1, ${l.value(2)}]));`,
      () => `{ const f = () => ${v.startsWith("{") ? `(${v})` : v}; const a = f(), b = f(); P(${i}, H(a), a !== b, H(b)); a[0] = 9; if (typeof a[1] === "object" && a[1]) a[1].q = 1; P(H(a), H(b), H(f())); }`,
      () => `P(${i}, T(() => (${v})${r.pick([".length", "[3]", "[1]?.a", "['0']", ".k1", ".at?.(-1)", ".toString()", " instanceof Array", " + 1", " === 1", " ? 1 : 2", ", 5"])}));`,
      () => `{ function g(q = ${v}, ...more) { return H(q); } P(${i}, g(), g(1), g(undefined, 2)); }`,
      () => `P(${i}, H({ ...${v}, more: 1 }), H([...[${v}]]));`,
      () => `P(${i}, T(() => { var a, b; ${r.pick(["[a, b]", "[a = 1, ...b]"])} = Object.values(${v}); return H([a, b]); }));`,
    ])());
  }
  return out.join("\n");
}
