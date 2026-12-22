const pause = () => Promise.resolve(1);

async function leaf(i) {
  await null;
  return i;
}
async function middle(i) {
  const v = await leaf(i);
  return v + (await pause());
}
async function* ticks(n) {
  for (let i = 0; i < n; i++) yield i;
}

async function main() {
  let sum = 0;
  for (let i = 0; i < 140000; i++) sum += await middle(i);
  for (let i = 0; i < 600; i++) {
    const all = await Promise.all(Array.from({ length: 50 }, (_, k) => leaf(k)));
    sum += all.length;
  }
  for await (const t of ticks(60000)) sum += t;
  await new Promise((done) => done()).then(() => sum++).finally(() => sum++);
  return sum;
}

const expected = 11600070002;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
main().then((actual) => {
  const elapsed = clock.now() - start;
  if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
  (typeof print === "undefined" ? console.log : print)("ms " + elapsed);
});
