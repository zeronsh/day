function sieve(n) {
  const composite = new Array(n + 1).fill(false);
  let count = 0;
  for (let i = 2; i <= n; i++) {
    if (composite[i]) continue;
    count++;
    for (let j = i * 2; j <= n; j += i) composite[j] = true;
  }
  return count;
}

function grid(size, rounds) {
  const rows = [];
  for (let y = 0; y < size; y++) {
    const row = [];
    for (let x = 0; x < size; x++) row.push(x * y);
    rows.push(row);
  }
  let sum = 0;
  for (let r = 0; r < rounds; r++) {
    for (let y = 1; y < size; y++) {
      for (let x = 1; x < size; x++) {
        rows[y][x] = (rows[y - 1][x] + rows[y][x - 1]) & 0xffff;
        sum += rows[y][x];
      }
    }
  }
  return sum;
}

function main() {
  return sieve(2000000) + grid(200, 75);
}

const expected = 148933;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
