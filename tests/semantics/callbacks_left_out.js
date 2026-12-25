const names = ["forEach", "map", "filter", "some", "every", "find", "findIndex", "reduce", "flatMap"];
const lists = [[1, 2, 3], new Uint8Array(3), new Float64Array(2)];
let thrown = 0;
function deep(n) { const f = () => n, o = { f }, p = [f, o, f, o]; return n > 0 ? deep(n - 1) + p.length : 0; }
function caught(f) { try { f(); } catch (e) { if (e instanceof TypeError) thrown++; } }
for (let round = 0; round < 40; round++)
  for (const list of lists) for (const name of names) {
    if (!list[name]) continue;
    deep(6); let made; for (let i = 0; i < 60; i++) made = { i };
    caught(() => { list[name](); });
    caught(function () { const a = 1; list[name](); });
  }
console.log(thrown);
