const out = [];
const log = (...a) => out.push(a.map((x) => (typeof x === "string" ? x : JSON.stringify(x))).join(" "));
const ticker = (name, n) => {
  let p = Promise.resolve();
  for (let i = 1; i <= n; i++) p = p.then(() => log(name, i));
  return p;
};
const section = async (name, fn) => {
  log("== " + name);
  ticker("tick", 7);
  await fn();
  await new Promise((done) => setTimeout(done, 0));
};
class Sub extends Promise {}
const thenable = (v) => ({ then(r) { log("then", v); r(v); } });

(async () => {
  await section("await value", async () => { log("got", await 1); });
  await section("await native", async () => { log("got", await Promise.resolve(1)); });
  await section("await pending", async () => { let r; const p = new Promise((x) => (r = x)); r(2); log("got", await p); });
  await section("await thenable", async () => { log("got", await thenable(3)); });
  await section("await subclass", async () => { log("got", await Sub.resolve(4)); });
  await section("await plain object", async () => { log("got", await { a: 1 }); });
  await section("return promise", async () => { log("got", await (async () => Promise.resolve(5))()); });
  await section("return await", async () => { log("got", await (async () => await Promise.resolve(5))()); });
  await section("return thenable", async () => { log("got", await (async () => thenable(6))()); });
  await section("then returns promise", () => Promise.resolve().then(() => Promise.resolve(7)).then((v) => log("got", v)));
  await section("resolve with promise", () => new Promise((r) => r(Promise.resolve(8))).then((v) => log("got", v)));
  await section("finally", () => Promise.resolve(9).finally(() => log("fin")).then((v) => log("got", v)));
  await section("finally throws", () => Promise.reject(9).finally(() => { throw 10; }).catch((v) => log("caught", v)));
  await section("all", () => Promise.all([1, Promise.resolve(2), thenable(3), Sub.resolve(4)]).then((v) => log("got", v)));
  await section("all empty", () => Promise.all([]).then((v) => log("got", v)));
  await section("race", () => Promise.race([thenable(1), Promise.resolve(2)]).then((v) => log("got", v)));
  await section("any", () => Promise.any([Promise.reject(1), thenable(2), 3]).then((v) => log("got", v)));
  await section("settled", () => Promise.allSettled([Promise.reject(1), thenable(2), 3]).then((v) => log("got", v)));
  await section("subclass all", () => Sub.all([1, Promise.resolve(2)]).then((v) => log("got", v, "x")));
  await section("throw before await", async () => { try { await (async () => { throw 1; })(); } catch (e) { log("caught", e); } });
  await section("throw after await", async () => { try { await (async () => { await 0; throw 2; })(); } catch (e) { log("caught", e); } });
  await section("parameter throw", async () => { const f = async (x = (() => { throw 3; })()) => x; try { await f(); } catch (e) { log("caught", e); } });

  async function* numbers() { try { log("start"); const a = yield 1; log("a", a); const b = yield Promise.resolve(2); log("b", b); return thenable(3); } finally { log("cleanup"); } }
  await section("async generator queue", async () => {
    const g = numbers();
    const all = [g.next("x"), g.next("y"), g.next("z"), g.next("w"), g.return("r")];
    all.forEach((p, i) => p.then((v) => log(i, v)));
    await Promise.all(all);
  });
  await section("async generator return", async () => { const g = numbers(); log(await g.next()); log(await g.return(Promise.resolve("r"))); log(await g.next()); });
  await section("async generator throw", async () => { const g = numbers(); await g.next(); try { await g.throw("t"); } catch (e) { log("caught", e); } log(await g.next()); });
  await section("return rejected", async () => {
    const g = (async function* () { try { yield 1; } catch (e) { log("inner", e); yield 2; } })();
    await g.next();
    log(await g.return(Promise.reject("no")));
    log(await g.next());
  });
  await section("unstarted return", async () => { const g = numbers(); g.return(Promise.resolve(1)).then((v) => log("r", v)); g.next().then((v) => log("n", v)); g.throw("e").catch((v) => log("t", v)); await 0; });
  await section("yield rejected", async () => { const g = (async function* () { try { yield Promise.reject("bad"); } catch (e) { log("inner", e); yield "after"; } })(); log(await g.next(), await g.next()); });
  await section("async yield star", async () => {
    async function* outer() { log("result", yield* numbers()); yield* [Promise.resolve("p"), "q"]; }
    const g = outer();
    for (let i = 0; i < 6; i++) log(await g.next(i));
  });
  await section("async yield star return", async () => { async function* outer() { yield* numbers(); } const g = outer(); await g.next(); log(await g.return("bye")); });
  await section("sync yield star return missing", async () => {
    const it = { [Symbol.iterator]() { return this; }, next(v) { log("next", v === undefined ? "none" : v); return { value: Promise.resolve(1), done: false }; }, get throw() { log("get throw"); return undefined; }, return() { log("closed"); return {}; } };
    async function* outer() { yield* it; }
    const g = outer();
    log(await g.next());
    try { await g.throw("t"); } catch (e) { log("caught", e.name); }
  });
  await section("for await sync", async () => { for await (const v of [1, Promise.resolve(2), thenable(3)]) log("v", v); });
  await section("for await break", async () => { for await (const v of numbers()) { log("v", v); break; } });
  await section("for await rejection closes", async () => {
    const it = { [Symbol.iterator]() { return this; }, next() { return { value: Promise.reject("r"), done: false }; }, return() { log("closed"); return {}; } };
    try { for await (const v of it) log("v", v); } catch (e) { log("caught", e); }
  });
  await section("parallel", async () => { const f = async (n) => { for (let i = 0; i < 3; i++) { log(n, i); await null; } return n; }; log(await Promise.all([f("a"), f("b"), f("c")])); });
  await section("many waiters", async () => { let go; const p = new Promise((r) => (go = r)); const w = async (i) => { await p; log("w", i); }; const all = [w(0), w(1), p.then(() => log("then")), w(2)]; go(); await Promise.all(all); });
  await section("constructor getter", async () => { const p = Promise.resolve(1); Object.defineProperty(p, "constructor", { get() { log("ctor"); return Promise; } }); log(await p); p.then(() => log("t")); await 0; });
  await section("patched then", async () => {
    const original = Promise.prototype.then;
    Promise.prototype.then = function (a, b) { out.push("patched"); return original.call(this, a, b); };
    const v = await (async () => Promise.resolve("p"))();
    await Promise.all([1, 2]);
    Promise.prototype.then = original;
    log(v);
  });
  await section("object prototype then", async () => {
    Object.prototype.then = function (r) { delete Object.prototype.then; r("hijacked"); };
    const v = await { a: 1 };
    log(v);
    log(await { a: 1 });
  });
  await section("self resolution", async () => { let r; const p = new Promise((x) => (r = x)); r(p); try { await p; } catch (e) { log(e.name); } });
  await section("resolve twice", async () => { log(await new Promise((r, j) => { r(new Promise((x) => setTimeout(x, 1, "late"))); r("early"); j("no"); })); });
  await section("executor throws", async () => { try { await new Promise((r) => { throw "x"; }); } catch (e) { log("caught", e); } log(await new Promise((r) => { r(1); throw "ignored"; })); });
})().then(() => console.log(out.join("\n")), (e) => console.log("failed", e, out.join("\n")));
