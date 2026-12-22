import * as all from './lib/star_all.mjs';
import { shared, own, sub, deep, x as renamed } from './lib/star_all.mjs';
console.log(Object.keys(all).join(), shared, own, sub.shared, deep, renamed);
console.log('clash' in all, all.default, sub === all.sub);
for (const f of ['./lib/bad_clash.mjs', './lib/bad_missing.mjs', './lib/bad_syntax.mjs', './lib/bad_cycle.mjs', './lib/bad_star_default.mjs', './lib/not_there.mjs', 'bare']) {
  try { await import(f); console.log('loaded', f); } catch (e) { console.log(f, f.includes('bad') ? e.name : e instanceof Error); }
}
