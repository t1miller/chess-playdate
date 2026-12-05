// The API on plain Node, with an in-memory SQLite standing in for D1: for
// trying online play in the Playdate Simulator without Cloudflare's
// tooling (wrangler needs Node 22+). Same code as the Worker (src/api.ts).
//
//   npm run local            # http://localhost:8787
//   PORT=9000 npm run local
//
// The data is lost when it stops.
import { createServer } from "node:http";
import { cleanup, handle, type Env } from "../src/api";
import { createFakeD1 } from "../test/fakeD1";

const port = Number(process.env.PORT ?? 8787);
const env: Env = {
  DB: (await createFakeD1()) as unknown as D1Database,
  CODES_ONLY: process.env.CODES_ONLY ?? "0",
};

createServer(async (req, res) => {
  const chunks: Buffer[] = [];
  for await (const chunk of req) chunks.push(chunk as Buffer);
  const body = Buffer.concat(chunks);
  const headers = new Headers();
  for (const [k, v] of Object.entries(req.headers)) {
    if (typeof v === "string") headers.set(k, v);
  }
  const request = new Request(`http://localhost:${port}${req.url}`, {
    method: req.method,
    headers,
    body: req.method === "GET" || req.method === "HEAD" ? undefined : body,
  });
  const response = await handle(request, env);
  const text = await response.text();
  console.log(`${req.method} ${req.url} -> ${response.status}`);
  res.writeHead(response.status, {
    "content-type": "application/json",
    "content-length": Buffer.byteLength(text),
  });
  res.end(text);
}).listen(port, () => console.log(`chess server on http://localhost:${port}`));

// the Worker's daily cleanup, hourly
setInterval(() => cleanup(env).catch(console.error), 3600_000);
