# Changelog

## 0.1.0 — 2026-11-30

First public release.

- ~30 remote-interface calls covering observation (`state`, `scan`, `info`, `events`), gathering
  (`mine`, `mine_scan`, `mine_many`, `harvest`, `collect_all`, `take`), building (`place`, `place_many`,
  `remove`, `clear_area`, `set_recipe`, `orient_inserter_to`, `put`, `put_into`, `drop`) and progress
  (`craft`, `research`, `service_furnaces`, `move`, `say`, `speed`).
- Inventory-backed play model: placing and crafting are paid for out of the character's own inventory;
  crafting walks the recipe tree.
- Event log (`storage.events`, capped at 5000) for auditing what the agent did.
- Dependency-free Python RCON client with environment-based configuration.
