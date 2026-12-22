function mandelbrot(size, limit) {
  let inside = 0;
  for (let py = 0; py < size; py++) {
    const y0 = (py / size) * 2.5 - 1.25;
    for (let px = 0; px < size; px++) {
      const x0 = (px / size) * 3.5 - 2.5;
      let x = 0, y = 0, i = 0;
      while (i < limit && x * x + y * y <= 4) {
        const next = x * x - y * y + x0;
        y = 2 * x * y + y0;
        x = next;
        i++;
      }
      if (i === limit) inside++;
    }
  }
  return inside;
}

function main() {
  let area = 0;
  const steps = 3000000;
  const h = 1 / steps;
  for (let i = 0; i < steps; i++) {
    const x = h * (i + 0.5);
    area += 4 / (1 + x * x);
  }
  return mandelbrot(400, 100) + Math.round(area * h * 1e6);
}

const expected = 3169950;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
