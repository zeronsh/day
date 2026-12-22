const p = {}, q = { a: 1, b: 2, c: 3 }, l = [1, 2];
for (let i = 0; i < 200000; i++) { delete p.x; p.x = i; delete q.b; q.b = i; delete l.y; l.y = i; }
console.log(p.x, Object.keys(q).join(), q.a, q.b, q.c, l.join(), l.y);
const s = []; s[4000000000] = 1; for (let i = 0; i < 100; i++) { delete s.x; s.x = i; } console.log(s.length, s.x, s[4000000000]);
