# कोषDB (KoshaDB) v0.3 — A Postgres-Inspired Relational Database Built 100% in Sanskrit (Sassembly `v1.2.1`)

**कोषDB (`KoshaDB`)** is a **100% pure Sassembly** relational database engine — **zero Python, zero C, zero Rust runtime code, zero emulator**.

With **v0.3**, KoshaDB evolves into a **multi-module, crash-recoverable storage engine** built on **[Sassembly `v1.2.1`](https://github.com/paramtatv/sassembly)** (`.t1`) and compiled directly to native Apple Silicon `Mach-O arm64`:
- **4-Page Slotted Buffer Pool (`पृष्ठसञ्चयः`) & Free Space Map (`पृष्ठमानचित्रम्`):** Distributes MVCC tuples across 4 separate SSD page files (`कोषपृष्ठम्०`..`कोषपृष्ठम्३`), tracking dirty pages and flushing selectively with Clock-Sweep checkpoints.
- **PostgreSQL Castagnoli CRC-32C (`0x82F63B78`) Integrity (`src/crc32c.t1`):** Every heap page, catalog (`कोषसूची`), and 56-byte WAL record (`कोषअग्रलेखः`) is protected by bit-exact Castagnoli CRC-32C checksums.
- **3-Pass ARIES Crash Recovery (`पुनर्प्राप्तिः`):** Fault-injection verified (`crash-sim` → `recover`) — Pass 1 validates WAL CRC-32C and detects/discards corrupted torn tails, Pass 2 redoes committed mutations (`LSN > ckpt_lsn`), Pass 3 rolls back uncommitted in-flight transactions in `O(1)` via `pg_xact` CLOG.
- **Sorted Primary-Key B-Tree Index (`वृक्षसूची`):** `O(log N)` binary search point lookups (`find <id>`) reporting exact page, value, and probe count.
- **Native CLI Interface (`SASARGV`):** Execute `insert`, `update`, `delete`, `select`, `find`, `vacuum`, `checkpoint`, `crash-sim`, `recover`, and `status` directly from the compiled native binary.

The original **T0 pure RV64I `.sas`** modular core (`src/*.sas`, including the native UTF-8 SSQL parser) also remains available via `make build-t0` / `make run-t0` / `make query`.

---

## Postgres Architecture → KoshaDB v0.3 Mapping

| PostgreSQL Concept | KoshaDB v0.3 (Sanskrit `.t1`) | Implementation |
|---|---|---|
| **Multi-Page Slotted Buffer Pool** | `पृष्ठसञ्चयः` + `पृष्ठमानचित्रम्` (FSM) | 4 separate SSD pages (`कोषपृष्ठम्०`..`कोषपृष्ठम्३`), dirty tracking, Clock-Sweep flush (`src/kosha.t1`) |
| **Castagnoli `pg_crc32c` Checksums** | `परीक्षकःॱचक्रपरीक्षा` (`0x82F63B78`) | Per-page, per-catalog, and per-WAL-record CRC-32C (`src/crc32c.t1`) |
| **Append-Only WAL & ARIES Recovery** | `कोषअग्रलेखः` + `पुनर्प्राप्तिः` | 56B checksummed WAL records; 3-pass Analysis (torn-tail detection) → Redo → `O(1)` Undo |
| **`pg_xact` / CLOG & MVCC** | `लेनदेनस्थितिः` (`xmin`/`xmax`) | Copy-on-write `UPDATE`, `O(1)` `ROLLBACK`, snapshot visibility & multi-page `VACUUM` |
| **Primary-Key B-Tree Index** | `वृक्षसूची` (`वृक्षअन्वेषणम्`) | Sorted primary-key index with `O(log N)` binary search (`find <id>`) |
| **Native CLI (`psql`-style ops)** | `SASARGV` (`आदेशपङ्क्तिः`) | `insert`, `update`, `delete`, `select`, `find`, `vacuum`, `checkpoint`, `crash-sim`, `recover`, `status` |

---

## Performance Comparison: KoshaDB v0.3 (4-Page CRC-32C + WAL + B-Tree) vs. SQLite3 WAL & PostgreSQL

Measured as **full cold OS processes with real multi-file SSD writes** via `make bench` on **Apple M5 Max (Darwin arm64)** running the identical 4-transaction MVCC + `O(1)` Rollback + Delete + `VACUUM` + Aggregate + Index Lookup + disk checkpoint workload:

| Metric | कोषDB (`KoshaDB` v0.3 Native arm64 — **Measured**) | SQLite3 WAL Mode (**Measured, Same Host**) | PostgreSQL 16/17 (*Reference*) |
|---|---|---|---|
| **Source / ELF64 / Native Binary** | **`1,279` lines (2 `.t1` modules) → `38.2 KB` ELF64 → `808 KB` Mach-O arm64** | `~1.8 MB` (`/usr/bin/sqlite3`) | `~250–350 MB` (server + client) |
| **From-Source Full Compile** | **`0.40 s`** (native Stage 1 `sassembly-build`) | `~5–15 s` (C amalgamation) | `~2–6 minutes` (C multi-core build) |
| **Cold OS Process + 4-Tx + SSD Checkpoint** | **`10.0 ms`** avg (`0.20 s` / 20 runs, direct `image.native`) | **`12.0 ms`** avg (`0.24 s` / 20 runs, WAL `sqlite3` — **`1.2×`** faster) | `~150–500 ms` (server start + connect) |
| **Full OS Process Peak RSS** | **`2.45 MB`** (`1.64 MB` peak footprint) | **`3.17 MB`** (`1.83 MB` peak footprint — **`23%`** less RAM) | `~128 MB` default `shared_buffers` |
| **Crash Recovery & Checksums** | **3-Pass ARIES + Castagnoli CRC-32C** (torn-tail safe) | WAL checksums + rollback/WAL recovery | **ARIES + Castagnoli `pg_crc32c`** |
| **Language & Safety Model** | **100% Pure Sassembly `v1.2.1`** (bounds + capability checked) | Manual C pointers | Manual C pointers + `MemoryContext` |

### Reproducing the Verification & Benchmark Suite
```bash
make test   # Verifies ELF64, 4-page CRC-32C flush/reload, CLI insert/find, and fault-injected ARIES crash recovery
make bench  # Side-by-side KoshaDB v0.3 native arm64 vs disk-backed sqlite3 WAL mode
```

### Architectural Scope & Fairness Note
- **Wrapper vs. Direct Binary Timing:** `sassembly-run` is a POSIX `sh` wrapper that hashes the ELF (~`80 ms` shell overhead). The `10.0 ms` figure measures direct cold execution of the cached native Mach-O binary (`~/.cache/sassembly-native/.../image.native`) with `YANTRA_FILES` set and real 6-file SSD writes (`कोषसूची`, `कोषअग्रलेखः`, `कोषपृष्ठम्०`..`३`) on every run.
- **Current v0.3 Scope:** KoshaDB v0.3 now implements **multi-page slotted storage, Castagnoli CRC-32C page/WAL checksums, fault-injection verified 3-pass ARIES crash recovery, an `O(log N)` primary-key B-Tree, and a native CLI** — however, its current page capacity is bounded (4 pages × 16 fixed-width tuples), it writes via capability-granted file I/O rather than raw `fdatasync` NVMe page blocks, and it does not yet implement full SQL `JOIN`s, multi-user concurrency locks, or a `pgwire` TCP server. Closing each of those gaps is the focus of Milestones `v0.4`–`v1.0` below.

---

## Project Structure (Zero Python — 100% Sassembly Core)

```text
kosha_db/
├── Makefile                   # Native Sassembly v1.2.1 (.t1) + legacy T0 (.sas) build, run, cli, test & bench
├── src/
│   ├── crc32c.t1              # Pure Sassembly Castagnoli CRC-32C (0x82F63B78) & binary codecs
│   ├── kosha.t1               # Primary v0.3 Multi-Page Buffer Pool, ARIES WAL, B-Tree & SASARGV CLI
│   ├── main.sas               # Legacy T0 RV64I boot & SSQL script runner
│   ├── io.sas / wal.sas / mvcc.sas / parser.sas / data_layout.sas  # Legacy T0 pure RV64I core
├── build/
│   ├── kosha_t1.elf           # Compiled 38.2 KB Sassembly v1.2.1 multi-module ELF64 binary
│   └── kosha_db.elf           # Compiled 18.4 KB legacy T0 RV64I ELF64 binary
├── examples/
│   └── company_payroll.ssql   # Sample Sanskrit SQL script parsed natively in T0 RV64I
└── tests/
    ├── run_tests.sh           # Automated multi-page, CLI, B-Tree & fault-injection ARIES recovery tests
    └── bench.sh               # Native arm64 benchmark (KoshaDB v0.3 vs disk-backed sqlite3 WAL mode)
```

---

## Quickstart (Sassembly `v1.2.1` Native)

Requires `sassembly-build` and `sassembly-run` from [paramtatv/sassembly `v1.2.1`](https://github.com/paramtatv/sassembly) on `PATH`.

```bash
make build                                # Compile src/crc32c.t1 + src/kosha.t1 -> build/kosha_t1.elf
make run                                  # Run fresh 4-page MVCC + VACUUM + B-Tree + CRC-32C checkpoint
make cli ARGS="insert 300 50000 7"        # ACID INSERT + selective 1-page dirty flush
make cli ARGS="find 300"                  # O(log N) B-Tree primary-key lookup
make cli ARGS="crash-sim"                 # Fault-inject committed + uncommitted WAL + 12B torn tail
make cli ARGS="recover"                   # Run 3-pass ARIES recovery (Redo + O(1) Undo + CRC-32C torn-tail guard)
make cli ARGS="select 25000"              # MVCC snapshot scan (WHERE val1 >= 25000) + COUNT/SUM
make test                                 # Run full automated verification suite
make bench                                # Run KoshaDB v0.3 native arm64 vs sqlite3 WAL benchmark
```

---

## Future Roadmap: Stepwise Enterprise Readiness → Agentic & AI-Native Scale

### Milestone v0.2 — Native `v1.2.1` Compilation & Single-File SSD Persistence — *Completed*
- [x] Port MVCC engine (`xmin`/`xmax`, `pg_xact` `O(1)` rollback, `VACUUM`) to Sassembly `v1.2.1` (`.t1`) native Mach-O arm64.
- [x] Capability-granted cross-process SSD persistence (`YANTRA_FILES`).

### Milestone v0.3 — Multi-Page Buffer Pool, Castagnoli CRC-32C WAL, 3-Pass ARIES & B-Tree CLI — *Completed*
- [x] 4-page slotted Buffer Pool (`कोषपृष्ठम्०`..`३`) with Free Space Map, dirty tracking & Clock-Sweep checkpoints.
- [x] Bit-exact Castagnoli CRC-32C (`0x82F63B78`) on pages, catalog, and append-only WAL (`कोषअग्रलेखः`).
- [x] Fault-injection verified 3-pass ARIES crash recovery (Analysis + torn-tail detection → Redo → `O(1)` Undo).
- [x] Sorted primary-key B-Tree index (`O(log N)` binary search) & native `SASARGV` CLI.

### Milestone v0.4 — Dynamic 8 KB Disk-Paged B+Tree, Cost-Based SQL Optimizer & `JOIN` Engine (`वृक्षसूची` + `योजनाकारः`)
- **Dynamic Multi-GB Paged Storage & TOAST:** Unbounded 8 KB slotted pages with variable-length UTF-8 tuples, Clock-Sweep/LRU-K eviction, and TOAST overflow blobs.
- **On-Disk B+Tree Indexes:** Persistent primary, secondary, and composite B+Tree pages with split/merge and `RANGE` scans (`BETWEEN`, `ORDER BY`).
- **Full Native SQL/SSQL AST & Optimizer:** Recursive-descent parser in `.t1` supporting Hash/Merge `JOIN` (`संयोगः`), `GROUP BY`, `LIMIT`, and table histograms.

### Milestone v0.5 — Multi-User Concurrency, Snapshot Isolation & `pgwire` TCP Server (`बहुउपयोक्तृ-जालम्`)
- **Native Network Server:** High-concurrency TCP/Unix-socket server (tracking Sassembly OS networking primitives) with connection pooling.
- **Full Transaction Isolation:** Snapshot Isolation (SI), Serializable Snapshot Isolation (SSI), row-level lock manager, and deadlock detection.
- **PostgreSQL `pgwire` v3 Wire Compatibility:** Drop-in support for `psql`, `psycopg`, `node-postgres`, JDBC, Prisma, and BI tools.

### Milestone v0.6 — Enterprise Security, High Availability & Observability (`उद्यम-सुरक्षा`)
- TLS 1.3, SCRAM-SHA-256 auth, RBAC, Row-Level Security (RLS), encrypted-at-rest pages, streaming WAL replication with Raft failover, PITR, and `pg_stat` / OpenTelemetry observability.

### Milestone v1.0 (Enterprise GA) — Production Certification
- Full ACID & Jepsen-style fault-tolerance suite, reproducible TPC-C / `pgbench` benchmarks against PostgreSQL on identical NVMe hardware, and zero-downtime rolling upgrades.

---

### Post-v1.0 (v1.5+): Reimagining Databases for the Agentic & AI-Native Era
Built *on top of* the durable, indexed, replicated v1.0 enterprise core:
- **Unified Relational + Vector / Matrix Engine (`सदिश-कोषः`):** Contiguous `VECTOR` columns inside MVCC slotted pages for atomic hybrid SQL + semantic search.
- **Native MCP-First Database Protocol (`संपर्क-सेतु`):** First-class Model Context Protocol endpoint alongside `pgwire`.
- **O(1) Speculative MVCC Branches for Agents (`शाखा-लेनदेन`):** Zero-copy transactional forks so autonomous agents test migrations safely before committing or rolling back in `O(1)`.
- **First-Class Agent Memory Tiers (`स्मृति-कोषः`) & Deterministic Time-Travel (`कालयात्रा`):** Working/Episodic/Semantic tables with Kāraka read/write guardrails and deterministic LSN replay.

### Join the Ecosystem
KoshaDB is **100% open source** and commercial-friendly. Pairs directly with **[Pravaha](https://github.com/paramtatv/pravah)** (our Sanskrit Node.js alternative) and **[Sassembly](https://github.com/paramtatv/sassembly)**.
