"use strict";
const tell = (f) => { try { return String(f()); } catch (e) { return e.name; } };
const ways = {
  plain: (a) => a,
  fixed: (a) => Object.defineProperty(a, 'length', { writable: false }),
  frozen: Object.freeze,
  sealed: Object.seal,
  closed: Object.preventExtensions,
  far: (a) => { a[100000] = 1; return a; },
  above: (a) => { Object.create(a); return a; },
};
for (const [name, way] of Object.entries(ways)) {
  const out = [];
  for (const change of [0, 1, -1, 5]) {
    for (let turn = 0; turn < 3; turn++) {
      const a = way([1, 2, 3]);
      out.push(tell(() => { a.length = a.length + change; return a.length; }));
      out.push(tell(() => { a.length = -1; }), tell(() => { a.length = '2'; return a.length; }));
    }
  }
  console.log(name, out.join(' '));
}
