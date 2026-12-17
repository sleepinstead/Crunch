#!/usr/bin/env python3
"""Writes native/Resources/notices.txt: the licences of everything Crunch ships that someone else
made (fonts, icons, illustrations and the Rust libraries in the core). Run by build-native.sh."""
import json, os, re, subprocess, sys

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
res = os.path.join(root, "native", "Resources")
rule = "\n" + "─" * 36 + "\n\n"
out = []

def section(title, body):
    out.append(f"{title}\n\n{body.strip()}\n")

# Illustrations and icons.
section("Open Doodles — illustrations in New canvas",
        "By Pablo Stanley, opendoodles.com.\nCC0 1.0 Universal: dedicated to the public domain. No rights reserved.\nhttps://creativecommons.org/publicdomain/zero/1.0/")
section("Lucide — interface icons", """lucide.dev — ISC License

Copyright (c) for portions of Lucide are held by Cole Bemis 2013-2022 as part of Feather (MIT). All other copyright (c) for Lucide are held by Lucide Contributors 2022.

Permission to use, copy, modify, and/or distribute this software for any purpose with or without fee is hereby granted, provided that the above copyright notice and this permission notice appear in all copies.

THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.""")

# Fonts.
for name, f in [("Plus Jakarta Sans", "OFL.txt"), ("Instrument Serif", "OFL-instrument-serif.txt"), ("Shadows Into Light", "OFL-shadows-into-light.txt")]:
    section(f"{name} — font (SIL Open Font License 1.1)", open(os.path.join(res, "fonts", f), encoding="utf-8").read())

# Rust libraries linked into the app (normal dependencies of crunch-ffi).
meta = json.loads(subprocess.check_output(["cargo", "metadata", "--format-version", "1"], cwd=root))
pkgs = {p["id"]: p for p in meta["packages"]}
nodes = {n["id"]: n for n in meta["resolve"]["nodes"]}
start = next(p["id"] for p in meta["packages"] if p["name"] == "crunch-ffi")
ours = {p["id"] for p in meta["packages"] if p["source"] is None}
seen, todo = set(), [start]
while todo:
    i = todo.pop()
    if i in seen: continue
    seen.add(i)
    for d in nodes[i]["deps"]:
        if any(k["kind"] in (None, "normal") for k in d["dep_kinds"]): todo.append(d["pkg"])
crates = sorted((pkgs[i] for i in seen - ours), key=lambda p: (p["name"], p["version"]))

texts = {}   # licence text -> crates that ship it
for p in crates:
    d = os.path.dirname(p["manifest_path"])
    files = sorted(f for f in os.listdir(d) if re.match(r"(?i)(licen[cs]e|copying|notice)", f) and os.path.isfile(os.path.join(d, f)))
    label = f'{p["name"]} {p["version"]}'
    if not files:
        texts.setdefault(f'Licensed under {p.get("license") or "see crate"}.', []).append(label)
    for f in files:
        t = open(os.path.join(d, f), encoding="utf-8", errors="replace").read().strip()
        texts.setdefault(t, []).append(label)

lines = [f'{p["name"]} {p["version"]} — {p.get("license") or "see below"}' for p in crates]
section(f"Rust libraries ({len(crates)})", "\n".join(lines))
for t, who in sorted(texts.items(), key=lambda kv: kv[1][0]):
    section("Used by: " + ", ".join(who), t)

open(os.path.join(res, "notices.txt"), "w", encoding="utf-8").write(
    "Crunch is built with the work of others. Their licences follow.\n\n" + rule.join(out))
print(f"notices.txt: {len(crates)} crates, {len(texts)} licence texts")
