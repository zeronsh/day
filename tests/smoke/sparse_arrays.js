const LIMIT = 4294967295;
const MAX = typeof process === "undefined" ? LIMIT : 1 << 21;
const place = (k) => k > MAX / 2 ? "-" + (MAX - k) : String(k);
const text = (a) => {
  const keys = Object.keys(a);
  return place(a.length) + " {" + keys.slice(0, 12).map((k) => place(+k) + ":" + String(a[k])).join(" ") + "}" + (keys.length > 12 ? keys.length : "");
};
const attempt = (name, f) => {
  let r;
  try { r = f(); } catch (e) { r = e.name; }
  console.log(name, Array.isArray(r) ? text(r) : String(r));
};
const sparse = (length = MAX, at = { 3: "c", 10: "k", 1000000: "m", [MAX - 5]: "z" }) => {
  const a = new Array(length);
  for (const k in at) if (k < length) a[k] = at[k];
  return a;
};
attempt("concat", () => sparse(MAX - 4).concat([1, 2]));
attempt("concat past the limit", () => new Array(LIMIT).concat([1, 2]));
attempt("concat two", () => sparse(MAX - 50).concat(sparse(40), 7));
attempt("indexOf", () => [place(sparse().indexOf("z")), sparse().indexOf("q"), sparse().indexOf("k", 11), sparse().indexOf(undefined)].join());
attempt("lastIndexOf", () => [sparse().lastIndexOf("c"), sparse().lastIndexOf("q"), sparse().lastIndexOf("z", -6), place(sparse().lastIndexOf("z", -5))].join());
attempt("includes", () => [sparse().includes("z"), sparse().includes("q"), sparse().includes(undefined), sparse().includes(undefined, -1)].join());
attempt("forEach", () => { const seen = []; sparse().forEach((v, i) => seen.push(place(i), v)); return seen.join(); });
attempt("map", () => sparse().map((v) => v + v));
attempt("filter", () => sparse().filter((v) => v !== "k"));
attempt("some", () => [sparse().some((v) => v === "z"), sparse().some((v) => v === "q")].join());
attempt("every", () => [sparse().every((v) => v !== "z"), sparse().every((v) => v !== "q")].join());
attempt("reduce", () => sparse().reduce((s, v, i) => s + v + place(i)));
attempt("reduceRight", () => sparse().reduceRight((s, v, i) => s + v + place(i)));
attempt("reduce nothing", () => new Array(MAX).reduce((s, v) => s + v));
attempt("reduceRight nothing", () => new Array(MAX).reduceRight((s, v) => s + v));
attempt("slice", () => sparse().slice(5, -2));
attempt("slice tail", () => sparse().slice(-6));
attempt("flat", () => sparse(MAX, { 5: sparse(MAX, { 9: "in" }), [MAX - 9]: "out" }).flat());
attempt("flatMap", () => sparse().flatMap((v) => [v, v]));
attempt("sort", () => sparse(MAX, { 9: "b", 77: undefined, [MAX - 9]: "a" }).sort());
attempt("sort by", () => sparse(MAX, { 0: 5, 9: 1, [MAX - 9]: 3 }).sort((x, y) => y - x));
attempt("reverse", () => sparse().reverse());
attempt("shift", () => { const a = sparse(); const first = a.shift(); a.shift(); a.shift(); return [first, a.shift(), text(a)].join(" "); });
attempt("unshift", () => { const a = sparse(MAX - 4); a.unshift("x", "y"); return a; });
attempt("pop", () => { const a = sparse(MAX - 4); return a.pop() + " " + text(a); });
attempt("splice out", () => { const a = sparse(); return text(a.splice(4, 100)) + " " + text(a); });
attempt("splice in", () => { const a = sparse(MAX - 4); return text(a.splice(4, 0, "p", "q", "r")) + " " + text(a); });
attempt("splice same", () => { const a = sparse(); return text(a.splice(10, 1, "K")) + " " + text(a); });
attempt("copyWithin", () => sparse().copyWithin(0, 10, 20));
attempt("copyWithin down", () => sparse().copyWithin(5, 0, 100));
attempt("join empty", () => sparse().join(""));
attempt("join", () => new Array(LIMIT).join());
attempt("stringify", () => JSON.stringify(new Array(LIMIT)));
attempt("stringify with", () => JSON.stringify({ a: 1, b: 2 }, sparse(MAX, { [MAX - 9]: "b" })));
attempt("toReversed", () => MAX < LIMIT ? "RangeError" : new Array(LIMIT).toReversed());
attempt("toSorted", () => MAX < LIMIT ? "RangeError" : new Array(LIMIT).toSorted());
attempt("toSpliced", () => MAX < LIMIT ? "RangeError" : new Array(LIMIT).toSpliced(0, 1));
attempt("with", () => MAX < LIMIT ? "RangeError" : new Array(LIMIT).with(0, 1));
attempt("apply", () => Math.max.apply(null, new Array(LIMIT)));
attempt("added while walking", () => {
  const seen = [], a = sparse(MAX, { 1: 1 });
  a.forEach((v, i) => { seen.push(place(i)); if (seen.length < 6) a[i * 11 + 1] = 0; });
  return seen.join();
});
attempt("removed while walking", () => {
  const seen = [], a = sparse();
  a.forEach((v, i) => { seen.push(place(i)); delete a[1000000]; });
  return seen.join();
});
attempt("removed while reducing", () => { const a = sparse(); return a.reduceRight((s, v, i) => { delete a[10]; return s + place(i); }, ""); });
attempt("getter", () => {
  const a = sparse();
  Object.defineProperty(a, 500000, { get() { return this.length; }, enumerable: true, configurable: true });
  return a.indexOf(MAX) + " " + a.slice(499999, 500001).map(place);
});
attempt("prototype elements", () => {
  Array.prototype[70000] = "proto";
  try { const seen = []; sparse(100000, { 5: 5 }).forEach((v, i) => seen.push(place(i), v)); return seen.join(); } finally { delete Array.prototype[70000]; }
});
attempt("array-like", () => {
  const o = { length: MAX, 2: "a", [MAX - 9]: "b" };
  const seen = [];
  Array.prototype.forEach.call(o, (v, i) => seen.push(place(i), v));
  return seen.concat(Array.prototype.lastIndexOf.call(o, "a"), Array.prototype.filter.call({ length: MAX, 0: 1 }, () => true)).join();
});
attempt("typed", () => new Uint8Array(4).set(new Array(LIMIT)));
