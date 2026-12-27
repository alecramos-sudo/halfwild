// Whether the agent could answer right now, for GET health and a phone that's connecting.
// CONTRACT.md section: Health (`agent`).
//
// The check is free. It runs when the server starts, after a turn that failed, when a phone
// connects, and when health is asked and the last one is over 10 minutes old. Health never waits.

import { AgentError, type Agent, type Check } from "./agent.ts";
import { failure, folderName, type Failure } from "./words.ts";
import type { Mac } from "../mac.ts";
import { log } from "../log.ts";

const GIVE_UP = 20_000;
const FRESH_FOR = 10 * 60_000;

export class AgentState {
  private agent: Agent;
  private name: string;
  private mac: Mac;
  private last?: { problem?: Failure; at: number };
  private going?: Promise<Failure | undefined>;
  private giveUp: number;

  constructor(agent: Agent, name: string, mac: Mac, giveUp = GIVE_UP) {
    this.agent = agent;
    this.name = name;
    this.mac = mac;
    this.giveUp = giveUp;
  }

  /** Another agent answers now, and `problem` is what its check just said. */
  use(agent: Agent, problem?: Failure) {
    this.agent = agent;
    this.going = undefined;
    this.last = { problem, at: Date.now() };
  }

  /** Runs the check, or joins the one running. Answers the problem, or nothing when it's ready. */
  check(): Promise<Failure | undefined> {
    if (this.going) return this.going;
    const going = this.look().finally(() => { if (this.going === going) this.going = undefined; });
    return (this.going = going);
  }

  private async look(): Promise<Failure | undefined> {
    const abort = new AbortController(), { agent } = this;
    let timer: NodeJS.Timeout | undefined;
    const late = new Promise<Check>((resolve) => {
      timer = setTimeout(() => { abort.abort(); resolve({ ok: false, code: "unknown", detail: `no answer in ${this.giveUp / 1000} seconds` }); }, this.giveUp);
    });
    const asked = Promise.resolve().then(() => agent.check(abort.signal))
      .catch((err): Check => (err instanceof AgentError
        ? { ok: false, code: err.code, detail: err.message, variant: err.variant }
        : { ok: false, code: "unknown", detail: String(err?.stack ?? err) }));
    const answer = await Promise.race([asked, late]);
    clearTimeout(timer);
    const problem = answer.ok ? undefined : failure(answer.code, { agent, name: this.name, mac: this.mac }, answer.variant);
    if (!answer.ok) log(`${agent.label} can't answer yet (${answer.code}): ${answer.detail ?? ""}`);
    // Another one answers by now, so whoever asked hears about that one.
    if (agent !== this.agent) return this.check();
    this.last = { problem, at: Date.now() };
    return problem;
  }

  /** `agent` as a phone reads it, with this state. */
  block(state: "checking" | "ready") {
    const { id, label, auth, access, folder } = this.agent;
    return { id, label, state, ...(auth ? { auth } : {}), ...(folder ? { access: access ?? "look", folder: folderName(folder) } : {}) };
  }

  /** `agent` in GET health: what's known now. An old answer starts another check on the way. */
  health() {
    if (!this.last || Date.now() - this.last.at > FRESH_FOR) void this.check();
    const { state, ...rest } = this.block(this.last ? "ready" : "checking");
    const problem = this.last?.problem;
    return { ...rest, state: problem ? "problem" : state, problem: problem ? { code: problem.code, message: problem.message } : null };
  }
}
