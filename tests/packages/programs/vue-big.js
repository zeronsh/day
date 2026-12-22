const { createSSRApp, reactive, computed, watch, nextTick, defineComponent, ref } = require("vue/dist/vue.cjs.prod.js");
const { renderToString } = require("@vue/server-renderer/dist/server-renderer.cjs.prod.js");
const { compile } = require("@vue/compiler-dom/dist/compiler-dom.cjs.prod.js");

module.exports = async function () {
  const Cell = defineComponent({ props: { value: null, strong: Boolean }, template: `<td :class="{ strong }"><slot>{{ value }}</slot></td>` });
  const Row = defineComponent({ components: { Cell }, props: { item: Object, index: Number }, setup(props) { return { price: computed(() => (props.item.price * 1.2).toFixed(2)) }; },
    template: `<tr :id="'r' + index" :class="['row', { odd: index % 2 }]"><Cell :value="item.id" strong /><Cell><a :href="'/item/' + item.id">{{ item.name }}</a></Cell><Cell :value="price" /><Cell v-if="item.tags.length"><span v-for="t in item.tags" :key="t" :style="{ order: t }">{{ t }}</span></Cell></tr>` });
  const App = { components: { Row }, setup() { const items = reactive(Array.from({ length: 1200 }, (_, id) => ({ id, name: "item <" + id + ">", price: (id * 37) % 90, tags: id % 3 ? [id % 7, "t" + id] : [] }))), sort = ref("price"); return { sorted: computed(() => [...items].sort((a, b) => a[sort.value] - b[sort.value] || a.id - b.id)) }; },
    template: `<table><tbody><Row v-for="(it, i) in sorted" :key="it.id" :item="it" :index="i" /></tbody></table>` };
  show("html", await renderToString(createSSRApp(App)));
  const template = Array.from({ length: 200 }, (_, i) => `<div v-if="a${i}" :class="{ on: b.c${i} }" @click.stop="go(${i}, $event)"><p v-for="(x, k) of list${i}" :key="k">{{ x.name + k }} &amp; text ${i}</p><Comp v-model="m${i}" v-bind="rest"><template #head="{ q }">{{ q }}</template></Comp></div><span v-else>static <b>text</b></span>`).join("\n");
  for (const hoistStatic of [true, false]) show("compiled", compile(template, { mode: "function", hoistStatic }).code);
  const state = reactive({ cells: Array.from({ length: 60 }, () => Array.from({ length: 20 }, (_, i) => ({ v: i }))) });
  const rows = state.cells.map((_, y) => computed(() => state.cells[y].reduce((s, c) => s + c.v, 0))), total = computed(() => rows.reduce((s, r) => s + r.value, 0));
  let seen = 0, runs = 0;
  watch(total, (v) => { seen = (seen * 31 + v) % 1000003; runs++; });
  for (let i = 0; i < 600; i++) { state.cells[i % 60][(i * 7) % 20].v += i; if (i % 3 === 0) await nextTick(); }
  await nextTick();
  show("grid", [total.value, seen, runs]);
};
