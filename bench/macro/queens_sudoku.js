function queens(n, row, cols, left, right) {
  if (row === n) return 1;
  let count = 0;
  let free = ~(cols | left | right) & ((1 << n) - 1);
  while (free !== 0) {
    const bit = free & -free;
    free ^= bit;
    count += queens(n, row + 1, cols | bit, (left | bit) << 1, (right | bit) >> 1);
  }
  return count;
}

class Sudoku {
  constructor(text) {
    this.cells = [...text].map(Number);
    this.rows = new Array(9).fill(0);
    this.cols = new Array(9).fill(0);
    this.boxes = new Array(9).fill(0);
    this.cells.forEach((v, i) => v && this.toggle(i, 1 << v));
  }
  toggle(i, bit) {
    const r = Math.floor(i / 9), c = i % 9;
    this.rows[r] ^= bit;
    this.cols[c] ^= bit;
    this.boxes[Math.floor(r / 3) * 3 + Math.floor(c / 3)] ^= bit;
  }
  used(i) {
    const r = Math.floor(i / 9), c = i % 9;
    return this.rows[r] | this.cols[c] | this.boxes[Math.floor(r / 3) * 3 + Math.floor(c / 3)];
  }
  solve() {
    let best = -1, bestUsed = 0, bestCount = 10;
    for (let i = 0; i < 81; i++) {
      if (this.cells[i] !== 0) continue;
      const used = this.used(i);
      let count = 0;
      for (let v = 1; v <= 9; v++) if (!(used & (1 << v))) count++;
      if (count < bestCount) {
        best = i;
        bestUsed = used;
        bestCount = count;
      }
    }
    if (best < 0) return true;
    for (let v = 1; v <= 9; v++) {
      if (bestUsed & (1 << v)) continue;
      this.cells[best] = v;
      this.toggle(best, 1 << v);
      if (this.solve()) return true;
      this.toggle(best, 1 << v);
    }
    this.cells[best] = 0;
    return false;
  }
}

function main() {
  const puzzle = "000000010400000000020000000000050407008000300001090000300400200050100000000806000";
  const s = new Sudoku(puzzle);
  const solved = s.solve() ? s.cells.join("") : "unsolved";
  return queens(12, 0, 0, 0, 0) + ":" + solved;
}

const expected = "14200:693784512487512936125963874932651487568247391741398625319475268856129743274836159";
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
