// Cloudflare Worker entry point: the HTTP API (see api.ts) and the daily cleanup.
// ctx lets a bug report's email go out after the reply (reports.ts).
import { cleanup, handle, type Env } from "./api";

export default {
  fetch(request: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
    return handle(request, env, Date.now(), ctx);
  },
  async scheduled(_controller: ScheduledController, env: Env): Promise<void> {
    await cleanup(env);
  },
} satisfies ExportedHandler<Env>;
