const kept = [];
for (const size of [700000001, 800000001, 1300000001]) kept.push(new Uint8Array(size));
console.log(kept.map((a) => a.length + a[0] + a[a.length - 1]).join());
