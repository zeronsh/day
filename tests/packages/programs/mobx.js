const { observable, computed, autorun, reaction, action, makeAutoObservable, makeObservable, runInAction, when, toJS, isObservable, flow, observe, intercept, untracked, configure } = require("mobx/dist/mobx.cjs.production.min.js");

module.exports = async function () {
  class Todo {
    done = false;
    constructor(id, title) { this.id = id; this.title = title; makeAutoObservable(this); }
    toggle() { this.done = !this.done; }
  }
  class Store {
    todos = []; filter = "all"; hits = 0;
    constructor() { makeAutoObservable(this, { load: flow }); }
    get visible() { return this.todos.filter((t) => this.filter === "all" || t.done === (this.filter === "done")); }
    get stats() { return { total: this.todos.length, done: this.todos.filter((t) => t.done).length }; }
    add(title) { this.todos.push(new Todo(this.todos.length, title)); }
    *load(n) { for (let i = 0; i < n; i++) { const t = yield Promise.resolve("loaded " + i); this.add(t); } return n; }
  }
  const store = new Store(), log = [];
  const stop = autorun(() => { log.push(store.stats.done + "/" + store.stats.total); });
  reaction(() => store.visible.map((t) => t.title).join(), (now, before) => log.push("titles " + before.length + "->" + now.length));
  for (let i = 0; i < 300; i++) store.add("todo " + i);
  runInAction(() => { for (const t of store.todos) if (t.id % 3 === 0) t.toggle(); });
  store.filter = "done";
  show("loaded", await store.load(5));
  show("log", log.slice(-12).concat(log.length));
  show("visible", store.visible.length);
  stop();
  const map = observable.map({ a: 1 }), box = observable.box(1), set = observable.set([1]), array = observable([3, 1, 2]);
  const seen = [];
  observe(map, (c) => seen.push([c.type, c.name, c.newValue]));
  observe(array, (c) => seen.push([c.type, c.index, c.addedCount, c.removedCount]));
  intercept(box, (c) => (c.newValue < 0 ? null : c));
  map.set("b", 2); map.delete("a"); array.push(9, 8); array.splice(1, 2); array[0] = 7; box.set(5); box.set(-1); set.add(2);
  show("changes", [seen, box.get(), [...set], array.slice().sort(), array.length, Array.isArray(array), JSON.stringify(array)]);
  const deep = observable({ a: { b: [{ c: 1 }] } });
  let runs = 0;
  autorun(() => { runs++; JSON.stringify(deep); });
  deep.a.b[0].c++; deep.a.b.push({ c: 2 }); deep.x = 1; delete deep.x;
  show("deep", [runs, toJS(deep), isObservable(deep.a.b[0]), isObservable(toJS(deep).a), Object.keys(deep), "a" in deep]);
  const cells = Array.from({ length: 100 }, (_, i) => observable.box(i)), sums = [cells[0]];
  for (let i = 1; i < 100; i++) { const p = sums[i - 1], c = cells[i]; sums.push(computed(() => p.get() + c.get())); }
  let last = 0, fires = 0;
  autorun(() => { last = sums[99].get(); fires++; });
  for (let k = 0; k < 60; k++) runInAction(() => { cells[k].set(k * 2); cells[99 - k].set(k); });
  show("chain", [last, fires]);
  let arrived = false;
  when(() => box.get() > 10, () => { arrived = true; });
  box.set(11);
  show("when", [arrived, untracked(() => box.get())]);
};
