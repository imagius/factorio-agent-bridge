# Factorio Agent Bridge

![The agent building a smelting cell](docs/demo.gif)

*Every frame is the bridge's own `scan` output, rendered at one character per tile, while an agent builds a
smelting cell on an iron patch: five burner drills, five feeder belts into one trunk, a furnace, an
inserter and a chest. Recorded on a scratch map with materials granted via the `give` verb so the clip shows
the build rather than a mining session — the honest, inventory-paid version is everything else in this
repo.*

## What it is

An interface that lets an AI agent play Factorio through tool calls instead of a keyboard and mouse.

A small Lua mod exposes about thirty functions over Factorio's built-in RCON — look at the world, mine,
craft, place, walk, talk — and a dependency-free Python client (stdlib only) calls them. Nothing else is
needed: no reflection hooks, no memory reading, no input injection.

```
   agent  ──►  Python client (client/rcon.py)  ──►  RCON :25575  ──►  control.lua (this mod)  ──►  game
                   json in / json out
```

## Why this exists

Writing a Factorio bot with screen capture and simulated clicks is fragile and slow, and there is a
sanctioned channel sitting right there: RCON. The missing piece is a *game-shaped* API. This mod is that
piece — `scan` returns an ASCII map of what's around you, `mine` returns what a tile yielded, `place`
returns whether the placement was legal and why not when it wasn't.

## The play model (read this before judging it)

**The agent still pays.** Every item placed, and every item crafted, comes out of the agent character's
own inventory. Crafting walks the recipe tree and requires the ingredients to actually be there; placing
requires the item to be in hand. The mod bypasses *clicking*, not *the economy*.

One exception is documented on purpose: `give(item, count)` puts items straight into the inventory. It is a
development verb. If you use it, you are no longer playing the game, you are puppeteering a save file.
Everything else is honest.

## Install

**Server side**

1. Copy the `magius-bridge_0.1.0/` folder from this repo straight into the server's `mods/` directory.
   Factorio requires the folder name to match `name_version` in `info.json`, which is why it is shipped
   as a folder rather than as loose files:

   ```
   unzip -q factorio-agent-bridge.zip        # or: git clone <repo>
   cp -r factorio-agent-bridge/magius-bridge_0.1.0 /path/to/factorio/mods/
   ```
2. In `config/config.ini` (or your launch flags) set the RCON password and port:
   ```ini
   [rcon]
   port=25575
   password=changeme
   ```
3. Add the mod to `mod-list.json` (the server writes this on first run) and start headless:
   ```
   ./bin/x64/factorio --start-server save.zip
   ```

**Client side**

```bash
export FACTORIO_RCON_HOST=127.0.0.1        # default
export FACTORIO_RCON_PORT=25575            # default
export FACTORIO_RCON_PASSWORD_FILE=~/.factorio/rcon.pass
```

The client is pure standard library:

```python
import rcon
rc = rcon.Rcon()
print(rc.json("state")["counts"]["transport-belt"])
```

## What is in this repo

```
factorio-agent-bridge/
├── magius-bridge_0.1.0/     the mod — copy this folder into mods/
│   ├── info.json
│   └── control.lua          every remote-interface call lives here
├── client/rcon.py           stdlib-only RCON client, env-var configured
├── examples/first_steps.py  a runnable first session
├── CHANGELOG.md
└── LICENSE                  MIT
```

## Command reference

All functions are registered as `remote.add_interface('magius', A)` and are called as
`remote.call('magius', '<name>', ...)` from a remote call, or via the client's `json(<name>, *args)`.
Every return value is a Lua table that the client serialises as JSON.

**Observe**

| Call | Arguments | Returns |
|---|---|---|
| `state` | — | tick, game speed, evolution %, pollution, entity counts, enemy count, inventory summary |
| `counts` | — | the entity counts only |
| `slots` | — | inventory slots by item |
| `scan` | `x, y, radius, step` | ASCII map of the area, one char per entity type (`b` belt, `D` drill, `S` spawner …) |
| `events` | `n` | the last *n* logged bridge events (mines, placements, deaths) |
| `info` | `x, y` | what is on a tile: name, type, health, contents |
| `recipes` | `filter` | craftable recipes, optionally filtered by substring |
| `techs` | `researched_only` | technologies and their state |

**Gather**

| Call | Arguments | Returns |
|---|---|---|
| `mine` | `x, y, count` | what was mined, or `err` if the tile is empty |
| `mine_scan` | `x, y, radius, resource, limit` | candidate resource tiles, nearest first |
| `mine_many` | `x, y, radius, resource, count` | mines several tiles of the same resource |
| `harvest` | `x, y, radius, type, limit` | trees and rocks |
| `collect_all` | `x, y, radius` | sweeps loose items on the ground into inventory |
| `take` | `x, y, count, kind` | take from a container, furnace or machine |

**Build**

| Call | Arguments | Returns |
|---|---|---|
| `place` | `item, name, x, y, dir` | `ok`, or the reason it failed |
| `place_many` | `{{item,name,x,y,dir}, …}` | count placed and per-item failures |
| `remove` | `x, y` | deconstructs what is on the tile |
| `clear_area` | `x, y, radius` | removes everything in the radius |
| `set_recipe` | `x, y, recipe` | sets an assembling machine's recipe |
| `orient_inserter_to` | `x, y, tx, ty` | points an inserter at a target |
| `put` / `put_into` | `x, y, item, count, kind[, radius]` | inserts into a machine or chest |
| `drop` | `item, count` | drops on the ground |

**Craft and progress**

| Call | Arguments | Returns |
|---|---|---|
| `craft` | `recipe, count, depth` | how many were made, what was missing, recurses up to 6 deep |
| `research` | `tech` | queues a technology |
| `service_furnaces` | `x, y, radius, ore, plate_limit` | tops up furnaces and takes output |
| `move` | `x, y` | walks the character toward a position |
| `say` | `text` | chat |
| `speed` | `n` | game speed multiplier |
| `give` | `item, count` | **cheat verb** — spawns items, see the play model above |

## A first session

```python
import rcon
rc = rcon.Rcon()

print(rc.json("state")["counts"])          # what the base already has
print(rc.json("scan", 0, 0, 24, 4)["map"])  # ASCII look around

print(rc.json("mine", -3.5, 4.5, 3))        # a tree, three swings
print(rc.json("craft", "wooden-chest", 1))  # recipe tree checked against inventory
print(rc.json("place", "wooden-chest", "wooden-chest", 2, 2, 0))
```

`examples/first_steps.py` runs that sequence and prints each result.

## Limitations, honestly

- **One surface.** `game.surfaces[1]` only. Space platforms, Vulcanus and friends are not wired up.
- **No GUI.** Anything that requires a window click is out of reach; the API covers the verbs that don't.
- **RCON is a trusted channel.** Anyone who can reach port 25575 with the password can run this API, and
  Factorio's RCON has no per-user permissions. Bind it to loopback or a private network, never the internet.
- **The map is coarse.** `scan` samples on a `step` grid; it will miss entities smaller than the step.
- **No blueprint support yet.** Placement is one entity at a time or an explicit list.

## What it was built for

This exists so an agent can be given a goal ("get to automated iron plates") and work it through tool
calls, with every action observable in the game and auditable afterwards through `events`. That is also
its best use as a demo: the whole run is a JSON log of what the agent did and what the game said back.

## License

MIT — see `LICENSE`. Use it, fork it, ship it inside your own server setup; a link back is nice but not
required.
