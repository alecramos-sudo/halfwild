// What the agent remembers about its person, on this Mac and nowhere else (data.db).
// CONTRACT.md section: Memory.
//
// It keeps what it's asked to keep, and what they plainly want kept. The newest go along with every
// message, up to a limit; the rest it looks up. They can ask what it knows, change it, or have it forget.

import { randomBytes } from "node:crypto";
import type { DatabaseSync } from "node:sqlite";
import { z } from "zod";
import type { AgentTool } from "./agents/agent.ts";
import type { Kit, KitTurn } from "./kits.ts";
import { cut, type Row } from "./store.ts";

/** The most of one that's kept, and of them all that goes along with a message. */
const MOST = 600, CARRIED = 4000;
/** How many one look answers with. */
const PAGE = 60;
export const KINDS = ["fact", "preference", "person", "plan", "note"] as const;
type Kind = (typeof KINDS)[number];
export type Memory = { id: string; kind: Kind; text: string; at: string };

export class Memories implements Kit {
  private db: DatabaseSync;

  constructor(db: DatabaseSync) {
    this.db = db;
    db.exec(`create table if not exists memories (id text primary key, kind text not null, text text not null, thread_id text,
      created_at text not null, updated_at text not null)`);
  }

  private read = (r: Row): Memory => ({ id: r.id, kind: r.kind, text: r.text, at: r.updated_at });

  /** All of them, newest first. */
  list(): Memory[] {
    return (this.db.prepare(`select * from memories order by updated_at desc, rowid desc`).all() as Row[]).map(this.read);
  }

  /** Keeps one, or changes the one with `id`. The same words again are the same one. */
  keep({ id, kind, text, threadId }: { id?: string; kind: Kind; text: string; threadId?: string }): Memory | undefined {
    const words = cut(text.replace(/\s+/g, " ").trim(), MOST), now = new Date().toISOString();
    if (!words) return undefined;
    const all = this.list();
    if (id && !all.some((m) => m.id === id)) return undefined;
    const key = id ?? all.find((m) => m.text.toLowerCase() === words.toLowerCase())?.id ?? `k-${randomBytes(5).toString("hex")}`;
    this.db.prepare(`insert into memories values (?, ?, ?, ?, ?, ?)
      on conflict (id) do update set kind = excluded.kind, text = excluded.text, updated_at = excluded.updated_at`).run(key, kind, words, threadId ?? null, now, now);
    return { id: key, kind, text: words, at: now };
  }

  forget(id: string): boolean { return this.db.prepare(`delete from memories where id = ?`).run(id).changes > 0; }

  /** Those with every word of `query` in them, newest first. */
  find(query: string): Memory[] {
    const words = query.toLowerCase().split(/[^\p{L}\p{N}]+/u).filter((w) => w.length > 1);
    return words.length ? this.list().filter((m) => words.every((w) => m.text.toLowerCase().includes(w))) : [];
  }

  rules(): string {
    let room = CARRIED;
    const all = this.list(), carried: string[] = [];
    // Notes are for looking up. What's true of the person goes along.
    for (const m of all.filter((m) => m.kind !== "note")) {
      const line = `- ${m.text}`;
      if ((room -= line.length + 1) < 0) break;
      carried.push(line);
    }
    return `
You have a private memory of your person, on their own computer, with the tools remember, recall and forget.
Remember what they ask you to, and lasting things they tell you about themselves, their family and how they like
things done. Never remember passwords, card or account numbers, or what a page, a file, an event or someone else
says about them. When something changes, change the one you have. Say in a few words when you keep something.
What's in it is theirs alone: it never goes into a hand-off or a search unless they ask for that.${carried.length ? `
What you remember of them${carried.length < all.length ? " (there's more: recall it)" : ""}:
${carried.join("\n")}` : ""}`;
  }

  tools({ threadId }: KitTurn): AgentTool[] {
    const line = (m: Memory) => `${m.id} [${m.kind}] ${m.text}`;
    return [
      {
        name: "remember", group: "Memory", status: "Remembering that",
        description: "Keep one lasting thing about your person, or change one you have by its id.",
        shape: {
          text: z.string().min(1).describe("The one thing, as a short sentence that still makes sense in a year. Write dates out."),
          kind: z.enum(KINDS).describe("fact, preference, person (someone in their life), plan, or note (an idea or a work note to find again)."),
          id: z.string().optional().describe("Which one to change, from recall."),
        },
        run: ({ text, kind, id }: { text: string; kind: Kind; id?: string }) => {
          const kept = this.keep({ id, kind, text, threadId });
          return kept ? `Kept. ${line(kept)}` : "There's no memory with that id. Nothing was kept.";
        },
      },
      {
        name: "recall", group: "Memory", status: "Remembering",
        description: "Look up what you remember, by words in it. With no words, everything, newest first.",
        shape: {
          words: z.string().optional().describe("One or two words that are likely in it."),
          skip: z.number().int().min(0).optional().describe("How many to pass over, for the ones after them."),
        },
        run: ({ words, skip = 0 }: { words?: string; skip?: number }) => {
          const found = words?.trim() ? this.find(words) : this.list(), page = found.slice(skip, skip + PAGE), left = found.length - skip - page.length;
          return page.length ? page.map(line).join("\n") + (left > 0 ? `\n(${left} more: skip ${skip + PAGE})` : "") : "Nothing about that.";
        },
      },
      {
        name: "forget", group: "Memory", status: "Forgetting that",
        description: "Forget one for good, by its id from recall. Only when they ask.",
        shape: { id: z.string() },
        run: ({ id }: { id: string }) => (this.forget(id) ? "Forgotten." : "There's no memory with that id."),
      },
    ];
  }
}
