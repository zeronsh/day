const show = (name, f) => {
  let told;
  try { told = String(f()); } catch (e) { told = e.name + ": " + e.message; }
  console.log(name + " " + told);
};
const kind = (name, f) => {
  let told;
  try { told = String(f()); } catch (e) { told = e.name; }
  console.log(name + " " + told);
};
console.log("%j|%i|%f|%d", { a: [1, "q"], u: undefined }, "12.7px", "1.25e1x", "0x10");
console.log("%i|%i|%i|%f|%d", 7n, {}, "z", "", Symbol.iterator);
console.log("%s|%s|%c%o|%%|%x|%", { toString() { return "own"; } }, class A {}.name, "color: red", 5, 1, 2);
console.log("%s", "only", "rest", 3);
console.log("%s %s", "one");
console.error("%j|%i", [1], "3x");
console.log(["\t\r\n\b\f\v\\'", "it's", "both ' and \"", "\x00\x7f"]);
console.log([[[["deep"]]], { a: { b: { c: { d: 1 } } } }]);
console.log("x".repeat(200000).length, ["y".repeat(5)]);

for (const [at, digits] of [["least", 751], ["more", 900], ["far", 3000]]) {
  const least = (2n ** 1n * 5n ** 1075n).toString();
  const half = (5n ** 1075n).toString();
  const zeros = "0".repeat(1075 - half.length);
  const told = half.padEnd(digits, "0");
  console.log(at, Number("0." + zeros + told), Number("0." + zeros + told + "1"), Number("0." + zeros + told + "0"), Number("0." + zeros + "2" + told.slice(1)) > 0, least.length);
  console.log(at, Number(told + "e-" + (1075 - half.length + told.length)), Number(told + "1e-" + (1075 - half.length + told.length + 1)));
}
const middle = (2n ** 53n + 1n).toString();
for (const n of [1, 700, 760, 800, 5000]) console.log(n, Number(middle + "." + "0".repeat(n)), Number(middle + "." + "0".repeat(n) + "1"), Number(middle + "0".repeat(n % 280) + ".0" + "0".repeat(n) + "1"));
const huge = (2n ** 1024n - 2n ** 970n).toString();
console.log(Number(huge), Number((BigInt(huge) - 1n).toString()), Number((BigInt(huge) - 1n) + "." + "9".repeat(800)));

for (const time of [Date.UTC(12345, 0, 2), Date.UTC(-1, 5, 6), Date.UTC(-123456, 5, 6), 8.64e15, -8.64e15, Date.UTC(99999, 11, 31)]) {
  const d = new Date(time);
  console.log(d.toISOString(), d.toUTCString(), new Date(d.toUTCString()).getTime() === time, new Date(d.toISOString()).getTime() === time);
}

show("stack get", () => String(Object.getOwnPropertyDescriptor(new Error("x"), "stack") !== undefined || "stack" in Error.prototype));
kind("legacy input", () => { /b/.exec("abc"); RegExp.input = 7; return typeof RegExp.input + RegExp.input + RegExp.lastMatch + RegExp["$`"] + RegExp["$'"]; });
kind("legacy other", () => Reflect.get(RegExp, "input", {}));
kind("legacy other set", () => Reflect.set(RegExp, "input", 1, {}));
kind("legacy other match", () => Reflect.get(RegExp, "lastMatch", class extends RegExp {}));
kind("compile", () => { class R extends RegExp {} new R("a").compile("b"); });
kind("compile brand", () => RegExp.prototype.compile.call({}, "b"));
kind("compile self", () => { const r = /a/g; r.lastIndex = 3; const s = r.compile(/b/i); return [r === s, r.source, r.flags, r.lastIndex]; });
kind("compile twice", () => /a/.compile(/b/, "g"));
kind("compile frozen", () => Object.freeze(/a/).compile("b"));

const map = new Map([[1, 2], [3, 4], [5, 6]]), set = new Set(["a", "b", "c", "d"]);
for (const make of [() => map.entries(), () => map.keys(), () => map.values(), () => set.values(), () => set.entries(), () => [7, 8, 9].entries(), () => [7, 8, 9].keys(), () => "x\u{1f600}y"[Symbol.iterator](), () => new Uint8Array([4, 5, 6]).values(), () => new Uint8Array([4, 5, 6]).entries(), () => (function () { return arguments[Symbol.iterator](); })(1, 2, 3)]) {
  const it = make();
  it.next();
  const list = [0, ...it, 0];
  console.log(JSON.stringify(list), JSON.stringify(it.next()));
}
map.delete(1);
const gone = map.entries(); map.delete(3);
console.log(JSON.stringify([...gone]), JSON.stringify([...map.keys(), ...map.keys()]));

kind("no table", () => { let n = 0; const o = {}; for (let i = 0; i < 40; i++) { Object.defineProperty(o, "p" + i, { configurable: true, enumerable: true, get() { return i; } }); o["q" + i] = i; } for (let i = 0; i < 40; i += 3) delete o["q" + i]; for (const k in o) n += o[k]; Object.setPrototypeOf(o, { z: 5 }); return n + "," + o.z + "," + Object.keys(o).length; });
kind("typed own", () => { const u = new Uint8Array(3), o = Object.create(u); o[1] = 5; o.x = 1; return [Object.keys(o), u, Reflect.set(o, 7, 1), Reflect.set(u, 1, 9, o), Reflect.set(o, "1", 9, u), u]; });
kind("typed set", () => { "use strict"; const u = new Uint8Array(3); u[9] = 1; u["-0"] = 1; u["1.0"] = 2; return Object.keys(u); });
kind("strict length", () => { "use strict"; const a = [1, 2]; Object.freeze(a); a.push(3); });
kind("strict text", () => { "use strict"; "abc"[1] = "x"; });
kind("strict number", () => { "use strict"; (5).x = 1; });
kind("tab in radix", () => [(-255.5).toString(2), (1e21).toString(36), (2 ** 70).toString(3), (-(2 ** 100)).toString(7), 5e-324.toString(2).length].join());
kind("locale", () => [(-1234567.891).toLocaleString("en-US"), (1e21).toLocaleString("en-US"), (-0).toLocaleString("en-US"), NaN.toLocaleString("en-US")].join("|"));
kind("wide keys", () => { const m = new Map(); for (let i = 0; i < 300; i++) { m.set("k\u0101" + i, i); m.set(("k\u0101" + i + "z").slice(0, 1) + i, -i); } let n = 0; for (let i = 0; i < 300; i++) n += m.get("k" + "\u0101" + i) + m.get("k" + i); return n + "," + m.size; });
