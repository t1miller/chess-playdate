// A test opponent: signs up, starts or joins a game, and answers every
// move with a random legal one. For trying online play in the Simulator
// against `npm run local` / `npm run dev`, or the deployed server.
//
//   npm run bot                       # start an open game and wait for someone
//   npm run bot -- --join ABCD        # join a game by its code
//   npm run bot -- --white            # play white in the game it starts
//   SERVER=https://chess-playdate.you.workers.dev npm run bot
import { Chess } from "chess.js";

const SERVER = process.env.SERVER ?? "http://localhost:8787";
const args = process.argv.slice(2);
const joinCode = args.includes("--join") ? args[args.indexOf("--join") + 1] : null;
const color = args.includes("--white") ? "white" : args.includes("--black") ? "black" : "random";
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

let token = null;
async function api(method, path, body) {
  const res = await fetch(SERVER + path, {
    method,
    headers: {
      "content-type": "application/json",
      ...(token ? { authorization: `Bearer ${token}` } : {}),
    },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const json = await res.json();
  if (res.status === 429) {
    // the server's rate limit: wait and try again
    await sleep(5000);
    return api(method, path, body);
  }
  if (!res.ok) throw new Error(`${method} ${path}: ${res.status} ${json.error} ${json.message}`);
  return json;
}

const me = await api("POST", "/players", { name: `bot_${Math.floor(Math.random() * 1000)}` });
token = me.token;
console.log(`signed up as ${me.name}`);

let game;
if (joinCode) {
  game = await api("POST", "/games/join", { code: joinCode });
  console.log(`joined game ${game.code} as ${game.myColor}`);
} else {
  game = await api("POST", "/games", { color, visibility: "open" });
  console.log(`started an open game (code ${game.code}), playing ${game.myColor}; waiting for someone to join...`);
}

while (true) {
  game = await api("GET", `/games/${game.id}`);
  if (game.status === "finished") {
    console.log(`game over: ${game.result} (${game.reason})`);
    break;
  }
  if (game.drawOffer === "opponent") {
    console.log("accepting the draw offer");
    await api("POST", `/games/${game.id}/draw`, { action: "accept" });
    continue;
  }
  if (game.status === "active" && game.yourTurn) {
    const chess = new Chess();
    for (const m of game.moves) chess.move({ from: m.slice(0, 2), to: m.slice(2, 4), promotion: m[4] ?? "q" });
    const moves = chess.moves({ verbose: true });
    const pick = moves[Math.floor(Math.random() * moves.length)];
    const uci = pick.from + pick.to + (pick.promotion ?? "");
    await sleep(Number(process.env.BOT_DELAY ?? 1000));
    await api("POST", `/games/${game.id}/moves`, { ply: game.ply, uci });
    console.log(`played ${pick.san} (${uci})`);
  }
  await sleep(Number(process.env.BOT_POLL ?? 1500));
}
