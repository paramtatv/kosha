<img src="../assets/readme/banner-ai.png" alt="AI apps and agent memory" width="100%">

# AI apps and agents

KoshaDB keeps everything an AI application or agent needs to remember in one engine: rows for state, vectors for meaning, a graph for relationships, and text for context. All four are committed together and read over the PostgreSQL wire protocol.

## Contents
1. [Vector search](#1-vector-search)
2. [Graph queries](#2-graph-queries)
3. [GraphRAG in one call](#3-graphrag-in-one-call)
4. [Agent memory you can trust](#4-agent-memory-you-can-trust)
5. [Replayable agent runs](#5-replayable-agent-runs)
6. [One store per agent](#6-one-store-per-agent)

## 1. Vector search

The vector store (`src/vector_store.t1`) uses pgvector's operators:

| Operator | Meaning |
|---|---|
| `<->` | L2 distance (squared) |
| `<=>` | cosine distance, 0.0000–2.0000 |
| `<#>` | negative inner product |

```sql
INSERT INTO vecs VALUES (101, '[10, 20, 30, 40]');
SELECT id, dist FROM vecs ORDER BY emb <=> '[11, 20, 30, 39]' LIMIT 3;
```

Top-K uses a binary max-heap (O(N log K)), and an IVFFlat index (k-means lists with `probes`) gives approximate search. Vectors are quantized `int16` values with integer arithmetic, so results are deterministic. The store holds up to 512 vectors of 32 dimensions.

## 2. Graph queries

The graph store (`src/graph_store.t1`) uses an O(V+E) compressed sparse row (CSR) adjacency index and Apache AGE-style Cypher:

```sql
SELECT * FROM cypher('g', $$ CREATE (101)-[:KNOWS {w: 3}]->(102) $$) AS (e agtype);
SELECT * FROM cypher('g', $$ MATCH p = shortestPath((a {id: 101})-[*]->(b {id: 103})) RETURN p $$) AS (p agtype);
SELECT * FROM cypher('g', $$ MATCH p = weightedShortestPath((a {id: 101})-[*]->(b {id: 103})) RETURN p $$) AS (p agtype);
```

It supports bounded multi-hop `MATCH (a)-[:LABEL*1..H]->(b)`, BFS `shortestPath`, weighted Dijkstra and PageRank, for up to 512 vertices and 2,048 edges. In the v0.9.10 benchmark (500 vertices, 2,000 edges), graph compute took **25 ms against 3,396 ms** for PostgreSQL 17.12 with `WITH RECURSIVE`, **136× faster** ([BENCHMARKS.md](../BENCHMARKS.md) §5).

## 3. GraphRAG in one call

<img src="../assets/readme/graphrag.png" alt="GraphRAG flow" width="100%">

```sql
SELECT * FROM graphrag('[10, 20, 30, 40]', 1, 2);
```
```
 id  | val1 | name
-----+------+-------------
 101 |    0 | पाणिनिः
 102 |    1 | अष्टाध्यायी
 103 |    1 | आर्यभटः
```

1. **Seed:** an exact cosine top-k search finds the closest vector (101).
2. **Walk:** a bounded BFS over the CSR index follows the graph `hops` steps (102 and 103, one hop away).
3. **Context:** the text store returns each vertex's UTF-8 text, Devanagari or Latin.

The result is ready to place in a prompt. Research finds graph retrieval strongest on multi-hop questions and vector retrieval on single-hop lookups; GraphRAG uses both.

## 4. Agent memory you can trust

| Problem | What KoshaDB does |
|---|---|
| Another agent reads half of a change | MVCC with snapshot isolation: every statement sees one consistent snapshot (`src/locks.t1`) |
| Two agents update the same row | Row locks with a wait-for-graph deadlock detector; standard error codes `40P01` (deadlock) and `55P03` (lock timeout), so clients can retry |
| State, memory and links drift apart | One commit journal, `कोषदैनिकी`, for rows, vectors, graph and text (since v0.9.8; every commit since v0.9.9) |
| A wrong memory gets written back | A keyed, hash-chained audit log (`audit-verify`, `audit-head`) shows which write introduced it ([Security Ops](security-ops.md)) |
| One agent reads another's memory | Roles, per-query RBAC (`42501`) and tenant row-level security (`DEPT n`) |

## 5. Replayable agent runs

The server records each session's input as it runs (`--record-events`) and replays it offline with `--events`, bit-exact: the same retired instruction count and the same SHA-256 of what was sent.

```bash
make serve-pg PGPORT=5432     # records data/pg.log while serving
make replay-pg                # replays it offline
```

A failing agent run becomes a file you can replay until the cause is found. See [Disaster recovery](disaster-recovery.md#5-replay-any-session).

## 6. One store per agent

Peak memory in the v0.9.10 benchmarks is **5.31–5.62 MB**, 11.0–12.3× less than the PostgreSQL 17.12 benchmark cluster on the same host, and the CLI image is **547 KB**. A store per agent, per tenant or per feature is practical.

---
[Guides](README.md) · [README](../README.md) · [Full reference](reference.md)
