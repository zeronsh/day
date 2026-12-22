function dense(op, x) {
  switch (op) {
    case 0: return x + 1;
    case 1: return x - 1;
    case 2: return x ^ 5;
    case 3: return x << 1;
    case 4: return x >> 1;
    case 5: return x | 1;
    case 6: return x & 0xffff;
    default: return x;
  }
}
function named(kind) {
  switch (kind) {
    case "number": return 1;
    case "string": return 2;
    case "ident": return 3;
    case "punct": return 4;
    case "eof": return 5;
    default: return 0;
  }
}

function main() {
  const kinds = ["punct", "ident", "number", "other", "string", "eof", "ident", "punct"];
  let x = 1, n = 0;
  for (let i = 0; i < 2200000; i++) {
    x = dense(i & 7, x) & 0xffffff;
    n += named(kinds[i & 7]);
  }
  return x + n;
}

const expected = 6050001;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
