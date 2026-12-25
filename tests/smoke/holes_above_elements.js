const holed = (above, length = 3) => Object.setPrototypeOf(new Array(length), above);
const text = (a) => a.length + ":" + Array.from(a, (v) => String(v)).join();
const ways = {
  rest(a) { const [...z] = a; return z; },
  after(a) { const [p, ...z] = a; return [p, ...z]; },
  assigned(a) { const o = {}; [...o.z] = a; return o.z; },
  parameter(a) { return (([...z]) => z)(a); },
  spread(a) { return [...a]; },
  passed(a) { return ((...z) => z)(...a); },
  applied(a) { return ((...z) => z).apply(null, a); },
  sliced(a) { return Array.prototype.slice.call(a); },
  joined(a) { return Array.prototype.concat.call([], a); },
  from(a) { return Array.from(a); },
  entries(a) { return Array.from(Array.prototype.entries.call(a), ([, v]) => v); },
};
for (const name in ways) {
  const plain = text(ways[name]([1, , 3]));
  const seen = [[5], [, 6], { 2: 7 }].map((above) => {
    const a = holed(Array.isArray(above) ? above : Object.setPrototypeOf(above, Array.prototype));
    a[Symbol.iterator] = Array.prototype[Symbol.iterator];
    return text(ways[name](a));
  });
  console.log(name, plain, ...seen);
}
Array.prototype[1] = "deep";
for (const name in ways) console.log(name, text(ways[name]([1, , 3])), text(ways[name](new Array(3))));
delete Array.prototype[1];
for (const name in ways) console.log(name, text(ways[name]([1, , 3])));
