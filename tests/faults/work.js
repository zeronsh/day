const steps = {
  bigint_multiply: () => { const a = 3n ** 40000n, b = 7n ** 30000n; return (a * b * a) % 1000000007n; },
  bigint_divide: () => (5n ** 60000n) / (3n ** 30000n) % 1000003n,
  bigint_print: () => { const s = (7n ** 50000n).toString(); return s.length + s.slice(0, 5) + s.slice(-5); },
  bigint_parse: () => BigInt('9'.repeat(30000)) % 1000003n,
  bigint_compare: () => [BigInt('8'.repeat(3000)) < '9'.repeat(3000), 5n == '5', BigInt('7'.repeat(3000)) == '7'.repeat(3000)].join(),
  parse_int: () => parseInt('123456789'.repeat(60), 11),
  parse_float: () => parseFloat('1.5' + '\u0436'.repeat(2000)) + parseFloat('2.5'),
  date_text: () => String(Date.parse('1 Jan 2020 (' + '\u0436'.repeat(3000) + ') 00:00 GMT')),
  json_wide: () => { const s = JSON.stringify([...Array(3000)].map((_, i) => ({ i, t: i % 7 ? 'x' + i : '\u0436' + i }))); return s.length + ' ' + JSON.parse(s).length; },
  json_pretty: () => JSON.stringify([...Array(2000)].map((_, i) => ({ i, a: [i, [i]] })), null, '\t\t').length,
  json_long: () => JSON.stringify({ a: '"'.repeat(400000), b: 'y'.repeat(300000), toJSON() { return { ...this, toJSON: undefined }; } }).length,
  json_revive: () => { let n = 0; JSON.parse(JSON.stringify([...Array(3000)].map((_, i) => ({ i }))), function (k, v, c) { if (c.source) n += +c.source; return v; }); return n; },
  json_numbers: () => JSON.parse('["\u0436", ' + '1.' + '123456789'.repeat(20) + ']')[1],
  regexp_backtrack: () => /^(?:(a+)b?)*c$/.test('ab'.repeat(5000) + 'd') + ' ' + /(?:a|ab)(?:c|bcd)*$/.exec('abcd'.repeat(20000)).index,
  regexp_programs: () => { let n = 0; for (let i = 0; i < 200; i++) n += new RegExp('(?<n' + i + '>[a-z]{' + (i % 9 + 1) + '}|\\p{L}+' + i + ')', i % 2 ? 'u' : 'gi').exec('helloworldly\u0436' + i).index + 1; return n; },
  regexp_sets: () => /[\p{L}--[a-z]]+/v.exec('abcABC\u0436')[0] + /\u0131|K/iu.exec('\u212a').index,
  strings_build: () => { let s = ''; for (let i = 0; i < 60000; i++) s += String.fromCharCode(97 + i % 26); let h = 0; for (let i = 0; i < s.length; i += 7) h = h * 31 + s.charCodeAt(i) | 0; return h; },
  strings_large: () => { let s = 'ab'; while (s.length < 3e6) s += s; return s.length + s.replaceAll('ab', 'c').length + s.split('a').length + s.toUpperCase().indexOf('Z'); },
  normalize: () => 'e\u0301\u1e9b\u0323'.repeat(3000).normalize('NFKC').length + '\ufdfa'.repeat(500).normalize('NFKD').length,
  lower_sigma: () => '\u039f\u0394\u03a5\u03a3\u03a3\u0395\u03a5\u03a3'.toLowerCase() + '\u00df'.repeat(9).toUpperCase(),
  atoms: () => { const o = {}; for (let i = 0; i < 12000; i++) o['key_' + i * 7] = i; let n = 0; for (const k in o) n += o[k]; return n + Object.keys(o).length; },
  shapes: () => { let n = 0; for (let i = 0; i < 400; i++) { const p = { ['m' + i]: i }, o = Object.create(p); o['a' + i] = 1; o.b = 2; n += o['m' + i] + o.b; } for (let i = 0; i < 700; i++) { class A { x = i } n += new A().x; } return n; },
  arrays: () => { const a = []; for (let i = 0; i < 300000; i++) a.push(i * 1.5); a.sort((x, y) => y - x); const b = a.map(x => x | 0).filter(x => x & 1); return a.length + b.length + a.concat(b).reverse()[0]; },
  sparse: () => { const a = []; for (let i = 0; i < 3000; i++) a[i * 1000] = i; let n = 0; a.forEach(v => n += v); return n; },
  sort_strings: () => [...Array(20000)].map((_, i) => 'k' + (i * 7919) % 20011).sort()[777],
  maps: () => { const m = new Map, s = new Set; for (let i = 0; i < 40000; i++) { m.set(i, { i }); s.add('v' + i); } let n = 0; for (const [k, v] of m) n += v.i - k; for (const x of s) n++; return n + m.size; },
  weak: () => { const w = new WeakMap, keys = []; for (let i = 0; i < 20000; i++) { const k = {}; w.set(k, { k, i }); if (i % 3 === 0) keys.push(k); new WeakRef(k); } let n = 0; for (const k of keys) n += w.get(k).i; return n; },
  finalizers: () => { const r = new FinalizationRegistry(() => {}); for (let i = 0; i < 5000; i++) r.register({}, i, { t: i }); return 'registered'; },
  buffers: () => { const b = new ArrayBuffer(10, { maxByteLength: 1 << 20 }); b.resize(1 << 19); const t = new Uint8Array(b).fill(3); const s = new SharedArrayBuffer(3 << 20, { maxByteLength: 5 << 20 }); s.grow(4 << 20); new Int32Array(s)[1000] = 5; return t.length + new Int32Array(s)[1000] + new Float64Array(3e5).fill(1.5).toSorted().reduce((a, x) => a + x, 0) + structured(b); },
  shared_wait: () => { const s = new Int32Array(new SharedArrayBuffer(8)); const w = Atomics.waitAsync(s, 0, 0, 1000); const n = Atomics.notify(s, 0); return w.async + ' ' + n; },
  functions: () => { let n = 0; for (let i = 0; i < 300; i++) n += new Function('a', 'b', 'return a * b + ' + i)(i, 2) + (0, eval)('(() => { const q = ' + i + '; return q })()'); return n; },
  direct_eval: () => { let x = 5, n = 0; for (let i = 0; i < 100; i++) n += eval('let y' + i + ' = x + i; (() => y' + i + ' + x)()'); return n; },
  large_source: () => { let s = 'var t = 0;'; for (let i = 0; i < 4000; i++) s += 't += (function f' + i + '(a) { let b = a + ' + i + '; return b > 3 ? [b, ' + i + '.5][0] : 0 })(' + i + ');\n'; return new Function(s + 'return t')(); },
  syntax_errors: () => { let n = 0; for (const t of ['let a; let a', 'x = {', '/(/', 'a =>', '"\\u{110000}"']) try { new Function(t); } catch (e) { if (!(e instanceof SyntaxError)) throw e; n++; } return n; },
  generators: () => { function* g(n) { if (n) { yield n; yield* g(n - 1); } } let n = 0; for (const x of g(300)) n += x; return n; },
  destructure: () => { const f = (...a) => a.length; let n = 0; for (let i = 1; i < 60; i++) n += f(...Array(i * 100), ...'spread'); return n; },
  errors: () => { let n = 0; function deep(k) { if (!k) throw new Error('deep'); deep(k - 1); } for (let i = 0; i < 50; i++) try { deep(60); } catch (e) { n += e.stack.split('\n').length; } return n; },
  recursion: () => { let n = 0; const f = () => { n++; f(); }; try { f(); } catch (e) { if (!(e instanceof RangeError)) throw e; } return n > 1000; },
  console: () => { const deep = { a: { b: { c: { d: 1 } } }, m: new Map([[{ k: 1 }, new Set([1, 'two'])]]), l: [...Array(150).keys()], f() {}, e: new RangeError('shown').name, d: new Date(0), s: 'it\'s "quoted"\n' }; console.log(deep); console.log('%s is %d and %o%%', 'text', 42, { x: [1] }, 'rest', '\u0436'.repeat(3000).length); return 'logged'; },
  proxies: () => { const p = new Proxy({}, { ownKeys: () => [...Array(500)].map((_, i) => 'k' + i), getOwnPropertyDescriptor: () => ({ value: 1, enumerable: true, configurable: true }) }); return Object.keys(p).length + Object.entries({ ...p }).length; },
};
const structured = b => b.slice(0, 100).byteLength + b.transfer().byteLength;
function step(name, body) {
  try { console.log(name, String(body())); } catch (e) {
    if (!(e instanceof RangeError)) throw e;
    console.log(name, 'RangeError', e.message);
  }
}
for (const name in steps) step(name, steps[name]);
async function later() {
  const all = await Promise.all([...Array(1500)].map(async (_, i) => { await null; if (i % 100 === 7) await Promise.reject(i).catch(() => 0); return i; }));
  let n = 0;
  for await (const x of (async function* () { for (let i = 0; i < 200; i++) yield i; })()) n += x;
  for (let i = 0; i < 40; i++) Promise.reject(new RangeError('memory: unhandled ' + i));
  return all.length + n + (await Array.fromAsync(new Set([1, 2, 3]))).length;
}
later().then(n => console.log('later', n), e => { if (!(e instanceof RangeError)) throw e; console.log('later', 'RangeError', e.message); });
