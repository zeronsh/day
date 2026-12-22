const failures = [];
const expect = (name, got, want) => { if (!Object.is(got, want)) failures.push(`${name}: ${got}, expected ${want}`); };
const sum = a => { let s = 0; for (let i = 0; i < a.length; i++) s += typeof a[i] === "number" ? a[i] : a[i].v; return s; };

const plain = [], mixed = [], named = [], left = [], right = [];
named.label = "kept";
for (let i = 0; i < 60000; i++) {
  plain.push(i);
  mixed.push(i % 3 ? i : { v: i });
  named[i] = i;
  if (i % 2) left.push(i); else right.push({ v: i });
}
expect("plain", sum(plain), 1799970000);
expect("mixed", sum(mixed), 1799970000);
expect("named", sum(named) + named.label, "1799970000kept");
expect("interleaved", sum(left) + sum(right), 1799970000);

const holes = [];
for (let i = 0; i < 20000; i++) holes.push(1);
holes.length = 0;
holes.length = 30000;
expect("cleared", holes[15000], undefined);
expect("no own element", 15000 in holes, false);
holes[25000] = 7;
expect("filled", holes.reduce((a, b) => a + b, 0), 7);

const queue = [];
let taken = 0;
for (let i = 0; i < 90000; i++) { queue.push(i); if (i % 3 === 0) taken += queue.shift(); }
expect("queue", taken + sum(queue), 4049955000);
expect("queue length", queue.length, 60000);

const spliced = Array.from({ length: 30000 }, (_, i) => i);
for (let i = 0; i < 50; i++) spliced.splice(100, 0, ...new Array(400).fill(1));
expect("spliced", sum(spliced), 449985000 + 20000);
expect("spliced length", spliced.length, 50000);
console.log(failures.length ? failures.join("\n") : "ok");
