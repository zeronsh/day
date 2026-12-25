import { Rng } from "./rng.mjs";
import { PRELUDE } from "./common.mjs";
import { focused } from "./lang.mjs";
import { patterns } from "./patterns.mjs";
import { arrays, buffers, globals, ic } from "./objects.mjs";
import { async, gc, iterators, syntax } from "./protocols.mjs";
import { edges } from "./edges.mjs";
import { bigints } from "./bigints.mjs";
import { builtins } from "./builtins.mjs";
import { charsets } from "./charsets.mjs";
import { closing } from "./closing.mjs";
import { copies } from "./copies.mjs";
import { counted } from "./counted.mjs";
import { early } from "./early.mjs";
import { paths } from "./paths.mjs";
import { literals } from "./literals.mjs";
import { matches } from "./matches.mjs";
import { order } from "./order.mjs";
import { members } from "./members.mjs";
import { modules } from "./modules.mjs";
import { scopes } from "./scopes.mjs";
import { sets } from "./sets.mjs";
import { sites } from "./sites.mjs";
import { steps } from "./steps.mjs";
import { arith, dates, json, numbers, regexp, strings } from "./values.mjs";

const DEAD = `if (NEVER) { ${"ZZ = ZZ + NEVER; ".repeat(9000)}}`;
const BLOCK = /^\s*(\w+: )?((async )?function\*?|for|if|while|do|try|\}? ?(catch|finally|else)|P\(.*=>) ?.*\{$/;

function long(r) {
  const lines = PROFILES[r.pick(["mixed", "capture", "control", "calls", "gens"])](r).split("\n");
  const at = new Set(r.some(lines.flatMap((line, i) => (BLOCK.test(line) ? [i] : [])), 0.05).slice(0, 5));
  return ["var NEVER = 0, ZZ = 0;", ...lines.flatMap((line, i) => (at.has(i) ? [line, DEAD] : [line]))].join("\n");
}

export const PROFILES = {
  mixed: focused("mixed"),
  capture: focused("capture"),
  control: focused("control"),
  calls: focused("calls"),
  classes: focused("classes"),
  gens: focused("gens"),
  ic,
  globals,
  arrays,
  buffers,
  arith,
  numbers,
  strings,
  regexp,
  patterns,
  json,
  dates,
  iterators,
  async,
  gc,
  syntax,
  sites,
  edges,
  modules,
  scopes,
  members,
  early,
  order,
  builtins,
  counted,
  paths,
  matches,
  charsets,
  bigints,
  closing,
  copies,
  literals,
  sets,
  steps,
  long,
};

export function generate(profile, seed) {
  const body = PROFILES[profile](new Rng(`${profile}:${seed}`));
  if (body.includes(PRELUDE)) return body + "\n";
  const strict = body.startsWith(`"use strict";`) ? `"use strict";\n` : "";
  return strict + PRELUDE + body.slice(strict.length) + "\n";
}
