import { log } from './log.mjs'; import './a.mjs'; import './b.mjs'; import './d_cycle.mjs'; log.push('d1'); await 0; log.push('d2');
