"""Build graph.json for the notes graph page from an Obsidian MOC.

Nodes: the MOC, every note it links to, every note with the topic tag, and one ring of
notes those link to ("outer" nodes). Edges: wikilinks and up/prev/next between those nodes.

Usage: build_graph.py VAULT MOC_NAME TAG OUT_JSON [--names CLUSTER_NAMES_JSON]
                      [--list-files OUT_TXT]

--list-files writes the vault-relative paths of every note in the graph, one per line,
so publish.sh can copy exactly these notes to the server.
"""

import argparse
import json
import re
import sys
from pathlib import Path

from clusters import clusters
from render import render
from vault import Vault

# When two notes are linked several ways, keep the most telling kind.
EDGE_RANK = {"route": 3, "link": 2, "up": 1}

# "3. [[note]]" items of the MOC's numbered list.
ROUTE_ITEM = re.compile(r"^(\d+)\.\s+\[\[([^\]|#]+)", re.M)


def collect(vault, moc_name, tag):
    moc = vault.get(moc_name)
    if moc is None:
        sys.exit(f"MOC not found: {moc_name}")

    core = {moc.id: moc}
    for name in moc.links():
        note = vault.get(name)
        if note:
            core.setdefault(note.id, note)
    for name in vault.by_name:
        note = vault.get(name)
        if tag in note.tags:
            core.setdefault(note.id, note)

    outer = {}
    for note in list(core.values()):
        for name in note.links():
            linked = vault.get(name)
            if linked and linked.id not in core:
                outer.setdefault(linked.id, linked)
    return moc, core, outer


def edges_between(notes, vault):
    best = {}

    def add(a, b, kind):
        if a == b or b not in notes:
            return
        key = tuple(sorted((a, b)))
        if EDGE_RANK[kind] > EDGE_RANK.get(best.get(key), 0):
            best[key] = kind

    for note in notes.values():
        for key, kind in (("up", "up"), ("prev", "route"), ("next", "route")):
            target = vault.get(note.meta_link(key) or "")
            if target:
                add(note.id, target.id, kind)
        for name in note.links():
            target = vault.get(name)
            if target:
                add(note.id, target.id, "link")

    return [{"source": a, "target": b, "kind": kind} for (a, b), kind in sorted(best.items())]


def route_order(moc, vault):
    """Number of each note in the MOC's numbered list (the reading route)."""
    order = {}
    for m in ROUTE_ITEM.finditer(moc.body):
        note = vault.get(m.group(2).strip())
        if note and note.id not in order:
            order[note.id] = int(m.group(1))
    return order


def cluster_legend(cluster, edges, names_file):
    """Legend rows [{id, name, size}] for the clusters, largest first."""
    names = json.loads(Path(names_file).read_text(encoding="utf-8")) if names_file else {}
    degree = {}
    for e in edges:
        for end in (e["source"], e["target"]):
            degree[end] = degree.get(end, 0) + 1

    legend = []
    for cid in sorted(set(cluster.values())):
        members = sorted(n for n, c in cluster.items() if c == cid)
        named = [names[m] for m in members if m in names]
        hub = max(members, key=lambda m: (degree.get(m, 0), m))
        legend.append({"id": cid, "name": named[0] if named else hub, "size": len(members)})
    return legend


def parse_args():
    parser = argparse.ArgumentParser(description="Build graph.json from an Obsidian MOC.")
    parser.add_argument("vault")
    parser.add_argument("moc")
    parser.add_argument("tag")
    parser.add_argument("out")
    parser.add_argument("--names", help="cluster-names.json with legend names")
    parser.add_argument("--list-files", help="write the vault-relative paths of the graph's notes here")
    return parser.parse_args()


def main():
    args = parse_args()
    vault = Vault(args.vault)
    moc, core, outer = collect(vault, args.moc, args.tag)
    notes = {**core, **outer}
    order = route_order(moc, vault)

    def resolve(name):
        note = vault.get(name)
        return note.id if note and note.id in notes else None

    def tagged(t):
        return sorted(n.id for n in notes.values() if t in n.tags)

    edges = edges_between(notes, vault)
    # Only notes of the topic get a colour; the MOC and outer ring stay neutral.
    cluster = clusters(core, [(e["source"], e["target"]) for e in edges], skip={moc.id})

    nodes = []
    for note in notes.values():
        group = "moc" if note.id == moc.id else "core" if note.id in core else "outer"
        nodes.append({
            "id": note.id,
            "title": note.meta.get("title") or note.id,
            "group": group,
            "order": order.get(note.id) if group == "core" else None,
            "cluster": cluster.get(note.id),
            "source": note.meta.get("source"),
            "created": str(note.meta.get("created") or ""),
            "tags": note.tags,
            "folder": str(note.path.parent.relative_to(vault.root)),
            "html": render(note, resolve, tagged),
        })

    graph = {"title": moc.meta.get("title") or moc.id, "root": moc.id,
             "clusters": cluster_legend(cluster, edges, args.names),
             "nodes": nodes, "edges": edges}
    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(graph, ensure_ascii=False, indent=1), encoding="utf-8")
    print(f"{len(nodes)} nodes, {len(graph['edges'])} edges -> {out}")

    if args.list_files:
        paths = sorted(str(n.path.relative_to(vault.root)) for n in notes.values())
        Path(args.list_files).write_text("\n".join(paths) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
