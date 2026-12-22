const out = []; const log = (x) => out.push(x);
log("sync1"); setTimeout(() => log("timeout"), 0); Promise.resolve().then(() => log("micro1")).then(() => log("micro2")); queueMicrotask(() => log("qm"));
(async () => { log("async start"); await null; log("after await"); try { await Promise.reject(new Error("rej")); } catch (e) { log("caught " + e.message); } finally { log("fin"); } return "ret"; })().then(log);
const sleep = (ms, v) => new Promise((r) => setTimeout(r, ms, v));
(async () => { const r = await Promise.all([1, sleep(5, 2), Promise.resolve(3)]); log(r.join()); log(await Promise.race([sleep(30, "slow"), sleep(1, "fast")])); const s = await Promise.allSettled([1, Promise.reject(2)]); log(JSON.stringify(s)); try { await Promise.any([Promise.reject(1)]); } catch (e) { log(e.name + e.errors); } log(await Promise.any([Promise.reject(1), 7]));
  async function* ag() { yield 1; yield Promise.resolve(2); try { yield 3; } finally { log("ag fin"); } } for await (const v of ag()) { log("v" + v); if (v === 3) break; } for await (const v of [Promise.resolve("a"), "b"]) log(v);
  const { promise, resolve } = Promise.withResolvers(); resolve("wr"); log(await promise); const thenable = { then(r) { log("then called"); r("T"); } }; log(await thenable); log(await new Promise((r) => r(thenable)));
  class K { async m() { return this.v; } v = 4; } log(await new K().m()); const arrow = async (x) => x * 2; log(await arrow(4)); log(await Promise.reject(9).catch((x) => x + 1).finally(() => 5)); try { await (async () => { throw new TypeError("tt"); })(); } catch (e) { log(e.name); }
})().finally(() => { log("done"); console.log(out.join("\n")); });
log("sync2");
