import { valueB, callA, seen } from './cycle_b.mjs';
export const log = [...seen];
export const valueA = 'A';
export function fromA() { return 'fromA:' + valueB; }
export function hoisted() { return 'hoisted ' + helper(); }
function helper() { return 'helper'; }
export function readB() { return callA(); }
