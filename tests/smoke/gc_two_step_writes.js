const failures = [];
const expect = (name, got, want) => { if (String(got) !== String(want)) failures.push(`${name}: ${got}`); };
const fresh = i => ({ i, text: "t" + i });

for (let i = 0; i < 120; i++) {
  const m = /(?<year>\d+)-(\d+)-(\d+)/d.exec("on " + (2000 + i) + "-05-06");
  expect("match", [...m].join(), `${2000 + i}-05-06,${2000 + i},05,06`);
  expect("groups", m.groups.year, 2000 + i);
  expect("indices", m.indices.join("|"), "3,13|3,7|8,10|11,13");

  const f = new Function("a", "return a.text + '" + i + "'");
  f.extra = fresh(i);
  f.more = [fresh(i + 1)];
  expect("function", f(f.extra) + f.more[0].i, `t${i}${i}${i + 1}`);

  function* pair() { const a = fresh(i); yield a; yield [a, fresh(i + 1)]; }
  const spread = [...pair()];
  expect("spread", spread[1][0].text + spread[1][1].text + [3, 4].join(), `t${i}t${i + 1}3,4`);

  class Base { constructor(...rest) { this.rest = rest; this.args = arguments; } }
  class Derived extends Base { constructor(...rest) { super(...rest, fresh(i)); this.own = fresh(i + 2); } }
  const d = new Derived(fresh(i), fresh(i + 1));
  expect("construct", d.rest.map(x => x.i).join() + d.args.length + d.own.text, `${i},${i + 1},${i}3t${i + 2}`);

  Derived.prototype = Derived.prototype;
  function Swap() { this.v = fresh(i); }
  for (let j = 0; j < 3; j++) { Swap.prototype = { j, fresh: fresh(j) }; expect("prototype", new Swap().fresh.text, "t" + j); }

  const parsed = JSON.parse(`{"list":[{"a":"x${i}"},{"a":"y${i}"}],"n":${i}}`);
  expect("json", JSON.stringify(parsed), `{"list":[{"a":"x${i}"},{"a":"y${i}"}],"n":${i}}`);

  const table = {};
  for (let j = 0; j < 40; j++) table["k" + i + "_" + j] = fresh(j);
  for (let j = 0; j < 40; j += 2) delete table["k" + i + "_" + j];
  table.last = fresh(i);
  expect("table", Object.values(table).reduce((s, x) => s + x.i, 0), 400 + i);
}
console.log(failures.length ? failures.slice(0, 5).join("\n") : "ok");
