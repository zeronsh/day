const collect = () => { for (let round = 0; round < 3; round++) { let keep = []; for (let i = 0; i < 100000; i++) keep.push([i, i, i, i]); keep = null; } };
const make = [() => Promise.resolve(1), () => new Uint8Array(2), () => new Float64Array(2)];
const use = [(p) => p.then(() => 0), (a) => a.slice(), (a) => a.slice()];
const counts = [0, 0, 0];
for (let round = 0; round < 6; round++) {
  const kind = round % 3, Original = make[kind]().constructor;
  collect();
  const filler = {};
  if (round >= 3) filler["filler" + round] = 1;
  for (let i = 0; i < 300; i++) {
    const o = make[kind]();
    o["tag" + i] = i;
    Object.defineProperty(o, "constructor", { get() { counts[kind]++; return Original; } });
    use[kind](o);
  }
}
console.log(counts.join(" "));

const order = [];
const plain = () => Promise.resolve(1);
const extended = () => Object.assign(Promise.resolve(1), { extra: 1 });
const ticks = async (name, make) => {
  let done = false, n = 0;
  make().then(() => { done = true; });
  while (!done) { await null; n++; }
  order.push(name + " " + n);
};
(async () => {
  for (const [kind, promise] of [["plain", plain], ["extended", extended]]) {
    await ticks(kind + " await", async () => { await promise(); });
    await ticks(kind + " return", async () => promise());
    await ticks(kind + " all", () => Promise.all([promise(), promise()]));
    await ticks(kind + " then", () => plain().then(promise));
    await ticks(kind + " finally", () => promise().finally(() => promise()));
    await ticks(kind + " resolve", () => new Promise((resolve) => resolve(promise())));
    await ticks(kind + " async generator", async () => { for await (const x of (async function* () { yield promise(); })()) x; });
    await ticks(kind + " for await", async () => { for await (const x of [promise()]) x; });
  }
  console.log(order.join("\n"));
})();
