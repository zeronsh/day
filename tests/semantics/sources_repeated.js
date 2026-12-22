function source(n, seed) {
  let text = "(function () { let total = 0;\n";
  for (let i = 0; i < n; i++) text += `function f${i}(a, { b = ${seed + i}, c } = {}) { const s = \`\${a}-${i}\`; return s.length + b + (c ?? ${i % 7}); }\ntotal += f${i}(${i});\n`;
  return text + "return total; })()";
}
const sizes = [40, 900, 10, 2500, 300, 6000, 50, 900, 2500, 1, 6000, 40];
const results = [];
for (let round = 0; round < 3; round++) {
  for (const n of sizes) results.push((0, eval)(source(n, round)));
  const keep = [];
  for (let i = 0; i < 30000; i++) keep.push([i]);
  results.push(keep.length, new Function("a", source(700, 5) + "\nreturn a * 2")(round));
  try { (0, eval)(source(3000, 1) + "}"); } catch (e) { results.push(e.name); }
}
console.log(results.join("\n"));
