import { reads, again } from "./known_second.mjs";
import { slow, WAITED as W } from "./known_waits.mjs";
export const early = [again(), reads()];
export let LIVE = 1;
export const SHARED = 64;
export function turn(x) { LIVE = x; }
export function shared() { return SHARED + LIVE; }
export function late() { return again() + "," + reads(); }
export function reachBack() { return reads() + W; }
export function waited() { return slow() + W; }
export { SHARED as ONCE_MORE };
export * from "./known_waits.mjs";
