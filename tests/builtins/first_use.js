const show = (name, v) => console.log(name + ": " + String(v));
const names = o => Reflect.ownKeys(o).map(String).join(" ");

Boolean.prototype[1] = true;
Boolean.prototype.length = 2;
show("elements first", Array.prototype.indexOf.call(true, true));
show("then names", names(Boolean.prototype));

for (let i = 0; i < 20; i++) Math[i] = i;
show("many elements", Math[19] + Math.max(1, 2));
show("still there", Object.keys(Math).length);

Object.defineProperty(Reflect, "3", { get() { return "got"; }, configurable: true });
show("accessor element", Reflect[3] + " " + typeof Reflect.ownKeys);

JSON[1e6] = "far";
show("sparse element", JSON[1e6] + " " + JSON.stringify([1]));

show("delete first", delete Number.prototype.toFixed);
show("deleted", (1).toFixed + " " + (1.5).toString());

show("missing delete", delete Date.nothing);
show("date", names(Date));

Object.setPrototypeOf(WeakRef.prototype, { inherited: 7 });
show("prototype first", WeakRef.prototype.inherited + " " + names(WeakRef.prototype));

Object.preventExtensions(FinalizationRegistry.prototype);
show("prevented", names(FinalizationRegistry.prototype));
try { "use strict"; FinalizationRegistry.prototype.x = 1; } catch (e) { show("threw", e.name); }
show("not added", "x" in FinalizationRegistry.prototype);

Object.freeze(Symbol.prototype);
show("frozen", Object.isFrozen(Symbol.prototype) + " " + Symbol("d").description);

show("spread", Object.keys({ ...Atomics }).length);
show("assign", Object.keys(Object.assign({}, Set)).length);
show("entries", Object.entries(Map.prototype).length);
let seen = 0;
for (const k in Promise.prototype) seen++;
show("for in", seen);

class Mine extends DataView { get byteLength() { return super.byteLength + 1; } }
show("super", new Mine(new ArrayBuffer(4)).byteLength);

BigInt.prototype.added = 5;
show("added", 1n.added + " " + 1n.toString() + " " + Reflect.ownKeys(BigInt.prototype).length);

Object.defineProperty(RegExp.prototype, "flags", { value: "zz" });
show("redefined", /a/g.flags + " " + /a/.test("a"));

const own = Object.getOwnPropertyDescriptors(Iterator.prototype);
show("descriptors", Reflect.ownKeys(own).length === Reflect.ownKeys(Iterator.prototype).length);

const order = [];
const proxy = new Proxy(ArrayBuffer.prototype, { has(t, k) { order.push(String(k)); return k in t; } });
show("proxy", ("slice" in proxy) + " " + order);

Array.prototype[Symbol.iterator] = function* () { yield "patched"; };
show("iterator", [...[1, 2]] + " " + Math.max(...[3, 4]));
