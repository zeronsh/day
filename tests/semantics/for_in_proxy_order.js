const log = [];
const watch = (target) => new Proxy(target, {
  ownKeys(t) { log.push("keys"); return Reflect.ownKeys(t); },
  getOwnPropertyDescriptor(t, k) { log.push("own " + String(k)); return Reflect.getOwnPropertyDescriptor(t, k); },
  getPrototypeOf(t) { log.push("proto"); return Reflect.getPrototypeOf(t); },
});
const visit = (object) => { for (const k in object) log.push(k); console.log(log.splice(0).join()); };
visit(watch([1, 2, 3]));
visit(Object.create(watch({ a: 1, b: 2 }), { b: { value: 1, enumerable: false }, c: { value: 1, enumerable: true } }));
visit(watch(Object.create({ b: 3, z: 1 }, { b: { value: 1, enumerable: false }, c: { value: 1, enumerable: true } })));
