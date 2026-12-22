const { graphqlSync, graphql, buildSchema, parse, validate, print } = require("graphql");

module.exports = async function () {
  const schema = buildSchema("interface Node { id: ID! } enum Kind { A B C } type Author implements Node { id: ID! name: String! books(first: Int = 5): [Book!]! } type Book implements Node { id: ID! title: String! kind: Kind price: Float author: Author! tags: [String!]! related(first: Int = 3): [Book!] later: Int } union Item = Author | Book input Page { from: Int = 0, count: Int! } type Query { books(page: Page!): [Book!]! items: [Item!]! author(id: ID!): Author }");
  const authors = Array.from({ length: 40 }, (_, i) => ({ __typename: "Author", id: "a" + i, name: "Author " + i, books: ({ first }) => books.filter((b) => b.by === i).slice(0, first) }));
  const books = Array.from({ length: 400 }, (_, i) => ({ __typename: "Book", id: "b" + i, by: i % 40, title: "Book \"" + i + "\"", kind: "ABC"[i % 3], price: i / 4, author: () => authors[i % 40], tags: ["x" + (i % 5), "y"], related: ({ first }) => books.slice(i, i + first), later: async () => i }));
  const rootValue = { books: ({ page }) => books.slice(page.from, page.from + page.count), items: () => [...authors, ...books], author: ({ id }) => authors[id.slice(1)] };
  const source = "query Q($p: Page!) { books(page: $p) { ...B author { id name books(first: 3) { ...B } } related { ...B } } items { __typename ... on Node { id } ... on Book { title tags } ... on Author { name } } } fragment B on Book { id title kind price tags }";
  for (let from = 0; from < 300; from += 100) show("page", graphqlSync({ schema, source, rootValue, variableValues: { p: { from, count: 100 } } }));
  show("async", await graphql({ schema, source: "{ books(page: { count: 400 }) { id later author { name } } }", rootValue }));
  const wide = "query W { " + Array.from({ length: 250 }, (_, i) => `u${i}: author(id: "a${i % 40}") { ...F books(first: ${i % 4}) { id title } }`).join("\n") + " } fragment F on Author { id name }";
  const ast = parse(wide);
  show("validate", validate(schema, ast).length);
  show("print", print(ast));
};
