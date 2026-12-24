const program = (tag, count) => {
  let text = `"use strict"; const TAG = "${tag}", STEP = 7, NEGATIVE = -3; let counter = 0; var shared = [];
const early = () => later;
const table = {};
`
  for (let i = 0; i < count; i++) {
    text += `function plain${i}(a, b = a + ${i}, ...rest) {
  const own = "own ${i % 13} " + TAG, inner = (x) => x === undefined ? own : inner() + x + STEP;
  function nested(n) { return n > 0 ? nested(n - 1) + ${i} : plain${(i * 31 + 1) % count}.name.length + NEGATIVE; }
  counter++;
  switch (b % 4) { case 0: shared.push(inner(a)); break; case 1: return nested(3) + rest.length; default: b += arguments.length; }
  return { a, b, own, [\`key\${a}\`]: nested(2), get sum() { return a + b + counter; }, re: /x${i}+/g.source };
}
table.method${i} = { on(value) { return this === table.method${i} && typeof value === "undefined" ? early()(${i}) : [value, ...plain${i}.name].join(""); }, deep: () => { try { null.x${i}; } catch (e) { return e instanceof TypeError; } } };
`
  }
  return text + `
const later = (i) => i * STEP;
const again = function self(n) { return n ? self(n - 1) + 1 : TAG.length; };
return { call: (i, ...args) => ({ __proto__: null, f: eval("plain" + i) }).f(...args), table, count: () => counter, shared, again, text: (i) => eval("plain" + i).toString().length };`
}
const show = (value) => JSON.stringify(value, (key, v) => typeof v === "function" ? "function " + v.name : v)
const churn = () => { let list = []; for (let i = 0; i < 40000; i++) list.push({ i, text: "t" + i }); return list.length }
const first = Function(program("one", 400))()
for (const i of [0, 1, 2, 3, 77, 399]) print(show(first.call(i, i, undefined, 1, 2)))
const second = Function(program("two words", 300))()
for (const i of [5, 6, 7, 299]) { print(show(first.call(i, 2))); print(show(second.call(i, 3, 4, 5))) }
churn()
for (let i = 100; i < 140; i += 3) print(show(first.call(i, i)), show(second.call(i, i, i)), second.table["method" + i].on(), second.table["method" + i].on(i), second.table["method" + i].deep())
for (let round = 0; round < 12; round++) { churn(); print(show(second.call(200 + round, round)), first.again(round), second.again(round), first.text(round + 20)) }
print(first.count(), second.count(), first.shared.join(), second.shared.join())
const deep = (n) => { try { return deep(n + 1) + 0 } catch { try { return second.table["method" + n % 300].on(n) ? 1 : 1 } catch { return 1 } } }
print(deep(0) > 0)
print(show(second.call(17, 1)))
