const z = Symbol.for("z");
console.log(Reflect.ownKeys({ [z]: 1, a: 2 }).map(String).join(), Object.getOwnPropertySymbols({ [z]: 1 }).length);
console.log(Object.getOwnPropertySymbols({ ...{ [z]: 1 } }).length, Symbol.keyFor(z), z in { [z]: 1 });
class P { #a = 1; b = 2; has(o) { return #a in o; } }
console.log(Reflect.ownKeys(new P()).join(), new P().has(new P()), new P().has({}));

function count() { return arguments.length; }
const outcome = (v) => { try { return count.apply(null, v); } catch (e) { return e.name; } };
console.log([undefined, null, [1, 2], { length: 3 }, 1, true, "abc", Symbol(), 1n].map(outcome).join());

const powers = [];
for (let k = 2, i = 0; i < 32; i++, k *= 2) powers[k - 2] = k;
console.log(powers.length, Object.keys(powers).length, powers[2 ** 31 - 2], powers[5]);
const gaps = [];
for (let i = 0; i < 20000; i += 3) gaps[i] = i;
console.log(gaps.length, gaps[19998], gaps[19997], gaps.reduce((a, b) => a + b));

const holder = {};
holder.get = () => { holder.pair.revoke(); };
holder.pair = Proxy.revocable(function () {}, holder);
try { new holder.pair.proxy(); console.log("constructed"); } catch (e) { console.log(e.name); }
