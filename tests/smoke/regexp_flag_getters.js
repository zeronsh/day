const names = ['hasIndices', 'global', 'ignoreCase', 'multiline', 'dotAll', 'unicode', 'unicodeSets', 'sticky'];
const letters = ['d', 'g', 'i', 'm', 's', 'u', 'v', 'y'];
class Mine extends RegExp {}
const kept = Object.assign(/a/gy, { extra: 1 });
const found = [/a/, /a/gi, new Mine('a', 'dv'), new RegExp('a', 'gimsuyd'), kept, /b/s];
let wrong = 0;
for (let turn = 0; turn < 3; turn++) {
  for (const re of found) {
    const told = [re.hasIndices, re.global, re.ignoreCase, re.multiline, re.dotAll, re.unicode, re.unicodeSets, re.sticky];
    for (let i = 0; i < 8; i++) {
      if (told[i] !== re.flags.includes(letters[i]) || re[names[i]] !== told[i]) wrong++;
    }
  }
}
console.log('wrong', wrong);
function global(o) {
  try {
    return o.global;
  } catch (e) {
    return e.name;
  }
}
const below = Object.create(RegExp.prototype);
const above = Object.create(/a/g);
for (let turn = 0; turn < 3; turn++) {
  console.log(global(/a/g), global(RegExp.prototype), global(below), global(above), global(new Proxy(/a/g, {})));
}
const re = /a/g;
Object.defineProperty(re, 'global', { get() { return 'own'; } });
console.log(global(re), global(/a/g), global(/a/));
Object.defineProperty(RegExp.prototype, 'global', { get() { return 'new'; }, configurable: true });
console.log(global(/a/), global(re), global(new Mine('a', 'g')));
Object.defineProperty(Map.prototype, 'sticky', Object.getOwnPropertyDescriptor(RegExp.prototype, 'sticky'));
for (const o of [new Map(), new Map()]) {
  try {
    console.log(o.sticky);
  } catch (e) {
    console.log(e.name);
  }
}
const parts = [/a\/b/g, new RegExp('/'), new RegExp('\n'), new RegExp(''), /\u0436/u, new Mine('x|y')];
for (let turn = 0; turn < 2; turn++) console.log(parts.map((r) => r.source).join(' '), RegExp.prototype.source);
