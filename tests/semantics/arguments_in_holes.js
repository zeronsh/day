function kept(a, b, c) {
  const inner = () => a + b + c;
  arguments[0] = a + 1;
  b = b + 10;
  return [arguments, inner, arguments.length, arguments[1], a];
}
function short(a, b, c, d) {
  b = "set";
  arguments[2] = "own";
  return [arguments.length, arguments[1], c, d, a, Object.keys(arguments).join()];
}
function many(a, b, c, d, e, f, g) {
  g = e; e = 5; arguments[5] = a;
  return [].slice.call(arguments).join() + "|" + [a, b, c, d, e, f, g].join();
}
let holes = [];
let sum = 0;
let wrong = 0;
for (let round = 0; round < 6; round++) {
  const next = [];
  for (let i = 0; i < 12000; i++) {
    let v = i;
    next.push(() => v++);
    if (i % 3 === round % 3) next.push([i], { i });
  }
  holes = next.filter((_, i) => i % (2 + round) !== 0);
  const all = [];
  for (let i = 0; i < 9000; i++) {
    const got = kept(i, i * 2, 3);
    if (got[1]() !== i + 1 + i * 2 + 10 + 3 || got[2] !== 3 || got[3] !== i * 2 + 10 || got[4] !== i + 1) wrong++;
    if (i % 5 === 0) all.push(got);
    if (short(i, 1).join() !== "2,set,,," + i + ",0,1,2") wrong++;
    if (many(i, 2, 3, 4, 6, 7, 8, 9) !== [i, 2, 3, 4, 5, i, 6, 9].join() + "|" + [i, 2, 3, 4, 5, i, 6].join()) wrong++;
  }
  for (const got of all) {
    got[0][2] = 4;
    sum += got[1]() + got[0][0] + got[0][1] + got[0].length;
  }
}
console.log(wrong, sum, holes.length);
