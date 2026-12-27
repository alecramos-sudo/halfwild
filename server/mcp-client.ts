// Talks to one MCP server over HTTP: its tools, and calling one. Only what connections.ts needs.

import { sse } from "./agents/sse.ts";

export type RemoteTool = { name: string; description?: string; inputSchema?: Record<string, unknown> };

/** It was sent and nothing came back, so it may have been done. Anything else it threw wasn't done. */
export class Unanswered extends Error {}
/** The session is over. The next call opens another. */
class SessionOver extends Error {}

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
      throw ["ECONNREFUSED", "ENOTFOUND", "EHOSTUNREACH"].includes(why) ? new Error(why) : new Unanswered(why);
    });
    const next = res.headers.get("mcp-session-id") ?? undefined;
    if (!res.ok) {
      await res.body?.cancel();
      const words = `it answered ${res.status}`;
      throw session && [400, 404].includes(res.status) ? new SessionOver(words) : res.status >= 500 ? new Unanswered(words) : new Error(words);
    }
    if (res.status === 202 || !res.body) { await res.body?.cancel(); return { session: next }; }
    try {
      if (!res.headers.get("content-type")?.includes("text/event-stream")) return { answer: await res.json(), session: next };
      const wanted = (message as { id?: number }).id;
      for await (const event of sse(res.body)) if (event?.id === wanted) return { answer: event, session: next };
    } catch (err: any) { throw new Unanswered(err?.message ?? String(err)); }
    throw new Unanswered("it closed without an answer");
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
      const opened = this.session ??= this.open(signal).catch((err) => { this.session = undefined; throw new Error(err?.message ?? String(err)); });
      const { answer } = await this.post({ jsonrpc: "2.0", id: ++this.id, method, params }, await opened, signal);
      if (answer?.error) throw new Error(String(answer.error.message ?? "it refused").slice(0, 300));
      return answer?.result;
    };
    try { return await once(); } catch (err) {
      if (!(err instanceof SessionOver)) throw err;
      this.session = undefined;
      return once();
    }
  }

  async tools(): Promise<RemoteTool[]> { return (await this.ask("tools/list", {}, 15_000))?.tools ?? []; }

  /** What the tool said, as text. */
  async call(name: string, args: object): Promise<{ text: string; failed: boolean }> {
    const result = await this.ask("tools/call", { name, arguments: args }, 45_000);
    const text = (result?.content ?? []).filter((c: any) => c?.type === "text").map((c: any) => c.text).join("\n");
    return { text: text || (result?.structuredContent ? JSON.stringify(result.structuredContent) : ""), failed: Boolean(result?.isError) };
  }
}
