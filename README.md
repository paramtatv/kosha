# कोषDB (KoshaDB) v0.8.0 — Unified Relational + `pgvector` + Apache AGE Property Graph + Hybrid GraphRAG Database in 100% Pure Sanskrit (Sassembly `v1.2.1`)

**कोषDB (`KoshaDB`)** is a **100% pure Sassembly** multi-model database engine combining **MVCC Relational Tables**, **`pgvector`-compatible Vector Similarity & `IVFFlat` ANN (`सदिश-कोषः`)**, **Apache AGE-compatible Property Graphs & `cypher()` (`आलेख-कोषः`)**, and **Native Hybrid GraphRAG** — served live over official **`psql 17.12`** TCP (`pgwire` v3.0) with **zero Python, zero C, zero Rust runtime, zero OpenSSL, zero FPU/float dependencies**.

With **v0.8.0**, KoshaDB spans **10 pure `.t1` engine modules + 1 live `pgwire` v3.0 TCP server** (`8,162` total lines compiled natively in **`1.98 s`** on **[Sassembly `v1.2.1`](https://github.com/paramtatv/sassembly)**):
- **`pgvector`-Compatible Vector Engine (`src/vector_store.t1` — `सदिशकोषः`):**
  - Up to `512` quantized `int16` vectors × `32` dimensions (zero-FPU offset-binary arithmetic), persisted to `कोषसदिशः` with Castagnoli CRC-32C.
  - Supports `<->` (L2 Squared), `<=>` (Cosine Distance `0.0000`–`2.0000` via deterministic integer Newton-Raphson `वर्गमूलम्`), and `<#>` (Negative Inner Product).
  - Exact **`O(N log K)` Binary Max-Heap Top-K KNN** + **`IVFFlat` ANN Index** (deterministic K-Means + CSR inverted posting lists + configurable `probes`).
- **Apache AGE-Compatible Property Graph Engine (`src/graph_store.t1` — `आलेखकोषः`):**
  - Up to `512` labeled vertices & `2,048` directed labeled weighted edges persisted to `कोषआलेखः` with Castagnoli CRC-32C.
  - **`O(V + E)` CSR Adjacency Index**, bounded multi-hop **`MATCH (a)-[:LABEL*1..H]->(b)`**, unweighted **BFS `shortestPath`**, weighted **Dijkstra Binary Min-Heap shortest path**, and fixed-point **PageRank** analytics.
- **Native Hybrid GraphRAG + Live Official `psql 17.12` SQL (`src/pgwire.t1` → `build/kosha_pg.elf`, `137.2 KB`):**
  - Official **`psql 17.12`** executes live `INSERT INTO vecs`, `ORDER BY emb <-> / <=> '[...]' LIMIT K`, `cypher('g', $$ CREATE / MATCH / shortestPath / weightedShortestPath $$)`, `graphrag('[...]', k, hops)` streaming UTF-8 Devanagari/ASCII text from `पाठकोषः`, PLUS full relational `JOIN`, `GROUP BY HAVING`, UTF-8 `TEXT`, and ACID `BEGIN`/`COMMIT`/`ROLLBACK` — with bit-exact offline deterministic replay (`--events`)!
- **Full Enterprise Relational Core Preserved (`4,096` MVCC rows, `8 KB` UTF-8 `TEXT`):** Table-Driven Castagnoli CRC-32C, Active-Page Bitmap, `O(N log N)` Shell-Sort B+Tree, Binary Min-Heap Top-K, RBAC + RLS + RFC 8439 ChaCha20 TDE, 3-node Raft failover + split-brain fencing, Replica WAL, `PITR`, `pg_stat`, Snapshot Isolation (`SI`), Row-Level Locks + WFG DFS Deadlock Detector, and 3-Pass ARIES Crash Recovery.

---

## Live Official `psql 17.12` Session: `pgvector` + Apache AGE `cypher()` + Hybrid GraphRAG

```text
$ psql "host=127.0.0.1 port=5432 user=paramtatv dbname=kosha sslmode=disable" \
    -c "INSERT INTO vecs VALUES (101, '[10, 20, 30, 40]');" \
    -c "INSERT INTO vecs VALUES (102, '[12, 19, 31, 38]');" \
    -c "INSERT INTO vecs VALUES (103, '[-30, -20, 5, 10]');" \
    -c "SELECT id, dist FROM vecs ORDER BY emb <=> '[11, 20, 30, 39]' LIMIT 3;" \
    -c "SELECT * FROM cypher('g', $$ CREATE (101)-[:KNOWS {w: 3}]->(102) $$) AS (e agtype);" \
    -c "SELECT * FROM cypher('g', $$ CREATE (102)-[:KNOWS {w: 4}]->(103) $$) AS (e agtype);" \
    -c "SELECT * FROM cypher('g', $$ CREATE (101)-[:CITES {w: 15}]->(103) $$) AS (e agtype);" \
    -c "SELECT * FROM cypher('g', $$ MATCH p = shortestPath((a {id: 101})-[*]->(b {id: 103})) RETURN p $$) AS (p agtype);" \
    -c "SELECT * FROM cypher('g', $$ MATCH p = weightedShortestPath((a {id: 101})-[*]->(b {id: 103})) RETURN p $$) AS (p agtype);" \
    -c "SELECT * FROM graphrag('[10, 20, 30, 40]', 1, 2);"

 id  |  dist  
-----+--------
 101 | 0.0000
 102 | 0.0000
 103 | 1.0950
(3 rows)

 hops |   path   
------+----------
    1 | 101->103
(1 row)

 hops |     path      
------+---------------
    7 | 101->102->103
(1 row)

 id  | val1 |               name                
-----+------+-----------------------------------
 101 |    0 | पाणिनिः
 102 |    1 | अष्टाध्यायी
 103 |    1 | आर्यभटः
(3 rows)
```

---

## Head-to-Head Benchmark: KoshaDB `v0.8.0` vs. Local PostgreSQL `17.12`

> 📊 **Full PostgresBench-Style Performance Report (with official `pgbench 17.12` TPS, P50/P95/P99 tail latencies, live TCP wire numbers, Vector, Graph & honest trade-off scorecard):** See **[BENCHMARKS.md](./BENCHMARKS.md)** (`make postgresbench`).

Measured head-to-head on the **exact same Apple M5 Max (Darwin `arm64`)** via `make postgresbench`, `make bench`, `make bench-complex`, and `make bench-vec-graph` against a dedicated ephemeral local **PostgreSQL `17.12`** cluster (zero SQLite — 100% locally measured & exact output cross-verified):

| Metric / Workload (Verified Identical Output) | कोषDB (`KoshaDB` `v0.8.0` Native `arm64`) | PostgreSQL `17.12` (Same Host) | Speedup / Delta |
|---|---|---|---|
| **Binary / Install Footprint** | **`207.7 KB` ELF64 → `4.3 MB` Mach-O** (`137.2 KB` `pgwire`) | **`76.7 MB`** Homebrew bottle (`3,837` files) | **`~18×` smaller** |
| **From-Source Full Compile** | **`1.98 s`** (`5,735` lines, 10 `.t1` modules via Stage 1) | `~2–6 minutes` (C multi-core build) | **`~100×` faster** |
| **Workload A: 2-Table MVCC + Rollback + `VACUUM` + `JOIN` + `GROUP BY` + `ORDER BY`** | **`10.5 ms`** avg (`0.21 s` / 20 cold OS runs) | **`25.0 ms`** avg (`0.50 s` / 20 runs) | **`2.38×` faster** |
| **Workload B: `1,000` Inserts + Index + `10,000` PK Lookups + `CHECKPOINT`** | **`16.0 ms`** avg (`175,075,000` sum) | **`45.0 ms`** avg | **`2.81×` faster** |
| **Workload C: `4,000` Inserts + Index + `20,000` PK Lookups + `CHECKPOINT`** | **`28.0 ms`** avg (`800,150,000` sum) | **`50.0 ms`** avg | **`1.79×` faster** |
| **Vector Bench (`500×16d`: `50×` L2 + `50×` Cosine + Index Build + `50×` Indexed KNN)** | **`23.0 ms`** total (**`18.0 ms`** compute; L2²=`20,799,129`) | **`76.70 ms`** compute (C `cube` + SQL Cos + GiST; L2²=`20,799,129`) | **`4.26×` faster compute** |
| **Graph Bench (`500V/2,000E`: CSR + `100×` 2-hop + `50×` BFS + `50×` Dijkstra + PageRank)** | **`28.0 ms`** total (**`23.0 ms`** compute; `1,691` / `249`) | **`3,132.19 ms`** (`WITH RECURSIVE` 2-hop + BFS alone; `1,691` / `249`) | **`136×` faster compute** |
| **Active Memory Footprint (RSS)** | **`4.03 MB`** peak RSS (`1.63 MB` footprint) | **`43.80 MB`** active cluster RSS | **`10.9×` less RAM** |
| **Deterministic TCP Replay** | **Built-in (`--events`, bit-exact SQL + Vector + Graph replay)** | Not supported | Native |

### Complex Analytical & Mixed OLTP/OLAP Query Benchmark (`make bench-complex`, 1,000 rows × 5 depts)
Every query below is cross-checked for **exact identical integer output** against local **PostgreSQL `17.12`** on the same Apple M5 Max (`tests/bench_complex.sh`):

| Complex Query Workload (Verified Identical Output) | KoshaDB `v0.7.1` Pure Compute (`Total − 7.0 ms` cold reload) | PostgreSQL `17.12` In-Engine (`clock_timestamp()`) | KoshaDB End-to-End (Cold OS + CRC-32C) | PostgreSQL `17.12` End-to-End (Warm Server) |
|---|---:|---:|---:|---:|
| **Q1 (`50×`): Hash `JOIN` + `WHERE` + Aggregate** (`401` / `8,516,605`) | **`~1.0 ms`** | `3.13 ms` | `8.0 ms` | — |
| **Q2 (`50×`): `GROUP BY` + `HAVING AVG >= 17500` + Multi-Agg** (`3` / `10,513,500`) | **`~2.0 ms`** | `2.98 ms` | `9.0 ms` | — |
| **Q3 (`200×`): B+Tree Range `BETWEEN 200 AND 700` + Filter** (`201` / `3,366,000`) | **`~2.0 ms`** | `3.49 ms` | `9.0 ms` | — |
| **Q4 (`50×`): Top-20 `ORDER BY val1 DESC LIMIT 20`** (`20` / `497,150`) | **`~3.0 ms`** *(NEW Binary Min-Heap!)* | `3.03 ms` *(binary heap)* | `10.0 ms` | — |
| **Q5a (`50×`): Correlated Above-Dept-Avg Subquery** (literal SQL, `500` / `10,628,750`) | **`~2.0 ms`** *(hash-decorrelated)* | `401.91 ms` *(SubPlan)* | `9.0 ms` | — |
| **Q5b (`50×`): Decorrelated Above-Dept-Avg CTE/`JOIN`** (fair match, `500` / `10,628,750`) | **`~2.0 ms`** | `5.54 ms` | `9.0 ms` | — |
| **Q1–Q5 Combined (`400` complex queries / run, decorrelated Q5b)** | **`8.0 ms`** (**`2.27×` faster**) | `18.17 ms` | **`15.0 ms`** | **`37.0 ms`** (**`2.47×` faster**) |
| **Q6: Mixed OLTP+OLAP (`200` MVCC `UPDATE` + `100` `DELETE` + `VACUUM` + `JOIN`)** | — | — | **`8.0 ms`** | **`25.0 ms`** (**`3.13×` faster**) |

### Reproducing All 15 Tests & Head-to-Head PostgreSQL 17.12 Benchmarks
```bash
make test            # Runs all 15 suites: Relational, 4K Pool, pgvector, Apache AGE cypher(), GraphRAG & live psql 17.12 replay
make bench           # Spins up ephemeral local PostgreSQL 17.12 and runs Workloads A, B (1K) & C (4K) head-to-head
make bench-complex   # Runs all 6 verified complex analytical & OLTP/OLAP queries (Q1-Q6) vs PostgreSQL 17.12
make bench-vec-graph # Runs 500x16d Vector (L2/Cosine/IVFFlat) & 500V/2000E Graph (MATCH/BFS/Dijkstra/PageRank) vs PG 17.12
```

### Architectural Scope & Fairness Note
- **Compiled Operators vs. Dynamic SQL:** `kosha_pg.elf` now dynamically parses and executes runtime SQL queries + live DML (`SELECT`, `WHERE`, `BETWEEN`, `>=`, `COUNT`/`SUM`, Binary Min-Heap `ORDER BY ... LIMIT`, `INSERT`, `UPDATE`, `DELETE`) over official `psql 17.12`, while `make bench-complex` compares KoshaDB's compiled `.t1` query operators against PostgreSQL 17.12's PL/pgSQL executor.
- **Wrapper vs. Direct Binary Timing:** `sassembly-run` adds ~`80 ms` POSIX shell `shasum` cache-lookup overhead; `13.0 ms`, `17.0 ms`, and `15.0 ms` measure direct cold execution of the translated Mach-O binary (`image.native`) with real multi-file Castagnoli CRC-32C SSD writes/reloads on every run.
- **Where PostgreSQL 17 Still Leads Today (Tracked for `v0.7.x` → `v1.0 GA`):** PostgreSQL 17 handles terabytes/billions of rows with unbounded 8 KB `fdatasync` NVMe pages, full ANSI SQL Cost-Based Optimizer (arbitrary multi-way `JOIN`s, CTEs, window functions), and thousands of concurrent multi-core TCP/TLS connections. KoshaDB `v0.7.1` currently caps at `1,024` fixed-width integer tuples (`8 × 128`) + 64 variable-length UTF-8 `TEXT` entries (`2 KB` pool), uses capability-granted `YANTRA_FILES` I/O rather than raw `fdatasync`, and serves one loopback `psql` TCP client per run (`yantra-run --listen` per Sassembly `NETWORKING.md`).

---

## Postgres + `pgvector` + Apache AGE → KoshaDB `v0.8.0` Mapping

| Ecosystem Concept | KoshaDB `v0.8.0` (Sanskrit `.t1`) | Module |
|---|---|---|
| **`pgvector` (`<->`, `<=>`, `<#>`, `IVFFlat`)** | `सदिशकोषः` (`सदिशखोजः`, `गुच्छनिर्माणम्`, `गुच्छखोजः`, `वर्गमूलम्`) | 512×32 quantized vectors, Binary Max-Heap KNN & IVFFlat (`src/vector_store.t1`) |
| **Apache AGE (`cypher()`, CSR, `MATCH`, `shortestPath`)** | `आलेखकोषः` (`संलग्नतानिर्माणम्`, `आलेखखोजः`, `लघुपथः`, `भारलघुपथः`, `पृष्ठक्रमगणना`) | 512V/2,048E property graph, BFS, Dijkstra & PageRank (`src/graph_store.t1`) |
| **Dynamic-SQL + Vector + Graph `pgwire` v3.0 (`psql 17.12`)** | `पोजालम्` (SQL + `JOIN`/`GROUP BY` + `vecs` + `cypher()` + `graphrag()` + ACID TX) | Live TCP server + deterministic replay (`src/pgwire.t1`) |
| **Variable-Length UTF-8 `TEXT` Store (`8 KB`)** | `पाठकोषः` (`पाठस्थापनम्`, `पाठदर्शनम्`, `कोषपाठः` + CRC-32C) | 256-entry UTF-8 Devanagari & ASCII store (`src/text_store.t1`) |
| **Table-Driven Castagnoli `pg_crc32c`** | `परीक्षकःॱचक्रपरीक्षा` (16-entry nibble table, `0x82F63B78`) | Branchless per-page, catalog, index, text & WAL CRC-32C (`src/crc32c.t1`) |
| **Binary Min-Heap Top-K & Analytical Queries** | `जटिलपरीक्षा` (`प्रश्न१`..`प्रश्न५`, `O(N log K)` Min-Heap) | Hash `JOIN`, `GROUP BY HAVING`, Range, Top-K & Subquery (`src/complex_bench.t1`) |
| **RBAC, Row-Level Security & ChaCha20 TDE** | `सुरक्षा` (`भूमिकाधिकारः`, `पङ्क्तिअधिकारः`, `पृष्ठगुप्तीकरणम्`) | RBAC, RLS & RFC 8439 ChaCha20 (`src/security.t1`) |
| **HA Raft Failover, Replica WAL & PITR** | `स्थायित्वम्` (`नेतृत्वचयनम्`, `बहुमतलेखनम्`, `कालयात्रा`) | 3-node Raft quorum, split-brain fencing & PITR (`src/ha_raft.t1`) |
| **Snapshot Isolation & Deadlock Detector** | `संवरणम्` (`स्नैपशॉटग्रहणम्`, `तालाग्रहणम्`, `चक्रअन्वेषणम्`) | SI First-Committer-Wins + WFG DFS cycle abort (`src/locks.t1`) |
| **`O(N log N)` B+Tree, Range, Hash `JOIN`, `GROUP BY`** | `वृक्षः` (`सूचीक्रमः`, `वृक्षमौनअन्वेषणम्`, `संयोगअन्वेषणम्`) | 1,024-row primary/secondary index, Hash `JOIN` & `GROUP BY` (`src/btree.t1`) |
| **8-Page Buffer Pool, Active-Page Bitmap & ARIES** | `पृष्ठसञ्चयः` + `पुनर्प्राप्तिः` + `कोषस्थितिदर्शनम्` | 1,024 MVCC tuples, 3-Pass ARIES recovery & `pg_stat` (`src/kosha.t1`) |

---

## Quickstart (Sassembly `v1.2.1` Native + Live `psql` Server)

```bash
make build                                # Compile kosha_t1.elf (8 modules) & kosha_pg.elf (Dynamic-SQL pgwire v3.0)
make run                                  # Initialize 8-page CRC-32C DB in ./data
make cli ARGS="tset 101 पाणिनि"            # Store variable-length UTF-8 Devanagari TEXT with CRC-32C
make cli ARGS="tget 101"                  # Retrieve UTF-8 TEXT from durable SSD store (`कोषपाठः`)
make cli ARGS="bench-ops"                 # 1,000 MVCC inserts + 10,000 B+Tree lookups + 8-page CRC-32C flush
make serve-pg PGPORT=5432                 # Terminal 1: start live Dynamic-SQL pgwire v3.0 TCP server
psql -h 127.0.0.1 -p 5432 -U paramtatv -d kosha -c "SELECT COUNT(*), SUM(val1) FROM t;"  # Terminal 2: official psql!
make replay-pg                            # Deterministically replay the live psql session offline!
make test && make bench && make bench-complex  # Run all 12 suites & live PostgreSQL 17.12 benchmarks
```

---

## Future Roadmap: Patch Series (`v0.7.x`) → Enterprise GA (`v1.0`) → Agentic Era (`v1.5+`)

- [x] **v0.2 — Native `v1.2.1` Compilation & Single-File SSD Persistence**
- [x] **v0.3 — Multi-Page Buffer Pool, Castagnoli CRC-32C WAL, 3-Pass ARIES & B-Tree CLI**
- [x] **v0.4 — 8-Page Buffer Pool, Persistent B+Tree Range Scans, Secondary Index, Hash `JOIN`, `GROUP BY`, `ORDER BY` & SQL Runner**
- [x] **v0.5 — Live Binary `pgwire` v3.0 TCP Server + Deterministic Replay, Snapshot Isolation (`SI`), Row-Level Locks & WFG Deadlock Detector**
- [x] **v0.6 — Enterprise Security (RBAC, RLS, RFC 8439 ChaCha20), 3-Node Raft Failover + Split-Brain Fencing, Replica WAL, PITR & `pg_stat`**
- [x] **v0.7.0 — Official `psql 17.12` Certification, Table-Driven Castagnoli CRC-32C (4× faster), Active-Page Bitmap, `O(N log N)` Shell-Sort B+Tree, 1,024-Row Pool & Head-to-Head PostgreSQL 17.12 Benchmarks**
- [x] **v0.7.1 — Binary Min-Heap `O(N log K)` Top-K Sort (Q4 parity with PG 17.12), Variable-Length UTF-8 `TEXT` Column Store (`पाठकोषः`), & Dynamic Runtime SQL + Live Durable DML over Official `psql 17.12` TCP**
- [x] **v0.7.2 — 4× Scaled 4,096-Row Pool (`8 × 512`) & 8 KB UTF-8 `TEXT` Store, plus Live Multi-Table Hash `JOIN`, `GROUP BY HAVING`, UTF-8 `TEXT` & ACID `BEGIN`/`COMMIT`/`ROLLBACK` over Official `psql 17.12`**
- [x] **v0.8.0 — Unified Relational + `pgvector` (`सदिशकोषः`: `<->`, `<=>`, `<#>`, Binary Max-Heap KNN, `IVFFlat`) + Apache AGE Property Graph (`आलेखकोषः`: CSR, `cypher()`, `MATCH`, BFS `shortestPath`, Dijkstra, PageRank) + Native Hybrid GraphRAG over Official `psql 17.12`**

### Milestone v1.0 (Enterprise GA) — Production Certification
- Unbounded multi-GB 8 KB slotted pages with variable-length UTF-8 `TEXT`/`JSONB` & TOAST, raw `fdatasync` NVMe durability, concurrent multi-client TCP/TLS 1.3 pooling (tracking native Sassembly OS networking), and full `pgbench` TPC-B / TPC-C certification against PostgreSQL 17.

### Post-v1.0 (v1.5+): Reimagining Databases for the Agentic & AI-Native Era
- Unified Relational + Vector / Matrix Engine (`सदिश-कोषः`), Native MCP-First Database Protocol (`संपर्क-सेतु`), `O(1)` Speculative MVCC Agent Branches (`शाखा-लेनदेन`), First-Class Agent Memory Tiers (`स्मृति-कोषः`), and Deterministic Time-Travel Audits (`कालयात्रा`).

### Join the Ecosystem
KoshaDB is **100% open source** and commercial-friendly. Pairs zero-copy with **[Pravaha](https://github.com/paramtatv/pravah)** and **[Sassembly](https://github.com/paramtatv/sassembly)**.
