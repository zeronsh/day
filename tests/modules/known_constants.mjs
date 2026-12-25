import { early, LIVE, turn, SHARED, shared, late, reachBack, ONCE_MORE, waited, WAITED } from "./lib/known_first.mjs";
import * as all from "./lib/known_first.mjs";
import CHOSEN, { TABLE, REDIRECTED } from "./lib/known_second.mjs";
import { default as OTHER } from "./lib/known_third.mjs";

const seen = [];
const tried = (f) => { try { return f(); } catch (e) { return e.name; } };
const note = (...x) => seen.push(x.map(String).join(" "));
export const HERE = 12, NAME = "wide", NOTHING = undefined, OFF = false, BIG = 7n, MINUS = -0;
const PAIR = [1, 2], { LEFT, RIGHT = HERE } = { LEFT: 3 };
let count = 1;
export let open = 5;

function imported() { return [LIVE, SHARED * 2, ONCE_MORE + 1, WAITED, CHOSEN, REDIRECTED, OTHER, TABLE.size, all.SHARED].map(String); }
function own() { return [HERE + 1, NAME.length, NOTHING, OFF ? 1 : 2, BIG + 1n, 1 / MINUS, PAIR[1], LEFT, RIGHT, count, open].map(String); }
function writes() { return [() => { SHARED = 1; }, () => { SHARED++; }, () => { HERE = 1; }, () => { HERE += 1; }, () => { [HERE] = [1]; }, () => { all.SHARED = 1; }].map(tried); }
function shadows(SHARED) { const HERE = SHARED + 1; { const NAME = HERE + 1; return [SHARED, HERE, NAME, (() => HERE * NAME)()]; } }
function evals() { return [eval("HERE + SHARED"), eval("var HERE = 3; HERE"), HERE]; }
function* counts() { yield HERE; yield SHARED; yield LIVE; }
async function awaits() { const a = HERE; await null; return a + SHARED + ONCE_MORE; }
class Shape { side = HERE; static of() { return new Shape().side + SHARED; } get area() { return this.side * SHARED; } }
const nested = () => () => { const inner = (x) => x * HERE + SHARED; return [1, 2].map(inner); };
function repeated(n) { let sum = 0; for (let i = 0; i < n; i++) sum += i % SHARED === 0 ? HERE : 1; return sum; }

note("early", early);
note("reach", reachBack());
note("imported", imported());
note("own", own());
turn(9); count = 2; open = 6;
note("imported", imported());
note("own", own());
note("writes", writes());
note("shadows", shadows(4));
note("evals", evals());
note("counts", [...counts()]);
note("shape", Shape.of(), new Shape().area);
note("nested", nested()());
note("repeated", repeated(100));
note("shared", shared(), late());
note("waited", waited());
note("typeof", (() => typeof SHARED + typeof LATER_ON)());
note("later", tried(() => LATER), tried(() => typeof LATER));
const LATER = 3;
note("later", LATER, (() => LATER + 1)());
note("awaits", await awaits());
console.log(seen.join("\n"));
