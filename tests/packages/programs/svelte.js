const { compile, parse, preprocess, VERSION } = require("svelte/compiler");

module.exports = async function () {
  const source = `<script lang="js">
  import Child from './Child.svelte';
  let { items = [], title = 'x', onpick } = $props();
  let count = $state(0), filter = $state({ text: '' });
  const shown = $derived(items.filter((i) => i.name.includes(filter.text)));
  $effect(() => { console.log(count); return () => count--; });
  function add() { count += 1; filter.text = \`\${count}\`; }
</script>
<svelte:head><title>{title}</title></svelte:head>
{#snippet row(item, n)}<li class:odd={n % 2} style:color={item.c}>{item.name}</li>{/snippet}
<h1 class="big">{title} {count}</h1>
{#if shown.length > 3}<ul>{#each shown as item, i (item.id)}{@render row(item, i)}{:else}<p>none</p>{/each}</ul>{:else if count}few{:else}<b>empty</b>{/if}
{#await Promise.resolve(1)}wait{:then v}{v}{:catch e}{e.message}{/await}
{#key count}<Child bind:value={filter.text} {...items[0]} onclick={() => onpick?.(count)} />{/key}
<input bind:value={filter.text} onclick={add} disabled={count > 5}>
{@html '<i>raw</i>'}
<style>
  .big { color: red; } h1 > .missing { top: 0 } ul :global(li).odd:not(.x) { margin: calc(1px + 2em); }
  @media (min-width: 10px) { li { animation: spin 1s; } } @keyframes spin { to { opacity: 0 } }
</style>`;
  for (const generate of ["client", "server"]) {
    const { js, css, warnings } = compile(source, { filename: "App.svelte", generate, cssHash: () => "svelte-x" });
    show(generate, js.code);
    show("css", css.code);
    show("map", js.map.mappings);
    show("warnings", warnings.map((w) => [w.code, w.message, w.start]));
  }
  show("legacy", compile(`<script>export let a = 1; $: b = a * 2; let c; $: if (b > 2) c = b;</script><button on:click={() => a++}>{a}{b}{c}</button><slot name="s" {a}/>`, { filename: "Old.svelte" }).js.code);
  show("ast", JSON.stringify(parse(source, { modern: true })));
  for (const bad of ["{#if x}", "<div><p></div>", "<script>let a = ;</script>", "{#each a}{/each}", "<style>a { b </style>", "<script>let x = $state(); $state = 1</script>", "<p>{a b}</p>"]) try { compile(bad, { filename: "Bad.svelte" }); show("bad", "accepted"); } catch (e) { show("bad", [e.code, e.message, e.start]); }
};
