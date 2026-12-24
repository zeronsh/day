const show = (v) => console.log(Array.isArray(v), v && v.constructor === Array, JSON.stringify(v));
const lend = (o) => {
  for (const k of ["map", "filter", "flatMap", "forEach", "some", "every", "find", "findIndex", "reduce", "splice", "slice"])
    Object.defineProperty(o, k, { value: Array.prototype[k], configurable: true, writable: true });
  return o;
};
const typed = lend(new Uint8Array([3, 0, 2]));
show(typed.map((x) => [x]));
show(typed.map((x) => x + 300));
show(typed.filter((x) => x));
show(typed.flatMap((x) => [x, x]));
show(typed.some((x) => x === 2));
show(typed.every((x) => x));
show(typed.find((x) => !x));
show(typed.findIndex((x) => !x));
show(typed.reduce((a, b) => a + "-" + b));
const list = [1, 2, 3];
list.map = Uint8Array.prototype.map;
try {
  list.map((x) => x);
} catch (e) {
  console.log(e.constructor === TypeError);
}
const sparse = [];
sparse[5] = "a";
sparse[4000000] = "b";
sparse[4000001] = "c";
sparse.reverse();
console.log(sparse.length, Object.keys(sparse).join());
sparse.unshift("d", "e");
console.log(sparse.length, Object.keys(sparse).join());
console.log(sparse.shift(), sparse.length, Object.keys(sparse).join());
console.log(sparse.splice(1, 2, "f").length, sparse.length, Object.keys(sparse).join());
const like = { length: 3, 0: "x", 2: "z" };
console.log(Array.prototype.splice.call(like, 1, 1, "p", "q").length, JSON.stringify(like));
console.log(Array.prototype.shift.call(like), Array.prototype.pop.call(like), JSON.stringify(like));
console.log(Array.prototype.unshift.call(like, 7), JSON.stringify(like));
console.log(JSON.stringify([...Iterator.zip([[1, 2, 3], [4], []], { mode: "longest", padding: ["a", "b", "c"] })]));
console.log(JSON.stringify([...Iterator.zip([[1, 2], [3, 4]], { mode: "strict" })]));
for (const given of [[[1], []], [[], [1]]]) {
  try {
    [...Iterator.zip(given, { mode: "strict" })];
  } catch (e) {
    console.log(e.constructor === TypeError);
  }
}
console.log([2.5, -0, 1e21, , null, 7].join(), [1.5, 2.5].join("\u0100").length);
