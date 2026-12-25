const many = Array.from({ length: 400 }, (_, i) =>
  `function pad${i}(n) { let s = 0; for (let i = 0; i < n; i++) { s += i * ${i}; if (s > 1e6) s = 0 } return s }`).join("\n");
const source = `${many}
function Outer(keep) {
  let s = 0; for (let i = 0; i < 3; i++) s += i;
  const middle = a => {
    let r = 0; for (let j = 0; j < 9; j++) r += j;
    const inner = () => { let w = 0; for (let j = 0; j < 9; j++) w += j; return [new.target, w, a] };
    return [new.target, r, inner];
  };
  return keep ? middle : middle(keep);
}
class Base { constructor() { this.f = () => { let t = 1; while (t < 50) t *= 2; return () => { let z = 0; while (z < 9) z++; return new.target === Derived ? t : -1 } } } }
class Derived extends Base { constructor() { super(); this.g = () => { let t = 1; while (t < 50) t *= 2; return new.target === Derived ? t : -1 } } }
[Outer, Derived, Base]`;
const forget = () => (0, eval)(many + "\npad7(3)");
for (let k = 0; k < 3; k++) {
  const [Outer, Derived, Base] = (0, eval)(`{ ${source} }`);
  forget();
  const middle = new Outer(true);
  forget();
  const [target, r, inner] = middle(1);
  forget();
  console.log(target === Outer, r, inner()[0] === Outer, inner()[1]);
  forget();
  console.log(Outer(false)[0], Outer(false)[2]()[0]);
  const d = new Derived();
  forget();
  const f = d.f();
  forget();
  console.log(f(), d.g(), new Base().f()());
}
