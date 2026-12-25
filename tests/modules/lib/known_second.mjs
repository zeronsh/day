import { SHARED, LIVE, ONCE_MORE } from "./known_first.mjs";
const LOCAL = 21;
const CHOSEN = LOCAL * 2;
export function reads() { try { return SHARED + ONCE_MORE + LOCAL; } catch (e) { return e.name + (LOCAL + 1); } }
export function again() { try { return SHARED + LIVE; } catch (e) { return typeof e.message + LOCAL; } }
export const TABLE = new Map([[LOCAL, 1]]);
export { CHOSEN as default, LOCAL as REDIRECTED };
