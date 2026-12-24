function* pair() { const a = yield 1; return a; }
async function* steps() { yield 1; }
let total = 0;
function Plain() {} const kept = []; for (let i = 0; i < 3000; i++) { kept.push(new Plain(), {}, [], () => i, { a: i, b: i }, { a: i, b: 1, c: 2, d: 3 }); if (i % 3) kept.pop(); }
for (let i = 0; i < 4; i++) { for (const v of pair()) total += v; steps(); }
const outcome = (f) => { try { return typeof f(); } catch (e) { return e.name + ": " + e.message; } };
const callees = [pair, steps, () => 1, { m() {} }.m, async () => 1];
for (let i = 0; i < 3; i++) for (const C of callees) { pair(); steps(); print(outcome(() => new C()), outcome(() => new C(...[1, 2]))); }
print(total, outcome(() => new pair(1)), outcome(() => new steps(...[])));
