# कोषDB (KoshaDB) v0.5 — A Postgres-Inspired Relational Database & Live `pgwire` v3.0 TCP Server Built 100% in Sanskrit (Sassembly `v1.2.1`)

**कोषDB (`KoshaDB`)** is a **100% pure Sassembly** relational database engine and **live PostgreSQL `pgwire` v3.0 binary wire-protocol TCP server** — **zero Python, zero C, zero Rust runtime code, zero emulator**.

With **v0.5**, KoshaDB adds **PostgreSQL binary wire compatibility, Snapshot Isolation, and Deadlock Detection** on top of its 8-page Castagnoli CRC-32C ARIES engine (`4` engine modules + `1` live `pgwire` server, all pure **[Sassembly `v1.2.1`](https://github.com/paramtatv/sassembly)** `.t1`):
- **Live PostgreSQL `pgwire` v3.0 TCP Server (`src/pgwire.t1` → `build/kosha_pg.elf`, `13.8 KB` ELF64):**
  - Speaks genuine binary PostgreSQL Frontend/Backend Protocol v3.0 over TCP (`127.0.0.1:5432`): `SSLRequest` (`'N'`), `StartupMessage` (`0x00030000`) → `AuthenticationOk ('R')`, `ParameterStatus ('S', server_version=16.0)`, `BackendKeyData ('K')`, `ReadyForQuery ('Z')`.
  - Executes Simple Queries (`'Q'`) against live Castagnoli CRC-32C SSD pages (`--files ./data`), streaming genuine `RowDescription ('T')`, `DataRow ('D')`, `CommandComplete ('C')`, and `ReadyForQuery ('Z')` frames, plus clean `Terminate ('X')` and **bit-exact deterministic offline session replay**!
- **Snapshot Isolation (`SI`) & First-Committer-Wins Conflict Detection (`src/locks.t1`):** Captures per-transaction snapshot watermarks and active-tx bitmaps at `BEGIN`, preventing dirty/non-repeatable reads and catching concurrent write-write conflicts (`make cli ARGS="iso-test"`).
- **Row-Level Lock Manager (`S`/`X`) & Wait-For-Graph DFS Deadlock Detector (`src/locks.t1`):** Detects lock cycles immediately via DFS, aborts the youngest victim in `O(1)`, releases all victim locks, and unblocks survivors (`make cli ARGS="deadlock-test"`).
- **Full v0.4 Core Preserved:** 8-page slotted Buffer Pool (`256` MVCC tuples), Castagnoli CRC-32C (`0x82F63B78`), 3-Pass ARIES crash recovery, persistent B+Tree range scans, secondary index, Hash `JOIN`, `GROUP BY`, `ORDER BY LIMIT`, and native SQL batch runner.
- **Full-Stack Integration:** Pairs zero-copy with **[Pravaha v0.5](https://github.com/paramtatv/pravah)** via shared `YANTRA_FILES` SSD pages.

---

## Postgres Architecture → KoshaDB v0.5 Mapping

| PostgreSQL Concept | KoshaDB v0.5 (Sanskrit `.t1`) | Module |
|---|---|---|
| **`pgwire` v3.0 Binary Protocol Server** | `पोजालम्` (`SSLRequest`, `Startup`, `Q`, `T`/`D`/`C`/`Z`, `X`) | Live TCP server + deterministic replay (`src/pgwire.t1`) |
| **Snapshot Isolation (`SI`) & Write Conflicts** | `स्नैपशॉटग्रहणम्` / `स्नैपदृश्यम्` / `द्वन्द्वपरीक्षा` | Snapshot watermarks + First-Committer-Wins (`src/locks.t1`) |
| **Row-Level Locks & Deadlock Detector** | `तालाग्रहणम्` / `प्रतीक्षाजालम्` / `चक्रअन्वेषणम्` | `S`/`X` row locks + Wait-For-Graph DFS cycle detection (`src/locks.t1`) |
| **8-Page Buffer Pool, Castagnoli CRC-32C & ARIES** | `पृष्ठसञ्चयः` + `परीक्षकः` + `पुनर्प्राप्तिः` | 8 CRC-32C SSD pages + 3-Pass ARIES recovery (`src/kosha.t1`, `src/crc32c.t1`) |
| **Persistent B+Tree, Hash `JOIN` & `GROUP BY`** | `वृक्षः` (`वृक्षपरासः`, `संयोगअन्वेषणम्`, `समूहविभाजनम्`) | Range scans, secondary index, Hash `JOIN`, `GROUP BY`, `ORDER BY` (`src/btree.t1`) |

---

## Performance Comparison: KoshaDB v0.5 vs. SQLite3 WAL & PostgreSQL

Measured as **full cold OS processes with real multi-file SSD writes** via `make bench` on **Apple M5 Max (Darwin arm64)** running the identical 2-table MVCC + Rollback + `VACUUM` + Range Scan + Hash `JOIN` + `GROUP BY` + `ORDER BY LIMIT` + disk checkpoint workload:

| Metric | कोषDB (`KoshaDB` v0.5 Native arm64 — **Measured**) | SQLite3 WAL Mode (**Measured, Same Host**) | PostgreSQL 16/17 (*Reference*) |
|---|---|---|---|
| **Source / ELF64 / Native Binary** | **`2,606` lines (4 modules) → `80.5 KB` ELF64 → `1.7 MB` Mach-O** (`13.8 KB` `pgwire` ELF64) | `~1.8 MB` (`/usr/bin/sqlite3`) | `~250–350 MB` (server + client) |
| **From-Source Full Compile** | **`0.76 s`** (native Stage 1 `sassembly-build`) | `~5–15 s` (C amalgamation) | `~2–6 minutes` (C multi-core build) |
| **Cold OS Process + Full 2-Table Workload** | **`11.0 ms`** avg (`0.22 s` / 20 runs, direct `image.native`) | **`11.5 ms`** avg (`0.23 s` / 20 runs, WAL `sqlite3`) | `~150–500 ms` (server start + connect) |
| **Full OS Process Peak RSS** | **`2.67 MB`** (`1.63 MB` peak footprint) | **`3.28 MB`** (`1.94 MB` peak footprint — **`19%`** less RAM) | `~128 MB` default `shared_buffers` |
| **Wire Protocol & Concurrency** | **Binary `pgwire` v3.0 TCP + SI + WFG Deadlock Detector** | Embedded file locks (no wire protocol) | **`pgwire` v3.0 + SI/SSI + Deadlock Detector** |

### Reproducing the Verification & Benchmark Suite
```bash
make test   # Verifies 8-page MVCC, SI, WFG deadlock detector, live pgwire v3.0 TCP, deterministic replay & ARIES recovery
make bench  # Side-by-side KoshaDB v0.5 native arm64 vs disk-backed sqlite3 WAL mode
```

### Architectural Scope & Fairness Note
- **Wrapper vs. Direct Binary Timing:** `sassembly-run` adds ~`80 ms` POSIX shell `shasum` cache-lookup overhead; `11.0 ms` measures direct cold execution of the translated Mach-O binary (`image.native`) with real multi-file SSD writes.
- **Current v0.5 Scope:** KoshaDB v0.5 speaks real binary `pgwire` v3.0 over loopback TCP (`127.0.0.1:5432`) via `yantra-run --files ./data --record-events ... --listen` (one TCP client per run per Sassembly `NETWORKING.md`), implements Snapshot Isolation and WFG deadlock detection, and persists 8 CRC-32C SSD pages — it does not yet implement concurrent multi-client TCP pooling, TLS 1.3 / SCRAM-SHA-256 auth, RBAC, streaming WAL replication, or multi-GB unbounded `fdatasync` NVMe storage. Those are tracked in Milestones `v0.6`–`v1.0` below.

---

## Quickstart (Sassembly `v1.2.1` Native + Live `pgwire` v3.0 TCP Server)

```bash
make build                                # Compile kosha_t1.elf (4 modules) & kosha_pg.elf (pgwire v3.0 TCP)
make run                                  # Initialize 8-page CRC-32C DB in ./data
make cli ARGS="iso-test"                  # Verify Snapshot Isolation & First-Committer-Wins conflict
make cli ARGS="deadlock-test"             # Verify Row-Level Lock Manager & WFG DFS deadlock cycle abort
make serve-pg PGPORT=5432                 # Start live binary PostgreSQL pgwire v3.0 TCP server on 127.0.0.1:5432
make replay-pg                            # Deterministically replay the last live pgwire TCP session offline!
make test                                 # Run all 7 automated verification suites
make bench                                # Run KoshaDB v0.5 vs sqlite3 WAL benchmark
```

---

## Future Roadmap: Stepwise Enterprise Readiness → Agentic & AI-Native Scale

- [x] **v0.2 — Native `v1.2.1` Compilation & Single-File SSD Persistence**
- [x] **v0.3 — Multi-Page Buffer Pool, Castagnoli CRC-32C WAL, 3-Pass ARIES & B-Tree CLI**
- [x] **v0.4 — 8-Page Buffer Pool, Persistent B+Tree Range Scans, Secondary Index, Hash `JOIN`, `GROUP BY`, `ORDER BY` & SQL Runner**
- [x] **v0.5 — Live Binary `pgwire` v3.0 TCP Server + Deterministic Replay, Snapshot Isolation (`SI`), Row-Level Lock Manager & Wait-For-Graph DFS Deadlock Detector**

### Milestone v0.6 — Enterprise Security, High Availability & Observability (`उद्यम-सुरक्षा`)
- SCRAM-SHA-256 auth over `pgwire`, TLS 1.3 transport encryption, Role-Based Access Control (RBAC), Row-Level Security (RLS), encrypted-at-rest pages, streaming WAL replication with Raft failover, PITR, and `pg_stat` / OpenTelemetry observability.

### Milestone v1.0 (Enterprise GA) — Production Certification
- Unbounded multi-GB NVMe storage with `fdatasync`, concurrent multi-client TCP pooling, full ACID & Jepsen-style fault-tolerance suite, reproducible TPC-C / `pgbench` benchmarks against PostgreSQL, and zero-downtime rolling upgrades.

### Post-v1.0 (v1.5+): Reimagining Databases for the Agentic & AI-Native Era
- Unified Relational + Vector / Matrix Engine (`सदिश-कोषः`), Native MCP-First Database Protocol (`संपर्क-सेतु`), `O(1)` Speculative MVCC Agent Branches (`शाखा-लेनदेन`), First-Class Agent Memory Tiers (`स्मृति-कोषः`), and Deterministic Time-Travel Audits (`कालयात्रा`).

### Join the Ecosystem
KoshaDB is **100% open source** and commercial-friendly. Pairs zero-copy with **[Pravaha](https://github.com/paramtatv/pravah)** and **[Sassembly](https://github.com/paramtatv/sassembly)**.
