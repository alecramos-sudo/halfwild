// The agents a person can switch between from their phone: config.json's "agents", made on the Mac.
// CONTRACT.md section: Who answers.
//
// The phone only picks from the list. What each one may do, its folder, its key and its program are
// the Mac's to set, so none of them is ever sent. `agent` in config.json stays the one that answers.

import { createHash } from "node:crypto";
import type { AgentSettings, Config } from "../config.ts";
import { makeAgent, settingsProblem } from "./index.ts";

/** An agent in the list, as the phone gets it: `id` says nothing about it, and `pays` is who pays. */
export type Choice = { id: string; label: string; pays: string; current: boolean };

/**
 * Which agent it is, whatever it may do. Access isn't part of it, as it is for sessions (agentKey): one
 * that was held to reading on the Mac would leave its old self in the list, for the phone to pick again.
 */
export const mark = (s: AgentSettings) =>
  createHash("sha256").update(JSON.stringify([s.id, s.provider ?? "", s.auth ?? "", s.folder ?? ""])).digest("hex").slice(0, 16);

/** Every agent there is to pick, the one that answers among them. One that config.json has wrong is left out. */
export function seats({ agent, agents }: Pick<Config, "agent" | "agents">): { id: string; settings: AgentSettings }[] {
  const all = [...(Array.isArray(agents) ? agents : []), ...(agent ? [agent] : [])]
    .filter((s) => s && typeof s === "object" && !settingsProblem({ agent: s, port: 1 }));
  // The one in use last, so its own settings win over an older copy's, in the older one's place.
  return [...new Map(all.map((settings) => [mark(settings), { id: mark(settings), settings }])).values()];
}

/** The list for the phone. */
export function choices(config: Pick<Config, "agent" | "agents">): Choice[] {
  const now = config.agent && mark(config.agent);
  return seats(config).map(({ id, settings }) => {
    const { label, billing } = makeAgent(settings);
    return { id, label, pays: billing.charAt(0).toUpperCase() + billing.slice(1), current: id === now };
  });
}

/**
 * `config` with `next` answering, and everyone who answered before still in the list. Practice replies
 * aren't kept. With nobody else there's no list at all: an old one could hold what `next` used to be.
 */
export function withAgent<C extends Pick<Config, "agent" | "agents">>(config: C, next: AgentSettings): C {
  const agents = seats({ agent: next, agents: seats(config).map((s) => s.settings) }).map((s) => s.settings).filter((s) => s.id !== "fake");
  return { ...config, agent: next, agents: agents.some((s) => mark(s) !== mark(next)) ? agents : undefined };
}
