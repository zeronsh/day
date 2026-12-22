const show = (...xs) => print(xs.map(x => JSON.stringify(x)).join(" "));
const holes = a => Array.from({ length: a.length }, (_, i) => i in a ? a[i] : "-").join();

const m = /(a)(b)?(c)/.exec("xacx");
const cut = m.splice(0, 2);
show(cut, m, m.index, m.input, m.length, "index" in cut, Object.keys(m));
show(m.splice(1, 0, "p", "q", "r"), m, m.splice(1, 1, "z"), m, m.splice(-2), m, m.splice(1, 9, 1, 2, 3, 4, 5, 6), m, m.index);
show(m.slice(1, 3), m.slice(-2), m.slice(5, 2), m.slice(), "index" in m.slice());

const named = [1, , 3, , 5, 6]; named.tag = "t";
show(holes(named.slice(0, 4)), holes(named.splice(1, 3)), holes(named), named.tag, named.length);

const frozen = Object.freeze(Object.assign([1, 2, 3], { tag: 1 }));
const fixed = Object.defineProperty(Object.assign([1, 2, 3], { tag: 1 }), "length", { writable: false });
const sealed = Object.seal(Object.assign([1, 2, 3], { tag: 1 }));
for (const a of [frozen, fixed, sealed]) {
  for (const f of [() => a.splice(0, 1), () => a.splice(1, 0, 7), () => a.splice(1, 1, 8), () => a.slice(1)]) {
    try { show(f(), a); } catch (e) { show(e.name, a); }
  }
}

class Sub extends Array {}
const sub = Sub.from([1, 2, 3, 4]); sub.tag = 1;
show(sub.splice(1, 2) instanceof Sub, sub.slice(1) instanceof Sub, sub, sub.length);

const own = [1, 2, 3]; own.constructor = { [Symbol.species]: function (n) { this.n = n; } };
show(own.splice(0, 2), own.slice(0), own);
const none = [1, 2, 3]; none.constructor = undefined;
show(none.splice(0, 2), Array.isArray(none.slice(0)), none);

const shrinking = [1, 2, 3, 4, 5, 6];
Object.defineProperty(shrinking, "constructor", { get() { shrinking.length = 2; return Array; } });
show(holes(shrinking.slice(1, 5)), shrinking.length);
const growing = [1, 2, 3];
Object.defineProperty(growing, "constructor", { get() { growing.push(9); return Array; } });
show(growing.splice(0, 1), growing, growing.slice(0, 2), growing);
const sparse = [1, 2]; sparse.tag = 1; sparse[100000] = 5;
show(sparse.splice(0, 1), sparse.length, sparse[0], sparse[99999]);

Array.prototype[1] = "proto";
const gap = [1, , 3]; gap.tag = 1;
show(gap.slice(0, 3), gap.splice(0, 2), gap);
delete Array.prototype[1];

let total = 0;
for (let i = 0; i < 300; i++) { const a = [i, [i], "s" + i]; a.tag = i; const b = a.splice(1, 1, { i }, [i, i]); a.splice(2, 1); total += b[0][0] + a[1].i + a.length + a.tag; }
show(total);
