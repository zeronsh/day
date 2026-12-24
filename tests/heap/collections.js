const say = typeof print === 'function' ? print : console.log;
const map = new Map(), set = new Set();
let sum = 0, state = 7;
const random = n => (state = (state * 1103515245 + 12345) % 2147483648) % n;
const model = [];
for (let i = 0; i < 40000; i++) {
  const k = random(3000), key = k % 3 === 0 ? k : k % 3 === 1 ? 'key' + k : 'key' + k + 'long enough to be a cell of its own';
  if (random(3) === 0) { const had = model[k] !== undefined; if (map.delete(key) !== had) throw 'delete ' + key; model[k] = undefined; set.delete(key); }
  else { const v = { i, words: [i, i + 1] }; map.set(key, v); set.add(key); model[k] = i; }
  if (i === 20000) { map.clear(); set.clear(); model.length = 0; }
}
let size = 0;
for (let k = 0; k < 3000; k++) {
  const key = k % 3 === 0 ? k : k % 3 === 1 ? 'key' + k : 'key' + k + 'long enough to be a cell of its own';
  const v = map.get(key);
  if ((v && v.i) !== model[k] || set.has(key) !== (model[k] !== undefined)) throw 'wrong ' + key;
  if (v) { size++; sum += v.words[1] - v.i; }
}
say(size === map.size, size === set.size, size === sum);

const walked = new Map();
for (let i = 0; i < 200; i++) walked.set({ i }, [i]);
let visits = 0;
for (const [key, value] of walked) {
  if (key.i !== value[0]) throw 'pair';
  walked.delete(key);
  if (visits < 5000) walked.set({ i: value[0] + 1 }, [value[0] + 1]);
  visits++;
}
say('visits', visits, walked.size);
const cursors = [];
for (let i = 0; i < 100; i++) { const m = new Map([[{}, i], [{}, i + 1], [{}, i + 2]]); const it = m.entries(); it.next(); cursors.push(it); }
let rest = 0;
for (const it of cursors) for (const [, v] of it) rest += v;
say('rest', rest);
