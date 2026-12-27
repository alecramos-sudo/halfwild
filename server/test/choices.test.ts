// Who answers, picked from the phone: what the list says and never says, a switch and back, one that
// can't answer, one in the middle of a reply, and the list ./halfwild agent makes.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { createServer, type Server } from "node:http";
import type { AddressInfo } from "node:net";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { call, makeHome, send, sleep, startIn, type Running } from "./helpers.ts";
import { choices, seats, withAgent } from "../agents/choices.ts";
import type { AgentSettings } from "../config.ts";

/** A model's app that lists one model and is never asked for a reply. */
let app: Server, up = true, s: Running;
before(async () => {
  app = createServer((req, res) => {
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

test("a switch, what health says after, and back again", async () => {
  const [fake, local] = await list();
  const res = await call(s, "POST", `agents/${local.id}`, {});
  assert.equal(res.status, 200, res.body.error);
  assert.deepEqual(res.body.agents.map((a: any) => [a.id, a.current]), [[fake.id, false], [local.id, true]]);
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

test("two that are both Claude, or both OpenAI, are told apart by who pays", () => {
  const all = choices({ agent: claudeKey, agents: [plan, chatgpt, claudeKey, openai] });
  assert.equal(new Set(all.map((a) => a.id)).size, 4);
  assert.equal(new Set(all.map((a) => a.pays)).size, 4);
  assert.deepEqual(all.filter((a) => a.current).map((a) => a.pays), [all[2].pays]);
});

test("one that's wrong in config.json is left out", () => {
  assert.equal(seats({ agent: plan, agents: [{ id: "nobody" } as any, null as any, "codex" as any, chatgpt] }).length, 2);
});
