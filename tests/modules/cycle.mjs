import { fromA, readB } from './lib/cycle_a.mjs';
import * as a from './lib/cycle_a.mjs';
console.log(fromA(), readB(), a.log.join());
