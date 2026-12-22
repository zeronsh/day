const { Parser } = require("node-sql-parser/build/postgresql.js");

module.exports = function () {
  const parser = new Parser(), columns = Array.from({ length: 40 }, (_, i) => `t${i % 4}.col_${i} AS c${i}`).join(", ");
  let size = 0;
  for (let i = 0; i < 12; i++) {
    const sql = `WITH recent AS (SELECT id, max(ts) AS last FROM log WHERE ts > '2024-01-0${i % 9 + 1}' GROUP BY id) SELECT ${columns}, CASE WHEN t0.x > ${i} THEN 'hi' WHEN t0.y IS NULL THEN 'none' ELSE lower(t1.name) END AS label FROM t0 INNER JOIN t1 ON t0.id = t1.id LEFT JOIN t2 ON t2.ref = t1.id AND t2.k IN (${Array.from({ length: 30 }, (_, j) => i * j).join(", ")}) LEFT JOIN t3 ON t3.id = t2.id WHERE (t0.a BETWEEN 1 AND ${i + 5} OR t1.b LIKE '%q${i}%') AND NOT (t2.c = ${i} * 2 + 1) AND t0.id IN (SELECT id FROM recent) GROUP BY t0.id, t1.name HAVING count(*) > ${i} ORDER BY label DESC, t0.id LIMIT 50`;
    const ast = parser.astify(sql, { database: "Postgresql" }), text = parser.sqlify(ast, { database: "Postgresql" });
    size += JSON.stringify(ast).length;
    if (i % 4 === 0) { show("ast", ast); show("sql", text); show("tables", parser.tableList(sql, { database: "Postgresql" })); }
  }
  show("size", size);
};
