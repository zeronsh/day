const mark = Symbol("m");
const hidden = (o) => Object.defineProperty(o, "hidden", { value: 1, enumerable: false, configurable: true });
const makers = {
  small: () => ({ a: 1, b: "x" }),
  wide: () => Object.fromEntries(Array.from({ length: 30 }, (_, i) => ["w" + i, i])),
  listed: () => ({ 0: "zero", 3: "three", a: 1, 1: "one" }),
  far: () => ({ 5000: "far", a: 1 }),
  signed: () => ({ [mark]: 1, a: 2 }),
  given: () => ({ get a() { return this.b + 1; }, b: 1, c: 3 }),
  hidden: () => hidden({ a: 1, z: 2 }),
  dictionary: () => { const o = {}; for (let i = 0; i < 1500; i++) o["d" + i] = i; delete o.d7; return o; },
  above: () => Object.create({ up: 1 }, { a: { value: 1, enumerable: true }, b: { value: 2 } }),
  bare: () => Object.assign(Object.create(null), { a: 1, b: 2 }),
  empty: () => ({}),
};
const closers = { open: (o) => o, shut: Object.preventExtensions, sealed: Object.seal, frozen: Object.freeze };
const told = (o) => {
  const keys = Reflect.ownKeys(o), all = keys.map((k) => { const d = Object.getOwnPropertyDescriptor(o, k); return `${String(k)}=${String(d.value)}${d.writable ? "w" : "-"}${d.enumerable ? "e" : "-"}${d.configurable ? "c" : "-"}`; });
  return `${keys.length} ${all.slice(0, 6).join()} ${Object.isExtensible(o)} ${Object.isFrozen(o)} ${Object.getPrototypeOf(o) === Object.prototype}`;
};
for (const [m, make] of Object.entries(makers)) for (const [c, close] of Object.entries(closers)) for (let round = 0; round < 2; round++) {
  const o = close(make());
  const copies = [{ ...o }, { first: 0, ...o }, { ...o, a: "last" }, { a: "early", ...o }, { ...o, ...o }, Object.assign({}, o)];
  const { a, ...rest } = o;
  copies.push(rest);
  for (const x of copies) { x.added = 1; x.b = "changed"; x[1] = "put"; x[9] = "nine"; delete x.c; }
  if (round) console.log(m, c, copies.map(told).join("\n  "), "|", told(o));
}
let frozen = Object.freeze({ n: 0, list: Object.freeze([1, 2]) });
for (let i = 0; i < 50; i++) frozen = Object.freeze({ ...frozen, n: frozen.n + 1, ["k" + (i % 5)]: i });
console.log(JSON.stringify(frozen), Object.isFrozen(frozen));
