const { createSSRApp, h, ref, reactive, computed, watch, watchEffect, nextTick, defineComponent, provide, inject, effectScope, toRefs, shallowRef, isReactive, toRaw, readonly, onServerPrefetch, Fragment } = require("vue/dist/vue.cjs.prod.js");
const { renderToString } = require("@vue/server-renderer/dist/server-renderer.cjs.prod.js");
const { compile } = require("@vue/compiler-dom/dist/compiler-dom.cjs.prod.js");

module.exports = async function () {
  const Row = defineComponent({ props: { item: Object, odd: Boolean }, emits: ["pick"], setup(props) { const unit = inject("unit", "?"); return { unit, price: computed(() => (props.item.price * 1.2).toFixed(2)) }; },
    template: `<li :class="['row', { odd }]" :style="{ color: odd ? 'red' : null, fontSize: '1px' }" @click="$emit('pick')"><slot :name="item.name">{{ item.name }}</slot> {{ price }}{{ unit }}<b v-if="item.price > 50">big</b><i v-else-if="item.price > 25">mid</i><u v-else>small</u></li>` });
  const App = { components: { Row }, setup() { const s = reactive({ items: Array.from({ length: 150 }, (_, i) => ({ id: i, name: "item <" + i + ">", price: (i * 37) % 90 })), q: "" }); provide("unit", "€"); const loaded = ref("no"); onServerPrefetch(async () => { await null; loaded.value = "yes"; }); return { ...toRefs(s), loaded, shown: computed(() => s.items.filter((i) => i.name.includes(s.q))) }; },
    template: `<main :data-n="shown.length"><h1 v-text="loaded"></h1><input v-model="q" disabled><ul><Row v-for="(it, i) in shown" :key="it.id" :item="it" :odd="i % 2 === 1"><template #default="{ name }">«{{ name }}»</template></Row></ul><p v-show="false" v-html="'<b>raw</b>'"></p><component :is="'section'">x</component><!-- c --></main>` };
  show("html", await renderToString(createSSRApp(App)));
  show("h", await renderToString(createSSRApp({ render: () => h(Fragment, [h("a", { href: "?a=1&b=\"2\"", onClick() {} }, "t"), [1, null, h("br")]]) })));
  for (const t of ["<div v-if=\"a\">{{ b | c }}</div>", "<p v-for=\"x of xs\" :key=\"x\" @click.once.prevent=\"go($event, x)\">{{ x.y?.z }}</p>", "<A v-model:foo.trim=\"b\" v-bind=\"rest\"><template #s=\"{ q }\">{{ q }}</template></A>", "<div v-else></div>", "<div"]) {
    const errors = [];
    const { code } = compile(t, { mode: "module", prefixIdentifiers: false, hoistStatic: true, onError: (e) => errors.push(e.message) });
    show("compiled", code);
    show("errors", errors);
  }
  const state = reactive({ n: 0, list: [1, 2], map: new Map([["a", { v: 1 }]]) }), log = [];
  const total = computed(() => { log.push("compute"); return state.n + state.list.reduce((a, b) => a + b, 0) + state.map.get("a").v; });
  const scope = effectScope();
  scope.run(() => { watchEffect(() => log.push("effect " + total.value)); watch(() => state.n, (a, b) => log.push(`watch ${b}->${a}`)); watch(state, () => log.push("deep"), { deep: true }); });
  state.n++; state.n++; state.list.push(5); await nextTick();
  state.map.get("a").v = 10; delete state.list[0]; state.list.length = 1; await nextTick();
  scope.stop(); state.n = 99; await nextTick();
  show("reactivity", log);
  show("proxies", [isReactive(state.list), toRaw(state).n, state.list.includes(2), readonly(state).n, shallowRef({ a: 1 }).value.a, total.value !== total.value]);
  const many = reactive(Array.from({ length: 500 }, (_, i) => ({ i }))), sum = computed(() => many.reduce((s, x) => s + x.i, 0));
  let t = 0;
  for (let k = 0; k < 40; k++) { many[k].i += k; t += sum.value; }
  show("sum", t);
};
