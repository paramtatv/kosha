#!/usr/bin/env python3
"""fm2kosha.py: load a FastMemory topology graph into KoshaDB.

Input:  a FastMemory `output.json` (list of blocks, as written by `fastmemory build`),
        or an ATF markdown file (--atf), parsed directly without FastMemory clustering.
Output: one SQL script for psql that creates

  fm_vertex(vid BIGINT PRIMARY KEY, sid TEXT, kind TEXT, label TEXT, block BIGINT, meta JSONB)
  fm_edge  (src BIGINT, dst BIGINT, rel TEXT)

and the same edges in KoshaDB's property graph through cypher('g', CREATE ...).
Edges are written in both directions, so MATCH (a)-[*1..3]->(b) reaches neighbours either way,
as FastMemory's undirected Neo4J query  MATCH (f)-[:CONNECTS_TO*1..3]-(related)  does.

KoshaDB v0.9.10 limits checked before writing: 512 graph vertices, 2,048 graph edges.
"""
import json, re, sys, argparse

KIND = {"F": "Function", "D": "Data", "A": "Access", "E": "Event"}


def walk(blocks, parent=None):
    for i, b in enumerate(blocks):
        # FastMemory HEAD (8989fa5) blocks carry `name` but no `id`; older outputs carry both.
        b.setdefault("id", "block:" + (parent or "") + ":" + b.get("name", str(i)))
        yield b, parent
        yield from walk(b.get("sub_blocks") or [], b["id"])


def from_output_json(path):
    blocks = json.load(open(path))
    verts, edges = {}, set()
    for b, parent in walk(blocks):
        verts.setdefault(b["id"], dict(kind=b.get("topology_level", "Block"), label=b.get("name", ""),
                                       meta=dict(cohesion=b.get("cohesion"), domain=b.get("domain"),
                                                 layer=b.get("layer"), depth=b.get("depth")),
                                       block=parent))
        if parent:
            edges.add((parent, b["id"], "CONTAINS"))
        for n in b.get("nodes") or []:
            nid = n["id"]
            v = verts.setdefault(nid, dict(kind=n.get("topology_level", "Node"), label=n.get("action", ""),
                                           meta={}, block=b["id"]))
            if b.get("depth", 0) >= (verts.get(v["block"], {}).get("meta", {}).get("depth") or 0):
                v["block"] = b["id"]          # keep the deepest block that holds the node
            edges.add((b["id"], nid, "CONTAINS"))
            for d in n.get("data_connections") or []:
                verts.setdefault(d, dict(kind="Data", label=d[2:], meta={}, block=b["id"]))
                edges.add((nid, d, "CONNECTS_TO"))
            for a in n.get("access") or []:
                verts.setdefault(a, dict(kind="Access", label=a[2:], meta={}, block=None))
                edges.add((nid, a, "REQUIRES"))
            for e in n.get("events") or []:
                verts.setdefault(e, dict(kind="Event", label=e[2:], meta={}, block=None))
                edges.add((nid, e, "EMITS"))
    return verts, edges


def from_atf(path):
    """Parse ATF markdown directly (no FastMemory clustering): one block per file."""
    text = open(path).read()
    verts, edges = {}, set()
    root = "block:atf:0"
    verts[root] = dict(kind="Component", label=path.split("/")[-1], meta={}, block=None)
    for m in re.finditer(r"## \[ID: ([^\]]+)\](.*?)(?=\n## \[ID:|\Z)", text, re.S):
        sid, body = m.group(1).strip(), m.group(2)
        field = lambda k: (re.search(r"\*\*" + k + r":\*\*\s*(.+)", body) or [None, ""])[1].strip()
        fid = "F_" + sid
        verts[fid] = dict(kind="Function", label=field("Action"), meta=dict(logic=field("Logic")[:200]), block=root)
        edges.add((root, fid, "CONTAINS"))
        for d in re.findall(r"\[([^\]]+)\]", field("Data_Connections")):
            did = "D_" + d
            verts.setdefault(did, dict(kind="Data", label=d, meta={}, block=root))
            edges.add((fid, did, "CONNECTS_TO"))
        for a in [x.strip() for x in field("Access").split(",") if x.strip()]:
            verts.setdefault("A_" + a, dict(kind="Access", label=a, meta={}, block=None))
            edges.add((fid, "A_" + a, "REQUIRES"))
        for e in [x.strip() for x in field("Events").split(",") if x.strip()]:
            verts.setdefault("E_" + e, dict(kind="Event", label=e, meta={}, block=None))
            edges.add((fid, "E_" + e, "EMITS"))
    return verts, edges


def q(s):
    return "'" + str(s).replace("'", "''") + "'"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("src")
    ap.add_argument("--atf", action="store_true")
    ap.add_argument("--base", type=int, default=1000, help="first numeric vertex id")
    ap.add_argument("--ids-out", help="write the string-id -> vid map as JSON")
    ap.add_argument("--graph-rels", default="CONNECTS_TO",
                    help="relations also written to the cypher graph (comma list). Default: data lineage only. "
                         "In KoshaDB v0.9.10 a relationship type on a variable-length MATCH did not filter in our test, "
                         "so hub edges (one Access role shared by every function) are kept out of the graph and "
                         "queried in SQL from fm_edge instead.")
    a = ap.parse_args()
    graph_rels = set(a.graph_rels.split(","))
    verts, edges = (from_atf if a.atf else from_output_json)(a.src)
    sids = sorted(verts, key=lambda s: (not s.startswith("block"), s))
    vid = {s: a.base + i for i, s in enumerate(sids)}
    n_graph_edges = 2 * sum(1 for e in edges if e[2] in graph_rels)
    assert len(vid) <= 512, f"{len(vid)} vertices > KoshaDB limit 512"
    assert n_graph_edges <= 2048, f"{n_graph_edges} directed edges > KoshaDB limit 2048"
    out = ["CREATE TABLE fm_vertex (vid BIGINT PRIMARY KEY, sid TEXT, kind TEXT, label TEXT, block BIGINT, meta JSONB);",
           "CREATE TABLE fm_edge (src BIGINT, dst BIGINT, rel TEXT);",
           "BEGIN;"]
    for s in sids:
        v = verts[s]
        meta = json.dumps({k: x for k, x in v["meta"].items() if x is not None}, ensure_ascii=True)
        blk = vid[v["block"]] if v["block"] in vid else "NULL"
        out.append(f"INSERT INTO fm_vertex VALUES ({vid[s]}, {q(s)}, {q(v['kind'])}, {q(v['label'])}, {blk}, {q(meta)});")
    for s, d, r in sorted(edges):
        out.append(f"INSERT INTO fm_edge VALUES ({vid[s]}, {vid[d]}, {q(r)});")
    out.append("COMMIT;")
    w = {"CONTAINS": 2, "CONNECTS_TO": 1, "REQUIRES": 1, "EMITS": 1}
    for s, d, r in sorted(e for e in edges if e[2] in graph_rels):
        for x, y in ((s, d), (d, s)):
            out.append(f"SELECT * FROM cypher('g', $$ CREATE ({vid[x]})-[:{r} {{w: {w[r]}}}]->({vid[y]}) $$) AS (e agtype);")
    sys.stdout.write("\n".join(out) + "\n")
    if a.ids_out:
        json.dump(vid, open(a.ids_out, "w"), indent=1)
    kinds = {}
    for v in verts.values():
        kinds[v["kind"]] = kinds.get(v["kind"], 0) + 1
    print(f"-- {len(vid)} vertices {kinds}, {len(edges)} relations, {n_graph_edges} directed graph edges",
          file=sys.stderr)


if __name__ == "__main__":
    main()
