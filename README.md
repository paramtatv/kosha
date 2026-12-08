# कोषDB (KoshaDB) v0.4 — A Postgres-Inspired Relational Database Built 100% in Sanskrit (Sassembly `v1.2.1`)

**कोषDB (`KoshaDB`)** is a **100% pure Sassembly** relational database engine — **zero Python, zero C, zero Rust runtime code, zero emulator**.

With **v0.4**, KoshaDB ships a **3-module relational query & crash-recoverable storage engine** built on **[Sassembly `v1.2.1`](https://github.com/paramtatv/sassembly)** (`.t1`) and compiled natively to Apple Silicon `Mach-O arm64`:
- **8-Page Slotted Buffer Pool (`पृष्ठसञ्चयः` — 256 MVCC tuples)** persisted across 8 capability-granted SSD page files (`कोषपृष्ठम्०`..`कोषपृष्ठम्७`) with Free Space Map, dirty-page tracking, and Clock-Sweep selective checkpoints.
- **Persistent On-Disk B+Tree (`कोषवृक्षः`) & Secondary Index (`द्वितीयसूची`):** `O(log N)` primary point lookups (`find <id>`), `O(log N + K)` B+Tree range scans (`range <lo> <hi>`), and `O(log N + K)` secondary-index foreign-key lookups (`dept <dept_id>`).
- **Multi-Table Open-Addressed Hash `JOIN` (`संयोगः`), `GROUP BY` & `ORDER BY LIMIT`:** Persists a second relational table (`विभागः` / Departments in `कोषविभागः` with Castagnoli CRC-32C) and executes Hash `JOIN`, per-group `COUNT/SUM/AVG/MAX`, and descending `ORDER BY LIMIT` natively.
- **Native `.t1` SQL Batch Script Engine (`exec`):** Reads multi-statement scripts (`I`, `U`, `D`, `R`, `J`, `G`, `O`) from `YANTRA_FILES/पृच्छा` inside an atomic ACID transaction.
- **PostgreSQL Castagnoli CRC-32C (`0x82F63B78`) & 3-Pass ARIES Crash Recovery (`src/crc32c.t1`):** Protects every heap page, catalog, B+Tree, table, and 56B WAL record — fault-injection verified (`crash-sim` → `recover` with Redo, `O(1)` Undo, and torn-tail CRC-32C rejection).

---

## Postgres Architecture → KoshaDB v0.4 Mapping

| PostgreSQL Concept | KoshaDB v0.4 (Sanskrit `.t1`) | Module |
|---|---|---|
| **8-Page Slotted Buffer Pool & FSM** | `पृष्ठसञ्चयः` (`कोषपृष्ठम्०`..`७`) | 256 MVCC tuples, dirty tracking & Clock-Sweep flush (`src/kosha.t1`) |
| **Castagnoli `pg_crc32c` Checksums** | `परीक्षकःॱचक्रपरीक्षा` (`0x82F63B78`) | Per-page, catalog, index, table & WAL CRC-32C (`src/crc32c.t1`) |
| **Append-Only WAL & 3-Pass ARIES** | `कोषअग्रलेखः` + `पुनर्प्राप्तिः` | Analysis (torn-tail detection) → Redo → `O(1)` CLOG Undo (`src/kosha.t1`) |
| **Persistent B+Tree & Range Scan** | `वृक्षः` (`कोषवृक्षः`, `वृक्षपरासः`) | `O(log N)` point lookup & `O(log N + K)` `BETWEEN` range scan (`src/btree.t1`) |
| **Secondary Index + Hash `JOIN` + `GROUP BY`** | `द्वितीयसूची`, `संयोगअन्वेषणम्`, `समूहविभाजनम्` | `dept` index, open-addressed Hash `JOIN` with `विभागः`, `COUNT/SUM/AVG/MAX`, `ORDER BY` (`src/btree.t1`) |
| **SQL Batch Runner & Native CLI** | `पृच्छाचालनम्` + `SASARGV` | `exec`, `insert`, `update`, `delete`, `select`, `find`, `range`, `dept`, `join`, `groupby`, `order`, `vacuum`, `crash-sim`, `recover` |

---

## Performance Comparison: KoshaDB v0.4 (8-Page + B+Tree + Hash JOIN + GROUP BY) vs. SQLite3 WAL & PostgreSQL

Measured as **full cold OS processes with real multi-file SSD writes** via `make bench` on **Apple M5 Max (Darwin arm64)** running the identical 2-table MVCC + `O(1)` Rollback + `VACUUM` + Range Scan + Hash `JOIN` + `GROUP BY` + `ORDER BY LIMIT` + disk checkpoint workload:

| Metric | कोषDB (`KoshaDB` v0.4 Native arm64 — **Measured**) | SQLite3 WAL Mode (**Measured, Same Host**) | PostgreSQL 16/17 (*Reference*) |
|---|---|---|---|
| **Source / ELF64 / Native Binary** | **`2,078` lines (3 `.t1` modules) → `65.3 KB` ELF64 → `1.3 MB` Mach-O arm64** | `~1.8 MB` (`/usr/bin/sqlite3`) | `~250–350 MB` (server + client) |
| **From-Source Full Compile** | **`0.62 s`** (native Stage 1 `sassembly-build`) | `~5–15 s` (C amalgamation) | `~2–6 minutes` (C multi-core build) |
| **Cold OS Process + Full 2-Table Workload** | **`11.0 ms`** avg (`0.22 s` / 20 runs, direct `image.native`) | **`12.5 ms`** avg (`0.25 s` / 20 runs, WAL `sqlite3` — **`1.14×`** faster) | `~150–500 ms` (server start + connect) |
| **Full OS Process Peak RSS** | **`2.58 MB`** (`1.63 MB` peak footprint) | **`3.28 MB`** (`1.94 MB` peak footprint — **`21%`** less RAM) | `~128 MB` default `shared_buffers` |
| **Crash Recovery & Checksums** | **3-Pass ARIES + Castagnoli CRC-32C** (torn-tail safe) | WAL checksums + rollback/WAL recovery | **ARIES + Castagnoli `pg_crc32c`** |
| **Language & Safety Model** | **100% Pure Sassembly `v1.2.1`** (bounds + capability checked) | Manual C pointers | Manual C pointers + `MemoryContext` |

### Reproducing the Verification & Benchmark Suite
```bash
make test   # Verifies 8-page MVCC, B+Tree range, Secondary Index, Hash JOIN, GROUP BY, ORDER BY, SQL exec & ARIES recovery
make bench  # Side-by-side KoshaDB v0.4 native arm64 vs disk-backed sqlite3 WAL mode (identical 2-table workload)
```

### Architectural Scope & Fairness Note
- **Wrapper vs. Direct Binary Timing:** `sassembly-run` is a POSIX `sh` wrapper that hashes the ELF (~`80 ms` shell overhead). The `11.0 ms` figure measures direct cold execution of the cached native Mach-O binary (`~/.cache/sassembly-native/.../image.native`) with `YANTRA_FILES` set and real multi-file SSD writes on every run.
- **Current v0.4 Scope:** KoshaDB v0.4 implements an 8-page slotted buffer pool (256 fixed-width tuples), persistent B+Tree & secondary index, 2-table Hash `JOIN`, `GROUP BY`, `ORDER BY`, SQL batch execution, and fault-injected ARIES recovery — however, it still uses bounded page slots and capability-granted file I/O rather than unbounded multi-GB `fdatasync` NVMe pages, multi-user concurrency locks, or a `pgwire` TCP server. Closing those gaps is the focus of Milestones `v0.5`–`v1.0` below.

---

## Project Structure (Zero Python — 100% Sassembly Core)

```text
kosha_db/
├── Makefile                   # Native Sassembly v1.2.1 (.t1) + legacy T0 (.sas) build, run, cli, test & bench
├── CHANGELOG.md               # Release history (v0.1.0 -> v0.4.0)
├── src/
│   ├── crc32c.t1              # Pure Sassembly Castagnoli CRC-32C (0x82F63B78) & binary codecs
│   ├── btree.t1               # Persistent B+Tree range scan, secondary index, Departments table, Hash JOIN, GROUP BY, ORDER BY
│   ├── kosha.t1               # 8-Page Buffer Pool, 3-Pass ARIES WAL, SQL batch runner & SASARGV CLI
│   └── *.sas                  # Legacy T0 RV64I pure Sassembly core (make build-t0 / make query)
├── build/
│   ├── kosha_t1.elf           # Compiled 65.3 KB Sassembly v1.2.1 3-module ELF64 binary
│   └── kosha_db.elf           # Compiled 18.4 KB legacy T0 RV64I ELF64 binary
└── tests/
    ├── run_tests.sh           # Automated 8-page, B+Tree, Hash JOIN, GROUP BY, SQL exec & ARIES recovery tests
    └── bench.sh               # Native arm64 benchmark (KoshaDB v0.4 vs disk-backed sqlite3 WAL mode)
```

---

## Quickstart (Sassembly `v1.2.1` Native)

```bash
make build                                # Compile 3 modules -> build/kosha_t1.elf
make run                                  # Run 8-page MVCC + Range + Hash JOIN + GROUP BY + ORDER BY + CRC-32C checkpoint
make cli ARGS="range 101 105"             # O(log N + K) B+Tree range scan
make cli ARGS="dept 1"                    # O(log N + K) Secondary Index lookup
make cli ARGS="join"                      # Open-addressed Hash JOIN (employees x departments)
make cli ARGS="groupby"                   # GROUP BY dept_id (COUNT, SUM, AVG, MAX)
make cli ARGS="order 3"                   # ORDER BY val1 DESC LIMIT 3
make cli ARGS="crash-sim"                 # Fault-inject committed + uncommitted WAL + 12B torn tail
make cli ARGS="recover"                   # 3-pass ARIES recovery (Redo + O(1) Undo + CRC-32C torn-tail guard)
make test                                 # Run full verification suite
make bench                                # Run KoshaDB v0.4 vs sqlite3 WAL benchmark
```

---

## Future Roadmap: Stepwise Enterprise Readiness → Agentic & AI-Native Scale

- [x] **v0.2 — Native `v1.2.1` Compilation & Single-File SSD Persistence**
- [x] **v0.3 — Multi-Page Buffer Pool, Castagnoli CRC-32C WAL, 3-Pass ARIES & B-Tree CLI**
- [x] **v0.4 — 8-Page Buffer Pool, Persistent B+Tree Range Scans, Secondary Index, Hash `JOIN`, `GROUP BY`, `ORDER BY` & Native SQL Batch Runner**

### Milestone v0.5 — Multi-User Concurrency, Snapshot Isolation & `pgwire` TCP Server (`बहुउपयोक्तृ-जालम्`)
- **Unbounded 8 KB Paged Storage & TOAST:** Variable-length UTF-8 tuples, Clock-Sweep/LRU-K eviction, and out-of-line TOAST blobs.
- **Native `pgwire` v3 Network Server:** TCP/Unix-socket server (tracking Sassembly OS networking) with connection pooling and drop-in compatibility for `psql`, `psycopg`, `node-postgres`, and JDBC.
- **Full Transaction Isolation:** Snapshot Isolation (SI), Serializable Snapshot Isolation (SSI), row-level lock manager, and deadlock detection.

### Milestone v0.6 — Enterprise Security, High Availability & Observability (`उद्यम-सुरक्षा`)
- TLS 1.3, SCRAM-SHA-256 auth, RBAC, Row-Level Security (RLS), encrypted-at-rest pages, streaming WAL replication with Raft failover, PITR, and `pg_stat` / OpenTelemetry observability.

### Milestone v1.0 (Enterprise GA) — Production Certification
- Full ACID & Jepsen-style fault-tolerance suite, reproducible TPC-C / `pgbench` benchmarks against PostgreSQL on identical NVMe hardware, and zero-downtime rolling upgrades.

### Post-v1.0 (v1.5+): Reimagining Databases for the Agentic & AI-Native Era
- Unified Relational + Vector / Matrix Engine (`सदिश-कोषः`), Native MCP-First Database Protocol (`संपर्क-सेतु`), `O(1)` Speculative MVCC Agent Branches (`शाखा-लेनदेन`), First-Class Agent Memory Tiers (`स्मृति-कोषः`), and Deterministic Time-Travel Audits (`कालयात्रा`).

### Join the Ecosystem
KoshaDB is **100% open source** and commercial-friendly. Pairs directly with **[Pravaha](https://github.com/paramtatv/pravah)** (our Sanskrit Node.js alternative) and **[Sassembly](https://github.com/paramtatv/sassembly)**.
