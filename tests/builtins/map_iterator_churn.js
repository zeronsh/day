let seed = 12345;
const rnd = (n) => {
  seed = (Math.imul(seed, 1103515245) + 12345) & 0x7fffffff;
  return (seed >> 8) % n;
};

function churn(make, add, rounds) {
  const c = make();
  const held = [];
  const log = [];
  let next = 0;
  for (let i = 0; i < 40; i++) add(c, next++);
  for (let r = 0; r < rounds; r++) {
    if (held.length < 12 && rnd(3) === 0) {
      const it = c.keys();
      for (let k = rnd(30); k > 0; k--) it.next();
      held.push(it);
    }
    const grow = rnd(60);
    for (let i = 0; i < grow; i++) add(c, next++);
    for (const key of c.keys()) {
      if (c.size <= 30) break;
      if (rnd(4) !== 0) c.delete(key);
    }
    if (rnd(40) === 0) c.clear();
    if (rnd(5) === 0 && held.length > 0) {
      const it = held[rnd(held.length)];
      const got = [];
      for (let k = rnd(12); k > 0; k--) got.push(it.next().value);
      log.push(got.join());
    }
    if (rnd(25) === 0 && held.length > 0) log.push([...held.splice(rnd(held.length), 1)[0]].join());
    c.keys().next();
  }
  for (const it of held) log.push([...it].join());
  let hash = 0;
  for (const line of log) for (let i = 0; i < line.length; i++) hash = (Math.imul(hash, 31) + line.charCodeAt(i)) | 0;
  return [log.length, hash, c.size, [...c.keys()].slice(0, 5).join()].join(" ");
}

for (let i = 0; i < 6; i++) {
  console.log("map", churn(() => new Map(), (m, k) => m.set(k, [k]), 400));
  console.log("set", churn(() => new Set(), (s, k) => s.add(k), 400));
  console.log("strings", churn(() => new Map(), (m, k) => m.set("key" + k, k), 200));
}

const m = new Map();
for (let i = 0; i < 100; i++) m.set(i, i);
const first = m.entries();
first.next();
const late = [];
for (let i = 100; i < 150000; i++) {
  m.set(i, i);
  m.delete(i - 100);
  if (i % 30000 === 0) late.push(m.values());
}
console.log(first.next().value.join(), [...first].length, late.map((it) => it.next().value).join());
