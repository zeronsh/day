const out = [];
for (let i = 0; i < 5; i++) { if (i === 1) continue; if (i === 4) break; out.push(i); }
outer: for (let i = 0; i < 3; i++) for (let j = 0; j < 3; j++) { if (j === 1) continue outer; if (i === 2) break outer; out.push(i + ":" + j); }
let n = 0; do n++; while (n < 5); out.push(n);
while (true) { if (n-- < 2) break; } out.push(n);
block: { out.push("in"); if (n) break block; out.push("in2"); }
for (const k in { a: 1, b: 2, 3: 3, 1: 1 }) out.push(k);
for (const c of "aé😀") out.push(c.length);
for (var v of [1, 2]); out.push(v);
for (const [k, w] of Object.entries({ p: 1 })) out.push(k + w);
function sw(x) { switch (x) { case 1: out.push("one"); case 2: out.push("two"); break; default: out.push("def"); case "s": out.push("str"); } }
sw(1); sw(2); sw(9); sw("s"); sw("1");
switch (3) { default: out.push("d"); break; case 4: out.push("no"); }
switch (NaN) { case NaN: out.push("no"); }
for (let i = 0, k = 10; i < k; i += 3, k -= 3) out.push(i, k);
for (;;) break;
if (0) out.push("no"); else if ("0") out.push("yes");
const fs = []; for (let i = 0; i < 3; i++) fs.push(() => i); out.push(fs.map((f) => f()).join());
const gs = []; for (var q = 0; q < 3; q++) gs.push(() => q); out.push(gs.map((f) => f()).join());
const hs = []; for (let i = 0; i < 3; i++) { hs.push(() => i); i++; } out.push(hs.map((f) => f()).join());
const ks = []; for (const k in [7, 8]) ks.push(() => k); out.push(ks.map((f) => f()).join());
console.log(out.join(" "));
