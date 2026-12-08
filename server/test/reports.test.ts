import { beforeEach, describe, expect, it } from "vitest";
import { cleanup, handle, type Env } from "../src/api";
import { REPORT_LIMITS } from "../src/reports";
import { createFakeD1 } from "./fakeD1";

let env: Env;
let clock: number;
let ipCounter = 0;
let ip: string;
let sent: { url: string; headers: Record<string, string>; body: any }[];

beforeEach(async () => {
  env = { DB: (await createFakeD1()) as unknown as D1Database, CODES_ONLY: "0" };
  clock = 1_700_000_000_000;
  // the rate limit is per IP and outlives a test: each test is a new player
  ip = `10.0.0.${++ipCounter}`;
  sent = [];
});

function fakeResend(status = 200): typeof fetch {
  return (async (url: string, init: RequestInit) => {
    sent.push({ url, headers: init.headers as Record<string, string>, body: JSON.parse(init.body as string) });
    return new Response(JSON.stringify({ id: "email1" }), { status });
  }) as unknown as typeof fetch;
}

async function send(body: unknown, headers: Record<string, string> = {}) {
  const res = await handle(
    new Request("https://chess.test/reports", {
      method: "POST",
      headers: { "content-type": "application/json", "cf-connecting-ip": ip, ...headers },
      body: typeof body === "string" ? body : JSON.stringify(body),
    }),
    env,
    clock,
  );
  return { status: res.status, body: (await res.json()) as any };
}

const sample = {
  description: "  The computer stopped moving after I castled.  ",
  meta: { version: "1.1.0", buildNumber: 2, previousCleanExit: false, mode: "vs computer" },
  files: {
    debuglog: { lines: ["10:00:00.000 launch", "10:00:05.000 user e1g1: none"] },
    "debuglog-previous": { lines: ["09:59:00.000 CRASH main.lua:3: oops"] },
    settings: { difficulty: "3" },
  },
};

async function stored(code: string) {
  return env.DB.prepare("SELECT * FROM reports WHERE code = ?").bind(code).first<any>();
}

describe("reports", () => {
  it("stores a report without a token and replies with its code", async () => {
    const r = await send(sample);
    expect(r.status).toBe(201);
    expect(r.body.code).toMatch(/^[A-Z]{4}$/);
    const row = await stored(r.body.code);
    expect(row.id).toBe(r.body.id);
    expect(row.version).toBe("1.1.0");
    expect(row.description).toBe("The computer stopped moving after I castled.");
    expect(JSON.parse(row.files)).toEqual(sample.files);
    expect(JSON.parse(row.meta).buildNumber).toBe(2);
    expect(row.created_at).toBe(clock);
  });

  it("accepts a report with nothing but a description, and cuts long ones", async () => {
    const r = await send({ description: "x".repeat(5000) });
    expect(r.status).toBe(201);
    const row = await stored(r.body.code);
    expect(row.description.length).toBe(REPORT_LIMITS.maxDescription);
    expect(JSON.parse(row.files)).toEqual({});
  });

  it("rejects reports that are too big or malformed", async () => {
    const big = { files: { gameSave: { data: "x".repeat(REPORT_LIMITS.maxBytes) } } };
    expect((await send(big)).status).toBe(413);
    expect((await send("not json")).status).toBe(400);
    expect((await send([1, 2])).status).toBe(400);
    expect((await send({ files: "nope" })).status).toBe(400);
    const count = await env.DB.prepare("SELECT COUNT(*) AS n FROM reports").first<{ n: number }>();
    expect(count?.n).toBe(0);
  });

  it("limits how often one address sends", async () => {
    for (let i = 0; i < REPORT_LIMITS.perWindow; i++) {
      expect((await send(sample)).status).toBe(201);
    }
    expect((await send(sample)).status).toBe(429);
    clock += REPORT_LIMITS.windowMs;
    expect((await send(sample)).status).toBe(201);
  });

  it("emails nothing without the secrets", async () => {
    env.REPORT_FETCH = fakeResend();
    expect((await send(sample)).status).toBe(201);
    expect(sent).toHaveLength(0);
  });

  it("emails the report with its files attached when set up", async () => {
    env.REPORT_FETCH = fakeResend();
    env.RESEND_API_KEY = "re_test";
    env.REPORT_EMAIL_TO = "dev@example.com";
    const r = await send(sample);
    expect(r.status).toBe(201);
    expect(sent).toHaveLength(1);
    const email = sent[0];
    expect(email.url).toBe("https://api.resend.com/emails");
    expect(email.headers.authorization).toBe("Bearer re_test");
    expect(email.body.to).toEqual(["dev@example.com"]);
    expect(email.body.subject).toContain(r.body.code);
    expect(email.body.subject).toContain("v1.1.0 (build 2)");
    expect(email.body.subject).toContain("after a crash");
    expect(email.body.text).toContain("The computer stopped moving after I castled.");
    expect(email.body.text).toContain("user e1g1");
    expect(email.body.text).toContain("CRASH main.lua:3: oops");
    const names = email.body.attachments.map((a: any) => a.filename);
    expect(names).toEqual(["debuglog.json", "debuglog-previous.json", "settings.json", "meta.json"]);
    const settings = email.body.attachments.find((a: any) => a.filename === "settings.json");
    expect(JSON.parse(Buffer.from(settings.content, "base64").toString("utf8"))).toEqual({ difficulty: "3" });
  });

  it("keeps the report when the email fails", async () => {
    env.REPORT_FETCH = fakeResend(500);
    env.RESEND_API_KEY = "re_test";
    env.REPORT_EMAIL_TO = "dev@example.com";
    const r = await send(sample);
    expect(r.status).toBe(201);
    expect(await stored(r.body.code)).not.toBeNull();
  });

  it("is removed by the daily cleanup after 90 days", async () => {
    const old = await send(sample);
    clock += REPORT_LIMITS.keepMs - 1000;
    const recent = await send(sample);
    clock += 2000;
    await cleanup(env, clock);
    expect(await stored(old.body.code)).toBeNull();
    expect(await stored(recent.body.code)).not.toBeNull();
  });
});
