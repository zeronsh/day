import data from './lib/data.json' with { type: 'json' };
import * as ns from './lib/data.json' with { type: 'json' };
import { default as again } from './lib/data.json' with { type: 'json' };
import { url as libUrl, same } from './lib/meta.mjs';
console.log(data.name, data.list.length, data === again, ns.default === data, Object.keys(ns).join());
console.log((await import('./lib/data.json', { with: { type: 'json' } })).default === data);
console.log(import.meta === import.meta, Object.getPrototypeOf(import.meta), typeof import.meta.url, same);
console.log(import.meta.url.split('/').slice(-2).join('/'), libUrl.split('/').slice(-2).join('/'), import.meta.filename.endsWith('meta_json.mjs'));
import.meta.custom = 1;
console.log((() => import.meta.custom)());
try { await import('./lib/bad.json', { with: { type: 'json' } }); } catch (e) { console.log(e.name); }
