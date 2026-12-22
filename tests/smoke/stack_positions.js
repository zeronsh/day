const place = (stack, n) => (stack.split("\n")[n].match(/:(\d+:\d+)\)?$/) || [])[1];
const run = (source) => (0, eval)(source);
for (const lines of [0, 1, 239, 240, 241, 700]) {
  for (const pad of [0, 1, 200, 239, 240, 241, 5000]) {
    const e = run("\n".repeat(lines) + "/*" + "x".repeat(pad) + "*/ function deep() { return new Error('x'); } deep();\n\n");
    console.log(lines, pad, place(e.stack, 1), place(e.stack, 2));
  }
}
const kept = run("function again() { return new Error('first'); }\nagain();");
const before = kept.stack;
console.log(before === kept.stack, place(kept.stack, 1), place(kept.stack, 2));
const holder = {};
Error.captureStackTrace(holder);
console.log(typeof holder.stack, holder.stack === holder.stack);
const chain = "var chained = 1; chained" + "+chained".repeat(3000);
console.log(run(chain));
