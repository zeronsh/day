const say = typeof print === 'function' ? print : console.log;
function* tree(depth) { const own = { depth, words: ['d' + depth] }; if (depth > 0) { yield* tree(depth - 1); yield own; yield* tree(depth - 1); } else yield own; if (own.words[0] !== 'd' + depth) throw 'lost'; }
let total = 0;
for (let i = 0; i < 12; i++) for (const node of tree(8)) total += node.depth;
say('nodes', total);

function* counter(id) { let state = { id, sum: 0, text: `c${id}` }; const list = []; for (;;) { const got = yield state.text + ':' + state.sum; list.push(got); state = { id: state.id, sum: state.sum + got.value, text: `c${id}` }; if (list.length > 20) list.length = 0; } }
const running = [];
for (let i = 0; i < 300; i++) { const c = counter(i); c.next(); running.push(c); }
let last = '';
for (let turn = 1; turn <= 40; turn++) for (const c of running) last = c.next({ value: turn }).value;
say(last, running[7].next({ value: 0 }).value);
for (let i = 0; i < 20000; i++) { const c = counter(i); c.next(); if (i % 3 === 0) c.return(); }

async function worker(id, n) { let sum = 0; const own = { id, list: [] }; for (let i = 0; i < n; i++) { own.list.push(await new Promise(done => Promise.resolve({ i }).then(done))); sum += own.list[i].i; } return own.id === id ? sum : -1; }
async function* stream(n) { for (let i = 0; i < n; i++) { const box = { i }; await null; yield box; } }
const never = [];
for (let i = 0; i < 2000; i++) (async () => { const own = { i }; await new Promise(() => {}); never.push(own); })();
Promise.all(Array.from({ length: 200 }, (_, i) => worker(i, 40))).then(async sums => {
  say('workers', sums.length, sums.every(s => s === 780), never.length);
  let sum = 0;
  for await (const box of stream(3000)) sum += box.i;
  say('stream', sum);
  const failed = await Promise.allSettled(Array.from({ length: 500 }, async (_, i) => { await { i }; if (i % 2) throw { i }; return { i }; }));
  let odd = 0; for (const f of failed) odd += f.status === 'rejected' ? f.reason.i % 2 : -(f.value.i % 2);
  say('failed', odd);
});
