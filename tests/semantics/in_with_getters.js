class A { get up() { return 1; } set down(v) {} static get own() { return 2; } }
class B extends A { get mine() { return 3; } }
const asks = (k, o) => k in o;
const own = { get here() { return 4; }, plain: 1 }, bare = Object.create(null);
Object.defineProperty(bare, 'g', { get: undefined, configurable: true });
const all = () => ['up', 'down', 'mine', 'own', 'here', 'plain', 'g', 'none', 'late'].map(k => [new A, new B, own, bare, A, B, Object.create(own)].map(o => +asks(k, o)).join('')).join(' ');
for (let i = 0; i < 4; i++) console.log(all());
Object.defineProperty(A.prototype, 'late', { get() { return 5; }, configurable: true }); console.log(all());
delete A.prototype.late; delete A.prototype.up; console.log(all());
Object.setPrototypeOf(B.prototype, { up: 1, get none() { return 0; } }); console.log(all());
delete own.here; delete bare.g; console.log(all());
const b = new B; let n = 0; for (let i = 0; i < 1000; i++) { if ('mine' in b) n += b.mine; if ('gone' in b) n = NaN; } console.log(n);
