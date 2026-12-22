const { z } = require("zod");

module.exports = function () {
  const address = z.object({ street: z.string().min(3), zip: z.string().regex(/^\d{5}$/), geo: z.tuple([z.number(), z.number()]).optional() }).strict();
  const user = z.object({ id: z.number().int().positive(), email: z.string().email(), role: z.enum(["admin", "user"]).default("user"), born: z.coerce.date(), tags: z.array(z.string().trim().toLowerCase()).max(3), address, extra: z.record(z.union([z.string(), z.number(), z.null()])).optional(),
    contact: z.discriminatedUnion("kind", [z.object({ kind: z.literal("phone"), n: z.string() }), z.object({ kind: z.literal("mail"), box: z.number() })]) }).refine((u) => u.id !== 13, { message: "unlucky", path: ["id"] }).transform((u) => ({ ...u, label: `${u.id}/${u.role}` }));
  let good = 0, bad = 0;
  const issues = {};
  for (let i = 0; i < 3000; i++) {
    const r = user.safeParse({ id: i, email: i % 4 ? `u${i}@example.com` : "nope", role: i % 3 ? "admin" : undefined, born: i % 9 ? "2020-01-0" + (1 + (i % 9)) : "bad", tags: i % 6 ? [" A ", "b"] : ["1", "2", "3", "4"], address: { street: "Main " + i, zip: i % 5 ? "12345" : "1234x", geo: i % 7 ? [1, 2] : [1, "2"], ...(i % 10 ? {} : { bogus: 1 }) }, extra: { a: null, b: i % 8 ? 1 : true }, contact: i % 2 ? { kind: "phone", n: "1" } : { kind: i % 12 ? "mail" : "fax", box: 1 } });
    if (r.success) good++;
    else { bad++; for (const e of r.error.issues) { const k = e.path.join(".") + " " + e.code + " " + e.message; issues[k] = (issues[k] || 0) + 1; } }
  }
  show("counts", [good, bad]);
  show("issues", issues);
  const tree = z.lazy(() => z.object({ v: z.number(), kids: z.array(tree) }));
  const deep = (n) => ({ v: n, kids: n ? [deep(n - 1), deep(n - 1)] : [] });
  show("tree", JSON.stringify(tree.parse(deep(8))).length);
  try { user.parse({ id: 13 }); } catch (e) { show("error", e.message); show("flat", e.flatten()); show("format", e.format()); show("class", [e.name, e instanceof z.ZodError, e instanceof Error]); }
  show("misc", [z.string().datetime().safeParse("2020-01-01T00:00:00Z").success, z.string().uuid().safeParse("x").success, z.number().multipleOf(0.1).safeParse(0.3).success, z.preprocess((v) => Number(v), z.number()).parse("5"), z.string().brand("x").parse("q"), z.map(z.string(), z.number()).parse(new Map([["a", 1]])).size, z.object({ a: z.string() }).merge(z.object({ b: z.number() })).pick({ b: true }).partial().parse({}), z.bigint().parse(5n).toString()]);
};
