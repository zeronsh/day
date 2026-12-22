const attempt = (f) => { try { return f(); } catch (e) { return e.constructor.name; } };
const show = (label, f) => console.log(label, String(attempt(f)));

const registered = Symbol.for("registered");
show("registered symbol keys", () => Reflect.ownKeys({ a: 1, [registered]: 2 }).length);
show("registered symbol assign", () => Object.assign({}, { [registered]: 3 })[registered]);
show("registered symbol frozen", () => Object.getOwnPropertyDescriptor(Object.freeze({ [registered]: 1 }), registered).writable);
show("registered symbol trap", () => new Proxy({}, { getOwnPropertyDescriptor: () => ({ value: 7, configurable: true }) }).hasOwnProperty(registered));

for (const list of [true, 1, NaN, "1,2,3", Symbol(), 10n]) show("apply " + typeof list, () => (function () {}).apply(null, list));
show("apply arguments", () => (function () { return Math.max.apply(null, arguments); })(3, 9, 4));

function truncating() {
  const list = [{ valueOf() { list.length = 0; return 65; } }, 66, 67];
  return list;
}
show("apply keeps arguments", () => String.fromCharCode.apply(null, truncating()));
show("Reflect.apply keeps arguments", () => Reflect.apply(String.fromCharCode, null, truncating()));
show("Reflect.construct keeps arguments", () => Reflect.construct(Date, truncating()).getTime() === new Date(65, 66, 67).getTime());

function revoking(target, use) {
  let revoke;
  const handler = new Proxy({}, { get() { revoke(); return undefined; } });
  const made = Proxy.revocable(target, handler);
  revoke = made.revoke;
  return use(made.proxy);
}
show("revoke in get lookup", () => revoking({ a: 1 }, (p) => p.a));
show("revoke in has lookup", () => revoking({ a: 1 }, (p) => "a" in p));
show("revoke in ownKeys lookup", () => revoking({ a: 1 }, (p) => Reflect.ownKeys(p)));
show("revoke in define lookup", () => revoking({}, (p) => Reflect.defineProperty(p, "x", { value: 1 })));
show("revoke in delete lookup", () => revoking({ a: 1 }, (p) => delete p.a));
show("revoke in prototype lookup", () => revoking([], (p) => Reflect.getPrototypeOf(p) === Array.prototype));
show("revoke in extensible lookup", () => revoking({}, (p) => Reflect.isExtensible(p)));
show("revoke in apply lookup", () => revoking((x) => x + 1, (p) => p(1)));
show("revoke before prototype", () => {
  const made = Proxy.revocable(function () {}, { get() { made.revoke(); } });
  return new made.proxy();
});

show("dynamic self name", () => new Function("return typeof anonymous")());
show("dynamic closing body", () => new Function("}), (function(){"));
show("dynamic split comment", () => new Function("/*", "*/){"));
show("dynamic parameter comment", () => new Function("a, b //", "return a + b")(1, 2));
show("dynamic source", () => new Function("a", "b", "return a"));

function sloppy() {}
function strict() { "use strict"; }
show("sloppy caller", () => sloppy.caller);
show("sloppy arguments", () => sloppy.arguments);
show("strict caller", () => strict.caller);
show("arrow caller", () => (() => {}).caller);
show("pad skips unused filler", () => "abc".padStart(2, { toString() { throw new RangeError(); } }) + "abc".padEnd(3, Symbol()));
