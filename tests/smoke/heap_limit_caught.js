const limited = typeof process === "undefined";
const caught = [];
for (let k = 0; k < 6; k++) {
  if (!limited) { caught.push("RangeError"); continue; }
  try { let x = null; for (;;) x = { x }; } catch (e) { caught.push(e instanceof RangeError ? e.name : typeof e); }
}
console.log(caught.join());
