import { Rng } from "./rng.mjs";
import { PRELUDE } from "./common.mjs";
import { focused } from "./lang.mjs";
import { patterns } from "./patterns.mjs";
import { arrays, buffers, globals, ic } from "./objects.mjs";
import { async, gc, iterators, syntax } from "./protocols.mjs";
import { edges } from "./edges.mjs";
import { builtins } from "./builtins.mjs";
import { early } from "./early.mjs";
import { order } from "./order.mjs";
import { members } from "./members.mjs";
import { modules } from "./modules.mjs";
import { scopes } from "./scopes.mjs";
import { sites } from "./sites.mjs";
import { arith, dates, json, numbers, regexp, strings } from "./values.mjs";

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
};

export function generate(profile, seed) {
  const body = PROFILES[profile](new Rng(`${profile}:${seed}`));
  if (body.includes(PRELUDE)) return body + "\n";
  const strict = body.startsWith(`"use strict";`) ? `"use strict";\n` : "";
  return strict + PRELUDE + body.slice(strict.length) + "\n";
}
