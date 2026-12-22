const totals = { names: 0, shapes: 0, refs: 0, weak: 0, buffers: 0, wrong: 0 };
const check = (ok) => { if (!ok) totals.wrong++; };
const refs = [], weak = new WeakMap(), strong = [];
const recent = [];
const registry = new FinalizationRegistry(() => {});

for (let round = 0; round < 12; round++) {
  for (let i = 0; i < 160; i++) {
    const name = "name_" + (i * 7 + round) % 160 + "_text";
    const holder = { [name]: i };
    check(holder["name_" + (i * 7 + round) % 160 + "_text"] === i);
    check(Object.keys(holder)[0] === name);
    recent.push([holder, name]);
    if (recent.length > 60) {
      const [old, label] = recent.shift();
      check(old[label] !== undefined && Object.keys(old)[0] === label && JSON.stringify(old) === `{"${label}":${old[label]}}`);
    }
    totals.names++;

    const shaped = {};
    for (let j = 0; j < 4; j++) shaped["part_" + (i + j * 3) % 24] = j;
    let sum = 0;
    for (const key in shaped) sum += shaped[key] + key.length;
    check(sum === Object.keys(shaped).join("").length + 6);
    if (i % 9 === 0) check(Object.isFrozen(Object.freeze(shaped)));
    totals.shapes++;

    for (let k = 0; k < 4 && refs.length > 0; k++) {
      const seen = refs[(i * 31 + k * 57 + round) % refs.length].deref();
      if (seen !== undefined) { const copy = [seen.inner, { k }]; check(copy[0].i === seen.i && weak.get(seen).i === seen.i); }
    }

    const target = { i, inner: { i } };
    refs.push(new WeakRef(target));
    weak.set(target, { i });
    registry.register(target, i, target);
    if (i % 5 === 0) { strong.push(target); check(weak.get(target).i === i); }
    if (i % 11 === 0) check(registry.unregister(target));
    if (i % 16 === 0) { check(new Uint8Array(new ArrayBuffer(64)).length === 64); totals.buffers++; }
  }
  await 0;
  for (let k = refs.length - 1; k >= 0; k -= 3) {
    const target = refs[k].deref();
    if (target !== undefined) check(target.inner.i === target.i && weak.get(target).i === target.i);
    else { refs[k] = refs[refs.length - 1]; refs.pop(); }
    totals.refs++;
  }
  totals.refs = 0;
  if (strong.length > 200) strong.splice(0, 100);
}
for (let round = 0; round < 3; round++) {
  const dropped = Array.from({ length: 600 }, (_, i) => new WeakRef({ i, inner: { i } }));
  await 0;
  const held = [];
  for (let i = 599; i >= 0; i--) {
    const target = dropped[i].deref();
    if (target !== undefined && i % 2) held.push([i, target]);
    [{ i }, { i }];
  }
  await 0;
  for (const [i, target] of held) { const fresh = [{ i }, [i]]; check(target.i === i && target.inner.i === i && fresh[1][0] === i); }
}
for (const target of strong) { check(weak.has(target) && target.inner.i === target.i); totals.weak++; }
console.log(JSON.stringify(totals));
