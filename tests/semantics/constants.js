"use strict";
const A = 3, B = A * 2, NAME = "nm"; class P { constructor() { this.k = B; } m() { return LATER; } }
const LIST = [1, 2, B], OBJ = { a: A, f() { return EARLY; } };
function peek() { return EARLY; }
const EARLY = 7; let n = 0;
const probe = attempt(() => LATER), LATER = 9;
function attempt(f) { try { return f(); } catch (e) { return e.name; } }
console.log(A + B, new P().k, new P().m(), LIST.join(), OBJ.f(), peek(), probe, LATER, attempt(() => { A = 4; }), NAME);
switch (B) { case A: console.log("no"); break; case 6: console.log("six"); }
