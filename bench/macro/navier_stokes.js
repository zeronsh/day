const N = 64;
const STRIDE = N + 2;
const CELLS = STRIDE * STRIDE;

function boundary(kind, x) {
  for (let i = 1; i <= N; i++) {
    x[i] = kind === 2 ? -x[i + STRIDE] : x[i + STRIDE];
    x[i + (N + 1) * STRIDE] = kind === 2 ? -x[i + N * STRIDE] : x[i + N * STRIDE];
    x[i * STRIDE] = kind === 1 ? -x[1 + i * STRIDE] : x[1 + i * STRIDE];
    x[N + 1 + i * STRIDE] = kind === 1 ? -x[N + i * STRIDE] : x[N + i * STRIDE];
  }
  x[0] = 0.5 * (x[1] + x[STRIDE]);
  x[N + 1] = 0.5 * (x[N] + x[N + 1 + STRIDE]);
  x[(N + 1) * STRIDE] = 0.5 * (x[1 + (N + 1) * STRIDE] + x[N * STRIDE]);
  x[CELLS - 1] = 0.5 * (x[CELLS - 2] + x[CELLS - 1 - STRIDE]);
}

function relax(kind, x, x0, a, c, iterations) {
  const inverse = 1 / c;
  for (let k = 0; k < iterations; k++) {
    for (let j = 1; j <= N; j++) {
      let at = j * STRIDE;
      let left = x[at];
      for (let i = 1; i <= N; i++) {
        at++;
        left = x[at] = (x0[at] + a * (left + x[at + 1] + x[at - STRIDE] + x[at + STRIDE])) * inverse;
      }
    }
    boundary(kind, x);
  }
}

function advect(kind, d, d0, u, v, dt) {
  const scaled = dt * N;
  const limit = N + 0.5;
  for (let j = 1; j <= N; j++) {
    for (let i = 1; i <= N; i++) {
      const at = i + j * STRIDE;
      let x = i - scaled * u[at];
      let y = j - scaled * v[at];
      if (x < 0.5) x = 0.5;
      else if (x > limit) x = limit;
      if (y < 0.5) y = 0.5;
      else if (y > limit) y = limit;
      const i0 = x | 0, j0 = y | 0;
      const s1 = x - i0, s0 = 1 - s1, t1 = y - j0, t0 = 1 - t1;
      const p = i0 + j0 * STRIDE;
      d[at] = s0 * (t0 * d0[p] + t1 * d0[p + STRIDE]) + s1 * (t0 * d0[p + 1] + t1 * d0[p + 1 + STRIDE]);
    }
  }
  boundary(kind, d);
}

function project(u, v, p, div) {
  const h = -0.5 / N;
  for (let j = 1; j <= N; j++) {
    for (let i = 1; i <= N; i++) {
      const at = i + j * STRIDE;
      div[at] = h * (u[at + 1] - u[at - 1] + v[at + STRIDE] - v[at - STRIDE]);
      p[at] = 0;
    }
  }
  boundary(0, div);
  boundary(0, p);
  relax(0, p, div, 1, 4, 20);
  const half = 0.5 * N;
  for (let j = 1; j <= N; j++) {
    for (let i = 1; i <= N; i++) {
      const at = i + j * STRIDE;
      u[at] -= half * (p[at + 1] - p[at - 1]);
      v[at] -= half * (p[at + STRIDE] - p[at - STRIDE]);
    }
  }
  boundary(1, u);
  boundary(2, v);
}

function field() {
  return new Array(CELLS).fill(0);
}

function main() {
  let u = field(), v = field(), u0 = field(), v0 = field(), dens = field(), dens0 = field();
  const dt = 0.1;
  for (let step = 0; step < 20; step++) {
    if (step < 5) {
      const mid = (N >> 1) + (N >> 1) * STRIDE;
      u[mid] += 5;
      v[mid + 3] -= 5;
      dens[mid] += 100;
    }
    [u0, u] = [u, u0];
    [v0, v] = [v, v0];
    relax(1, u, u0, 0, 1, 1);
    relax(2, v, v0, 0, 1, 1);
    project(u, v, u0, v0);
    [u0, u] = [u, u0];
    [v0, v] = [v, v0];
    advect(1, u, u0, u0, v0, dt);
    advect(2, v, v0, u0, v0, dt);
    project(u, v, u0, v0);
    [dens0, dens] = [dens, dens0];
    advect(0, dens, dens0, u, v, dt);
  }
  let total = 0;
  for (let i = 0; i < CELLS; i++) total += dens[i];
  return Math.round(total * 1000);
}

const expected = 379583;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
