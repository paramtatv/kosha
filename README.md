# कोषDB (KoshaDB) — A Postgres-Inspired Relational Database Built 100% in Sanskrit (Sassembly)

**कोषDB (`KoshaDB`)** is a **100% pure Sassembly (`RV64I`)** relational database engine — **zero Python, zero C, zero Rust runtime code**. Every component, including the **UTF-8 Sanskrit SQL (`SSQL`) parser, ASCII decimal parser, MVCC engine (`xmin`/`xmax`), Write-Ahead Log (`अग्रलेखः`), `pg_xact` CLOG, aggregate calculator, and `VACUUM` (`शोधनम्`)**, is written natively in Devanagari assembly using Pāṇinian Kāraka sigils (`म्`, `न`, `त्`, `य्`).

It compiles natively with `sadhana` into an **`18.4 KB` genuine 64-bit RISC-V ELF64 binary (`7f 45 4c 46`)** and executes directly on `yantra-run`.

---

## Postgres Architecture → KoshaDB Mapping

| PostgreSQL Concept | KoshaDB (Sanskrit) | Pure Sassembly Module (`src/`) |
|---|---|---|
| **SQL Parser** | `पृच्छाविश्लेषकः` | Native UTF-8 SSQL/SQL & decimal parser (`src/parser.sas`) |
| **Heap Page** | `पृष्ठकोषः` (`4 KB` page) | 64-byte fixed MVCC tuples (`src/mvcc.sas`) |
| **MVCC Tuple Header** (`xmin`/`xmax`) | `सृष्टिलेनदेन` / `नाशलेनदेन` | Copy-on-write `UPDATE` & visibility check (`दृश्यपरीक्षा`) |
| **`pg_xact` / CLOG** | `लेनदेनस्थितिः` | Per-tx status (`ACTIVE=1`, `COMMITTED=2`, `ABORTED=3`) |
| **Write-Ahead Log (WAL)** | `अग्रलेखः` (`32 B`/entry) | Monotonic LSN logged *before* heap mutations (`src/wal.sas`) |
| **Transactions** (`BEGIN`/`COMMIT`/`ROLLBACK`) | `आरम्भः` / `स्थिरीकरणम्` / `प्रत्यावर्तनम्` | **`O(1)` instant ROLLBACK** + automatic deleted-row resurrection |
| **`VACUUM`** | `शोधनम्` | In-place dead-tuple compaction & heap-slot reclamation |
| **`SELECT` / `WHERE` / `COUNT` / `SUM`** | `अन्वेषणम्` / `समूहगणना` | Filtered scans & register-level aggregates (`src/mvcc.sas`) |

---

## Performance Comparison: KoshaDB vs. SQLite3 & PostgreSQL

Measured as **full cold OS processes** (zero Python, zero Wasmtime) via `make bench` on **Apple M5 Max (macOS arm64)** running the identical 4-transaction MVCC + Rollback + Delete + Aggregate + `VACUUM` workload (`examples/company_payroll.ssql`):

| Metric | कोषDB (`KoshaDB` v0.1 — **Measured**) | SQLite3 `:memory:` (**Measured, Same Host**) | PostgreSQL 16/17 (*Reference*) |
|---|---|---|---|
| **Compiled Binary / Install Size** | **`18.4 KB`** (`18,832 B` ELF64, parser included) | `~1.8 MB` (`/usr/bin/sqlite3`) | `~250–350 MB` (server + client) |
| **From-Source Full Compile** | **`0.17 s`** (`1,528` lines `.sas` via native `sadhana`) | `~5–15 s` (C amalgamation) | `~2–6 minutes` (C multi-core build) |
| **Cold OS Process Spawn + 4-Tx Run** | **`4.0 ms`** avg (`0.08 s` / 20 cold `yantra-run` runs) | **`6.0 ms`** avg (`0.12 s` / 20 cold `sqlite3` runs) | `~150–500 ms` (server start + connect) |
| **Full OS Process Peak RSS** | **`2.03 MB`** (`1.41 MB` peak footprint; `7.6 KB` guest RAM) | **`3.16 MB`** (`1.88 MB` peak footprint) | `~128 MB` default `shared_buffers` |
| **ROLLBACK Complexity** | **`O(1)`** (`pg_xact` bit flip, zero undo scan) | Rollback journal / WAL undo | **`O(1)`** (`pg_xact` CLOG flip) |
| **Language & Safety Model** | **100% Pure Sassembly** (explicit Kāraka sigils) | Manual C pointers | Manual C pointers + `MemoryContext` |

### Reproducing the Native Benchmark
```bash
make bench
```

### Architectural Scope & Fairness Note
- **Apples-to-Apples Native Measurement:** Both KoshaDB (`yantra-run build/kosha_db.elf`) and SQLite3 (`sqlite3 :memory:`) are measured identically as **cold OS processes** with `/usr/bin/time -l` and 20-run batch timing on the same Apple M5 Max. PostgreSQL is not installed on this host, so its column lists standard documented reference ranges.
- **Current v0.1 Scope:** KoshaDB v0.1 is an **in-memory, single-page (`4 KB`) embedded MVCC engine** with UART I/O — it does **not yet** implement SSD `fsync` durability, multi-page buffer pools, B+Trees, a TCP server, or multi-user concurrency. Closing each of those gaps step by step is the core focus of Milestones `v0.2`–`v1.0` below.

---

## 64-Byte MVCC Tuple Layout (`पृष्ठकोषः + slot << 6`)

```text
Offset  0..7   (8B) : id    (प्राथमिककुञ्जी — Primary Key, uint64)
Offset  8..15  (8B) : xmin  (सृष्टिलेनदेन — Creating txid)
Offset 16..23  (8B) : xmax  (नाशलेनदेन — Deleting/Updating txid, 0 = live)
Offset 24..31  (8B) : val1  (मानम्१ — Integer column 1, e.g. salary / balance)
Offset 32..39  (8B) : val2  (मानम्२ — Integer column 2, e.g. dept_id)
Offset 40..63 (24B) : name  (नाम — Null-terminated UTF-8 Devanagari/ASCII string)
```

---

## Project Structure (Zero Python — 100% Sassembly Core)

```text
kosha_db/
├── Makefile                   # Native sadhana + yantra-run build, run, query, test & bench
├── src/
│   ├── main.sas               # Native RV64I boot & SSQL script runner entrypoint
│   ├── io.sas                 # Pure RV64I UART I/O & powers-of-10 decimal printer
│   ├── wal.sas                # Write-Ahead Log (अग्रलेखः), pg_xact CLOG, BEGIN/COMMIT/ROLLBACK
│   ├── mvcc.sas               # MVCC visibility, INSERT/UPDATE/DELETE/SELECT/COUNT/SUM/VACUUM
│   ├── parser.sas             # Native RV64I UTF-8 Sanskrit SQL (SSQL) & decimal parser
│   └── data_layout.sas        # Static aligned 4KB Heap, 2KB WAL, 512B CLOG, 1KB Stack
├── build/
│   ├── kosha_db_full.sas      # Linked single-file pure Sassembly engine
│   └── kosha_db.elf           # Compiled 18.4 KB native 64-bit RISC-V ELF64 binary
├── examples/
│   └── company_payroll.ssql   # Sample Sanskrit SQL script parsed natively in RV64I
└── tests/
    ├── run_tests.sh           # Native verification suite (ELF64, MVCC, Rollback, VACUUM)
    └── bench.sh               # Native cold OS process benchmark (KoshaDB vs SQLite3)
```

---

## Quickstart (Native `sadhana` + `yantra-run`)

```bash
make build                                    # Assemble pure Sassembly -> build/kosha_db.elf
make run                                      # Run built-in SSQL payroll workload natively
make query FILE=examples/company_payroll.ssql # Compile & run any custom .ssql file
make test                                     # Run native verification suite
make bench                                    # Run KoshaDB vs SQLite3 cold OS benchmark
```

---

## Sanskrit SQL (SSQL) Reference (Parsed Natively by `src/parser.sas`)

| Sanskrit SQL | Short/SQL Alias | Syntax |
|---|---|---|
| `आरम्भः` | `BEGIN` / `B` | `आरम्भः` |
| `निवेशः` | `INSERT` / `I` | `निवेशः 101 25000 1 पाणिनि` |
| `संशोधनम्` | `UPDATE` / `U` | `संशोधनम् 102 26500` |
| `उन्मूलनम्` | `DELETE` / `D` | `उन्मूलनम् 104` |
| `स्थिरीकरणम्` | `COMMIT` / `C` | `स्थिरीकरणम्` |
| `प्रत्यावर्तनम्` | `ROLLBACK` / `R` | `प्रत्यावर्तनम्` |
| `अन्वेषणम्` | `SELECT` / `S` | `अन्वेषणम् 24000` (filter `val1 >= 24000`, `0` = all) |
| `गणना` | `G` | `गणना` (`COUNT(*)` and `SUM(val1)`) |
| `शोधनम्` | `VACUUM` / `V` | `शोधनम्` |
| `स्थितिः` | `WAL` / `W` | `स्थितिः` |

---

## Future Roadmap: Stepwise Enterprise Readiness → Agentic & AI-Native Scale

KoshaDB **v0.1** proves core PostgreSQL MVCC semantics (`xmin`/`xmax`, `pg_xact` `O(1)` rollback, WAL ordering, `VACUUM`) and a native UTF-8 SSQL parser inside an `18.4 KB` pure-Sassembly ELF64 binary — but today it is strictly an **in-memory, single-page engine without disk `fsync`, B+Trees, or a TCP server**.

To become a truly scalable, enterprise-ready database — and then advance the industry into the **Agentic & AI-Native** era — development follows a strict, milestone-gated engineering ladder:

### Milestone v0.2 — Multi-Page Buffer Pool & Slotted Heap Storage (`पृष्ठ-सञ्चयः`)
- **8 KB Slotted Pages & Free Space Map (FSM):** Replace the single fixed 4 KB heap page with variable-length PostgreSQL-style slotted pages, line pointers, and dynamic page allocation across gigabytes/terabytes.
- **Buffer Pool Manager:** Fixed-frame page cache with Clock-Sweep / LRU-K eviction, pin counts, and dirty-page tracking.
- **TOAST / Overflow Storage:** Out-of-line compressed storage for wide UTF-8 text and binary blobs exceeding single-tuple size.

### Milestone v0.3 — Crash-Safe Disk Persistence & ARIES WAL Recovery (`स्थायी-अग्रलेखः`)
- **Direct OS Storage Syscalls:** Native `pread`/`pwrite`/`fsync`/`fdatasync` persistence directly from the compiled runtime.
- **Durable Write-Ahead Log & Group Commit:** Checksummed (CRC32C) WAL segments, group-commit batching for high-throughput NVMe writes, and non-blocking fuzzy checkpoints.
- **Verified Crash Recovery (ARIES):** Redo/Undo recovery passes validated by automated fault-injection (`SIGKILL` mid-transaction → zero committed data loss, zero corrupted pages).

### Milestone v0.4 — B+Tree Indexing, Query Planner & Full SQL Engine (`वृक्षसूची` + `योजनाकारः`)
- **Concurrent B+Tree Indexes:** Latch-crabbing B+Tree primary & secondary indexes (`O(log N)` point and range lookups) + composite indexes.
- **Full Native SQL/SSQL Optimizer:** Expand `src/parser.sas` into a full recursive-descent AST & cost-based optimizer supporting Hash/Merge/Nested-Loop `JOIN` (`संयोगः`), `GROUP BY`, `ORDER BY`, `LIMIT`, and table histograms.
- **Background Auto-Vacuum Worker:** Non-blocking dead-tuple reclamation and index cleanup under live write load.

### Milestone v0.5 — Multi-User Concurrency, Isolation & `pgwire` TCP Server (`बहुउपयोक्तृ-जालम्`)
- **Native Network Server:** High-concurrency TCP/Unix-socket server using `io_uring` (Linux) / `kqueue` (macOS) with built-in connection pooling.
- **Full Transaction Isolation:** Snapshot Isolation (SI), Serializable Snapshot Isolation (SSI), row-level lock manager, and wait-for-graph deadlock detection.
- **PostgreSQL `pgwire` v3 Wire Compatibility:** Drop-in support for `psql`, `psycopg`, `node-postgres`, JDBC, Prisma, and BI tools without custom drivers.

### Milestone v0.6 — Enterprise Security, High Availability & Observability (`उद्यम-सुरक्षा`)
- **Security & Governance:** TLS 1.3 transport encryption, SCRAM-SHA-256 auth, Role-Based Access Control (RBAC), Row-Level Security (RLS), and encrypted-at-rest pages.
- **HA Replication & Backup:** Streaming physical & logical WAL replication (Primary → Read Replicas), Raft automatic failover, and Point-in-Time Recovery (PITR).
- **Production Telemetry:** Live `pg_stat`-equivalent views, slow-query profiling, and Prometheus/OpenTelemetry metrics.

### Milestone v1.0 (Enterprise GA) — Production Certification
- Full ACID & Jepsen-style fault-tolerance suite, TPC-C / `pgbench` reproducible benchmarks against PostgreSQL on identical NVMe hardware, and zero-downtime rolling upgrades.

---

### Post-v1.0 (v1.5+): Reimagining Databases for the Agentic & AI-Native Era
Built *on top of* the durable, indexed, replicated v1.0 enterprise core:
- **Unified Relational + Vector / Matrix Engine (`सदिश-कोषः`):** Contiguous `VECTOR` columns inside MVCC slotted pages paired with Sassembly's C/Rust-speed Matrix Multiplication for atomic hybrid SQL + HNSW/IVF-Flat semantic search.
- **Native MCP-First Database Protocol (`संपर्क-सेतु`):** First-class Model Context Protocol endpoint alongside `pgwire` so AI agents inspect schemas, constraints, and query cost plans deterministically.
- **O(1) Speculative MVCC Branches for Agents (`शाखा-लेनदेन`):** Zero-copy transactional forks so autonomous agents test migrations and writes safely before committing or rolling back in `O(1)`.
- **First-Class Agent Memory Tiers (`स्मृति-कोषः`):** Native Working, Episodic, and Semantic memory tables with TTL decay, `agent_id` provenance, and Kāraka compile-time read/write capability guardrails against prompt-injection exfiltration.
- **Deterministic Time-Travel Audits (`कालयात्रा`):** Replay any historical LSN/txid deterministically for verifiable AI decision audits.

### Join the Ecosystem
KoshaDB is **100% open source** and commercial-friendly. Pairs directly with **[Pravaha](https://github.com/paramtatv/pravah)** (our Sanskrit Node.js alternative) and **[Sassembly](https://paramtatva.org)**.
