function main() {
  const items = Array.from({ length: 200 }, (_, i) => ({
    id: i,
    name: "item " + i,
    price: i * 1.25,
    tags: ["a", "b\n", "\u00e9"],
    nested: { ok: i % 2 === 0, none: null },
  }));
  let n = 0;
  for (let i = 0; i < 550; i++) {
    const text = JSON.stringify(items);
    n += text.length;
    const back = JSON.parse(text);
    n += back[i % 200].id + back.length;
  }
  n += JSON.stringify(items, null, 2).length;
  n += JSON.parse(JSON.stringify(items), (k, v) => (typeof v === "number" ? v + 1 : v))[3].id;
  return n;
}

const expected = 10973323;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
