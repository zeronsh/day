const BITS = 14;
const MASK = (1 << BITS) - 1;

function trim(a) {
  while (a.length > 0 && a[a.length - 1] === 0) a.pop();
  return a;
}
function parseHex(text) {
  const out = [];
  let acc = 0, bits = 0;
  for (let i = text.length - 1; i >= 0; i--) {
    acc |= parseInt(text[i], 16) << bits;
    bits += 4;
    if (bits >= BITS) {
      out.push(acc & MASK);
      acc >>= BITS;
      bits -= BITS;
    }
  }
  if (bits > 0) out.push(acc);
  return trim(out);
}
function toHex(a) {
  let out = "", acc = 0, bits = 0;
  for (let i = 0; i < a.length; i++) {
    acc |= a[i] << bits;
    bits += BITS;
    while (bits >= 4) {
      out = (acc & 15).toString(16) + out;
      acc >>= 4;
      bits -= 4;
    }
  }
  if (acc > 0) out = acc.toString(16) + out;
  return out.replace(/^0+/, "") || "0";
}
function compare(a, b) {
  if (a.length !== b.length) return a.length - b.length;
  for (let i = a.length - 1; i >= 0; i--) if (a[i] !== b[i]) return a[i] - b[i];
  return 0;
}
function subtractInPlace(a, b) {
  let borrow = 0;
  for (let i = 0; i < a.length; i++) {
    const d = a[i] - (i < b.length ? b[i] : 0) - borrow;
    borrow = d < 0 ? 1 : 0;
    a[i] = d & MASK;
  }
  return trim(a);
}
function inverseLimb(n) {
  let x = 1;
  for (let i = 0; i < 4; i++) x = (x * (2 - ((n * x) & MASK))) & MASK;
  return (MASK + 1 - x) & MASK;
}

class Montgomery {
  constructor(modulus) {
    this.n = modulus;
    this.inverse = inverseLimb(modulus[0]);
  }
  multiply(a, b) {
    const n = this.n, size = n.length;
    const t = new Array(size + 2).fill(0);
    for (let i = 0; i < size; i++) {
      const ai = i < a.length ? a[i] : 0;
      let carry = 0;
      for (let j = 0; j < size; j++) {
        const v = t[j] + ai * (j < b.length ? b[j] : 0) + carry;
        t[j] = v & MASK;
        carry = v >> BITS;
      }
      let top = t[size] + carry;
      t[size] = top & MASK;
      t[size + 1] = top >> BITS;
      const m = (t[0] * this.inverse) & MASK;
      carry = (t[0] + m * n[0]) >> BITS;
      for (let j = 1; j < size; j++) {
        const v = t[j] + m * n[j] + carry;
        t[j - 1] = v & MASK;
        carry = v >> BITS;
      }
      top = t[size] + carry;
      t[size - 1] = top & MASK;
      t[size] = t[size + 1] + (top >> BITS);
    }
    t.length = size + 1;
    trim(t);
    return compare(t, n) >= 0 ? subtractInPlace(t, n) : t;
  }
  shiftIn(a, times) {
    let r = a.slice();
    for (let i = 0; i < times; i++) {
      let carry = 0;
      for (let j = 0; j < r.length; j++) {
        const v = (r[j] << 1) | carry;
        r[j] = v & MASK;
        carry = v >> BITS;
      }
      if (carry) r.push(carry);
      if (compare(r, this.n) >= 0) r = subtractInPlace(r, this.n);
    }
    return r;
  }
  power(base, exponent) {
    const width = this.n.length * BITS;
    const b = this.shiftIn(base, width);
    let r = this.shiftIn([1], width);
    for (let i = exponent.length * BITS - 1; i >= 0; i--) {
      r = this.multiply(r, r);
      if ((exponent[(i / BITS) | 0] >> i % BITS) & 1) r = this.multiply(r, b);
    }
    return this.multiply(r, [1]);
  }
}

function main() {
  const p = "ffffffffffffffffffffffffffffffff000000000000000000000001".padStart(56, "0");
  const modulus = parseHex("fffffffffffffffffffffffffffffffffffffffffffffffffffffffefffffc2f" + p);
  const field = new Montgomery(modulus);
  let value = parseHex("123456789abcdef0fedcba98765432100f1e2d3c4b5a69788796a5b4c3d2e1f0");
  const exponent = parseHex("10001000000000000000ffffffffffffffff0123456789abcdef55aa55aa");
  for (let i = 0; i < 6; i++) value = field.power(value, exponent);
  return toHex(value);
}

const expected = "3ca9ba8345fd26021b3b392df89fa0b270cad51a51dadeb8c74b7785d4cb604d09121aedea80f72e45b81c8225d211b1a47982c5ffc255b246e0f4bf";
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
