const { Parser: MySQL } = require("node-sql-parser/build/mysql.js");
const { Parser: Postgres } = require("node-sql-parser/build/postgresql.js");

const queries = [
  "SELECT a.id, b.name AS n, COUNT(*) c, CASE WHEN a.x > 5 THEN 'hi' ELSE NULL END FROM t1 a LEFT JOIN t2 b ON a.id = b.aid AND b.k IN (1, 2, 3) WHERE a.d BETWEEN '2020-01-01' AND '2020-12-31' OR NOT (a.z LIKE '%q%') GROUP BY a.id, b.name HAVING COUNT(*) > 2 ORDER BY c DESC, n LIMIT 10 OFFSET 5",
  "WITH q AS (SELECT * FROM big WHERE v * 2 + 1 = 7) SELECT DISTINCT q.id FROM q INNER JOIN (SELECT id, MAX(w) m FROM r GROUP BY id) s ON s.id = q.id UNION ALL SELECT 1",
  "INSERT INTO users (id, name) VALUES (1, 'a''b'), (2, 'c')", "UPDATE users SET name = CONCAT(name, 'x'), n = n + 1 WHERE id = 5", "DELETE FROM users WHERE id IN (SELECT uid FROM old)",
  "CREATE TABLE t (id INT PRIMARY KEY, name VARCHAR(20) NOT NULL DEFAULT 'x')",
];

module.exports = function () {
  for (const [name, P, database] of [["mysql", MySQL, "MySQL"], ["postgres", Postgres, "Postgresql"]]) {
    const parser = new P();
    let size = 0;
    for (let i = 0; i < 12; i++) for (const q of queries) {
      const ast = parser.astify(q, { database });
      if (i === 0) { show(name, ast); show(name + " sql", parser.sqlify(ast, { database })); }
      size += JSON.stringify(ast).length;
    }
    show("size", size);
    show("tables", parser.tableList(queries[1], { database }));
    show("columns", parser.columnList(queries[0], { database }));
    for (const bad of ["SELECT FROM WHERE", "SELEC 1", "SELECT (1"]) try { parser.astify(bad, { database }); show("accepted", bad); } catch (e) { show("error", [e.name, e.message, e.location]); }
  }
};
