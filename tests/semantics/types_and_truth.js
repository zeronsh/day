const values = [undefined, null, true, false, 0, -0, 1, -1, 1.5, NaN, Infinity, -Infinity, 5e-324, 2147483648,
  "", "a", "a" + String(values_length()), 0n, 1n, -5n, Symbol.iterator, Symbol("x"), {}, [], () => 1, class {}, Math.max,
  parseInt.bind(null), new Proxy({}, {}), new Proxy(function () {}, {}), /x/, new Date(0), new Number(0), new String(""), globalThis];
function values_length() { return 3; }
const said = [];
for (let round = 0; round < 3; round++) {
  for (const v of values) {
    let s = typeof v;
    s += v ? "T" : "F";
    s += !v ? "f" : "t";
    s += typeof v === "function" ? 1 : 0;
    s += typeof v !== "object" ? 1 : 0;
    s += typeof v == "string" ? 1 : 0;
    if (typeof v === "undefined") s += "u";
    if (typeof v === "number") s += "n";
    if (typeof v === "boolean") s += "b";
    if (typeof v === "symbol") s += "s";
    if (typeof v === "bigint") s += "i";
    if (v && typeof v === "object") s += "o";
    while (v) { s += "w"; break; }
    s += (v || "or") === v ? "=" : "/";
    s += (v && "and") === v ? "=" : "/";
    said.push(s);
  }
}
console.log(said.slice(0, values.length).join(" "));
console.log(said.slice(values.length).join() === said.slice(0, values.length).concat(said.slice(0, values.length)).join());
Number.prototype.twice = 2; String.prototype.twice = "ss"; Boolean.prototype.twice = "bb"; Symbol.prototype.twice = "yy"; BigInt.prototype.twice = 9n;
Object.defineProperty(String.prototype, "mine", { configurable: true, get() { "use strict"; return this + "!"; } });
const read = (o) => [o.twice, o.length, o.mine];
const mixed = [1, 1.5, "abc", true, Symbol.iterator, 7n, { twice: 3 }, { a: 1, twice: 4 }, { b: 1, twice: 5 }, { c: 1, twice: 6 },
  { d: 1, twice: 7 }, [1, 2], { __proto__: { twice: "above", length: 77 } }, new Uint8Array(4), function (a, b) {}];
let last = "";
for (let i = 0; i < 50; i++) {
  const now = mixed.map(read).map((x) => x.map(String).join(":")).join(" ");
  if (now !== last) console.log(i, now);
  last = now;
  if (i === 20) String.prototype.twice = "changed";
  if (i === 30) delete Number.prototype.twice;
  if (i === 40) mixed[6].twice = "own";
}
