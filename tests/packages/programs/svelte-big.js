const { compile } = require("svelte/compiler");

const part = (i) => `
{#snippet row${i}(item, n)}<li class:odd={n % 2} style:color={item.c} data-n="${i}-{n}">{item.name} <b>{n * ${i}}</b></li>{/snippet}
<section class="s${i}"><h2 class="big">{title} {count + ${i}}</h2>
{#if shown.length > ${i}}<ul>{#each shown as item, i (item.id)}{@render row${i}(item, i)}{:else}<p>none</p>{/each}</ul>{:else if count === ${i}}few{:else}<b>empty</b>{/if}
<input bind:value={filter.text} onclick={() => { count += ${i}; filter.text += 'x'; }} disabled={count > ${i}}>
<Child n={${i}} {...items[${i}]} onpick={(e) => onpick?.(e, ${i})}><em>slot {count}</em></Child></section>`;

module.exports = function () {
  const source = `<script lang="ts">
  import Child from './Child.svelte';
  let { items = [], title = 'x', onpick }: { items: any[], title: string, onpick?: Function } = $props();
  let count: number = $state(0), filter = $state({ text: '' });
  const shown = $derived(items.filter((i) => i.name.includes(filter.text)));
  $effect(() => { console.log(count); return () => count--; });
</script>
${Array.from({ length: 60 }, (_, i) => part(i)).join("\n")}
<style>${Array.from({ length: 60 }, (_, i) => `.s${i} > .big { color: red; } .s${i} ul :global(li).odd:not(.x) { margin: calc(${i}px + 2em); }`).join("\n")}</style>`;
  for (const generate of ["client", "server"]) {
    const { js, css, warnings } = compile(source, { filename: "App.svelte", generate, cssHash: () => "svelte-x" });
    show(generate, js.code);
    show("css", css.code);
    show("map", js.map.mappings);
    show("warnings", warnings.map((w) => [w.code, w.start]));
  }
};
