function main() {
  const log = '2024-03-17T12:34:56 [WARN] user=alice id=4521 path="/api/v1/items?id=9&sort=asc" took 35ms';
  const parse = /^(\d{4})-(\d\d)-(\d\d)T([\d:]+) \[(\w+)\] user=(?<user>\w+) id=(\d+)/;
  const email = /[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}/i;
  const text = "lorem ipsum dolor sit amet consectetur someone.else+tag@mail.example.com adipiscing elit";
  let n = 0;
  for (let i = 0; i < 13000; i++) {
    const m = parse.exec(log);
    n += m[7].length + m.groups.user.length;
    n += text.match(email)[0].length;
    n += log.replace(/\d+/g, "#").length;
    n += log.split(/[\s=&?]+/).length;
    for (const w of text.matchAll(/\b(\w)(\w*)\b/g)) n += w[2].length;
    n += /(a+)+$/.test("aaaaaaaaaaaa") ? 1 : 0;
    n += text.search(/elit$/);
  }
  return n;
}

const expected = 3640000;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
