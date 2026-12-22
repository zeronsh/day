const print = globalThis.print ?? console.log;
const MB = 1 << 20;
const zero = (a) => { for (let i = 0; i < a.length; i += 509) if (a[i] !== 0) return false; return a[a.length - 1] === 0; };
const churn = (n = 6) => { for (let i = 0; i < n; i++) new Uint8Array(MB).fill(255); };
const small = (n = 4000) => { let o; for (let i = 0; i < n; i++) o = { i, next: [i, i + 1, i + 2] }; return o; };
let clean = true;
for (const size of [600, 4096, 16400, 65536, 262144, MB, 3 * MB + 5]) {
  for (let i = 0; i < 5; i++) {
    const a = new Uint8Array(size);
    clean &&= zero(a);
    a.fill(i + 1);
    const b = new ArrayBuffer(size, { maxByteLength: size * 3 });
    clean &&= zero(new Uint8Array(b));
    new Uint8Array(b).fill(9);
    b.resize(size >> 1);
    b.resize(size * 2);
    clean &&= zero(new Uint8Array(b, size >> 1)) && new Uint8Array(b)[(size >> 1) - 1] === 9;
    const c = new Uint8Array(a.buffer.transfer(size + 1000));
    clean &&= c[size - 1] === i + 1 && zero(c.subarray(size)) && a.length === 0;
    const s = new Uint8Array(new SharedArrayBuffer(size, { maxByteLength: size * 2 }));
    clean &&= zero(s);
    s.fill(7);
    s.buffer.grow(size + 500);
    clean &&= zero(new Uint8Array(s.buffer, size));
    const t = Float64Array.from({ length: size >> 3 }, (_, k) => k & 7);
    clean &&= t[(size >> 3) - 1] === ((size >> 3) - 1 & 7);
    const d = c.slice(size - 5, size + 5);
    clean &&= d.join() === [...Array(5).fill(i + 1), ...Array(5).fill(0)].join();
  }
}
print(clean);

const keep = { list: [], map: new Map() };
const sum = (a) => { let s = 0; for (let i = 0; i < a.length; i += 1021) s += a[i]; return s; };
function owners(i) {
  const a = new Uint8Array(MB).fill(i);
  const frame = { width: i, data: a, view: new DataView(a.buffer, 8), words: new Array(9000).fill(i + 0.5), text: 'ab'.repeat(20000 + i) };
  churn(4);
  if (i % 3 === 0) keep.list.push(frame);
  if (i % 3 === 1) keep.map.set(i, () => frame);
  small();
  churn(4);
  return frame.data[5] + frame.view.getUint8(0) + frame.words[8999] + frame.text.length;
}
let total = 0;
for (let i = 0; i < 6; i++) total += owners(i);
churn();
for (const f of [...keep.list, ...[...keep.map.values()].map((g) => g())]) total += sum(f.data) + f.view.getUint8(100) + f.words[77] + f.text.length;
print(total);

const weak = new WeakMap(), refs = [], registry = new FinalizationRegistry(() => {});
function weakly(i) {
  const key = new Uint8Array(300000).fill(i), value = { bytes: new Uint8Array(300000).fill(i + 1) };
  churn(3);
  weak.set(key, value);
  refs.push(new WeakRef(value));
  registry.register(value, i);
  churn(6);
  small();
  churn(3);
  return sum(weak.get(key).bytes) + refs[i].deref().bytes[7];
}
total = 0;
for (let i = 0; i < 10; i++) total += weakly(i);
print(total);

var published = new Uint8Array(MB).fill(3);
function swap(i) {
  const next = new Uint8Array(MB).fill(i);
  churn(3);
  const old = published;
  published = next;
  churn(3);
  return sum(old) + sum(published);
}
total = 0;
for (let i = 0; i < 8; i++) total += swap(i);
print(total);

function rope(i) {
  let s = 'x'.repeat(70000 + i);
  churn(2);
  s += i;
  const list = [s, s + '!'];
  churn(3);
  small(3000);
  return list[1].length + list[1].charCodeAt(70000 + i) + JSON.stringify({ [s.slice(-8)]: 1 }).length;
}
total = 0;
for (let i = 0; i < 8; i++) total += rope(i);
print(total);

function* frames() { for (let i = 0; i < 8; i++) { const a = new Uint16Array(200000).fill(i); churn(2); yield a; churn(2); total += a[199999]; } }
total = 0;
for (const a of frames()) { small(3000); churn(2); total += a[5]; }
print(total);
