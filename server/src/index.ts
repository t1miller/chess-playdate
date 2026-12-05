// Cloudflare Worker entry point: the HTTP API (see api.ts) and the daily cleanup.
import { cleanup, handle, type Env } from "./api";

export default {
  fetch(request: Request, env: Env): Promise<Response> {
    return handle(request, env);
  },
  async scheduled(_controller: ScheduledController, env: Env): Promise<void> {
    await cleanup(env);
  },
} satisfies ExportedHandler<Env>;
