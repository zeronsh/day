const { graphqlSync, graphql, buildSchema, parse, print, validate, introspectionFromSchema, printSchema, buildClientSchema, lexicographicSortSchema, GraphQLScalarType, visit } = require("graphql");

module.exports = async function () {
  const sdl = `
    "A date" scalar Date
    interface Node { id: ID! }
    enum Role { ADMIN USER GUEST }
    type User implements Node { id: ID! name(upper: Boolean = false): String! role: Role friends(first: Int = 3): [User!]! posts: [Post] born: Date }
    type Post implements Node { id: ID! title: String author: User! tags: [String!] broken: Int! }
    union Hit = User | Post
    input Filter { role: Role = USER, ids: [ID!], nested: Filter }
    type Query { user(id: ID!): User users(filter: Filter, limit: Int = 5): [User] search(text: String!): [Hit!]! echo(f: Filter): String later: String }
    type Mutation { rename(id: ID!, name: String!): User }
  `;
  const schema = buildSchema(sdl);
  schema.getType("Date").serialize = (d) => d.toISOString();
  const users = Array.from({ length: 200 }, (_, i) => ({ __typename: "User", id: i, n: "user" + i, role: ["ADMIN", "USER", "GUEST"][i % 3], born: new Date(i * 864e5), name({ upper }) { return upper ? this.n.toUpperCase() : this.n; }, friends({ first }) { return users.slice(i + 1, i + 1 + first); }, posts() { return [{ __typename: "Post", id: "p" + i, title: "t" + i, author: this, tags: ["x"], broken: null }]; } }));
  const rootValue = {
    user: ({ id }) => users[id], users: ({ filter, limit }) => users.filter((u) => !filter || u.role === filter.role).slice(0, limit),
    search: ({ text }) => [...users.filter((u) => u.n.endsWith(text)), users[1].posts()[0]], echo: ({ f }) => JSON.stringify(f), later: async () => { await null; return "done"; },
    rename({ id, name }) { users[id].n = name; return users[id]; },
  };
  const run = (source, variableValues) => graphqlSync({ schema, source, rootValue, variableValues });
  show("query", run("{ user(id: 3) { id name(upper: true) role born friends(first: 2) { name posts { title author { id } } } } }"));
  show("many", run("query Q($n: Int!, $f: Filter) { users(limit: $n, filter: $f) { ...U friends { ...U friends { ...U } } } } fragment U on User { id name role }", { n: 60, f: { role: "GUEST" } }));
  show("union", run("{ search(text: \"7\") { __typename ... on User { name } ... on Post { title } ... on Node { id } } }"));
  show("skip", run("query($y: Boolean!) { a: user(id: 1) @include(if: $y) { id } b: user(id: 2) @skip(if: $y) { id } echo(f: { ids: [1, 2], nested: { role: ADMIN } }) }", { y: true }));
  show("mutation", run("mutation { rename(id: 5, name: \"zed\") { name } }"));
  show("null error", run("{ user(id: 1) { posts { broken } } }"));
  for (const bad of ["{ user { id } }", "{ user(id: 1) { nope } }", "{ user(id: 1", "query($x: Int) { users(limit: $y) { id } }", "{ users(filter: { role: NOPE }) { id } }", "fragment A on User { ...A } { user(id: 1) { ...A } }"]) show("bad", run(bad));
  show("variables", run("query($n: Int!) { users(limit: $n) { id } }", { n: "x" }));
  show("async", await graphql({ schema, source: "{ later user(id: 9) { name } }", rootValue }));
  show("schema", printSchema(lexicographicSortSchema(schema)));
  const wide = "query W { " + Array.from({ length: 150 }, (_, i) => `u${i}: user(id: ${i}) { ...F friends(first: 2) { ...F } }`).join(" ") + " } fragment F on User { id name role posts { title } }";
  const ast = parse(wide);
  show("validate", validate(schema, ast).length);
  show("print", print(visit(ast, { Field: { enter: (n) => (n.name.value === "posts" ? null : undefined) }, Name: (n) => ({ ...n, value: n.value + "_" }) })));
  show("wide", run(wide));
  const intro = introspectionFromSchema(schema);
  show("introspection", intro);
  show("client", printSchema(buildClientSchema(intro)));
};
