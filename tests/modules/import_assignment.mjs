import { late as alias } from "./import_assignment.mjs";
const attempt = (f) => { try { return f(); } catch (e) { return e.name; } };
console.log(attempt(() => { alias = 1; }), attempt(() => { [alias] = [1]; }), attempt(() => { alias += 1; }), attempt(() => alias));
export let late = 5;
console.log(attempt(() => { alias = 1; }), attempt(() => { alias += 1; }), attempt(() => alias));
