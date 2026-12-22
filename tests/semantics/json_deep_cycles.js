const nest = (n, end) => { let o = end; for (let i = 0; i < n; i++) o = i % 3 ? { a: o } : [o, i]; return o; };
const attempt = (f) => { try { return f(); } catch (e) { return e.name; } };
const hash = (s) => { let h = 0; for (let i = 0; i < s.length; i++) h = (h * 31 + s.charCodeAt(i)) | 0; return s.length + ":" + h; };
for (const n of [62, 63, 64, 65, 66, 200, 319, 320, 321, 1200]) {
  console.log(n, hash(JSON.stringify(nest(n, 1))));
  const end = {}, top = nest(n, end);
  console.log(hash(JSON.stringify(top)));
  end.self = end;
  console.log(attempt(() => JSON.stringify(top)));
  end.self = top;
  console.log(attempt(() => JSON.stringify(top)));
  end.self = { toJSON() { return attempt(() => JSON.stringify(top)) + attempt(() => JSON.stringify(nest(100, 2)).length); } };
  console.log(attempt(() => JSON.stringify(nest(300, 3)).length), hash(attempt(() => JSON.stringify(nest(n, { get x() { return JSON.stringify(nest(90, 4)); } })))));
}
const shared = { s: 1 };
let wide = [shared, shared];
for (let i = 0; i < 150; i++) wide = { x: shared, w: wide, y: [shared], z: { t: shared } };
console.log(hash(JSON.stringify(wide)), hash(JSON.stringify(wide, null, 1)), hash(JSON.stringify(wide, (k, v) => v)));
const low = nest(70, 1);
console.log(hash(JSON.stringify([low, low, nest(70, low), { a: low }])));
