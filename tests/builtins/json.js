const out = typeof print === "undefined" ? console.log : print;
const show = (label, f) => {
  let r;
  try { r = f(); } catch (e) { r = "throws " + (e && e.name ? e.name : String(e)); }
  out(label + ": " + (typeof r === "string" ? r : r === undefined ? "undefined" : JSON.stringify(r)));
};
const S = JSON.stringify;

for (const v of [undefined, null, true, 1, -0, 1.5, NaN, Infinity, "a\"b", () => 1, Symbol("x"), [], {}, [undefined, () => 1, Symbol()], { a: undefined, b: () => 1, c: Symbol() }]) {
  show("basic", () => S(v));
}
show("bigint", () => S(1n));
show("nested bigint", () => S({ a: [1n] }));
show("wrappers", () => S([new Number(3), new String("s"), new Boolean(false), Object(Symbol("q")), new Date(0)]));
show("boxed bigint", () => S(Object(1n)));
show("lone surrogates", () => S("\ud800a\udc00\ud83d\ude00\u2028"));
show("controls", () => S("\0\x01\b\t\n\v\f\r\x1f\x7f\u0080"));
show("long escape", () => S("x".repeat(40) + "\n" + "y".repeat(20) + "\"" + "\u65e5"));
show("wide key", () => S({ "\u65e5": 1, a: "\u672c", b: [1, "\xe9"] }));
show("quoted key", () => S({ 'a"b\n': 1, "": 2 }));
show("index order", () => S({ b: 1, 2: 1, a: 1, 1: 1 }));
show("sparse key", () => S({ 4000000000: 1, x: 2 }));
show("holes", () => S([1, , 3]));

show("indent 2", () => S({ a: [1, { b: 2 }], c: {}, d: [], e: { f: undefined } }, null, 2));
show("indent str", () => S([1, [2]], null, "--"));
show("indent long", () => S([1], null, "0123456789abc"));
show("indent wide", () => S([1], null, "\u65e5"));
show("indent 20", () => S([1], null, 20));
show("indent -1", () => S([1], null, -1));
show("indent boxed", () => S([1], null, new Number(1.9)) + S([1], null, new String(" ")));
show("indent bool", () => S([1], null, true));

show("replacer fn", () => S({ a: 1, b: [2, "x"] }, function (k, v) { return typeof v === "number" ? v * 2 : v; }));
{
  const log = [];
  S({ a: { b: 1 }, c: [5] }, function (k, v) { log.push(k + ":" + (this === null ? "null" : Object.keys(this).join("|"))); return v; });
  out(log.join(" "));
}
show("replacer drop", () => S({ a: 1, b: 2 }, (k, v) => (k === "a" ? undefined : v)));
show("replacer root", () => S(1, () => ({ z: 1 })) === undefined ? "u" : "stack");
show("replacer list", () => S({ a: 1, b: { a: 2, c: 3 }, 1: 4, c: [{ a: 5, d: 6 }] }, ["c", "a", "a", 1, new String("b"), new Number(1), {}, null]));
show("replacer empty", () => S({ a: 1, b: [1, { c: 1 }] }, []));
show("replacer proxy list", () => S({ a: 1, b: 2 }, new Proxy(["b"], {})));
show("replacer object", () => S({ a: 1 }, { a: 1 }));

show("toJSON", () => S({ a: { toJSON(k) { return "key " + k; } }, b: [{ toJSON(k) { return typeof k + k; } }] }));
show("toJSON not callable", () => S({ toJSON: 1, a: 2 }));
show("toJSON undefined", () => S({ a: { toJSON() {} }, b: [{ toJSON() {} }] }));
show("toJSON root key", () => S({ toJSON(k) { return [k, k.length]; } }));
show("toJSON throws", () => S({ a: { toJSON() { throw new RangeError("x"); } } }));
{
  class P { constructor(x) { this.x = x; } }
  const items = [new P(1), new P(2)];
  show("class", () => S(items));
  show("class again", () => S(items));
  P.prototype.toJSON = function () { return "P" + this.x; };
  show("toJSON added to a cached prototype", () => S(items));
  delete P.prototype.toJSON;
  show("toJSON removed", () => S(items));
  Object.prototype.toJSON = function () { return "O"; };
  show("toJSON on Object.prototype", () => S([{}, [], 1]));
  delete Object.prototype.toJSON;
  Array.prototype.toJSON = function () { return this.length; };
  show("toJSON on Array.prototype", () => S({ a: [1, 2], b: [] }));
  delete Array.prototype.toJSON;
  show("clean again", () => S([{ a: [1] }, items]));
  BigInt.prototype.toJSON = function () { return this.toString() + "n"; };
  show("toJSON on BigInt.prototype", () => S([1n, Object(2n)]));
  delete BigInt.prototype.toJSON;
}
{
  const make = i => ({ a: i, get b() { return i * 2; }, c: "z" });
  show("getter", () => S([make(1), make(2), make(3)]));
  const hidden = Object.defineProperty({ a: 1, c: 3 }, "b", { value: 2, enumerable: false });
  show("hidden", () => S([hidden, hidden, hidden]));
  const o = { a: 1, x: { toJSON() { delete o.b; o.d = 4; return "gone"; } }, b: 2, c: 3 };
  const same = { a: 1, x: 0, b: 2, c: 3 };
  show("mutation while walking", () => S([same, same, o]));
  const arr = [1, { toJSON() { arr.length = 2; return "cut"; } }, 3, 4];
  show("array cut while walking", () => S(arr));
  const grow = [{ toJSON() { grow.push(9); return 0; } }, 1];
  show("array grown while walking", () => S(grow));
  const nested = { a: { toJSON() { return S({ deep: [1, 2, { x: "y" }] }); } }, b: 1 };
  show("reentrant", () => S([nested, nested]));
}
show("frozen", () => S(Object.freeze({ a: Object.freeze([1, 2]) })));
show("null proto", () => S(Object.assign(Object.create(null), { a: 1 })));
show("inherited", () => S(Object.create({ a: 1 }, { b: { value: 2, enumerable: true } })));
show("symbol key", () => S({ [Symbol("s")]: 1, a: 2 }));
show("proxy", () => S(new Proxy({ a: 1, b: [2] }, {})) + S(new Proxy([1, 2], {})) + S({ p: new Proxy([], {}) }));
show("revoked", () => { const r = Proxy.revocable([], {}); r.revoke(); return S(r.proxy); });
show("typed", () => S(new Uint8Array([1, 2])));
show("map", () => S([new Map([[1, 2]]), new Set([1]), /x/, new Error("e")]));
show("arguments", () => (function () { return S(arguments); })(1, "b"));
show("circular", () => { const a = {}; a.b = [a]; return S(a); });
show("circular array", () => { const a = []; a.push(a); return S(a); });
show("shared", () => { const a = { x: 1 }; return S([a, a, { a }]); });
show("many props", () => { const o = {}; for (let i = 0; i < 200; i++) o["k" + i] = i; return S(JSON.parse(S(o))) === S(o); });
show("deep", () => { let a = 1; for (let i = 0; i < 3000; i++) a = i & 1 ? [a] : { a }; return S(JSON.parse(S(a))) === S(a); });
show("large", () => { const a = Array.from({ length: 20000 }, (_, i) => i % 3 ? i : { i, s: "s" + i }); const t = S(a); return t.length + " " + (S(JSON.parse(t)) === t); });

const P = (text, ...r) => JSON.parse(text, ...r);
for (const t of ["", " ", "{", "[", "[1,", "[1,]", "{\"a\"}", "{\"a\":}", "{\"a\":1,}", "{a:1}", "'a'", "01", "-", "-01", "1.", ".5", "1e", "1e+", "+1", "0x1", "NaN", "tru", "truee", "nul", "\"\n\"", "\"\\x\"", "\"\\u12g4\"", "\"abc", "\"\\", "[1 2]", "1 2", "\u00a01", "\ufeff1", "\v1", "//\n1", "[1}", "{\"a\":1]", "\"\t\"", "undefined"]) {
  show("reject " + S(t), () => P(t));
}
for (const t of [" 1 ", "-0", "0", "1e3", "1E-2", "-1.5e+2", "123456789012345678901234567890", "0.1", "1e400", "-1e400", "5e-324", "9007199254740993", "2147483648", "-2147483649", "\"\\u0041\\n\\/\\\"\"", "\"\\ud83d\\ude00\"", "[]", "[ ]", "{ }", "[[],{}]", "{\"a\":1,\"a\":2,\"b\":3}", "{\"b\":1,\"1\":2,\"0\":3}", "\r\n\t [1 , 2]\n", "\"\u2028\"", "\"\u65e5\\u672c\""]) {
  show("accept " + S(t), () => S(P(t)));
}
show("escaped key twice", () => S(P('[{"k\\"q":1,"a\\\\b":2},{"k\\"q":3,"a\\\\b":4}]')));
show("reject bare quote in a known key", () => P('[{"k\\"q":1},{"k"q":2}]'));
show("reject bare control in a known key", () => P('[{"k\\tq":1},{"k\tq":2}]'));
show("reject bare backslash in a known key", () => S(P('[{"k\\\\q":1},{"k\\q":2}]')));
show("negative zero", () => String(Object.is(P("-0"), -0)) + Object.is(P("[-0.0]")[0], -0));
show("own __proto__", () => { const o = P('{"__proto__":{"x":1},"a":1}'); return Object.keys(o).join() + (Object.getPrototypeOf(o) === Object.prototype) + o.x; });
show("attributes", () => S(Object.getOwnPropertyDescriptor(P('{"a":1}'), "a")));
show("coerces", () => S(P({ toString() { return "[1]"; } })) + P(1) + P(null) + P(true));
show("symbol text", () => P(Symbol()));
show("usable", () => { const o = P('[{"a":1,"b":2},{"a":1,"b":2}]'); o[0].c = 3; delete o[1].a; o.push(4); return S(o); });

{
  const log = [];
  const r = P('{"a":[1,"x",null],"b":{"c":1.50},"a2":true}', function (k, v, ctx) {
    log.push(k + "=" + (ctx && "source" in ctx ? ctx.source : "-") + "@" + (Array.isArray(this) ? "arr" : "obj"));
    return v;
  });
  out(log.join(" ") + " " + S(r));
}
show("reviver delete", () => S(P('{"a":1,"b":[1,2,3]}', (k, v) => (v === 1 ? undefined : v))));
show("reviver replace", () => S(P("[1,2]", (k, v) => (Array.isArray(v) ? { v } : v + 1))));
show("reviver order", () => { const l = []; P('{"z":1,"2":1,"1":1,"y":[0,[0]]}', (k, v) => { l.push(k); return v; }); return l.join(); });
show("reviver duplicate", () => { const l = []; P('{"a":1,"b":2,"a":3.0}', (k, v, c) => { l.push(k + c.source); return v; }); return l.join(); });
show("reviver modify", () => { const l = []; P('{"a":1,"b":2,"c":[3]}', function (k, v, c) { if (k === "a") { this.b = 5; this.c = [3]; } l.push(k + c.source); return v; }); return l.join(); });
show("reviver same value", () => { const l = []; P('{"a":1,"b":2.0}', function (k, v, c) { if (k === "a") this.b = 2; l.push(k + c.source); return v; }); return l.join(); });
show("reviver throws", () => P("[1]", () => { throw new TypeError("t"); }));
show("reviver not callable", () => S(P("[1]", {})));
show("reviver wide", () => { const l = []; P('["\u65e5", "a" ,1e1]', (k, v, c) => { l.push(c.source); return v; }); return l.join(); });
show("reviver frozen", () => { const r = P('{"a":1,"b":2}', function (k, v) { if (k === "a") Object.freeze(this); return k === "b" ? 7 : v; }); return S(r); });

show("raw", () => S({ a: JSON.rawJSON("12345678901234567890"), b: [JSON.rawJSON('"x"')] }));
show("raw is", () => [JSON.isRawJSON(JSON.rawJSON("1")), JSON.isRawJSON({ rawJSON: "1" }), JSON.isRawJSON(Object.freeze({ __proto__: null, rawJSON: "1" })), JSON.isRawJSON()].join());
show("raw shape", () => { const r = JSON.rawJSON(1); return [Object.getPrototypeOf(r), Object.isFrozen(r), r.rawJSON, typeof r.rawJSON].join(); });
for (const t of ["", " 1", "1\n", "{}", "[]", "x", undefined]) { show("raw reject " + S(t), () => S(JSON.rawJSON(t))); }
show("raw replacer", () => S({ a: 1n }, (k, v) => (typeof v === "bigint" ? JSON.rawJSON(String(v)) : v)));
show("tag", () => Object.prototype.toString.call(JSON) + JSON.parse.length + JSON.stringify.length + JSON.rawJSON.length + JSON.isRawJSON.length);

{
  const texts = ["123", "-0", "-12.5e+3", "1234567890123456789012", "true", '"abcdefghijklmnop"', '"a\\u00e9\\n"', '{"key":[1,2,{"key":-3}],"a long key that needs more than fourteen characters":null}  ', "[ 1 ,  \n\n\n\n\n\n\n\n\n 2 ]            "];
  const outcome = (t) => { try { return S(P(t)); } catch (e) { return e.name + ": " + e.message; } };
  let differ = 0, count = 0;
  for (const base of texts) for (const wide of ["", "\u65e5"]) for (let pad = 0; pad < 8; pad++) {
    const text = " ".repeat(pad) + (wide && base[0] === '"' ? '"' + wide + base.slice(1) : base);
    const whole = (wide || "x") + text + "12345";
    for (let end = 0; end <= text.length; end++) {
      const flat = text.split("").slice(0, end).join("");
      if (outcome(whole.slice(1, end + 1)) !== outcome(flat)) differ++;
      count++;
    }
  }
  out("cut texts " + count + " " + differ);
}
