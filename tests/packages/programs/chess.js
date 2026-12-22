const { Chess, SQUARES } = require("chess.js");

module.exports = function () {
  const perft = (c, d) => { const m = c.moves({ verbose: false }); if (d === 1) return m.length; let n = 0; for (const x of m) { c.move(x); n += perft(c, d - 1); c.undo(); } return n; };
  show("perft", [perft(new Chess(), 2), perft(new Chess("r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1"), 2)]);
  const game = new Chess();
  let seed = 11;
  const played = [];
  while (!game.isGameOver() && played.length < 160) { const m = game.moves(); seed = (Math.imul(seed, 1103515245) + 12345) >>> 0; const x = m[(seed >>> 9) % m.length]; game.move(x); played.push(x); }
  show("game", played.join(" "));
  show("state", [game.fen(), game.isCheck(), game.isDraw(), game.turn(), game.moveNumber()]);
  show("board", game.ascii());
  game.setHeader ? game.setHeader("White", "A") : game.header("White", "A");
  const again = new Chess();
  again.loadPgn(game.pgn({ maxWidth: 70 }));
  show("pgn", [game.pgn().replace(/\[Date.*\]/g, ""), again.fen() === game.fen(), again.history({ verbose: true }).at(-1)]);
  const mate = new Chess();
  for (const m of ["f3", "e5", "g4", "Qh4#"]) mate.move(m);
  show("mate", [mate.isCheckmate(), mate.moves().length, SQUARES.length]);
  for (const bad of [() => mate.move("e4"), () => new Chess("nonsense"), () => new Chess().move({ from: "e2", to: "e5" })]) try { bad(); show("bad", "accepted"); } catch (e) { show("bad", e.message); }
};
