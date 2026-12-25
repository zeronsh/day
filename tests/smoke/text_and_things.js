const joins = [(a, b) => a + b, (a, b) => { a += b; return a; }];
const things = [[], [1, 2, 3], {}, { a: 1 }, Object.freeze({ b: 2 }), Object.freeze([1, 2]), Object.seal({ c: 3 }), Object.preventExtensions([4]),
  () => 1, function named() {}, class Held {}, new Date(0), new Map([[1, 2]]), new Set([1]), /x/g, new Error("e"), new Proxy({}, {}), new Uint8Array(70),
  new String("text"), new Number(5), Object.create(null, { toString: { value: () => "made" } }), Array(60).fill(7), 12n, 1n << 200n, true, null, undefined, 1.5, -0, NaN, 7];
for (const text of ["x", "narrow ".repeat(12), "文", "чужой ".repeat(12), "a".repeat(60) + "b", ("чужой ".repeat(12)).slice(3), "short narrow piece over"]) {
  for (const join of joins) {
    for (let k = 0; k < 40; k++) join("left ".repeat(k % 20), text);
    for (const thing of things) {
      for (let k = 0; k < 3; k++) {
        const wanted = [String(thing), text];
        if (join(thing, text) !== wanted.join("")) throw new Error("before " + wanted);
        if (join(text, thing) !== wanted.reverse().join("")) throw new Error("after " + wanted);
      }
    }
  }
}
console.log("ok");
