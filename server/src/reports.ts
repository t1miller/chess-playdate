// Bug reports from the game (new game > Report a problem, src/debug/BugReport.lua
// in the game): the player's description, facts about the game and device,
// and the game's saved files (its log, saved game, settings...).
//
//   POST /reports   {description, meta, files}   -> 201 {id, code}
//
// No token is needed, so players who never played online can send one. Each
// report is stored in D1 (migrations/0004_reports.sql) and, when the
// RESEND_API_KEY and REPORT_EMAIL_TO secrets are set, emailed through Resend
// with the files attached. `npm run reports` downloads them
// (scripts/reports.mjs). The daily cleanup removes reports after 90 days.

import { CODE_LETTERS, HttpError, ID_LETTERS, json, limitRate, randomString } from "./http";

export interface ReportsEnv {
  DB: D1Database;
  // https://resend.com API key (wrangler secret put RESEND_API_KEY)
  RESEND_API_KEY?: string;
  // where reports are emailed (wrangler secret put REPORT_EMAIL_TO)
  REPORT_EMAIL_TO?: string;
  // optional sender; without a verified domain, Resend's test sender can
  // only email the Resend account's own address
  REPORT_EMAIL_FROM?: string;
  // tests: a fake Resend
  REPORT_FETCH?: typeof fetch;
}

export const REPORT_LIMITS = {
  maxBytes: 256 * 1024,
  maxDescription: 1000,
  // per IP address
  perWindow: 5,
  windowMs: 10 * 60 * 1000,
  keepMs: 90 * 24 * 3600 * 1000,
  // log lines quoted in the email
  emailLogLines: 30,
  emailPreviousLogLines: 15,
};

export interface Report {
  id: string;
  code: string;
  createdAt: number;
  version: string | null;
  description: string;
  meta: Record<string, unknown>;
  files: Record<string, unknown>;
  size: number;
}

function isObject(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

export async function createReport(
  request: Request,
  env: ReportsEnv,
  now: number,
  ctx?: ExecutionContext,
): Promise<Response> {
  const ip = request.headers.get("cf-connecting-ip") ?? "unknown";
  limitRate(`report:${ip}`, now, REPORT_LIMITS.perWindow, REPORT_LIMITS.windowMs);

  const tooBig = () => new HttpError(413, "too_large", "the report is too big");
  if (Number(request.headers.get("content-length") ?? 0) > REPORT_LIMITS.maxBytes) throw tooBig();
  const text = await request.text();
  const size = new TextEncoder().encode(text).length;
  if (size > REPORT_LIMITS.maxBytes) throw tooBig();

  let body: unknown;
  try {
    body = JSON.parse(text);
  } catch {
    throw new HttpError(400, "bad_request", "expected a JSON object");
  }
  if (!isObject(body)) throw new HttpError(400, "bad_request", "expected a JSON object");
  const files = body.files ?? {};
  const meta = body.meta ?? {};
  if (!isObject(files) || !isObject(meta)) {
    throw new HttpError(400, "bad_request", "files and meta must be objects");
  }
  const description = typeof body.description === "string"
    ? body.description.trim().slice(0, REPORT_LIMITS.maxDescription)
    : "";

  const report: Report = {
    id: randomString(ID_LETTERS, 16),
    code: randomString(CODE_LETTERS, 4),
    createdAt: now,
    version: typeof meta.version === "string" ? meta.version : null,
    description,
    meta,
    files,
    size,
  };
  await env.DB.prepare(
    `INSERT INTO reports (id, code, created_at, version, description, meta, files, size)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
  )
    .bind(report.id, report.code, now, report.version, description, JSON.stringify(meta), JSON.stringify(files),
      report.size)
    .run();

  // the email goes out after the reply; it's in the database either way
  const sending = emailReport(env, report).catch((e) => console.error("report email failed", e));
  if (ctx) ctx.waitUntil(sending);
  else await sending;

  return json({ id: report.id, code: report.code }, 201);
}

export function cleanupReports(env: ReportsEnv, now: number): D1PreparedStatement {
  return env.DB.prepare("DELETE FROM reports WHERE created_at < ?").bind(now - REPORT_LIMITS.keepMs);
}

// ---------- email

function logLines(file: unknown, n: number): string[] {
  if (!isObject(file) || !Array.isArray(file.lines)) return [];
  return file.lines.filter((l): l is string => typeof l === "string").slice(-n);
}

// the game didn't close cleanly the last time before this report
export function afterCrash(report: Report): boolean {
  return report.meta.previousCleanExit === false;
}

export function reportSubject(report: Report): string {
  const version = report.version ?? "?";
  const build = report.meta.buildNumber !== undefined ? ` (build ${String(report.meta.buildNumber)})` : "";
  const firstLine = report.description.split("\n")[0].slice(0, 60);
  return `Chess report ${report.code}: v${version}${build}${afterCrash(report) ? " after a crash" : ""}`
    + (firstLine ? ` - ${firstLine}` : "");
}

export function reportText(report: Report): string {
  const parts = [
    `Report ${report.code} (${report.id}), ${new Date(report.createdAt).toISOString()}`,
    "",
    "Description:",
    report.description || "(none)",
    "",
    "About the game and device:",
    ...Object.entries(report.meta).map(([k, v]) => `  ${k}: ${typeof v === "string" ? v : JSON.stringify(v)}`),
    "",
    `Files: ${Object.keys(report.files).join(", ") || "(none)"}`,
    "",
    "Log (newest last):",
    ...logLines(report.files.debuglog, REPORT_LIMITS.emailLogLines).map((l) => `  ${l}`),
  ];
  const previous = logLines(report.files["debuglog-previous"], REPORT_LIMITS.emailPreviousLogLines);
  if (previous.length > 0) {
    parts.push("", "End of the previous session's log:", ...previous.map((l) => `  ${l}`));
  }
  parts.push("", `All files: npm run reports -- ${report.code}   (in server/)`);
  return parts.join("\n");
}

function base64(text: string): string {
  const bytes = new TextEncoder().encode(text);
  let binary = "";
  for (let i = 0; i < bytes.length; i += 0x8000) {
    binary += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  }
  return btoa(binary);
}

export async function emailReport(env: ReportsEnv, report: Report): Promise<void> {
  if (!env.RESEND_API_KEY || !env.REPORT_EMAIL_TO) return;
  const send = env.REPORT_FETCH ?? fetch;
  const attachments = Object.entries(report.files).map(([name, data]) => ({
    filename: `${name}.json`,
    content: base64(JSON.stringify(data, null, 2)),
  }));
  attachments.push({ filename: "meta.json", content: base64(JSON.stringify(report.meta, null, 2)) });
  const response = await send("https://api.resend.com/emails", {
    method: "POST",
    headers: {
      authorization: `Bearer ${env.RESEND_API_KEY}`,
      "content-type": "application/json",
    },
    body: JSON.stringify({
      from: env.REPORT_EMAIL_FROM || "Chess reports <onboarding@resend.dev>",
      to: [env.REPORT_EMAIL_TO],
      subject: reportSubject(report),
      text: reportText(report),
      attachments,
    }),
  });
  if (!response.ok) {
    throw new Error(`Resend said ${response.status}: ${(await response.text()).slice(0, 200)}`);
  }
}
