// Shared HTTP helpers for the Worker's handlers (api.ts, lichess.ts).

// no I or O, so codes can't be misread as 1 or 0
export const CODE_LETTERS = "ABCDEFGHJKLMNPQRSTUVWXYZ";
export const ID_LETTERS = "abcdefghijklmnopqrstuvwxyz234567";

export class HttpError extends Error {
  constructor(
    readonly status: number,
    readonly code: string,
    message: string,
    readonly extra: Record<string, unknown> = {},
  ) {
    super(message);
  }
}

export function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json" },
  });
}

export function randomString(letters: string, length: number): string {
  const bytes = crypto.getRandomValues(new Uint8Array(length));
  let s = "";
  for (const b of bytes) s += letters[b % letters.length];
  return s;
}

export async function sha256Hex(text: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

// best effort, per Worker instance: stops a runaway client, not an attacker
const requestCounts = new Map<string, { windowStart: number; count: number }>();

// at most `limit` calls with this key per `windowMs`, or a 429
export function limitRate(key: string, now: number, limit: number, windowMs: number): void {
  const entry = requestCounts.get(key);
  if (!entry || now - entry.windowStart >= windowMs) {
    if (requestCounts.size > 10_000) requestCounts.clear();
    requestCounts.set(key, { windowStart: now, count: 1 });
    return;
  }
  entry.count += 1;
  if (entry.count > limit) {
    throw new HttpError(429, "rate_limited", "too many requests; slow down");
  }
}

export async function readBody(request: Request): Promise<Record<string, unknown>> {
  try {
    const body = await request.json();
    if (body && typeof body === "object" && !Array.isArray(body)) {
      return body as Record<string, unknown>;
    }
  } catch {
    // fall through
  }
  throw new HttpError(400, "bad_request", "expected a JSON object");
}
