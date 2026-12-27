// Talks to one MCP server over HTTP: its tools, and calling one. Only what connections.ts needs.

import { sse } from "./agents/sse.ts";
import { clip } from "./log.ts";

export type RemoteTool = { name: string; description?: string; inputSchema?: Record<string, unknown> };

/** It surely wasn't done: nothing was there, or the server turned the call away. Anything else it throws may have been done. */
export class Refused extends Error {}
/** The server doesn't know the session, which it says before it looks at the call. The next one opens another. */
class SessionOver extends Refused {}

/** JSON-RPC's own errors for a call that can't be read, isn't there or has the wrong arguments. Any other may come from halfway through. */
const TURNED_AWAY = [-32700, -32600, -32601, -32602];

export class McpClient {
  private url: string;
  private token: string;
  private session?: Promise<string | undefined>;
  private id = 0;

  constructor(url: string, token: string) { this.url = url; this.token = token; }

  private async post(message: object, session: string | undefined, signal: AbortSignal): Promise<{ answer?: any; session?: string }> {
    const res = await fetch(this.url, {
      method: "POST", redirect: "error", signal,
      headers: { "content-type": "application/json", accept: "application/json, text/event-stream", authorization: `Bearer ${this.token}`,
        "mcp-protocol-version": "2025-06-18", ...(session ? { "mcp-session-id": session } : {}) },
      body: JSON.stringify(message),
    }).catch((err) => {
      const why = err?.cause?.code ?? err?.name ?? String(err);
      throw ["ECONNREFUSED", "ENOTFOUND", "EHOSTUNREACH"].includes(why) ? new Refused(why) : new Error(why);
    });
    const next = res.headers.get("mcp-session-id") ?? undefined;
    if (!res.ok) {
      await res.body?.cancel();
      const words = `it answered ${res.status}`;
      throw session && res.status === 404 ? new SessionOver(words) : [401, 403, 404].includes(res.status) ? new Refused(words) : new Error(words);
    }
    const wanted = (message as { id?: number }).id;
    if (wanted === undefined || !res.body) { await res.body?.cancel(); return { session: next }; }
    // Anything but a plain 200, like "accepted", says it isn't done yet.
    if (res.status !== 200) { await res.body.cancel(); throw new Error(`it answered ${res.status}`); }
    if (res.headers.get("content-type")?.includes("text/event-stream")) {
      for await (const event of sse(res.body)) if (event?.id === wanted) return { answer: event, session: next };
    } else {
      const answer = await res.json();
      if (answer?.id === wanted) return { answer, session: next };
    }
    throw new Error("it gave no answer to that");
  }

  private async open(signal: AbortSignal): Promise<string | undefined> {
    const { session } = await this.post({ jsonrpc: "2.0", id: ++this.id, method: "initialize",
      params: { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "halfwild", version: "1.0.0" } } }, undefined, signal);
    await this.post({ jsonrpc: "2.0", method: "notifications/initialized" }, session, signal);
    return session;
  }

  /** One call. When the server has let its session go it did nothing, so that call goes again, once, in a new one. */
  private async ask(method: string, params: object, timeout: number): Promise<any> {
    const signal = AbortSignal.timeout(timeout);
    const once = async () => {
      const opened = this.session ??= this.open(signal).catch((err) => { this.session = undefined; throw new Refused(err?.message ?? String(err)); });
      const { answer } = await this.post({ jsonrpc: "2.0", id: ++this.id, method, params }, await opened, signal);
      if (answer?.error) throw new (TURNED_AWAY.includes(answer.error.code) ? Refused : Error)(clip(String(answer.error.message ?? "it refused"), 300));
      if (!answer?.result || typeof answer.result !== "object") throw new Error("its answer has no result");
      return answer.result;
    };
    try { return await once(); } catch (err) {
      this.session = undefined; // the next call starts a new one, whatever was wrong with this
      if (!(err instanceof SessionOver)) throw err;
      return once();
    }
  }

  async tools(): Promise<RemoteTool[]> { return (await this.ask("tools/list", {}, 15_000))?.tools ?? []; }

  /** What the tool said, as text. */
  async call(name: string, args: object): Promise<{ text: string; failed: boolean }> {
    const result = await this.ask("tools/call", { name, arguments: args }, 45_000);
    if (!Array.isArray(result.content)) throw new Error("its answer says nothing of what came of it");
    const text = result.content.filter((c: any) => c?.type === "text").map((c: any) => c.text).join("\n");
    const said = text || (result.structuredContent ? JSON.stringify(result.structuredContent) : "");
    // A service that says back what it was sent doesn't get the key to the model.
    return { text: said.replaceAll(this.token, "[hidden]"), failed: Boolean(result.isError) };
  }
}
