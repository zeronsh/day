const library = (tag, count) => {
  let text = `const TAG = "${tag}", STEP = 3; let calls = 0; const table = {};\n`;
  for (let i = 0; i < count; i++) {
    text += `function plain${i}(a, b = a + ${i}, ...rest) {
  const own = "own ${i % 13} " + TAG, inner = (x) => x === undefined ? own : inner() + x + STEP;
  function nested(n) { return n > 0 ? nested(n - 1) + ${i} : plain${(i * 31 + 1) % count}.name.length; }
  calls++;
  return [inner(a), nested(b % 4), rest.length, /x${i}+/.source, \`\${a}|\${b}\`].join();
}
table.method${i} = { deep: (v) => { try { null.x${i}; } catch (e) { return e instanceof TypeError && v; } } };
`;
  }
  return text + `return { call: (i, ...args) => ({ __proto__: null, f: eval("plain" + i) }).f(...args), table, calls: () => calls };`;
};
const churn = () => { let list = []; for (let i = 0; i < 20000; i++) list.push({ i, text: "t" + i }); return list.length; };
const seen = [];
for (let load = 0; load < 14; load++) {
  const made = Function(library("tag" + load, 60))();
  seen.push(made);
  const most = load === 6 || load === 7 ? 60 : 3;
  let last;
  for (let i = 0; i < most; i++) last = made.call((i * 7 + load) % 60, i, undefined, load);
  if (load % 5 === 4) churn();
  print(load, last, made.table["method" + load].deep(load), made.calls());
}
for (const made of seen) print(made.call(59, 1, 2), made.table.method58.deep("late"), made.calls());
const other = Function(library("other", 90))();
print(other.call(89, 4), other.calls());
for (let load = 0; load < 5; load++) {
  try { Function(library("broken", 60) + "}{")(); } catch (e) { print(e.name); }
  print(Function(library("whole" + load, 60))().call(load, load));
}
