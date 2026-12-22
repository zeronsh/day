const { Map, List, Set, OrderedMap, OrderedSet, Stack, Record, Range, Repeat, Seq, fromJS, is, hash, merge, updateIn } = require("immutable");

module.exports = function () {
  let map = Map();
  for (let i = 0; i < 20000; i++) map = map.set("k" + (i * 7919) % 15013, i);
  for (let i = 0; i < 20000; i += 3) map = map.delete("k" + i);
  show("map", [map.size, map.get("k1"), map.reduce((s, v) => s + v, 0), map.keySeq().take(5).toArray()]);
  let list = List().withMutations((l) => { for (let i = 0; i < 40000; i++) l.push(i * i % 101); });
  for (let i = 0; i < 2000; i++) list = list.set(i * 13, -i).unshift(i).pop();
  show("list", [list.size, list.slice(100, 110).toJS(), list.reverse().take(4).toArray(), list.hashCode(), list.setSize(5).toString()]);
  show("groups", list.groupBy((v) => v % 7).map((g) => g.size).toJS());
  show("sort", list.toSet().sort().takeLast(5).toJS());
  const state = fromJS({ a: { b: [{ c: 1 }, { c: 2 }] }, z: { y: "x" } });
  show("nested", [state.setIn(["a", "b", 1, "c"], 5).toJS(), state.updateIn(["a", "b"], (l) => l.push(Map({ c: 9 }))).getIn(["a", "b", 2, "c"]), state.mergeDeep({ a: { b: [{ d: 1 }] } }).toJS(), state.deleteIn(["z", "y"]).toString()]);
  show("equality", [is(Map({ a: List([1, 2]) }), Map({ a: List([1, 2]) })), Set([List([1]), List([1])]).size, hash("abc"), hash(1.5), hash(true), Map([[NaN, 1]]).get(NaN), Map([[0, "z"]]).get(-0), is(state, fromJS(state.toJS()))]);
  const Point = Record({ x: 0, y: 0 }, "Point");
  class Named extends Record({ name: "none", at: new Point() }) { get label() { return this.name + "@" + this.at.x; } }
  const p = new Named({ name: "q" }).setIn(["at", "x"], 4);
  show("record", [p.label, p.toString(), p.equals(new Named({ name: "q", at: Point({ x: 4 }) })), p.remove("name").name]);
  show("lazy", [Range(1, Infinity).filter((n) => n % 3 === 0).map((n) => n * n).skip(100).take(5).toArray(), Repeat("a", 3).join(""), Seq({ a: 1, b: 2 }).flip().toObject(), Range(0, 20).interpose(-1).last()]);
  show("ordered", [OrderedMap({ b: 1, a: 2 }).set("c", 3).delete("b").keySeq().toJS(), OrderedSet([3, 1, 3, 2]).toArray(), Stack([1, 2]).push(0).pop().peek()]);
  show("sets", [Set([1, 2, 3]).intersect([2, 3, 4]).toJS(), Set([1]).union([2], [3]).size, Set([1, 2]).subtract([2]).toString(), Set("mississippi").sort().join("")]);
  show("functional", [merge({ a: 1 }, { b: 2 }), updateIn({ a: [1, 2] }, ["a", 0], (n) => n + 1)]);
  show("iterate", [...Map({ a: 1 }).entries(), ...List([5]).entries()]);
  show("json", JSON.stringify(state));
};
