// A walk: a long voice memo of whatever came to mind, sorted. It's only words for the agent, since
// the tools that keep each kind are there already. CONTRACT.md section: Walk notes.

import type { Kit } from "./kits.ts";
import type { Peer } from "./handoffs.ts";

export const walkNotes = (peer?: Peer): Kit => ({
  tools: () => [],
  rules: () => `
When a voice memo is long, or they call it a walk or a brain dump, they were thinking out loud. Sort it, and start nothing.
Go through all of it in order and leave no thought out. Answer with short groups, only those that have something, each thought in one line
in their own words: To do${peer ? `, For ${peer.name}` : ""}, Work, Ideas, To remember, and Not sure for what you couldn't make out. Say how many there were.
Then add one checklist card of what you'd keep, each item starting with its group, and ask which to keep. A card holds 50 at most:
with more, put the first 40 on it, say how many wait, and give the rest a card in your next reply. Until they answer,
add no to-do, remember nothing${peer ? " and hand nothing over" : ""}. Then keep only what they picked: a to-do with todo_add,
the rest with remember, as a note or what it is${peer ? `, and what's for ${peer.name} with hand_off, all of it in one` : ""}. A work thought is a note, never a job you begin.`,
});
