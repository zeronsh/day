function show(name, f) {
  let r;
  try { r = f(); } catch (e) { r = e.name; }
  console.log(name, JSON.stringify(r));
}
show('assigned source', () => { let x = { a: undefined, b: 7 }, y, z; ({ a: y = (x = 5, 1), b: z } = x); return [y, z]; });
show('let source', () => { let x = { a: undefined, b: 7 }; let { a = (x = 5, 1), b } = x; return [a, b]; });
show('var source', () => { var x = { a: undefined, b: 7 }; var { a = (x = 5, 1), b } = x; return [a, b]; });
show('computed key', () => { let x = { k: 1, b: 7 }, y, z; ({ [(x = {}, 'k')]: y, b: z } = x); return [y, z]; });
show('member target', () => { let x = { k: 1, b: 7 }, y = {}, z; ({ k: y[(x = {}, 'q')], b: z } = x); return [y, z]; });
show('rest', () => { let x = { k: undefined, b: 7 }, y, z; ({ k: y = (x = {}, 3), ...z } = x); return [y, z]; });
show('own target', () => { let x = { x: 1, y: 2 }, y; ({ x, y } = x); return [x, y]; });
show('nested', () => { let x = { p: { q: 1 }, r: 2 }, r; ({ p: { q: x }, r } = x); return [x, r]; });
show('array source', () => { let x = [1, 2], y; [x, y] = x; return [x, y]; });
show('value updated by target', () => { let i = 0, a = []; [a[i++], a[i++]] = [i, i]; return [a, i]; });
show('value updated by later target', () => { let i = 0, j = 5, a = []; [a[i++], j] = [j, i]; return [a, i, j]; });
show('swap', () => { let a = 1, b = 2, c = 3; [a, b, c] = [c, a, b]; return [a, b, c]; });
function early() { return late; }
class Holder { static value = (() => { try { return early(); } catch (e) { return e.name; } })(); }
const late = 5;
console.log(Holder.value, early());
const bodies = {
  regexp: 'return /q+/g.source + /z/i.flags',
  template: 'return ((s, ...v) => s.raw.join("|") + v)`x${a}y${b}`',
  del: 'let o = { zork: 1, zz: 2 }; delete o.zork; return o',
  literal: 'let o = { lat1() { return 1; }, get lat2() { return 2; }, lat3: { lat4: 4 } }; return o.lat1() + o.lat2 + o.lat3.lat4',
  names: 'let o = { lateu: 1 }; o.lateu++; o.lateu += 2.75; let { lateu, rest = 3.5 } = o; return [lateu, rest, "lateu" in o]',
  compare: 'return [a < 1.25, b === "late", a > 0.75 ? 1 : 2, a / 3.25, 0.7 - a, a + "text"]',
  cases: 'switch (a) { case 1: return "one"; case 2: return "two"; case 3: return "three"; case 4: return "four"; case "s": return 5; } return "none"',
  klass: 'class Q { lf = 1; #lp = 2; latem() { return this.#lp; } static ls = 4; } const q = new Q(); return [q.lf, q.latem(), Q.ls]',
  tdz: 'try { latex; let latex = 1; } catch (e) { return e.name; }',
  constant: 'const c = 1; try { c = 2; } catch (e) { return e.message; }',
};
let filler = '';
for (let i = 0; i < 66000; i++) filler += `x = ${i}.5;`;
for (const name in bodies) show(name, () => Function('a', 'b', `let x; if (a === -1) { ${filler} } ${bodies[name]}`)(2, 3));
