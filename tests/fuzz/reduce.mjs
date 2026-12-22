#!/usr/bin/env -S node --expose-internals --no-warnings
import { createRequire } from "node:module";
const acorn = createRequire(import.meta.url)("internal/deps/acorn/acorn/dist/acorn");

export const parses = (source) => {
  try {
    return acorn.parse(source, { ecmaVersion: "latest", sourceType: "script" });
  } catch {
    return null;
  }
};

const parsesBody = (source) => {
  try {
    return acorn.parse(source, { ecmaVersion: "latest", sourceType: "script", allowReturnOutsideFunction: true, allowSuperOutsideMethod: true, allowNewTarget: true, checkPrivateFields: false });
  } catch {
    return null;
  }
};

const isNode = (x) => x !== null && typeof x === "object" && typeof x.type === "string";

function edits(source, root) {
  const out = [], text = (n) => source.slice(n.start, n.end);
  const add = (start, end, replacement = "") => {
    if (end - start > replacement.length) out.push([start, end, replacement]);
  };
  const list = (items, comma) => {
    for (let size = items.length; size > 0; size = size >> 1) {
      for (let i = 0; i + size <= items.length; i += Math.max(1, size)) {
        const first = items[i], last = items[i + size - 1];
        if (!first || !last) continue;
        const next = items[i + size], prev = items[i - 1];
        if (!comma) add(first.start, last.end);
        else if (next) add(first.start, next.start);
        else if (prev) add(prev.end, last.end);
        else add(first.start, last.end);
      }
    }
  };
  const inner = (n) => (n.type === "BlockStatement" ? source.slice(n.start + 1, n.end - 1) : text(n));
  const visit = (n, parent, key) => {
    const kids = [];
    for (const k in n) {
      const v = n[k];
      if (Array.isArray(v)) {
        const items = v.filter(isNode);
        kids.push(...items.map((x) => [x, k]));
        if (items.length) list(items, !["body", "consequent", "cases", "quasis"].includes(k));
      } else if (isNode(v)) kids.push([v, k]);
    }
    if (/Statement$|^VariableDeclaration$/.test(n.type)) {
      for (const k of ["body", "consequent", "alternate", "block", "finalizer"]) if (isNode(n[k])) add(n.start, n.end, n[k].type === "BlockStatement" && /Block|Program/.test(parent?.type) ? inner(n[k]) : text(n[k]));
      if (n.type === "BlockStatement" && Array.isArray(n.body) && /Block|Program/.test(parent?.type)) add(n.start, n.end, inner(n));
      if (n.alternate) add(n.consequent.end, n.end);
      if (n.handler && n.finalizer) {
        add(n.handler.start, n.handler.end);
        add(n.handler.end, n.end);
      }
      if (n.expression) add(n.start, n.end, text(n.expression) + ";");
      for (const k of ["init", "update", "test"]) if (n.type === "ForStatement" && n[k]) add(n[k].start, n[k].end);
      if (n.type === "ReturnStatement" && n.argument) add(n.start, n.end, "return;");
    }
    if (n.type === "VariableDeclarator" && n.init) add(n.id.end, n.end);
    if (n.type === "AssignmentPattern") add(n.start, n.end, text(n.left));
    if (/ClassDeclaration|ClassExpression/.test(n.type) && n.superClass) add(n.id?.end ?? n.start + 5, n.superClass.end);
    if (/Function/.test(n.type)) {
      if (n.async) add(n.start, n.end, text(n).replace(/^async\s*/, ""));
      if (n.type === "ArrowFunctionExpression" && n.body.type === "BlockStatement" && n.body.body.length === 1 && n.body.body[0].argument) add(n.body.start, n.body.end, `(${text(n.body.body[0].argument)})`);
    }
    if (/Expression$|^Literal$|^TemplateLiteral$|^Identifier$/.test(n.type) && !["key", "property", "label", "id", "params"].includes(key) && parent?.type !== "MetaProperty") {
      for (const [c] of kids) if (/Expression$|Literal$|^Identifier$/.test(c.type)) add(n.start, n.end, text(c));
      for (const c of n.arguments ?? []) add(n.start, n.end, text(c));
      if (/^\(.*\)$/s.test(source.slice(n.start - 1, n.end + 1)) && !/Call|New|Function/.test(parent?.type)) add(n.start - 1, n.end + 1, text(n));
      if (n.end - n.start > 1) {
        add(n.start, n.end, "0");
        add(n.start, n.end, "1");
        add(n.start, n.end, "[]");
        add(n.start, n.end, "({})");
      }
      if (n.end - n.start > 9) add(n.start, n.end, "undefined");
    }
    if (n.type === "Literal" && typeof n.value === "string" && key === "arguments") {
      const body = parsesBody(n.value);
      if (body) for (const [start, end, replacement] of edits(n.value, body)) add(n.start, n.end, JSON.stringify(n.value.slice(0, start) + replacement + n.value.slice(end)));
    }
    for (const [c, k] of kids) visit(c, n, k);
  };
  visit(root, null, "");
  const seen = new Set();
  return out.sort((a, b) => b[1] - b[0] - b[2].length - (a[1] - a[0] - a[2].length)).filter((e) => {
    const k = e.join("|");
    return !seen.has(k) && seen.add(k);
  });
}

function reduceLines(source, interesting, stop, keep) {
  const head = source.slice(0, keep);
  let lines = source.slice(keep).split("\n");
  for (let size = lines.length >> 1; size > 0; size >>= 1) {
    for (let i = 0; i < lines.length && Date.now() < stop; ) {
      const rest = lines.toSpliced(i, size);
      if (lines.slice(i, i + size).every((l) => !l.startsWith("### ")) && interesting(head + rest.join("\n"))) lines = rest;
      else i += size;
    }
  }
  return head + lines.join("\n");
}

export function reduce(source, interesting, budget = 20000, keep = 0) {
  if (source.startsWith("### ")) return reduceLines(source, interesting, Date.now() + budget, keep);
  const stop = Date.now() + budget, tried = new Set([source]);
  const attempt = (candidate) => {
    if (tried.has(candidate)) return false;
    tried.add(candidate);
    return parses(candidate) !== null && interesting(candidate);
  };
  for (let progress = true; progress && Date.now() < stop; ) {
    progress = false;
    let list = edits(source, parses(source)).filter((e) => e[0] >= keep);
    for (let i = 0; i < list.length && Date.now() < stop; i++) {
      const [start, end, replacement] = list[i];
      const candidate = source.slice(0, start) + replacement + source.slice(end);
      if (attempt(candidate)) {
        source = candidate;
        progress = true;
        list = edits(source, parses(source)).filter((e) => e[0] >= keep);
        i = Math.max(-1, Math.min(i, list.length) - 4);
      }
    }
  }
  const tidy = source.replace(/^\s*;?\s*\n/gm, "");
  return tidy !== source && attempt(tidy) ? tidy : source;
}
