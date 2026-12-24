const say = typeof print === 'function' ? print : console.log;
const settle = typeof gc === 'function' ? gc : () => {};
const counts = {};
function churn(n) { let last = null; for (let i = 0; i < n; i++) last = { last: i % 50 ? last : null, words: [i, `w${i}`] }; return last; }

function chained(n) {
  const map = new WeakMap(), first = {};
  let at = first;
  for (let i = 0; i < n; i++) { const next = { i }; map.set(at, next); at = next; }
  return [map, first];
}
const [chain, first] = chained(3000);
churn(20000); settle();
let steps = 0;
for (let at = first; chain.has(at); at = chain.get(at)) { if (steps > 0 && at.i !== steps - 1) throw 'broken at ' + steps; steps++; }
say('chain', steps);

const kept = [], owners = new WeakMap(), marks = new WeakSet(), refs = [];
(function () {
  for (let i = 0; i < 4000; i++) {
    const key = { i }, value = { of: i, back: key };
    owners.set(key, value); marks.add(key); refs.push(new WeakRef(key));
    if (i % 4 === 0) kept.push(key);
  }
})();
Promise.resolve().then(() => {
  churn(30000); settle(); settle();
  let good = 0, gone = 0, wrong = 0;
  for (const key of kept) if (owners.get(key).of === key.i && owners.get(key).back === key && marks.has(key)) good++;
  for (let i = 0; i < refs.length; i++) {
    const key = refs[i].deref();
    if (key === undefined) { gone++; if (i % 4 === 0) wrong++; }
    else if (key.i !== i || !marks.has(key)) wrong++;
  }
  say('kept', good, 'wrong', wrong, 'gone', typeof gc !== 'function' || gone > 2800);
  for (const key of kept) if (key.i % 8 === 0) { owners.delete(key); marks.delete(key); }
  churn(5000); settle();
  say('left', kept.filter(key => owners.has(key)).length, kept.filter(key => marks.has(key)).length);
}).then(() => {
  const seen = new Set(), token = {};
  counts.registry = new FinalizationRegistry(held => seen.add(held.i));
  counts.live = [];
  (function () {
    for (let i = 0; i < 1200; i++) {
      const target = { i };
      counts.registry.register(target, { i }, i % 3 === 0 ? token : undefined);
      if (i % 3 === 1) counts.live.push(target);
    }
  })();
  say('taken back', counts.registry.unregister(token), counts.registry.unregister(token));
  churn(20000); settle(); settle();
  let turns = 0;
  (function wait() {
    if (++turns < 20) { churn(200); return Promise.resolve().then(wait); }
    let early = 0;
    for (const i of seen) if (i % 3 !== 2) early++;
    say('cleaned', typeof gc !== 'function' || seen.size > 300, 'early', early, 'live', counts.live.length);
  })();
});
