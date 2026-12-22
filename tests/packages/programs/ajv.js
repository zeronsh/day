const Ajv = require("ajv").default;

module.exports = function () {
  const ajv = new Ajv({ allErrors: true, useDefaults: true, coerceTypes: true });
  ajv.addSchema({ $id: "http://x/defs.json", definitions: { positive: { type: "integer", minimum: 1 }, name: { type: "string", pattern: "^[A-Z][a-z]*$", maxLength: 8 } } });
  ajv.addFormat("even-length", (s) => s.length % 2 === 0);
  ajv.addKeyword({ keyword: "divisibleBy", type: "number", compile: (n) => (v) => v % n === 0 });
  const schema = { $id: "http://x/order.json", type: "object", required: ["id", "items"], additionalProperties: false, properties: { id: { $ref: "defs.json#/definitions/positive" }, customer: { $ref: "defs.json#/definitions/name" }, note: { type: "string", format: "even-length", default: "none" }, items: { type: "array", minItems: 1, uniqueItems: true, items: { type: "object", properties: { sku: { enum: ["a", "b", "c"] }, qty: { type: "number", exclusiveMinimum: 0, divisibleBy: 0.5 }, price: { oneOf: [{ type: "number" }, { type: "object", properties: { v: { type: "number" } }, required: ["v"] }] } }, required: ["sku"] } }, tree: { $ref: "#/definitions/tree" } }, patternProperties: { "^x-": { type: ["string", "null"] } }, if: { properties: { id: { maximum: 10 } } }, then: { required: ["customer"] }, definitions: { tree: { type: "object", properties: { kids: { type: "array", items: { $ref: "#/definitions/tree" } } } } } };
  const validate = ajv.compile(schema);
  let good = 0;
  const errors = {};
  for (let i = 0; i < 20000; i++) {
    const data = { id: i % 50, customer: i % 4 ? "Bob" : "bob", items: [{ sku: "abcd"[i % 4], qty: i % 7 ? "1.5" : -1, price: i % 3 ? 5 : { v: 1 } }, { sku: "a" }], "x-k": i % 5 ? null : "s", ...(i % 9 ? {} : { bad: 1 }), tree: { kids: [{ kids: [{}] }, i % 11 ? {} : 5] } };
    if (validate(data)) good++;
    else for (const e of validate.errors) { const k = e.instancePath + " " + e.keyword + " " + e.message; errors[k] = (errors[k] || 0) + 1; }
  }
  show("good", good);
  show("errors", errors);
  validate({ items: [] });
  show("text", ajv.errorsText(validate.errors));
  for (let i = 0; i < 25; i++) show("compile", ajv.compile({ ...schema, $id: "http://x/s" + i + ".json" })({ id: 1, items: [{ sku: "a" }] }));
  for (const bad of [{ type: "nope" }, { minimum: "x" }, { $ref: "#/missing" }]) try { ajv.compile(bad); } catch (e) { show("error", e.message); }
};
