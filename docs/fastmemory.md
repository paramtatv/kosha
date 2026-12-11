<img src="../assets/readme/banner-fastmemory.png" alt="FastMemory graphs in KoshaDB" width="100%">

# FastMemory graphs in KoshaDB

[FastMemory](https://github.com/fastbuilderai/memory) (MIT, Rust) turns knowledge written in its ATF markdown format into a topology graph: functions, the data they touch, the access role that may run them and the events they raise. It clusters the graph into communities and searches it with a typo-tolerant lexical index, with no embeddings.

KoshaDB stores that graph next to relational rows and answers SQL and Cypher over it, under one commit journal. FastMemory finds the entry point; KoshaDB supplies the structure, the access rules and a session you can replay.

All measurements on this page: FastMemory at commit `8989fa5`, KoshaDB v0.9.10 on an Apple M5 Max, 2026-12-11, over TCP with `psql 17.12`. The examples are in [`examples/fastmemory/`](../examples/fastmemory/).

## Contents
1. [How the two fit together](#1-how-the-two-fit-together)
2. [Build and load](#2-build-and-load)
3. [Example: gauge memory for a software factory](#3-example-gauge-memory-for-a-software-factory)
4. [Example: rule and incident memory on a drone](#4-example-rule-and-incident-memory-on-a-drone)
5. [Example: a support agent that sees only its role](#5-example-a-support-agent-that-sees-only-its-role)
6. [Moving from PostgreSQL + Apache AGE](#6-moving-from-postgresql--apache-age)
7. [Design notes and limits](#7-design-notes-and-limits)

## 1. How the two fit together

| Step | Tool | What happens |
|---|---|---|
| Write | ATF markdown | One `## [ID: x]` section per item, with `**Action:**`, `**Logic:**`, `**Data_Connections:**`, `**Access:**` and `**Events:**` lines |
| Build | FastMemory | `ingest::ingest(Format::Atf)` reads the sections; edges run from each function to its data, access and event nodes; `cluster::run_louvain_inline` groups them into communities |
| Recall | FastMemory | `search::Memory` finds the matching items, correcting misspellings when no word matches exactly |
| Load | `fm-build sql` | Writes `fm_vertex` and `fm_edge` rows, and the data-lineage edges as `cypher('g', $$ CREATE … $$)` |
| Reason | KoshaDB | Cypher `MATCH`, `shortestPath` and `weightedShortestPath` over the graph; SQL joins over roles and events |

```sql
CREATE TABLE fm_vertex (vid BIGINT PRIMARY KEY, sid TEXT, kind TEXT, label TEXT, block BIGINT, meta JSONB);
CREATE TABLE fm_edge   (src BIGINT, dst BIGINT, rel TEXT);   -- CONNECTS_TO, REQUIRES, EMITS, CONTAINS
```

`sid` keeps FastMemory's string id (`F_G_idempotency`); `vid` is the numeric vertex id that KoshaDB's graph uses.

## 2. Build and load

```bash
make build                                   # this repository
cd examples/fastmemory/fm-build && cargo build --release && cd ..
./run-case.sh software-factory-gauges "double refund" "refnd idempotncy"
```

`fm-build` embeds FastMemory as a library with `default-features = false`: parser and clustering only, no network code. It has four subcommands: `graph` builds the FastMemory graph and times the searches, `sql` writes the KoshaDB load script, and `resolve` and `name` swap FastMemory names and vertex ids in the queries and their output. `run-case.sh` runs them in order, starts KoshaDB on a fresh data directory, loads it, runs `cases/<case>.queries.sql` and stops the server. The example needs no Python. Results go to `cases/out/`. Queries name vertices as `{{F_x}}`, and the script replaces each with its `vid`.

## 3. Example: gauge memory for a software factory

A software factory scales when verification is a gauge, not a reviewer. The memory holds 12 gauges (tests, type checks, contracts, build gates), 2 human specifications, 3 escaped defects and 1 agent change: 18 ATF sections in [`software-factory-gauges.atf.md`](../examples/fastmemory/cases/software-factory-gauges.atf.md).

| Step | Result |
|---|---|
| FastMemory build | 18 items, 108 edges, 14 communities in 0.31–0.86 ms |
| KoshaDB load | 80 vertices, 174 relations, 144 lineage edges; 0.93–1.41 s over TCP, 0 errors |
| Search `refnd idempotncy` | corrected to `idempotency`; top hit `G_idempotency`; 17.7 µs median |
| Search `yen rounding` | `D_escape_0519`, `G_currency_round`; 2.7 µs |

```sql
-- the escaped yen-rounding defect: which gauge closes it?
SELECT * FROM cypher('g', $$ MATCH p = shortestPath((a {id: 1064})-[*]->(b {id: 1069})) RETURN p $$) AS (p agtype);
--  D_escape_0519 -> D_currency -> G_currency_round                     0.84–0.97 ms

-- how much of the per-change path needs a person?
SELECT e.dst, COUNT(*) FROM fm_edge e WHERE e.rel = 'REQUIRES' GROUP BY e.dst;
--  Role_Agent 16 · Role_Owner 2  (the specification and novel-case review)  1.23 ms
```

## 4. Example: rule and incident memory on a drone

Six safety rules, four mission steps, two maintenance items and two incidents (14 sections). Searches took 1.8–2.9 µs. In KoshaDB:

| Query | Result | Time |
|---|---|---|
| GPS lost: what shares its data within 2 hops? | 9 vertices: 4 data nodes, the geofence, low-battery and landing items, and both incidents | 1.60 ms |
| Hard landing → the step it changed | `I_hard_landing_0422 → D_landing → S_landing` | 0.77 ms |
| Low battery → maintenance (weighted path) | `R_low_battery → D_reserve → M_battery_cycles` | 1.21 ms |
| Rules per role | Autopilot 9 · Technician 4 · Pilot 1 | 1.16 ms |

KoshaDB's benchmark suite measured 5.31–5.62 MB peak memory ([BENCHMARKS.md](../BENCHMARKS.md), v0.9.10), which leaves room for a mission's memory on a companion computer. Measurements here were taken on a laptop.

## 5. Example: a support agent that sees only its role

Twelve policies across four roles (Support 6, Finance 4, Privacy 1, Security 1). FastMemory corrects `someone hacked my acount` to `account` and finds the takeover policy first (19.0 µs). KoshaDB expands and filters:

```sql
-- what a refund question reaches within two hops: 13 vertices, 9 of them policies   1.97 ms
SELECT * FROM cypher('g', $$ MATCH (a {id: 1062})-[*1..2]->(b) RETURN b $$) AS (v agtype);
-- policies Role_Support may read: 6; of the 9 reached, 5                      4.57 ms
SELECT v.sid, v.label FROM fm_edge e JOIN fm_vertex v ON v.vid = e.src
 WHERE e.dst = 1014 AND e.rel = 'REQUIRES';
```

The four finance policies stay out of a support agent's prompt. The graph shows where to hand off: `P_password_reset → D_account → P_account_takeover` (0.81 ms). Vertex ids depend on the load; `run-case.sh` resolves them from the `{{F_x}}` names. For a wall that the engine enforces, give vertices a department owner (`ALTER NODE <id> DEPT <n>`; see [Security Ops](security-ops.md)).

## 6. Moving from PostgreSQL + Apache AGE

Applications that keep FastMemory graphs in PostgreSQL with Apache AGE use three operations. Each has a KoshaDB form:

| PostgreSQL + AGE | KoshaDB |
|---|---|
| `CREATE (n:Node {id, name, action, node_type})` | a row in `fm_vertex` plus a numeric vertex |
| `MATCH (a {id: $from}), (b {id: $to}) CREATE (a)-[:CONNECTS_TO]->(b)` | `cypher('g', $$ CREATE (1062)-[:CONNECTS_TO {w: 1}]->(1042) $$)` |
| seed: `toLower(n.id) CONTAINS $q` | `SELECT vid FROM fm_vertex WHERE sid ILIKE '%webhook%' OR label ILIKE '%webhook%'` (2.6–14.6 ms) |
| expand: `MATCH (n)-[*1..2]-(m)` | `cypher('g', $$ MATCH (a {id: 1064})-[*1..2]->(b) RETURN b $$)` with edges stored both ways (1.4–1.6 ms) |
| prefix: `toLower(m.id) STARTS WITH $dep` | `SELECT vid, sid FROM fm_vertex WHERE sid ILIKE 'f_g_contract%'` (0.9–1.2 ms) |

## 7. Design notes and limits

- **Read ATF with `ingest`.** At commit `8989fa5`, `parser::parse_markdown` reads FastMemory's entity tags such as `(Function X)`; `## [ID: x]` sections are read by `ingest::ingest(Format::Atf)`, which `fm-build` uses.
- **Keep lineage in the graph, policy in SQL.** One access role shared by every function, or a shared `{Input}` value, joins everything within two hops. `fm-build sql` writes only function-to-data edges into the graph (`--graph-rels CONNECTS_TO`, the default) and keeps access, event and containment edges in `fm_edge`, where SQL filters them. In these tests a relationship type on a variable-length `MATCH` did not narrow the walk, so this split is what keeps results focused.
- **Seeds:** use `ILIKE` in `WHERE`; `LOWER(x) LIKE … OR …` is refused for dynamic tables.
- **Warm up once.** The first graph query in a session took 19–26 ms; the queries after it took 0.8–2 ms.
- **Capacity:** 512 vertices and 2,048 edges per graph (v0.9.10). Each example uses 64–80 vertices. Larger memories need one store per service, module or tenant.

Back to the [guides](README.md) · [README](../README.md).
