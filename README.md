# कोषDB (KoshaDB) — A Postgres-Inspired Relational Database Built Entirely in Sanskrit (Sassembly)

**कोषDB (`KoshaDB`)** is a native 64-bit RISC-V (`RV64I`) relational database engine written in pure **Sassembly** — implementing PostgreSQL's core storage and concurrency architecture directly in Devanagari assembly using Pāṇinian Kāraka sigils (`म्`, `न`, `त्`, `य्`).

It compiles via `SadhanaAssembler` into a **~15 KB genuine ELF64 binary (`7f 45 4c 46`)** with zero C/Rust runtime dependencies and executes natively on `YantraMachine`.

---

## Postgres Architecture → KoshaDB Mapping

| PostgreSQL Concept | KoshaDB (Sanskrit) | Implementation in Sassembly (`src/`) |
|---|---|---|
| **Heap Page** (`8 KB` blocks) | `पृष्ठकोषः` (`4 KB` page) | 64-byte fixed MVCC tuples (`mvcc.sas`) |
| **MVCC Tuple Header** (`xmin`/`xmax`) | `सृष्टिलेनदेन` / `नाशलेनदेन` | Copy-on-write `UPDATE` & version visibility (`दृश्यपरीक्षा`) |
| **`pg_xact` / CLOG** | `लेनदेनस्थितिः` | Per-tx status (`ACTIVE=1`, `COMMITTED=2`, `ABORTED=3`) |
| **Write-Ahead Log (WAL)** | `अग्रलेखः` (`32 B`/entry) | Monotonic LSN logged *before* heap mutations (`wal.sas`) |
| **Transactions** (`BEGIN`/`COMMIT`/`ROLLBACK`) | `आरम्भः` / `स्थिरीकरणम्` / `प्रत्यावर्तनम्` | **O(1) instant ROLLBACK** + automatic deleted-row resurrection |
| **`VACUUM`** | `शोधनम्` | In-place dead-tuple compaction & heap-slot reclamation |
| **`SELECT` / `WHERE` / `COUNT` / `SUM`** | `अन्वेषणम्` / `समूहगणना` | Filtered scans & register-level aggregates (`mvcc.sas`) |
| **`psql` / SQL** | **SSQL (`संस्कृत-पृच्छा`)** | Compiles `.ssql` scripts & REPL queries straight to ELF64 (`tools/kosha_repl.py`) |

---

## Performance Comparison: KoshaDB vs. PostgreSQL

Measured on **Apple M5 Max (macOS arm64)** running the reproducible 4-transaction MVCC workload (`BEGIN` → 4 `INSERT`s → `COMMIT` → MVCC `UPDATE` → `INSERT`/`DELETE`/`ROLLBACK` + resurrection → `DELETE` → `SELECT WHERE` → `COUNT`/`SUM` → `VACUUM`) via `tools/benchmark.py`:

| Metric | कोषDB (`KoshaDB` v0.1 — Measured) | PostgreSQL 16/17 (Typical Reference) |
|---|---|---|
| **Compiled Binary / Install Size** | **`15.0 KB`** (`15,360 B` ELF64 binary) | `~250–350 MB` (server + client install) |
| **Build Engine From Source** | **`169.3 ms`** median (`1,284` lines `.sas`) | `~2–6 minutes` (C build across cores) |
| **Engine Memory Footprint** | **`~7.6 KB`** static (`4 KB` Heap + `2 KB` WAL + `512 B` CLOG + `1 KB` Stack) | `~128 MB` default `shared_buffers` + `~5–10 MB` per connection |
| **Cold Boot + Full 4-Tx Workload** | **`4.60 ms`** median (cold `Yantra` VM) | `~150–500 ms` server init/start + TCP/socket connect |
| **Warm 4-Tx MVCC Workload** | **`0.17 ms`** (`170 µs` median) | `~2–15 ms` (with `fsync=on` disk WAL commits) / `~0.5–2 ms` (`synchronous_commit=off`) |
| **ROLLBACK Complexity** | **`O(1)`** (`pg_xact` bit flip, zero undo scan) | **`O(1)`** (`pg_xact` CLOG status flip) |
| **Memory & Pointer Model** | Explicit Pāṇinian Kāraka sigils (`म्`/`न`/`त्`/`य्`), zero foreign runtime | Manual C pointers + `MemoryContext` arenas |

### Reproducing the Benchmark
```bash
/Users/Prabhat.KS/.local/share/uv/tools/sansos-sanskrit/bin/python tools/benchmark.py
```

### Architectural Scope & Fairness Note
To keep comparisons apples-to-apples for systems engineers:
- **Guest vs. Host Measurement:** KoshaDB's `4.60 ms` cold start and `~7.6 KB` static RAM measure the **RV64I ELF64 guest inside an already-running Python + `wasmtime` host process** (`postgresql` is not installed on this test host, so the PostgreSQL column lists standard documented reference ranges).
- **Current v0.1 Scope:** KoshaDB v0.1 is an **in-memory, single-page (`4 KB`) embedded MVCC engine** with UART I/O — it does **not yet** implement SSD `fsync` durability, multi-page buffer pools, B-Trees, a TCP server, or multi-user concurrency. Closing each of those gaps step by step is the core focus of Phases 0.2–0.6 in the Enterprise Roadmap below.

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

## Project Structure

```text
kosha_db/
├── src/
│   ├── io.sas                 # Pure RV64I UART I/O & powers-of-10 decimal printer
│   ├── wal.sas                # Write-Ahead Log (अग्रलेखः), pg_xact CLOG, BEGIN/COMMIT/ROLLBACK
│   ├── mvcc.sas               # MVCC visibility, INSERT/UPDATE/DELETE/SELECT/COUNT/SUM/VACUUM
│   ├── main_demo.sas          # End-to-end transactional workload demo
│   └── data_layout.sas        # Generated data section (4KB Heap, 2KB WAL, 512B CLOG, 1KB Stack)
├── build/
│   ├── kosha_db_full.sas      # Linked single-file pure Sassembly engine
│   └── kosha_db.elf           # Compiled 15 KB native 64-bit RISC-V ELF64 binary
├── tools/
│   ├── link_and_run.py        # Modular Sassembly linker + Sadhana compiler + Yantra runner
│   ├── kosha_repl.py          # Sanskrit SQL (SSQL) compiler & interactive psql-style REPL
│   └── benchmark.py           # Reproducible compile, cold-start & 4-tx MVCC benchmark
├── examples/
│   └── company_payroll.ssql   # Sample Sanskrit SQL script
└── tests/
    └── test_kosha_db.py       # Automated MVCC, Rollback, Aggregate, VACUUM & MCP test suite
```

---

## Quickstart

### 1. Build, Assemble ELF64 & Run Full Engine Demo
```bash
/Users/Prabhat.KS/.local/share/uv/tools/sansos-sanskrit/bin/python tools/link_and_run.py
```

### 2. Run a Sanskrit SQL (`.ssql`) Script
```bash
/Users/Prabhat.KS/.local/share/uv/tools/sansos-sanskrit/bin/python tools/kosha_repl.py examples/company_payroll.ssql
```

### 3. Launch Interactive `kosha=#` SQL Shell
```bash
/Users/Prabhat.KS/.local/share/uv/tools/sansos-sanskrit/bin/python tools/kosha_repl.py
```

### 4. Run Automated Integration Tests
```bash
/Users/Prabhat.KS/.local/share/uv/tools/sansos-sanskrit/bin/python tests/test_kosha_db.py
```

---

## Sanskrit SQL (SSQL) Quick Reference

| Sanskrit SQL | Postgres Alias | Example |
|---|---|---|
| `आरम्भः` | `BEGIN` | `आरम्भः` |
| `निवेशः` | `INSERT` | `निवेशः 101 पाणिनि 25000 1` |
| `संशोधनम्` | `UPDATE` | `संशोधनम् 102 26500` |
| `उन्मूलनम्` | `DELETE` | `उन्मूलनम् 101` |
| `स्थिरीकरणम्` | `COMMIT` | `स्थिरीकरणम्` |
| `प्रत्यावर्तनम्` | `ROLLBACK` | `प्रत्यावर्तनम्` |
| `अन्वेषणम्` | `SELECT` | `अन्वेषणम् >= 24000` |
| `गणना` | `COUNT` / `SUM` | `गणना` |
| `शोधनम्` | `VACUUM` | `शोधनम्` |
| `स्थितिः` | `WAL` / `STAT` | `स्थितिः` |

---

## Future Roadmap: Stepwise Enterprise Readiness → Agentic & AI-Native Scale

KoshaDB **v0.1** proves core PostgreSQL MVCC semantics (`xmin`/`xmax`, `pg_xact` `O(1)` rollback, WAL ordering, `VACUUM`) in a `15 KB` pure-Sassembly ELF64 binary — but today it is strictly an **in-memory, single-page engine without disk `fsync`, B-Trees, or a TCP server**.

To become a truly scalable, enterprise-ready database — and then push the database industry into the **Agentic & AI-Native** era — development follows a strict, milestone-gated engineering ladder:

### Milestone v0.2 — Multi-Page Buffer Pool & Slotted Heap Storage (`पृष्ठ-सञ्चयः`)
- **8 KB Slotted Pages & Free Space Map (FSM):** Replace the single fixed 4 KB heap page with variable-length PostgreSQL-style slotted pages, line pointers, and dynamic page allocation across gigabytes/terabytes.
- **Buffer Pool Manager:** Fixed-frame page cache with Clock-Sweep / LRU-K eviction, pin counts, and dirty-page tracking.
- **TOAST / Overflow Storage:** Out-of-line compressed storage for wide UTF-8 text and binary blobs exceeding single-tuple size.

### Milestone v0.3 — Crash-Safe Disk Persistence & ARIES WAL Recovery (`स्थायी-अग्रलेखः`)
- **Direct OS Storage Syscalls:** Native `pread`/`pwrite`/`fsync`/`fdatasync` persistence (removing Python/Wasmtime from the storage path).
- **Durable Write-Ahead Log & Group Commit:** Checksummed (CRC32C) WAL segments, group-commit batching for high-throughput SSD/NVMe writes, and non-blocking fuzzy checkpoints.
- **Verified Crash Recovery (ARIES):** Redo/Undo recovery passes validated by automated fault-injection (`SIGKILL` mid-transaction → zero committed data loss, zero corrupted pages).

### Milestone v0.4 — B+Tree Indexing, Query Planner & Native SQL/SSQL Engine (`वृक्षसूची` + `योजनाकारः`)
- **Concurrent B+Tree Indexes:** Latch-crabbing B+Tree primary & secondary indexes (`O(log N)` point and range lookups) + composite indexes.
- **Native Query Parser & Cost-Based Optimizer:** Move the SSQL/SQL parser out of Python into native Sassembly; implement Hash Join, Merge Join, Nested Loop Join (`संयोगः`), `GROUP BY`, `ORDER BY`, `LIMIT`, and histogram-driven cost planning.
- **Background Auto-Vacuum Worker:** Non-blocking dead-tuple reclamation and index cleanup under live write load.

### Milestone v0.5 — Multi-User Concurrency, Isolation & `pgwire` TCP Server (`बहुउपयोक्तृ-जालम्`)
- **Native Network Server:** High-concurrency TCP/Unix-socket server using `io_uring` (Linux) / `kqueue` (macOS) with built-in connection pooling.
- **Full Transaction Isolation:** Snapshot Isolation (SI), Serializable Snapshot Isolation (SSI), row-level lock manager, and wait-for-graph deadlock detection.
- **PostgreSQL `pgwire` v3 Wire Compatibility:** Drop-in support for `psql`, `psycopg`, `node-postgres`, JDBC, Prisma, and BI tools without custom drivers.

### Milestone v0.6 — Enterprise Security, High Availability & Observability (`उद्यम-सुरक्षा`)
- **Security & Governance:** TLS 1.3 transport encryption, SCRAM-SHA-256 authentication, Role-Based Access Control (RBAC), Row-Level Security (RLS), and encrypted-at-rest pages.
- **HA Replication & Backup:** Streaming physical & logical WAL replication (Primary → Read Replicas), automatic failover (Raft consensus), and Point-in-Time Recovery (PITR).
- **Production Telemetry:** Live `pg_stat`-equivalent views, slow-query profiling, and Prometheus/OpenTelemetry metrics.

### Milestone v1.0 (Enterprise GA) — Production Certification
- Full ACID & Jepsen-style fault-tolerance suite, TPC-C / pgbench reproducible benchmarks against PostgreSQL on identical NVMe hardware, and zero-downtime rolling upgrades.

---

### Post-v1.0 (v1.5+): Reimagining Databases for the Agentic & AI-Native Era
Built *on top of* the durable, indexed, replicated v1.0 enterprise core:
- **Unified Relational + Vector / Matrix Engine (`सदिश-कोषः`):** Contiguous `VECTOR` columns inside MVCC slotted pages paired with Sassembly's C/Rust-speed Matrix Multiplication for atomic hybrid SQL + HNSW/IVF-Flat semantic search.
- **Native MCP-First Database Protocol (`संपर्क-सेतु`):** First-class Model Context Protocol endpoint alongside `pgwire` so AI agents inspect schemas, constraints, and query cost plans deterministically.
- **O(1) Speculative MVCC Branches for Agents (`शाखा-लेनदेन`):** Zero-copy transactional forks so autonomous agents test migrations and writes safely before committing or rolling back in `O(1)`.
- **First-Class Agent Memory Tiers (`स्मृति-कोषः`):** Native Working, Episodic, and Semantic memory tables with TTL decay, `agent_id` provenance, and Kāraka compile-time read/write capability guardrails against prompt-injection exfiltration.
- **Deterministic Time-Travel Audits (`कालयात्रा`):** Replay any historical LSN/txid deterministically for verifiable AI decision audits.

### Join the Ecosystem
KoshaDB is **100% open source** and commercial-friendly. Whether you work on storage engines, B+Trees, WAL recovery, query planners, or AI systems — contribute or share what you're building at [paramtatva.org](https://paramtatva.org)!
