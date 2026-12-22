function row(user, i) {
  return `<li id="u${user.id}" class="${i & 1 ? "odd" : "even"}">${user.name} (${user.age})</li>`;
}

function main() {
  const user = { id: 17, name: "Ada", age: 36 };
  let n = 0;
  for (let i = 0; i < 600000; i++) {
    user.id = i;
    n += row(user, i).length;
  }
  return n;
}

const expected = 25388890;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
