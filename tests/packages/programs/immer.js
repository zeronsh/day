const { produce, produceWithPatches, applyPatches, enablePatches, enableMapSet, current, original, isDraft, freeze } = require("immer");

module.exports = function () {
  enablePatches();
  enableMapSet();
  let state = { todos: [], byId: {}, filter: { text: "", done: null }, seen: new Map(), tags: new Set() };
  for (let i = 0; i < 1500; i++) state = produce(state, (d) => {
    d.todos.push({ id: i, text: "todo " + i, done: false, meta: { created: i } });
    d.byId["k" + i] = i;
    if (i % 5 === 0) d.todos[(i * 7) % d.todos.length].done = true;
    if (i % 11 === 0) d.todos.splice(i % d.todos.length, 1);
    if (i % 50 === 0) { d.seen.set(i, { at: i }); d.tags.add("t" + (i % 7)); }
  });
  show("state", [state.todos.length, state.todos.filter((t) => t.done).length, Object.keys(state.byId).length, [...state.seen.keys()], [...state.tags], state.todos.slice(-3)]);
  const [after, patches, inverse] = produceWithPatches(state, (d) => {
    d.filter.text = "x";
    delete d.byId.k3;
    d.todos.reverse();
    d.todos.sort((a, b) => a.id - b.id);
    d.todos[0].meta.created++;
    d.seen.get(0).at = -1;
    d.seen.delete(50);
    d.tags.add("new");
  });
  show("patches", patches);
  show("roundtrip", [JSON.stringify(applyPatches(state, patches)) === JSON.stringify(after), JSON.stringify(applyPatches(after, inverse)) === JSON.stringify(state)]);
  show("sharing", [after.todos[5] === state.todos[5], after.byId === state.byId, produce(state, () => {}) === state, Object.isFrozen(after.todos), isDraft(after)]);
  show("draft", produce({ a: { b: 1 } }, (d) => { d.a.b = 2; d.seen = [isDraft(d.a), original(d.a).b, current(d.a).b]; }));
  try { after.todos.push(1); } catch (e) { show("frozen", e.name); }
  try { produce({ a: 1 }, (d) => { d.a = 2; return { b: 1 }; }); } catch (e) { show("error", e.message); }
  show("freeze", Object.isFrozen(freeze({ a: { b: [] } }, true).a.b));
};
