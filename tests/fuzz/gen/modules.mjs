import { PRELUDE } from "./common.mjs";

const VALUES = ["1", "2.5", "'s'", "null", "undefined", "[1, 2]", "{ x: 1 }", "-0", "1n", "() => 7", "Symbol.iterator", "2147483647"];

export function modules(r) {
  const files = r.range(2, 4), names = Array.from({ length: files }, (_, i) => (i ? `m${i}.mjs` : "main.mjs"));
  const plan = names.map((_, i) => r.list(r.range(2, 6), (j) => ({ name: `${"abcd"[i]}${j}`, kind: r.pick(["let", "let", "const", "var", "function", "class", "function*", "async function"]), value: r.pick(VALUES) })));
  const text = names.map((file, i) => {
    const head = [`import "./prelude.mjs";`], body = [`LOG.push("${file}");`], local = plan[i], seen = [];
    for (const [j, other] of names.entries()) {
      if (j <= i && !r.chance(0.35)) continue;
      if (!r.chance(0.85)) continue;
      const ns = `n${i}${j}`;
      const picked = r.some(plan[j], 0.6);
      head.push(r.pick([
        () => { seen.push(...picked.map((p) => ({ ...p, from: j }))); return i === j ? `import { ${picked.map((p) => `${p.name} as s${p.name}`).join(", ")} } from "./${other}";` : `import { ${picked.map((p) => p.name).join(", ")} } from "./${other}";`; },
        () => { seen.push({ name: ns, ns: true, from: j }); return `import * as ${ns} from "./${other}";`; },
        () => { seen.push({ name: `d${j}`, from: j }, { name: ns, ns: true, from: j }); return `import d${j}, * as ${ns} from "./${other}";`; },
        () => (i === j ? `import "./${other}";` : `export * from "./${other}";`),
        () => (i === j ? "" : `export * as e${i}${j} from "./${other}";`),
        () => (i === j || !picked.length ? "" : `export { ${picked[0].name} as r${i}${picked[0].name} } from "./${other}"; import "./${other}";`),
      ])());
    }
    if (seen.some((s) => s.from === i)) for (const s of seen) if (s.from === i && !s.ns && s.name[0] !== "d") s.name = "s" + s.name;
    const own = (n) => ({ let: 1, var: 1 })[n.kind] && !seen.includes(n);
    const say = (e) => `LOG.push(S(T(() => ${e}), 1));`;
    for (const p of local) {
      const how = r.chance(0.8);
      body.push(({ let: `${how ? "export " : ""}let ${p.name}${r.chance(0.9) ? ` = ${p.value}` : ""};`, var: `${how ? "export " : ""}var ${p.name} = ${p.value};`, const: `${how ? "export " : ""}const ${p.name} = ${p.value};`, function: `${how ? "export " : ""}function ${p.name}(q) { return [q, typeof ${r.pick(local).name}]; }`, "function*": `${how ? "export " : ""}function* ${p.name}(q) { yield q; yield typeof ${r.pick(local).name}; }`, "async function": `${how ? "export " : ""}async function ${p.name}(q) { return q; }`, class: `${how ? "export " : ""}class ${p.name} { static s = typeof this; f = 1; }` })[p.kind]);
      if (!how) body.push(`export { ${p.name}${r.chance(0.1) ? `, ${p.name} as "string name ${p.name}"` : ""} };`);
      if (r.chance(0.5) && own(p)) body.push(`export function set_${p.name}(v) { ${p.name} = v; return ${p.name}; }`, `export const get_${p.name} = () => ${p.name};`);
    }
    body.push(r.pick([`export default ${r.pick(VALUES.filter((v) => v[0] !== "{"))};`, `export default function () { return ${r.pick(local).name}; }`, `export default class { static x = 1; }`, `export { ${r.pick(local).name} as default };`, `export default async (q) => q;`]));
    const any = () => r.pick([...local, ...seen]).name;
    const acts = r.list(r.range(3, 9), () => r.pick([
      () => say(any()), () => say(any()), () => say(`typeof ${any()}`), () => say(`${any()}(1)`), () => say(`(${any()} = 5)`), () => say(`(${any()} += 1)`), () => say(`${any()}++`), () => { const free = [...local, ...seen].filter((p) => p.kind !== "const"); return free.length ? say(`[${r.pick(free).name}, ${r.pick(free).name}] = [1, 2]`) : ""; },
      () => { const p = r.pick(local); return own(p) ? `for (let i = 0; i < 12; i++) ${p.name} = i % 5 ? i : "v" + i; ${say(p.name)}` : say(p.name); },
      () => { const p = r.pick(local); return own(p) ? `const f_${p.name}_${r.int(1e6)} = (() => { ${p.name} = [${p.name}]; return () => ${p.name}; })(); ${say(p.name)}` : say(p.name); },
      () => { const s = seen.filter((q) => q.ns); if (!s.length) return say("this"); const n = r.pick(s), p = r.pick(plan[n.from]).name; return r.pick([() => say(n.name), () => say(`Object.keys(${n.name})`), () => say(`${n.name}.${p}`), () => say(`(${n.name}.${p} = 1)`), () => say(`delete ${n.name}.${p}`), () => say(`delete ${n.name}.nope`), () => say(`"${p}" in ${n.name}`), () => say(`Reflect.ownKeys(${n.name}).length`), () => say(`${n.name}.default`), () => say(`Object.getOwnPropertyDescriptor(${n.name}, "${p}")`), () => say(`Object.freeze(${n.name})`), () => say(`${n.name}.set_${p}?.(${r.pick(VALUES)})`), () => say(`[${n.name}.get_${p}?.(), ${n.name}.${p}]`), () => say(`{ ...${n.name} }`.replace(/^/, "(").replace(/$/, ")")), () => `for (const k in ${n.name}) { LOG.push(k); if (LOG.length > 60) break; }`, () => say(`Object.isExtensible(${n.name})`), () => `for (let i = 0; i < 5; i++) ${say(`${n.name}.${p}`)}`, () => say(`eval("${n.name}.${p}")`)])(); },
      () => say(`eval("typeof ${any()}")`), () => say(`eval("${any()}")`),
      () => say("typeof import.meta"), () => say("Object.getPrototypeOf(import.meta)"), () => say("import.meta === import.meta"), () => say("[typeof this, typeof arguments]"), () => say("typeof import.meta.url"),
      () => `LOG.push(S(await ${r.pick(["1", "null", "Promise.resolve('p')", "Promise.reject(4).catch((e) => e)", "(async () => 6)()"])}));`,
      () => i ? say("this") : `try { const q = await import(${r.pick([`"./${r.pick(names.slice(1))}"`, `"./${r.pick(names.slice(1))}"`, `"./missing.mjs"`, `{ toString() { throw 'spec'; } }`, `"./bad.mjs"`, `"./throws.mjs"`])}); LOG.push(S(Object.keys(q))); } catch (e) { LOG.push(typeof e === "string" ? e : e instanceof SyntaxError || e instanceof ReferenceError ? e.name : "failed"); }`,
      () => `await (async () => { for await (const q of [${any()}, 2]) LOG.push(typeof q); })();`,
      () => `{ using q = { [Symbol.dispose]() { LOG.push("disposed"); } }; LOG.push("in"); }`,
    ])());
    if (i) acts.splice(r.range(1, 3));
    const early = r.chance(0.3) && !/=|\+\+/.test(acts[0]) ? acts.splice(0, 1) : [];
    return `### ${file}\n${[...head.filter(Boolean), ...body.slice(0, 1), ...early, ...body.slice(1), ...acts].join("\n")}`;
  });
  text[0] += `\nfor (const l of LOG) print(l);`;
  text.push(`### bad.mjs\nexport let x = ;`, `### throws.mjs\nLOG.push("throwing"); throw "module";`);
  return `### prelude.mjs\n${PRELUDE}Object.assign(globalThis, { S, T, E, LOG: [] });\nglobalThis.print ??= console.log;\n${text.join("\n")}`;
}
