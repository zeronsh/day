export let count = 0;
export function increment() { return ++count; }
export const step = 1;
export var late = 'initial';
export { count as total, increment as default };
export function setLate(v) { late = v; }
export class Box { constructor(v) { this.v = v; } get() { return this.v; } }
