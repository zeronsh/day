const junk = (n) => { let k; for (let i = 0; i < n; i++) k = { i }; return k; };
function kind() { return typeof gb; } function read() { return gb; } function write(v) { gb = v; }
Object.defineProperty(globalThis, "gb", { configurable: true, writable: true, value: 3 });
P(kind(), kind(), read(), read()); write(4); write(5); P(read());
Object.defineProperty(globalThis, "gb", { set(v) { P("set", v); }, configurable: true });
for (let i = 0; i < 6; i++) { junk(20000); P(kind(), read()); write(i); }
delete globalThis.gb; junk(20000); P(kind(), T(read)); globalThis.gb = { x: 1 }; junk(20000); P(kind(), read()); write([1]); junk(20000); P(read());
for (let i = 0; i < 40; i++) globalThis["f" + i] = { i }; junk(20000); for (let i = 0; i < 40; i += 2) delete globalThis["f" + i]; junk(20000); P(read(), f1, T(() => f2), f39);
