export class Rng {
  constructor(seed) {
    let h = 2166136261;
    for (const c of String(seed)) h = Math.imul(h ^ c.charCodeAt(0), 16777619);
    this.s = [h, h ^ 0x9e3779b9, Math.imul(h, 0x85ebca6b), 1];
    for (let i = 0; i < 16; i++) this.u32();
  }
  u32() {
    const s = this.s;
    const t = (((s[0] + s[1]) | 0) + s[3]) | 0;
    s[3] = (s[3] + 1) | 0;
    s[0] = s[1] ^ (s[1] >>> 9);
    s[1] = (s[2] + (s[2] << 3)) | 0;
    s[2] = (s[2] << 21) | (s[2] >>> 11);
    s[2] = (s[2] + t) | 0;
    return t >>> 0;
  }
  float() { return this.u32() / 4294967296; }
  int(n) { return Math.floor(this.float() * n); }
  range(a, b) { return a + this.int(b - a + 1); }
  chance(p) { return this.float() < p; }
  pick(a) { return a[this.int(a.length)]; }
  some(a, p = 0.5) { return a.filter(() => this.chance(p)); }
  list(n, f) { return Array.from({ length: n }, (_, i) => f(i)); }
  shuffle(a) {
    a = a.slice();
    for (let i = a.length - 1; i > 0; i--) {
      const j = this.int(i + 1);
      [a[i], a[j]] = [a[j], a[i]];
    }
    return a;
  }
  weighted(table) {
    let total = 0;
    for (const [w] of table) total += w;
    let x = this.float() * total;
    for (const [w, v] of table) if ((x -= w) < 0) return v;
    return table[table.length - 1][1];
  }
}
