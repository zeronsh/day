const R = require("ramda/dist/ramda.js");

module.exports = function () {
  const rows = R.times((i) => ({ id: i, name: "n" + (i * 7919) % 500, dept: "d" + (i % 7), pay: (i * 37) % 900, tags: ["t" + (i % 3), "u"], at: { x: i, y: { z: i % 5 } } }), 1500);
  const report = R.pipe(R.filter(R.both(R.propSatisfies(R.gt(R.__, 100), "pay"), R.pathEq(3, ["at", "y", "z"]))), R.groupBy(R.prop("dept")), R.map(R.applySpec({ total: R.pipe(R.pluck("pay"), R.sum), names: R.pipe(R.map(R.prop("name")), R.uniq, R.sortBy(R.identity), R.take(5)), count: R.length })), R.toPairs, R.sortWith([R.descend(R.path([1, "total"])), R.ascend(R.head)]));
  for (let i = 0; i < 5; i++) show("report", report(R.map(R.over(R.lensProp("pay"), R.add(i)), rows)));
  const lens = R.lensPath(["at", "y", "z"]);
  show("lens", R.reduce((s, r) => R.add(s, R.view(lens, R.set(lens, r.id, R.assoc("extra", 1, r)))), 0, rows));
  show("transduce", R.transduce(R.compose(R.map(R.multiply(3)), R.filter((x) => x % 2 === 0), R.take(900)), R.flip(R.append), [], R.range(0, 1200)).length);
  const f = R.curry((a, b, c, d) => a + b * c - d);
  let sum = 0;
  for (let i = 0; i < 3000; i++) sum += f(i)(2, 3)(R.__, 1)(i) || 0, sum += f(1)(R.__, i, 2)(3);
  show("curry", String(sum));
  show("equals", R.equals(rows, R.clone(rows)));
  show("merge", R.mergeDeepRight(R.indexBy(R.prop("id"), rows), R.indexBy(R.prop("id"), R.project(["id", "at"], rows)))[77]);
};
