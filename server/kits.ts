// A kit: tools of one kind for the agent, and what it's told about them. turn.ts gives every kit's
// tools to every reply, so a new kind of tool is a file of its own and a line in server.ts.

import type { AgentTool } from "./agents/agent.ts";
import type { Zone } from "./zone.ts";

/** What a kit may know of the turn its tools are for. */
export type KitTurn = {
  turnId: string;
  threadId: string;
  zone: Zone;
  /** The person's own words in this turn, as they sent them. */
  said: string;
  /** Puts a card under the reply. */
  card: (card: object) => void;
  /** The turn has ended or was stopped: what a tool still waited for changes nothing now. */
  over: () => boolean;
};

export interface Kit {
  /** It reads what other people wrote, or private things worth taking. The agent then opens only pages the person named. */
  readonly guarded?: boolean;
  /** What the agent is told every turn, read fresh. "" for nothing. */
  rules(): string;
  tools(turn: KitTurn): AgentTool[];
}

/** The sites whose addresses are in these words, with and without "www.". */
export function sitesIn(text: string): string[] {
  const hosts = (text.match(/\bhttps?:\/\/[^\s<>"')\]]+/gi) ?? []).flatMap((address) => {
    try { return [new URL(address.replace(/[.,;:!?]+$/, "")).hostname.toLowerCase().replace(/^www\./, "")]; } catch { return []; }
  });
  return [...new Set(hosts)].filter((host) => /^[a-z0-9-]+(\.[a-z0-9-]+)+$/.test(host)).slice(0, 10).flatMap((host) => [host, `www.${host}`]);
}
