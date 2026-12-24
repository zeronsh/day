const seen = [];
function look(label) {
  const list = [1, , 3];
  const out = [list[1], list[5], [][0], [...list].length, [...list][1]];
  const { length } = list;
  list.push(4);
  list[4] = 5;
  list[6] = 7;
  const [a, b, ...rest] = list;
  out.push(length, list.length, list[5], b, rest.join('.'), list.join('-'), list.indexOf(undefined), list.includes(9));
  out.push(list.concat([, 2]).length, list.concat([, 2])[7], [].concat([,])[0], Array.of(1, 2)[2]);
  function f() { return [...arguments, arguments[3]]; }
  out.push(f(1, 2).join(), Math.max.apply(null, [1, , 3]), String.fromCharCode.apply(null, [65, , 66]).length);
  let sum = '';
  for (const v of list) sum += v + ';';
  out.push(sum, list.slice(1, 2)[0], [3, , 1].sort().join(), JSON.stringify([, 1]));
  seen.push(label + ' ' + out.map(String).join(' '));
}
function many(f) { for (let i = 0; i < 40; i++) { f(); seen.length = Math.min(seen.length, 1); } }
function report(label) { many(() => look(label)); console.log(seen[0]); seen.length = 0; }
report('plain');
const holder = Object.create({ 1: 'other', 5: 'far' });
report('elsewhere');
console.log(holder[1], holder[5], holder[0]);
class Listed extends Array {}
Listed.prototype[1] = 'listed';
const own = new Listed(3);
own.push(1);
console.log(own[1], own[0], own.length, [...own].join(), own.join());
report('subclass');
const swapped = Object.setPrototypeOf([1, , 2], { __proto__: Array.prototype, 1: 'swapped' });
console.log(swapped[1], swapped[9], [...swapped].join(), swapped.concat([]).join());
const odd = Object.setPrototypeOf([1, 2], null);
console.log(odd[1], odd[7]);
report('swapped');
const kept = [1, , 3];
Array.prototype[1] = 'above';
console.log(kept[1], kept[9], [, ,][1]);
report('array');
delete Array.prototype[1];
Array.prototype.length = 0;
report('removed');
Object.prototype[5] = 'top';
console.log([][5], {}[5], (() => 1)[5], holder[5]);
report('object');
delete Object.prototype[5];
Object.defineProperty(Array.prototype, 2, { get() { return 'got' + this.length; }, set(v) { seen.push('set' + v); }, configurable: true });
const late = [0, 0];
late[2] = 7;
late.push(8);
console.log(late.length, late[2], seen.join());
seen.length = 0;
delete Array.prototype[2];
Object.setPrototypeOf(Array.prototype, { __proto__: Object.prototype, 1: 'between' });
console.log([, ,][1], [7][1], kept[1]);
report('between');
Array.prototype.length = 4294967295;
console.log(Array.prototype[3], Array.prototype[77777], Array.prototype.length);
Array.prototype.length = 0;
console.log([].length, [, 1][0]);
