export function slow() { return WAITED * 2; }
const before = (() => { try { return slow(); } catch (e) { return e.name; } })();
await null;
export const WAITED = before.length;
