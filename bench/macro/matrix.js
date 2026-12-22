class Matrix {
  constructor(rows, cols, fill) {
    this.rows = rows;
    this.cols = cols;
    this.data = Array.from({ length: rows }, (_, r) => Array.from({ length: cols }, (_, c) => fill(r, c)));
  }
  multiply(other) {
    const out = new Matrix(this.rows, other.cols, () => 0);
    for (let i = 0; i < this.rows; i++) {
      const row = this.data[i], target = out.data[i];
      for (let k = 0; k < this.cols; k++) {
        const factor = row[k], source = other.data[k];
        for (let j = 0; j < other.cols; j++) target[j] += factor * source[j];
      }
    }
    return out;
  }
  transpose() {
    return new Matrix(this.cols, this.rows, (r, c) => this.data[c][r]);
  }
  determinant() {
    const a = this.data.map((row) => row.slice());
    let det = 1;
    for (let i = 0; i < this.rows; i++) {
      let pivot = i;
      for (let r = i + 1; r < this.rows; r++) if (Math.abs(a[r][i]) > Math.abs(a[pivot][i])) pivot = r;
      if (pivot !== i) {
        [a[i], a[pivot]] = [a[pivot], a[i]];
        det = -det;
      }
      det *= a[i][i];
      for (let r = i + 1; r < this.rows; r++) {
        const factor = a[r][i] / a[i][i];
        for (let c = i; c < this.cols; c++) a[r][c] -= factor * a[i][c];
      }
    }
    return det;
  }
}

function main() {
  const n = 100;
  const a = new Matrix(n, n, (r, c) => ((r * 7 + c * 3) % 11) - 5);
  const b = new Matrix(n, n, (r, c) => (r === c ? 2 : ((r + c) % 5) / 10));
  let m = a;
  for (let i = 0; i < 9; i++) m = m.multiply(b).transpose();
  let trace = 0;
  for (let i = 0; i < n; i++) trace += m.data[i][i];
  const small = new Matrix(60, 60, (r, c) => (r === c ? 1.5 : 1 / (r + c + 2)));
  return trace.toFixed(6) + " " + small.determinant().toExponential(6);
}

const expected = "-55927803952.262444 2.412064e+10";
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
