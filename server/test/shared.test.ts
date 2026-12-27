// To-dos on both people's lists, on two real servers with the practice agent, and side by side in one
// process: both ways, both at once, one side down, taken off, and what never crosses.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { randomBytes } from "node:crypto";
import { DatabaseSync } from "node:sqlite";
import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { call, makeHome, sleep, startIn, type Running } from "./helpers.ts";
import { Shared, takeOff } from "../shared.ts";
import { Todos, todoTools, typedId } from "../todos.ts";
import { runTool } from "../agents/tool-server.ts";
import { Zone } from "../zone.ts";

const token = randomBytes(32).toString("hex");
let robin: Running, sam: Running;

before(async () => {
  const [a, b] = [await makeHome(), await makeHome()];
  const meet = (at: typeof a, me: string, name: string, port: number) => {
    const path = join(at.home, "config.json");
    writeFileSync(path, JSON.stringify({ ...JSON.parse(readFileSync(path, "utf8")), peer: { name, me, url: `http://127.0.0.1:${port}`, token } }));
  };
  meet(a, "Robin", "Sam", b.port);
  meet(b, "Sam", "Robin", a.port);
  [robin, sam] = await Promise.all([startIn(a), startIn(b)]);
});
after(async () => { await Promise.all([robin?.stop(), sam?.stop()]); });

const list = async (s: Running) => (await call(s, "GET", "reminders")).body.reminders as any[];
async function until(s: Running, id: string, ok: (t: any) => boolean, within = 15_000) {
  let last: any;
  for (const end = Date.now() + within; Date.now() < end; await sleep(100)) if (ok(last = (await list(s)).find((t) => t.id === id))) return last;
  assert.fail(`It never came to that: ${JSON.stringify(last)}. ${s.log().slice(-400)}`);
}

test("over the wire: one is shared, and what either does to it is on both", async () => {
  assert.ok((await call(robin, "GET", "health")).body.features.includes("todos.share"));
  const { reminder } = (await call(robin, "POST", "reminders", { clientId: "milk-1", title: "Buy milk", notes: "Two of them" })).body;
  await call(robin, "POST", "reminders", { clientId: "own-1", title: "A present for Sam" });
  assert.equal((await call(robin, "POST", `reminders/${reminder.id}/share`, { on: true })).body.reminder.shared, "Shared with Sam");
  const theirs = await until(sam, reminder.id, Boolean);
  assert.deepEqual([theirs.title, theirs.notes, theirs.shared, theirs.origin.label], ["Buy milk", "Two of them", "Shared with Robin", "From Robin"]);
  await call(sam, "POST", `reminders/${reminder.id}/done`, {});
  await until(robin, reminder.id, (t) => t?.state === "done");
  assert.equal((await list(sam)).some((t) => /present/.test(t.title)), false);
});

test("over the wire: a stranger, and a phone, can't put one there", async () => {
  const post = (key: string) => fetch(`${sam.base}shared-todos`, { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" }, body: `{"todos":[]}` });
  assert.deepEqual([(await post("f".repeat(64))).status, (await post(sam.token)).status, (await post(token)).status], [404, 404, 200]);
  assert.equal((await call(robin, "POST", "reminders/t-000000000000/share", { on: true })).status, 404);
  assert.equal((await call(robin, "POST", `reminders/${typedId("own-1")}/share`, {})).status, 400);
});

// MARK: Side by side

/** Two lists with the wire between them in the test's hands: `cross` takes what's new each way until nothing is. */
function pair() {
  const side = (me: string, name: string) => {
    const todos = new Todos(new DatabaseSync(":memory:")), heard = { n: 0 };
    return { todos, heard, shared: new Shared(todos, { name, me, url: "http://127.0.0.1:1", token }, () => { heard.n++; }) };
  };
  const a = side("Robin", "Sam"), b = side("Sam", "Robin");
  const real = globalThis.fetch;
  let sent: any[] = [];
  const carry = async (from: typeof a, to: typeof a, lose = false) => {
    globalThis.fetch = (async (_url: string, init: any) => { sent.push(JSON.parse(init.body)); to.shared.receive(JSON.parse(init.body)); return new Response("{}", { status: lose ? 503 : 200 }); }) as any;
    try { await from.shared.deliver(); await from.shared.deliver(Date.now() + 120_000); } finally { globalThis.fetch = real; }
  };
  const cross = async () => { for (let i = 0; i < 6; i++) { const n = sent.length; await carry(a, b); await carry(b, a); if (sent.length === n) return i; } assert.fail("it never settles"); };
  const at = (s: typeof a, id: string) => { const r = s.todos.kept(id); return r && [r.title, r.state, r.due && r.due.length > 10 ? new Date(r.due).toISOString() : r.due]; };
  const same = (id: string) => assert.deepEqual(at(a, id), at(b, id));
  return { a, b, cross, carry, at, same, sent: () => sent };
}
const add = (s: ReturnType<typeof pair>["a"], title: string, more: object = {}) => { const { id } = s.todos.create({ title, clientId: title, ...more }); s.shared.share(id, true); return id; };

test("both change it at once: a new time and a Done both stay, and it settles", async () => {
  const { a, b, cross, at, same } = pair(), id = add(a, "Book the ferry");
  await cross();
  a.todos.patch(id, { due: "2030-05-01T09:00:00-07:00" });
  b.todos.done(id);
  await cross();
  assert.deepEqual(at(a, id), ["Book the ferry", "done", "2030-05-01T16:00:00.000Z"]);
  same(id);
});

test("both rename it at once: one name wins, the same on both", async () => {
  for (let i = 0; i < 8; i++) {
    const { a, b, cross, same } = pair(), id = add(a, "Paint");
    await cross();
    a.todos.patch(id, { title: "Paint the hall" });
    b.todos.patch(id, { title: "Paint the shed" });
    await cross();
    same(id);
  }
});

test("Done, open again, let go and taken back cross, and a day stays a day with a ping of its own", async () => {
  const { a, b, cross, at, same } = pair(), id = add(a, "Bins", { due: "2030-05-01" });
  await cross();
  assert.deepEqual([at(b, id)![2], b.todos.kept(id)!.pinged], ["2030-05-01", 0]);
  for (const step of [() => b.todos.done(id), () => a.todos.reopen(id, null), () => a.todos.letgo(id), () => b.todos.reopen(id, null), () => a.todos.remove(id), () => a.todos.reopen(id, null)]) {
    step();
    await cross();
    same(id);
  }
  assert.equal(at(b, id)![1], "open");
});

test("one whose time has passed when it gets there doesn't ping", async () => {
  const { a, b, cross } = pair(), id = add(a, "Call", { due: new Date(Date.now() - 60_000).toISOString() });
  await cross();
  assert.deepEqual(b.todos.duePings(), []);
  assert.ok(b.todos.kept(id));
});

test("an answer that got lost, or one that comes twice, changes nothing more", async () => {
  const { a, b, carry, cross, sent } = pair(), id = add(a, "Milk");
  await carry(a, b, true);
  b.todos.done(id);
  for (const again of [...sent()]) b.shared.receive(again);
  await cross();
  assert.deepEqual([a.todos.kept(id)!.state, b.todos.list().length], ["done", 1]);
  const heard = b.heard.n;
  b.shared.receive(sent().at(-1));
  assert.equal(b.heard.n, heard);
});

test("off again, each keeps a copy of their own, and sharing it again gives theirs what this one says", async () => {
  const { a, b, cross, at } = pair(), id = add(a, "Garden");
  await cross();
  b.shared.share(id, false);
  await cross();
  a.todos.patch(id, { title: "Garden, front" });
  b.todos.done(id);
  await cross();
  assert.deepEqual([at(a, id), at(b, id)], [["Garden, front", "open", null], ["Garden", "done", null]]);
  assert.deepEqual([a.todos.json(a.todos.kept(id)!), b.todos.json(b.todos.kept(id)!)].map((t: any) => t.shared), [undefined, undefined]);
  a.shared.share(id, true);
  await cross();
  assert.deepEqual(at(b, id), ["Garden, front", "open", null]);
});

test("why, the next step and where it came from stay home", async () => {
  const { a, b, cross, sent } = pair(), id = add(a, "Gift", { why: "a secret reason", threadId: "t-secret", origin: { kind: "thread", label: "From secrets", threadId: "t-secret" } });
  a.todos.patch(id, { nextStep: "a secret step" });
  await cross();
  assert.doesNotMatch(JSON.stringify(sent()), /secret/);
  assert.equal(b.todos.kept(id)!.why, null);
});

test("one that can't be read is left out, and the rest go on", async () => {
  const { a, b, cross, sent } = pair(), id = add(a, "Good");
  await cross();
  const good = sent()[0].todos[0], with_ = (field: string, said: object) => ({ id: "t-aaaaaaaaaaaa", fields: { ...good.fields, [field]: { ...good.fields[field], ...said } } });
  const bad = [{ id: "../x", fields: good.fields }, { id: "t-aaaaaaaaaaaa" }, null, with_("title", { v: "" }), with_("title", { v: "x".repeat(301) }), with_("notes", { v: "" }), with_("due", { v: "whenever" }), with_("state", { v: "gone" }),
    with_("on", { v: "yes" }), with_("title", { at: [1e16, "0".repeat(16)] }), with_("title", { at: [1, "x' or 1"] }), with_("title", { at: null })];
  for (let i = 0; i < bad.length; i += 5) b.shared.receive({ todos: bad.slice(i, i + 5) });
  assert.deepEqual(b.todos.list().map((r) => r.id), [id]);
  assert.throws(() => b.shared.receive({ todos: "x" } as any), /can't be read/);
  assert.throws(() => b.shared.receive({ todos: Array(11).fill(good) } as any), /can't be read/);
});

test("with someone else as the peer, what was shared with the one before doesn't go to them", async () => {
  const { a, cross } = pair(), id = add(a, "Ours");
  await cross();
  a.todos.patch(id, { title: "Ours, changed" });
  const next = new Shared(a.todos, { name: "Alex", me: "Robin", url: "http://127.0.0.1:1", token: "e".repeat(64) }, () => {});
  const real = globalThis.fetch, went: any[] = [];
  globalThis.fetch = (async (_: string, init: any) => { went.push(init.body); return new Response("{}"); }) as any;
  try { await next.deliver(); } finally { globalThis.fetch = real; }
  assert.deepEqual(went, []);
  assert.equal((a.todos.json(a.todos.kept(id)!) as any).shared, undefined);
});

test("the agent shares one by its id, and its list says so", async () => {
  const { a } = pair(), { id } = a.todos.create({ title: "Call the plumber" });
  const say = async (name: string, args: object) => (await runTool([...a.shared.tools(), ...todoTools(a.todos, { turnId: "c", threadId: "messages", threadTitle: "", messageId: "m", card: () => {}, changed: () => {} })], name, args)).text;
  assert.match(await say("todo_share", { id }), /on Sam's list too/);
  assert.match(await say("todo_list", {}), /Call the plumber \[shared with Sam\]/);
  assert.match(await say("todo_unshare", { id }), /stays on both lists/);
  assert.doesNotMatch(await say("todo_list", {}), /shared/);
  assert.match(await say("todo_share", { id: "t-nope" }), /^Couldn't/);
});

test("a long title of emoji, and long notes, cross whole", async () => {
  const { a, b, cross, same } = pair(), title = "\u{1f331}".repeat(300), notes = "n".repeat(50_000);
  const id = add(a, title, { notes });
  await cross();
  assert.deepEqual([b.todos.kept(id)!.title, b.todos.kept(id)!.notes], [title, notes]);
  a.todos.patch(id, { notes: notes + " and more" });
  await cross();
  assert.equal(b.todos.kept(id)!.notes, notes + " and more");
  same(id);
  const long = a.todos.create({ title: "Too long", notes: "n".repeat(400_000) });
  assert.throws(() => a.shared.share(long.id, true), /too long to share/);
});

test("notes that grow too long stay here, and everything else about it still crosses, Off too", async () => {
  const { a, b, cross, at } = pair(), id = add(a, "Plan", { notes: "short" });
  await cross();
  a.todos.patch(id, { notes: "n".repeat(310_000), title: "Plan B" });
  await cross();
  assert.deepEqual([b.todos.kept(id)!.title, b.todos.kept(id)!.notes, a.todos.kept(id)!.notes.length], ["Plan B", "short", 310_000]);
  a.todos.patch(id, { notes: "short again" });
  await cross();
  assert.equal(b.todos.kept(id)!.notes, "short again");
  a.todos.patch(id, { notes: "n".repeat(310_000) });
  a.shared.share(id, false);
  await cross();
  b.todos.done(id);
  await cross();
  assert.deepEqual([at(a, id)![1], (b.todos.json(b.todos.kept(id)!) as any).shared], ["open", undefined]);
});

test("taken off while there's no peer, what's written after stays home when there is one again", async () => {
  const { a, b, cross } = pair(), id = add(a, "Gift");
  await cross();
  takeOff(a.todos.db, id);
  a.todos.patch(id, { title: "Gift for Sam" });
  await cross();
  assert.equal(b.todos.kept(id)!.title, "Gift");
  assert.equal((b.todos.json(b.todos.kept(id)!) as any).shared, undefined);
  takeOff(new DatabaseSync(":memory:"), id);
});

test("both share it again at once: one of the two versions wins, whole", async () => {
  for (let i = 0; i < 12; i++) {
    const { a, b, cross, same } = pair(), id = add(a, "Start");
    await cross();
    for (const [s, who] of [[a, "A"], [b, "B"]] as const) {
      s.shared.share(id, false);
      s.todos.patch(id, { title: who });
      s.shared.share(id, true);
      s.todos.patch(id, { notes: `${who}'s notes` });
      if (who === "A") { s.todos.patch(id, { title: "A" }); (s.shared as any).look(id); s.todos.patch(id, { notes: "A's notes, longer" }); }
    }
    await cross();
    same(id);
    const { title, notes } = a.todos.kept(id)!;
    assert.deepEqual([notes, b.todos.kept(id)!.notes], Array(2).fill(title === "A" ? "A's notes, longer" : "B's notes"));
  }
});

test("sharing again wins over anything the other side changed before it heard", async () => {
  const { a, b, cross, at, same } = pair(), id = add(a, "Start");
  await cross();
  for (const title of ["B one", "B two", "B three"]) { b.todos.patch(id, { title }); (b.shared as any).look(id); }
  a.shared.share(id, false);
  a.todos.patch(id, { title: "Mine" });
  a.shared.share(id, true);
  await cross();
  assert.equal(at(a, id)![0], "Mine");
  same(id);
  b.todos.patch(id, { title: "After that" });
  await cross();
  assert.deepEqual([at(a, id)![0], at(b, id)![0]], ["After that", "After that"]);
});

test("one of this list's own under the same id stays as it is", async () => {
  const { a, b, cross } = pair();
  b.todos.create({ clientId: "same", title: "Private to Sam" });
  const id = add(a, "same");
  a.todos.patch(id, { title: "Robin's" });
  await cross();
  assert.equal(b.todos.kept(id)!.title, "Private to Sam");
  assert.equal((b.todos.json(b.todos.kept(id)!) as any).shared, undefined);
});

test("a tap that's sent again after its answer got lost doesn't share it again", async () => {
  const { a, b, cross } = pair(), { id } = a.todos.create({ title: "Garden" });
  a.shared.share(id, true, "tap-1");
  await cross();
  b.shared.share(id, false, "tap-2");
  await cross();
  a.todos.patch(id, { notes: "only mine now" });
  a.shared.share(id, true, "tap-1");
  await cross();
  assert.equal(b.todos.kept(id)!.notes, null);
  // An older one than the last, too.
  a.shared.share(id, true, "tap-4");
  a.shared.share(id, false, "tap-5");
  a.todos.patch(id, { notes: "only mine again" });
  for (const tap of ["tap-1", "tap-4"]) a.shared.share(id, true, tap);
  await cross();
  assert.equal((a.todos.json(a.todos.kept(id)!) as any).shared, undefined);
  a.todos.patch(id, { notes: "only mine now" });
  a.shared.share(id, true, "tap-3");
  await cross();
  assert.equal(b.todos.kept(id)!.notes, "only mine now");
});

test("a new peer gets one that's shared with them, unchanged since the last peer had it", async () => {
  const { a, cross } = pair(), id = add(a, "Ours");
  await cross();
  const next = new Shared(a.todos, { name: "Alex", me: "Robin", url: "http://127.0.0.1:1", token: "e".repeat(64) }, () => {});
  const real = globalThis.fetch, went: any[] = [];
  globalThis.fetch = (async (_: string, init: any) => { went.push(...JSON.parse(init.body).todos); return new Response("{}"); }) as any;
  try { next.share(id, true); await next.deliver(); await next.deliver(); } finally { globalThis.fetch = real; }
  assert.deepEqual(went.map((t) => t.id), [id]);
});

test("both ping at the very same moment, and a day pings at 9 where each person is", async () => {
  const { a, b, cross } = pair();
  b.todos.mornings(new Zone("America/New_York"));
  a.todos.mornings(new Zone("America/Los_Angeles"));
  const timed = add(a, "Call", { due: "2030-01-01T17:00:49Z" }), day = add(a, "Bins", { due: "2030-01-01", zone: new Zone("America/Los_Angeles") });
  await cross();
  assert.deepEqual([a, b].map((s) => s.todos.kept(timed)!.ping_at), Array(2).fill("2030-01-01T17:00:49.000Z"));
  assert.deepEqual([a, b].map((s) => s.todos.kept(day)!.ping_at), ["2030-01-01T17:00:00.000Z", "2030-01-01T14:00:00.000Z"]);
});

test("Undo and Redo on a card leave what the other person changed since, and still undo the rest", async () => {
  const { a, b, cross, at, same } = pair(), id = add(a, "Start");
  await cross();
  const card = { type: "reminder-update", action: "rename", id, title: "Second" };
  a.todos.change(id, "rename", { title: "Second" });
  await cross();
  b.todos.patch(id, { title: "Third" });
  await cross();
  a.todos.update(card, "undo");
  await cross();
  assert.equal(at(a, id)![0], "Third");
  same(id);
  a.todos.change(id, "complete");
  await cross();
  a.todos.update({ type: "reminder-update", action: "complete", id }, "undo");
  await cross();
  assert.deepEqual([at(b, id)![0], at(b, id)![1]], ["Third", "open"]);
  same(id);
});

test("Undo leaves the other person's newer time, even in the same minute", async () => {
  const { a, b, cross } = pair(), id = add(a, "Call");
  await cross();
  a.todos.change(id, "move", { due: "2030-01-01T11:00:12Z" });
  await cross();
  b.todos.patch(id, { due: "2030-01-01T11:00:49Z" });
  await cross();
  a.todos.update({ type: "reminder-update", action: "move", id, due: "2030-01-01T11:00:12Z" }, "undo");
  await cross();
  assert.deepEqual([a, b].map((s) => s.todos.kept(id)!.ping_at), Array(2).fill("2030-01-01T11:00:49.000Z"));
});

test("whatever the two of them do, in any order, it settles, and what's shared is the same on both", async () => {
  let seed = 20_261_227;
  const pick = (n: number) => { seed = (seed * 48_271) % 2_147_483_647; return seed % n; };
  for (let history = 0; history < 150; history++) {
    const { a, b, cross, carry, same } = pair(), id = add(a, "Start");
    await cross();
    for (let step = 0; step < 25; step++) {
      const [s, to] = pick(2) ? [a, b] : [b, a], { todos, shared } = s, open = todos.get(id);
      const does = [
        () => open && todos.patch(id, { title: `T${step}` }), () => open && todos.patch(id, { notes: `N${step}` }), () => open && todos.patch(id, { due: `2030-01-${10 + pick(20)}` }),
        () => open && todos.patch(id, { due: `2030-01-10T10:0${pick(10)}:3${pick(10)}Z` }), () => open && todos.done(id), () => todos.reopen(id, null), () => open && todos.letgo(id), () => todos.remove(id),
        () => open && shared.share(id, false, `t${pick(6)}`), () => open && shared.share(id, true), () => carry(s, to), () => carry(s, to, true), () => cross(),
      ];
      await does[pick(does.length)]();
    }
    await cross();
    const on = [a, b].map((s) => Boolean(s.todos.sharedWith(id)));
    assert.equal(on[0], on[1], `history ${history}`);
    if (on[0]) { same(id); assert.equal(a.todos.kept(id)!.notes, b.todos.kept(id)!.notes, `history ${history}`); }
  }
});
