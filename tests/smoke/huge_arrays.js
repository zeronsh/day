const holes = (a, from, to) => {
  let n = 0;
  for (let i = from; i < to; i++) if (!(i in a)) n++;
  return n;
};
const show = (...x) => console.log(x.join(" "));

const partial = new Array(5e7);
partial[49999999] = "end";
partial.fill(1, 10, 2e4);
show("partial", partial.length, partial[9], partial[10], partial[19999], partial[2e4], partial[49999999], Object.keys(partial).length);

const up = new Array(4e7);
for (let i = 0; i < 3e5; i++) up[i] = i;
show("up", up.length, up[0], up[299999], up[3e5], 3e5 in up, holes(up, 299990, 300010), up.indexOf(299999));

const down = new Array(4e7);
for (let i = 4e7 - 1; i >= 4e7 - 2e5; i--) down[i] = i;
show("down", down.length, down[4e7 - 1], down[4e7 - 2e5], 4e7 - 2e5 - 1 in down, down.findLastIndex((x) => x === 4e7 - 5));
down.length = 4e7 - 10;
show("cut", down.length, down[4e7 - 11], down[4e7 - 10]);
down.length = 4e7;
show("grown", down.length, holes(down, 4e7 - 20, 4e7));

const pushed = new Array(4e7);
for (let i = 0; i < 1e5; i++) pushed.push(i);
show("pushed", pushed.length, pushed[4e7], pushed.at(-1), 0 in pushed);

const far = [];
for (let i = 0; i < 5000; i++) far[i * 200003 % 4294967291] = i;
show("far", far.length, far[200003], Object.keys(far).length);

const getter = new Array(5e7);
let reads = 0;
Object.defineProperty(getter, 5, { get() { reads++; return "got"; }, set(v) { reads += v; }, enumerable: true, configurable: true });
getter.fill(100, 0, 20);
show("getter", getter[5], reads, getter[4], getter[6], getter.length);

const fixed = Object.preventExtensions(new Array(5e7));
let threw = false;
try { fixed.fill(1); } catch (e) { threw = e instanceof TypeError; }
show("fixed", threw, 0 in fixed);

const small = new Array(10);
let sum = 0;
for (let i = 9; i >= 0; i -= 2) small[i] = i;
for (let i = 0; i < 10; i += 2) { small[i] = -i; sum += small[i]; }
show("small", small.join(), sum, small.length);

const filled = new Array(5e7).fill(7);
show("fill", filled.length, filled[0], filled[49999999], filled.lastIndexOf(7), 5e7 in filled);

let seen = 0;
Object.defineProperty(Array.prototype, 3, { set(v) { seen += v; }, get() { return "proto"; }, configurable: true });
const trapped = new Array(8);
for (let i = 0; i < 8; i++) trapped[i] = i;
const trappedHuge = new Array(5e7).fill(2, 0, 8);
show("trapped", seen, Object.keys(trapped).join(), trapped[3], Object.keys(trappedHuge).join());
delete Array.prototype[3];
show("released", trapped[3], 3 in trapped);
