const far = () => { const a = [1, 2]; a[2000] = 3; return a; };
const byId = { 70001: "x", 90002: "y" };
const wide = (n, hole) => { const o = {}; for (let i = 0; i < n; i++) o["k" + i] = i; if (hole) delete o.k3; return o; };
const say = (o) => { const k = Object.keys(o); print(k.length, k.slice(0, 4).join(), k.at(-1), JSON.stringify(o).slice(0, 40)); };
say({ ...byId, ...{ name: 1 } });
say({ ...byId, name: 1, ...{ other: 2 } });
say({ ...{ ...byId }, ...byId, ...{ z: 1 } });
for (const n of [1, 5, 63, 64, 65, 129, 130, 700]) for (const hole of [false, true]) {
  const o = wide(n, hole);
  say({ ...far(), ...o });
  say({ ...o, ...far() });
  say({ 5: 1, ...o });
  say({ 5000: 1, ...o });
  say(Object.assign({}, far(), o));
  say(Object.assign({ 5000: 1 }, o));
  const { k1, ...rest } = { ...far(), ...o };
  say(rest);
}
const locked = Object.defineProperty({}, 5, { value: 1, configurable: true });
say({ ...locked, ...{ a: 1 } });
const target = {}; target[4000] = 1; delete target[4000];
say({ ...target, ...{ a: 1 } });
