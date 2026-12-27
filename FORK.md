# This fork

A fork of [krispuckett/halfwild](https://github.com/krispuckett/halfwild) with two more animals, an orca and a teacup pig, two things for a pair of people on one Mac (handing work to each other, sharing to-dos, and picking who answers from the phone), and more for the agent to know: a memory, notes to look in, and services like a calendar. Everything else is Kris's. `AGENTS.md` still holds for the whole repo; this file says only what's different here.

## Branches

- **`main`** is Kris's `main`, commit for commit. Nothing of ours goes on it.
- **`fork/ours`** is what we build and run: his code, with our changes on top.

`upstream` is his repo and can't be pushed to from here. Never open a pull request there unless its owner asks: `gh pr create` picks the parent repo by default, so always pass `--repo alecramos-sudo/halfwild --base fork/ours`.

## What's ours

| What | Where |
|---|---|
| The orca, the app's own animal | `app/Agent/World/IslandPixelOrca.metal`, `IslandPixelOrcaSim.swift`, `orca` and `own` in `IslandAnimal.swift` |
| The teacup pig, picked in Settings, Animal | `app/Agent/World/IslandPixelPiglet.metal`, `IslandPixelPigletSim.swift`, its line in `IslandAnimal.swift` |
| The scripts that draw them | `app/scripts/animals/` |
| The hooks they hang on | `dress` in `IslandPixelDolphinSim.swift` and `IslandPixelCorgiSim.swift`, `PIXEL_DRESS` in the two shaders |
| Handing work to the other person on the same Mac | `server/handoffs.ts`, its wiring in `server.ts` and `turn.ts`, `test/handoffs.test.ts`, and `peer` and `handOff` in the app |
| To-dos on both their lists | `server/shared.ts`, `mirror` and `sharedWith` in `todos.ts`, `test/shared.test.ts`, and `shared`, `todosShare` and Share with in the app |
| Picking who answers from the phone | `server/agents/choices.ts`, `answerWith` in `server.ts`, `./halfwild agents`, `test/choices.test.ts`, and Runs on in the app's Settings |
| What the agent knows and can reach | `server/kits.ts` (what one is), `memory.ts`, `library.ts`, `connections.ts` with `mcp-client.ts`, `walk.ts`, `test/kits.test.ts` |
| What those needed of his code | tools that can wait (`AgentTool.run`), `schema` and `sites` in `agents/agent.ts`, `web` in `agents/claude/claude.ts`, `YES` in `cards.ts`, 12 steps a turn for Claude, a longer memo in `media.ts` |
| A background server's own name, for two on one Mac | `service` in `config.ts`, `bg_label` in `halfwild` |
| What the tests know about the animals | the list of ids and the shared homes in `app/AgentTests/IslandTests.swift` |

The orca is the dolphin's performance in another skin, and the pig is the corgi's. So a fix of Kris's to either reaches ours by itself. When he redraws the dolphin or the corgi, run the script again:

```
uv run --with pillow app/scripts/animals/orca.py
uv run --with pillow app/scripts/animals/piglet.py
```

They write the `.metal` and the `Sim.swift` files, so change the scripts and never those. To see an animal without building the app, `app/scripts/animals/preview.sh Orca /tmp/orca` draws a whole turn at four hours of the day.

## Taking Kris's changes

1. Move `main` up to his: `gh repo sync alecramos-sudo/halfwild --branch main`. It only ever goes forward. If it can't, stop and ask.
2. Read what came in before running any of it: new downloads, new addresses, anything that starts by itself, and changes to what an agent may do.
3. Merge `main` into a branch off `fork/ours`. In a conflict, take his version when it makes things safer or faster. When it changes how something of ours works, ask.
4. Draw both animals again if the dolphin or the corgi changed, then `./halfwild verify`.
5. Open a pull request into `fork/ours`.

One of the guide's tests, "each thing that's wrong with Codex has its own words", fails on a Mac that has Codex from Homebrew. It fails on his code too, so it isn't ours to fix here.

## Never in this repo

It's public. Names, addresses, team ids, keys and anything about the people who use it stay in the files git ignores (`server/config.json`, `server/.env`, `server/persona.md`). `app/Brand.xcconfig` isn't ignored and setup writes a team id into it, so leave that change out of a commit.
