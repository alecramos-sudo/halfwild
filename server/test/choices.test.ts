// Who answers, picked from the phone: what the list says and never says, a switch and back, one that
// can't answer, one in the middle of a reply, and the list ./halfwild agent makes.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { createServer, type Server } from "node:http";
import type { AddressInfo } from "node:net";
import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { execFileSync } from "node:child_process";
import { call, makeHome, send, serverDir, sleep, startIn, type Running } from "./helpers.ts";
import { choices, seats, withAgent } from "../agents/choices.ts";
import { AgentState } from "../agents/state.ts";
import { makeAgent } from "../agents/index.ts";
import type { AgentSettings } from "../config.ts";

/** A model's app that lists one model and is never asked for a reply. */
let app: Server, up = true, s: Running;
/** Set, its answer waits for this; `asked` hears when the question came. */
let holds: Promise<void> | undefined, asked: (() => void) | undefined;
before(async () => {
  app = createServer(async (req, res) => {
    asked?.();
    await holds;
    res.writeHead(up && req.url === "/v1/models" ? 200 : 404, { "content-type": "application/json" });
    res.end(JSON.stringify({ data: [{ id: "small", owned_by: "llamacpp" }] }));
  });
  await new Promise<void>((done) => app.listen(0, "127.0.0.1", done));
  const local: AgentSettings = { id: "api", auth: "none", provider: "local", model: "small", baseUrl: `http://127.0.0.1:${(app.address() as AddressInfo).port}/v1` };
  s = await startIn(await makeHome({ model: undefined, agent: { id: "fake" }, agents: [{ id: "fake" }, local] }), { HALFWILD_MODEL: "" });
});
after(async () => { await s?.stop(); app?.close(); });

const list = async () => (await call(s, "GET", "agents")).body.agents as any[];
const saved = () => JSON.parse(readFileSync(join(s.home, "config.json"), "utf8"));

test("the list has a label, who pays and which one answers, and nothing of the Mac's", async () => {
  const all = await list();
  assert.deepEqual(all.map((a) => a.current), [true, false]);
  for (const a of all) assert.deepEqual(Object.keys(a), ["id", "label", "pays", "current"]);
  assert.equal(all[0].label, "Practice replies");
  assert.match(all[0].id, /^[0-9a-f]{16}$/);
  assert.equal(JSON.stringify(all).includes("127.0.0.1"), false);
  assert.ok((await call(s, "GET", "health")).body.features.includes("agents"));
});

test("one that can't answer changes nothing, and says why", async () => {
  up = false;
  const [, local] = await list();
  const res = await call(s, "POST", `agents/${local.id}`, {});
  assert.equal(res.status, 409);
  assert.ok(res.body.error.length > 10);
  assert.equal((await list())[0].current, true);
  assert.equal(saved().agent.id, "fake");
  up = true;
});

test("not in the middle of a reply", async () => {
  const [, local] = await list();
  const going = send(s, "messages", { text: "a slow one, please" });
  await sleep(300);
  assert.equal((await call(s, "POST", `agents/${local.id}`, {})).status, 409);
  await call(s, "POST", "threads/messages/stop", {});
  await going;
  assert.equal(saved().agent.id, "fake");
});

/** Starts a switch, does `meanwhile` on the Mac while the agent is being checked, and answers how it went. */
async function switchWhile(id: string, meanwhile: () => void) {
  let let_go = () => {};
  holds = new Promise((done) => { let_go = done; });
  const came = new Promise<void>((done) => { asked = done; });
  const going = call(s, "POST", `agents/${id}`, {});
  await came;
  meanwhile();
  asked = holds = undefined;
  let_go();
  return going;
}
const write = (config: object) => writeFileSync(join(s.home, "config.json"), JSON.stringify(config));

test("one taken out, or changed, on the Mac while it's being checked doesn't answer", async () => {
  const [, local] = await list(), before = saved();
  assert.equal((await switchWhile(local.id, () => write({ ...before, agents: [{ id: "fake" }] }))).status, 410);
  assert.equal(saved().agents.length, 1);
  write(before);
  assert.equal((await switchWhile(local.id, () => write({ ...before, agents: before.agents.map((a: any) => (a.id === "api" ? { ...a, model: "other" } : a)) }))).status, 409);
  assert.equal(saved().agent.id, "fake");
  write(before);
});

test("when it can't be saved, the old one still answers everywhere", async () => {
  const [, local] = await list(), text = readFileSync(join(s.home, "config.json"), "utf8");
  const res = await switchWhile(local.id, () => writeFileSync(join(s.home, "config.json"), "{ not json"));
  assert.equal(res.status, 500);
  writeFileSync(join(s.home, "config.json"), text);
  const { body } = await call(s, "GET", "health");
  assert.deepEqual([body.agent.id, body.model], ["fake", "fake"]);
  assert.equal((await list())[0].current, true);
});

test("a switch, and what health says after: practice leaves the list once a real one answers", async () => {
  const [, local] = await list();
  const res = await call(s, "POST", `agents/${local.id}`, {});
  assert.equal(res.status, 200, res.body.error);
  assert.deepEqual(res.body.agents.map((a: any) => [a.id, a.current]), [[local.id, true]]);
  assert.equal(saved().agent.provider, "local");
  const { body } = await call(s, "GET", "health");
  assert.equal(body.agent.id, "api");
  assert.equal(body.model, "small");
  assert.equal((await call(s, "POST", `agents/${local.id}`, {})).status, 200, "the one it already is");
});

test("the phone can't bring settings of its own, or name one that isn't there", async () => {
  assert.equal((await call(s, "POST", "agents/0123456789abcdef", {})).status, 410);
  const [first] = await list();
  await call(s, "POST", `agents/${first.id}`, { access: "full", folder: "/", id: "claude", command: "/bin/sh" });
  assert.equal(JSON.stringify(saved()).includes("/bin/sh"), false);
});

const plan: AgentSettings = { id: "claude", auth: "plan" }, chatgpt: AgentSettings = { id: "codex", auth: "chatgpt" };
const claudeKey: AgentSettings = { id: "claude", auth: "key" }, openai: AgentSettings = { id: "api", provider: "openai", auth: "key" };

test("./halfwild agent keeps whoever answered before, and practice isn't kept", () => {
  const one = withAgent({ agent: { id: "fake" } as AgentSettings, agents: undefined as AgentSettings[] | undefined }, plan);
  assert.equal(one.agents, undefined);
  const two = withAgent(one, chatgpt);
  assert.deepEqual(two.agent, chatgpt);
  assert.deepEqual(two.agents, [plan, chatgpt]);
  // The same one with another model is the same one, changed.
  assert.deepEqual(withAgent(two, { ...plan, model: "opus" }).agents, [{ ...plan, model: "opus" }, chatgpt]);
});

test("held to reading on the Mac, it can't be picked with full access again", () => {
  const full: AgentSettings = { id: "claude", auth: "key", folder: "/tmp/robin", access: "full" };
  const now = withAgent({ agent: full, agents: [full, openai] }, { ...full, access: "look" });
  assert.deepEqual(now.agents!.map((a) => a.access), ["look", undefined]);
  assert.equal(choices(now).length, 2);
});

test("with no other in the list, no old one is left there with what it could do before", () => {
  const full: AgentSettings = { id: "claude", auth: "key", folder: "/tmp/robin", access: "full" };
  const held = withAgent({ agent: full, agents: [full] }, { ...full, access: "look" });
  assert.equal(held.agents, undefined);
  assert.deepEqual(withAgent(held, { id: "fake" }).agents!.map((a) => a.access), ["look"]);
});

test("./halfwild setup --model keeps the list the same way", async () => {
  const made = await makeHome({ model: undefined, agent: { ...openai } });
  const setup = (...args: string[]) => execFileSync(process.execPath, ["--no-warnings", "setup.ts", ...args], {
    cwd: serverDir, env: { ...process.env, HALFWILD_HOME: made.home, HALFWILD_MODEL: "", HALFWILD_CLI: "1" }, stdio: ["ignore", "pipe", "pipe"] });
  const now = () => JSON.parse(readFileSync(join(made.home, "config.json"), "utf8"));
  setup("--model", "fake");
  assert.deepEqual([now().agent.id, now().agents], ["fake", [openai]]);
  // One from before "agent", with only a model's name in it.
  const path = join(made.home, "config.json"), { agent: _, agents: __, ...rest } = now();
  writeFileSync(path, JSON.stringify({ ...rest, model: "claude-sonnet-5-5" }));
  setup("--model", "fake");
  assert.equal(now().agents.length, 1);
  assert.deepEqual([now().agent.id, now().agents[0].id, now().agents[0].model], ["fake", "claude", "claude-sonnet-5-5"]);
});

test("the one real agent stays in the list while practice answers", () => {
  const now = withAgent({ agent: plan, agents: undefined as AgentSettings[] | undefined }, { id: "fake" });
  assert.deepEqual(now.agents, [plan]);
  assert.deepEqual(choices(now).map((a) => a.current), [false, true]);
});

test("a check that was going for the one before says nothing about this one", async () => {
  let answer = (_: any) => {};
  const agent = (label: string, check: () => Promise<any>) => ({ id: "claude", label, model: "m", billing: "b", who: makeAgent(plan).who, can: {}, check }) as any;
  const state = new AgentState(agent("Old", () => new Promise((done) => { answer = done; })), "Halfwild", { name: "mini", command: "x" });
  const old = state.check();
  await sleep(10);
  state.use(agent("New", async () => ({ ok: true })));
  answer({ ok: false, code: "offline" });
  // A phone that was connecting meanwhile hears about the one that answers now.
  assert.equal(await old, undefined);
  assert.deepEqual([state.health().label, state.health().state, state.health().problem], ["New", "ready", null]);
});

test("two that are both Claude, or both OpenAI, are told apart by who pays", () => {
  const all = choices({ agent: claudeKey, agents: [plan, chatgpt, claudeKey, openai] });
  assert.equal(new Set(all.map((a) => a.id)).size, 4);
  assert.equal(new Set(all.map((a) => a.pays)).size, 4);
  assert.deepEqual(all.filter((a) => a.current).map((a) => a.pays), [all[2].pays]);
});

test("one that's wrong in config.json is left out", () => {
  assert.equal(seats({ agent: plan, agents: [{ id: "nobody" } as any, null as any, "codex" as any, chatgpt] }).length, 2);
});
