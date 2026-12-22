let seed = 12345;
const rand = n => (seed = (Math.imul(seed, 1103515245) + 12345) >>> 0, (seed >>> 8) % n);
const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);
const expectedKeys = model => {
  const indices = [], names = [];
  for (const k of model.order) (/^(0|[1-9]\d*)$/.test(k) && +k < 4294967295 ? indices : names).push(k);
  indices.sort((a, b) => a - b);
  return indices.concat(names);
};
function run(target, steps, names, maxIndex) {
  const model = { order: [], values: Object.create(null), attrs: Object.create(null) };
  const isArray = Array.isArray(target);
  let length = 0;
  for (let i = 0; i < steps; i++) {
    const key = rand(2) ? "p" + rand(names) : String(rand(8) ? rand(maxIndex) : rand(1 << 30));
    const isIndex = key[0] !== "p";
    const has = model.order.includes(key);
    switch (rand(7)) {
      case 0: case 1: case 2: {
        const ok = Reflect.set(target, key, i);
        if (ok !== (!has || model.attrs[key][0])) return "set " + key + " at " + i;
        if (ok) { if (!has) { model.order.push(key); model.attrs[key] = [true, true, true]; } model.values[key] = i; if (isIndex) length = Math.max(length, +key + 1); }
        break;
      }
      case 3: {
        const ok = Reflect.deleteProperty(target, key);
        if (ok !== (!has || model.attrs[key][2])) return "delete " + key + " at " + i;
        if (has && ok) { model.order.splice(model.order.indexOf(key), 1); delete model.values[key]; }
        break;
      }
      case 4: {
        const attrs = [rand(6) > 0, rand(3) > 0, rand(6) > 0];
        const ok = Reflect.defineProperty(target, key, { value: i, writable: attrs[0], enumerable: attrs[1], configurable: attrs[2] });
        const old = model.attrs[key];
        const allowed = !has || old[2] || (!attrs[2] && attrs[1] === old[1] && old[0]);
        if (ok !== allowed) return "define " + key + " at " + i;
        if (ok) { if (!has) model.order.push(key); model.attrs[key] = attrs; model.values[key] = i; if (isIndex) length = Math.max(length, +key + 1); }
        break;
      }
      case 5: {
        const d = Reflect.getOwnPropertyDescriptor(target, key);
        if (!!d !== has) return "descriptor presence " + key + " at " + i;
        if (has && !same([d.writable, d.enumerable, d.configurable, d.value], [...model.attrs[key], model.values[key]])) return "descriptor " + key + " at " + i;
        break;
      }
      case 6:
        if (target[key] !== model.values[key]) return "get " + key + " at " + i;
        if (isArray && target.length !== length) return "length at " + i;
    }
    if (i % 97 === 0) {
      const keys = Reflect.ownKeys(target).filter(k => k !== "length");
      if (!same(keys, expectedKeys(model))) return "keys at " + i;
      for (const k of keys) if (target[k] !== model.values[k]) return "value " + k + " at " + i;
    }
  }
  return "ok";
}
console.log(run({}, 6000, 20, 40));
console.log(run({}, 6000, 200, 2000));
console.log(run([], 6000, 10, 60));
console.log(run([], 6000, 30, 5000));
console.log(run((() => { const f = () => {}; delete f.length; delete f.name; return f; })(), 3000, 30, 50));
console.log(run(Object.create({ p1: 1, 3: 4 }), 3000, 5, 5) === "ok" ? "unexpected" : "inherits");
console.log(run(new Date(0), 3000, 30, 50));
