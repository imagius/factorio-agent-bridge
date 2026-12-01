#!/usr/bin/env python3
"""Walk up to a running server and do the smallest useful things.

    FACTORIO_RCON_PASSWORD_FILE=~/.factorio/rcon.pass python3 first_steps.py
"""
import json
import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent / "client"))
import rcon  # noqa: E402


def show(label, value):
    print(f"\n== {label} ==")
    print(json.dumps(value, indent=2)[:1200])


def main():
    rc = rcon.Rcon()
    show("state", {k: v for k, v in rc.json("state").items() if k in ("tick", "surface", "enemies")})

    around = rc.json("scan", 0, 0, 16, 4)
    show("what is around the spawn", around.get("map", around))

    # find the nearest tree and chop it three times
    trees = rc.json("harvest_scan", 0, 0, 24) if hasattr(rc, "harvest_scan") else None
    got = rc.json("mine", 0, 0, 1)          # harmless if the tile is empty: returns ok=false
    show("mine a tile", got)

    show("craft a chest", rc.json("craft", "wooden-chest", 1))
    show("try to place it", rc.json("place", "wooden-chest", "wooden-chest", 3, 3, 0))
    show("last events", rc.json("events", 5))
    del trees


if __name__ == "__main__":
    main()
