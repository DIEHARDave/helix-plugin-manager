#!/usr/bin/env python3
"""Check catalog.json and write plugin-manager/known_plugins.lua from it.

catalog.json (repository root) is the catalog. Helix Plugins Manager downloads it
from the main branch, so a plugin added there reaches every screen without
a new Helix Plugins Manager release. known_plugins.lua is the copy bundled with
the plugin, used until the first download and when GitHub can't be reached.

Run after every change to catalog.json, and commit both files:

    python tools/make_catalog.py          # check, then write known_plugins.lua
    python tools/make_catalog.py --check  # check only; fails if the .lua is stale

The rules here are the ones main.lua applies to the downloaded file
(catalog_entry), plus: no unknown keys, no duplicate ids. Fields are
described in the README, "The catalog".
"""

import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "catalog.json")
OUT = os.path.join(ROOT, "plugin-manager", "known_plugins.lua")

FORMAT = 1
KINDS = {"screen", "printer"}
PRINTERS = ("zmod", "flsun", "hydrakit", "u1", "kiln")
ID = re.compile(r"^[a-z][a-z0-9-]{1,31}$")
REPO = re.compile(r"^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$")
NAME = re.compile(r"^[A-Za-z0-9._-]{1,64}$")
PATH = re.compile(r"^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)*$")
FEATURE = re.compile(r"^[a-z0-9_]{1,32}$")
KEYS = ["id", "kind", "title", "repo", "path", "entry", "about", "printer", "printer_old", "with",
        "channel", "community", "firmware", "requires", "unless", "needs", "note"]
FIRMWARE = ("zmod", "flsun", "hydrakit", "u1", "kiln", "klipper")
OBJECT = re.compile(r"^[A-Za-z0-9_. -]{1,64}$")


def text(v, n):
    return isinstance(v, str) and 0 < len(v) <= n and "\n" not in v


def check_entry(e):
    """Problems with one entry (empty list = fine)."""
    bad = []
    if not isinstance(e, dict):
        return ["not an object"]
    for k in e:
        if k not in KEYS:
            bad.append(f"unknown key {k!r}")
    if not (isinstance(e.get("id"), str) and ID.match(e["id"])):
        bad.append("id: lowercase letters, digits and hyphens, 2-32, starting with a letter")
    kind = e.get("kind", "screen")
    if kind not in KINDS:
        bad.append(f"kind: one of {sorted(KINDS)}")
    if not (isinstance(e.get("repo"), str) and REPO.match(e["repo"])):
        bad.append("repo: owner/name")
    if "title" in e and not text(e["title"], 64):
        bad.append("title: one line, at most 64 characters")
    if "about" in e and not text(e["about"], 400):
        bad.append("about: one line, at most 400 characters")
    if "note" in e and not text(e["note"], 400):
        bad.append("note: one line, at most 400 characters")
    if "path" in e and not (isinstance(e["path"], str) and len(e["path"]) <= 128 and PATH.match(e["path"])
                            and ".." not in e["path"].split("/")):
        bad.append("path: a folder in the repository, like helixscreen/myplugin")
    if "entry" in e and not (isinstance(e["entry"], str) and NAME.match(e["entry"])):
        bad.append("entry: letters, digits, '.', '_' and '-'")
    if "printer" in e:
        p = e["printer"]
        if not (isinstance(p, dict) and p and all(k in PRINTERS and isinstance(v, str) and NAME.match(v)
                                                 for k, v in p.items())):
            bad.append(f"printer: an object with some of {PRINTERS}, each a plugin name")
    elif kind == "printer":
        bad.append('kind "printer" needs printer')
    if "printer" in e and kind != "printer":
        bad.append('printer is only for kind "printer"')
    if "printer_old" in e:
        p = e["printer_old"]
        if not (isinstance(p, dict) and p and all(k in PRINTERS and isinstance(v, str) and NAME.match(v)
                                                 for k, v in p.items())):
            bad.append(f"printer_old: an object with some of {PRINTERS}, each a plugin name")
        if kind != "printer":
            bad.append('printer_old is only for kind "printer"')
    if "with" in e and not (isinstance(e["with"], list) and all(isinstance(x, str) and ID.match(x) for x in e["with"])):
        bad.append("with: a list of plugin ids")
    if "channel" in e and e["channel"] not in ("stable", "dev"):
        bad.append('channel: "stable" or "dev"')
    if "community" in e and not isinstance(e["community"], bool):
        bad.append("community: true or false")
    if "firmware" in e and not (isinstance(e["firmware"], list) and e["firmware"]
                                and all(f in FIRMWARE for f in e["firmware"])):
        bad.append(f"firmware: a list of some of {FIRMWARE}")
    if "requires" in e:
        r = e["requires"]
        if not (isinstance(r, dict) and r and set(r) <= {"all", "any"}
                and all(isinstance(l, list) and l and all(isinstance(o, str) and OBJECT.match(o) for o in l)
                        for l in r.values())):
            bad.append('requires: {"all": [...], "any": [...]}, each a list of Klipper object names')
    if "unless" in e and not (isinstance(e["unless"], list) and e["unless"]
                              and all(isinstance(o, str) and OBJECT.match(o) for o in e["unless"])):
        bad.append("unless: a list of Klipper object names")
    if "needs" in e and not (isinstance(e["needs"], list) and all(isinstance(x, str) and FEATURE.match(x)
                                                                  for x in e["needs"])):
        bad.append("needs: a list of feature names")
    return bad


def check(cat):
    errors = []
    if not isinstance(cat, dict) or cat.get("format") != FORMAT:
        return [f'the file must be an object with "format": {FORMAT}']
    plugins = cat.get("plugins")
    if not isinstance(plugins, list) or not plugins:
        return ['"plugins" must be a non-empty list']
    seen = set()
    for i, e in enumerate(plugins):
        name = e.get("id", f"#{i + 1}") if isinstance(e, dict) else f"#{i + 1}"
        for b in check_entry(e):
            errors.append(f"{name}: {b}")
        if isinstance(e, dict) and e.get("id") in seen:
            errors.append(f"{name}: id listed twice")
        if isinstance(e, dict):
            seen.add(e.get("id"))
    for e in plugins:
        for w in (e.get("with") or []) if isinstance(e, dict) else []:
            if w not in seen:
                errors.append(f"{e.get('id')}: with names {w!r}, which isn't in the catalog")
    return errors


def lua_value(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, str):
        return json.dumps(v, ensure_ascii=False)
    if isinstance(v, list):
        return "{" + ", ".join(lua_value(x) for x in v) + "}"
    if isinstance(v, dict):
        return "{" + ", ".join(f"{k} = {lua_value(v[k])}" for k in (*PRINTERS, "all", "any") if k in v) + "}"
    raise TypeError(v)


def render(cat):
    out = [
        "-- GENERATED from catalog.json by tools/make_catalog.py: do not edit by hand.",
        "--",
        "-- The catalog bundled with Helix Plugins Manager. The plugin downloads",
        "-- catalog.json from the main branch and uses that instead; this copy is",
        "-- for the first start and for screens that can't reach GitHub.",
        "",
        "return {",
    ]
    for e in cat["plugins"]:
        fields = []
        for k in KEYS:
            if k in e and k != "note":
                fields.append(f"{k} = {lua_value(e[k])}")
        if "note" in e:
            out.append(f"    -- {e['note']}")
        out.append("    {" + ", ".join(fields) + "},")
    out.append("}")
    return "\n".join(out) + "\n"


def main():
    with open(SRC, encoding="utf-8") as f:
        try:
            cat = json.load(f)
        except json.JSONDecodeError as e:
            sys.exit(f"catalog.json: {e}")
    errors = check(cat)
    if errors:
        sys.exit("catalog.json:\n  " + "\n  ".join(errors))
    text_out = render(cat)
    if "--check" in sys.argv:
        have = open(OUT, encoding="utf-8").read() if os.path.exists(OUT) else ""
        if have != text_out:
            sys.exit("known_plugins.lua is out of date: run python tools/make_catalog.py")
        print(f"catalog.json OK ({len(cat['plugins'])} plugins), known_plugins.lua up to date")
        return
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write(text_out)
    print(f"catalog.json OK ({len(cat['plugins'])} plugins); wrote {os.path.relpath(OUT, ROOT)}")


if __name__ == "__main__":
    main()
