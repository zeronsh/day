const a = new Date(1000), b = new Date(400);
function sub(x, y) { return x - y; }
function less(x, y) { return x < y; }
const out = [];
for (let i = 0; i < 4; i++) out.push(sub(a, b), less(a, b), +a, a * 2, Math.max(a, b));
console.log(out.join());
const own = new Date(5);
own.valueOf = () => 77;
console.log(sub(own, 7), sub(a, own), sub(own, own), own < a);
const own2 = new Date(6);
own2.other = 1;
for (let i = 0; i < 3; i++) console.log(sub(own2, 1), sub(a, own2), sub(a, b));
const getTime = Date.prototype.valueOf;
Date.prototype.valueOf = function () { return 5000 + getTime.call(this); };
console.log(sub(a, 0), sub(a, b), +a, less(a, 2000), `${a.getTime()}`);
Date.prototype.valueOf = getTime;
console.log(sub(a, 0), sub(a, b), +a);
const primitive = Object.getOwnPropertyDescriptor(Date.prototype, Symbol.toPrimitive);
Object.defineProperty(Date.prototype, Symbol.toPrimitive, { value: h => h + '!', configurable: true });
console.log(sub(a, 0), `${a}`, a + 1);
Object.defineProperty(Date.prototype, Symbol.toPrimitive, primitive);
console.log(sub(a, 0), sub(a, b));
delete Date.prototype[Symbol.toPrimitive];
console.log(sub(a, 0), sub(a, b), typeof (a + 1));
Object.defineProperty(Date.prototype, Symbol.toPrimitive, primitive);
delete Date.prototype.valueOf;
console.log(sub(a, 0), sub(a, 0));
Date.prototype.valueOf = getTime;
console.log(sub(a, 0));
Object.prototype.valueOf = function () { return 3; };
console.log(sub(a, 0), sub({}, 0));
const other = new Date(9);
Object.setPrototypeOf(other, { valueOf() { return 8; } });
console.log(sub(other, 1), sub(a, 1));
Object.setPrototypeOf(other, Date.prototype);
console.log(sub(other, 1), sub(a, 1));
class Later extends Date { valueOf() { return super.valueOf() + 100; } }
const later = new Later(1);
for (let i = 0; i < 3; i++) console.log(sub(later, 0), sub(a, later));
a.setTime(50); console.log(sub(a, 0), sub(new Date(NaN), 0));
let sum = 0;
for (let i = 0; i < 30000; i++) { const d = new Date(i); sum += d - b; if (i % 1000 == 0) sum += [1, 2, 3].map(x => ({ x })).length; }
console.log(sum);
