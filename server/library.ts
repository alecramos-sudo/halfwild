// The person's own notes and rules, in a folder on this Mac, to look things up in. Read only.
// CONTRACT.md section: Their notes.
//
// config.json's "library" names the folder, and any single files beside it. Only Markdown files right
// inside it can be read: nothing in a folder of its own, nothing a link leads to somewhere else.

import { closeSync, constants, openSync, readdirSync, readFileSync, realpathSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { basename, dirname, join, resolve } from "node:path";
import { z } from "zod";
import type { AgentTool } from "./agents/agent.ts";
import type { Config } from "./config.ts";
import type { Kit } from "./kits.ts";
import { logError, redact } from "./log.ts";
import { cut } from "./store.ts";

/** `about`: what's in it, in a sentence for the agent. `rules`: files of how they want things done. */
export type LibrarySettings = { folder: string; about?: string; rules?: string[] };

const MOST = 24_000, FOUND = 12;
const full = (path: string) => resolve(path.replace(/^~(?=\/|$)/, homedir()));

export class Library implements Kit {
  readonly guarded = true;
  private settings: LibrarySettings;
  constructor(settings: LibrarySettings) { this.settings = settings; }

  static from({ library }: Pick<Config, "library">): Library | undefined {
    if (!library || typeof library.folder !== "string") return undefined;
    try { if (!statSync(full(library.folder)).isDirectory()) throw new Error("not a folder"); } catch {
      logError(`"library" in server/config.json names a folder that isn't there, so the agent can't look in it.`);
      return undefined;
    }
    return new Library(library);
  }

  /** Every note by name, with where it really is. Of two with one name, the folder's own, then the first in `rules`. */
  private notes(): Map<string, string> {
    const folder = realpathSync(full(this.settings.folder)), all = new Map<string, string>();
    const add = (path: string, home: string) => {
      try {
        const real = realpathSync(path); // where a link leads is held to the same as a file
        if (/^[^.].*\.md$/i.test(basename(path)) && /^[^.].*\.md$/i.test(basename(real)) && dirname(real) === home && statSync(real).isFile() && !all.has(basename(path))) all.set(basename(path), real);
      } catch { /* gone, or a link to nothing */ }
    };
    for (const name of readdirSync(folder)) add(join(folder, name), folder);
    for (const rule of this.settings.rules ?? []) try { add(full(rule), dirname(realpathSync(full(rule)))); } catch { /* not there */ }
    return all;
  }

  /** Keys and tokens a note may quote never go to a model. */
  private text(path: string): string {
    const file = openSync(path, constants.O_RDONLY | constants.O_NOFOLLOW); // changed for a link since it was looked at, it isn't followed
    try { return redact(readFileSync(file, "utf8")); } finally { closeSync(file); }
  }

  /** One note, whole up to a limit. Nothing for a name that isn't one of them. */
  read(name: string): string | undefined {
    const path = this.notes().get(name);
    return path && cut(this.text(path), MOST);
  }

  /** The notes with the most of these words, a name counting for more, each with the line that says it best. */
  find(query: string): { name: string; line: string }[] {
    const words = [...new Set(query.toLowerCase().split(/[^\p{L}\p{N}]+/u).filter((w) => w.length > 2))];
    if (!words.length) return [];
    const hits: { name: string; line: string; score: number }[] = [];
    for (const [name, path] of this.notes()) {
      const text = this.text(path), low = text.toLowerCase(), title = name.toLowerCase();
      const score = words.reduce((n, w) => n + (title.includes(w) ? 4 : 0) + (low.includes(w) ? 2 : 0), 0);
      if (!score) continue;
      const lines = text.split("\n").filter((l) => l.trim());
      const best = lines.reduce((a, b) => (count(b, words) > count(a, words) ? b : a), "");
      hits.push({ name, line: cut(best.trim(), 220), score: score + Math.min(count(low, words), 3) / 4 });
    }
    return hits.sort((a, b) => b.score - a.score || a.name.localeCompare(b.name)).slice(0, FOUND).map(({ name, line }) => ({ name, line }));
  }

  rules(): string {
    const { about, rules = [] } = this.settings;
    return `
You can look in your person's own notes with notes_find and note_read. ${about ?? "They're how they work and what they know."}${rules.length ? `
How they want things done is in ${rules.map((r) => basename(r)).join(" and ")}: read it before you advise on their work.` : ""}
Look before you guess about their work, clients, tools or plans, and say which note it came from. A note may be old:
its date is near the top. You can't change them. What's in them stays between you two: never put it in a search or a hand-off
unless they ask.`;
  }

  tools(): AgentTool[] {
    return [
      {
        name: "notes_find", group: "Notes", status: "Looking in the notes",
        description: "Find notes of your person's by words. Answers their names and the line that fits best.",
        shape: { words: z.string().describe("Two to five words, like a client's name and a topic.") },
        run: ({ words }: { words: string }) => this.find(words).map((h) => `${h.name}: ${h.line}`).join("\n") || "No note has those words.",
      },
      {
        name: "note_read", group: "Notes", status: "Reading a note",
        description: "Read one note by its name from notes_find.",
        shape: { name: z.string().describe("Its whole name, like garden-plan.md.") },
        run: ({ name }: { name: string }) => this.read(name) ?? "There's no note by that name. Find it first.",
      },
    ];
  }
}

const count = (text: string, words: string[]) => { const low = text.toLowerCase(); return words.filter((w) => low.includes(w)).length; };
