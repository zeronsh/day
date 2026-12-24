function* pair() { const a = yield 1; return a; }
async function* steps() { yield 1; }
let total = 0;
for (let i = 0; i < 4; i++) { for (const v of pair()) total += v; steps(); }
const outcome = (f) => { try { return typeof f(); } catch (e) { return e.name + ": " + e.message; } };
const callees = [pair, steps, () => 1, { m() {} }.m, async () => 1];
for (let i = 0; i < 3; i++) for (const C of callees) { pair(); steps(); print(outcome(() => new C()), outcome(() => new C(...[1, 2]))); }
print(total, outcome(() => new pair(1)), outcome(() => new steps(...[])));
class Under extends Object { constructor() { super(); } }
Object.setPrototypeOf(Under, pair); print(outcome(() => new Under()));
