import { valueA, hoisted, fromA } from './cycle_a.mjs';
import * as ns from './cycle_a.mjs';
export const seen = [hoisted(), typeof fromA];
for (const f of [() => valueA, () => ns.valueA, () => typeof valueA, () => Object.keys(ns), () => fromA(), () => ns.log]) {
  try { seen.push(String(f())); } catch (e) { seen.push(e.constructor.name); }
}
export const valueB = 'B';
export function callA() { return valueA + ns.valueA; }
