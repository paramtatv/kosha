# Changelog — कोषDB (KoshaDB)

All notable changes to **KoshaDB** are documented in this file.

---

## [v0.3.0] — Multi-Page Buffer Pool, Castagnoli CRC-32C WAL, 3-Pass ARIES Recovery, B-Tree & Native CLI

**Release Highlights:** KoshaDB v0.3 upgrades from single-file persistence into a multi-module, crash-recoverable relational storage engine written 100% in **Sassembly `v1.2.1` (`.t1`)** and compiled natively to Apple Silicon `Mach-O arm64` (**zero Python, zero C, zero Rust runtime, zero emulator**).

### Added
- **Multi-Page Slotted Buffer Pool (`पृष्ठसञ्चयः`) & Free Space Map (`पृष्ठमानचित्रम्`):** Distributes MVCC tuples across 4 separate capability-granted SSD page files (`कोषपृष्ठम्०`..`कोषपृष्ठम्३`) with dirty-page tracking and Clock-Sweep selective flushes (`insert` flushes only `1` dirty page).
- **PostgreSQL Castagnoli CRC-32C (`0x82F63B78`) Module (`src/crc32c.t1`):** Bit-exact CRC-32C integrity verification on every heap page, database catalog (`कोषसूची`), and 56-byte append-only WAL record (`कोषअग्रलेखः`).
- **3-Pass ARIES Crash Recovery (`पुनर्प्राप्तिः`):**
  - *Pass 1 (Analysis + Torn-Tail Guard):* Recomputes CRC-32C on every WAL record and safely halts/discards truncated or corrupted tail bytes.
  - *Pass 2 (Redo):* Replays committed mutations (`LSN > ckpt_lsn`) into buffer pool pages.
  - *Pass 3 (Undo):* Rolls back uncommitted in-flight transactions in `O(1)` via `pg_xact` CLOG.
  - Verified end-to-end with fault injection (`make cli ARGS="crash-sim"` → `make cli ARGS="recover"`).
- **Sorted Primary-Key B-Tree Index (`वृक्षसूची`):** `O(log N)` binary search point lookup (`find <id>`) reporting exact page, value, and probe count.
- **Native CLI (`SASARGV`):** Execute `insert`, `update`, `delete`, `select`, `find`, `vacuum`, `checkpoint`, `crash-sim`, `recover`, and `status` directly via `make cli ARGS="..."`.

### Measured Benchmarks (Apple M5 Max, Darwin `arm64`, Real SSD Writes)
- **Source / Binary:** `1,279` lines (`src/crc32c.t1` + `src/kosha.t1`) → `38.2 KB` Stage 1 ELF64 (`0.40 s` compile) → `808 KB` native Mach-O arm64.
- **Cold OS Process + 4-Tx + 4-Page CRC-32C Checkpoint:** **`10.0 ms`** avg (`0.20 s` / 20 runs, direct `image.native`) vs. **`12.0 ms`** avg for local disk-backed `sqlite3` in WAL mode (**`1.2×`** faster).
- **Peak RSS:** **`2.45 MB`** (`1.64 MB` footprint) vs. **`3.17 MB`** (`1.83 MB` footprint) for `sqlite3` WAL (**`23%`** less RAM).

### Known Scope Limits (Tracked for v0.4+)
- Fixed 4-page × 16-slot capacity and capability-granted file I/O (not yet unbounded 8 KB disk pages with raw `fdatasync`, multi-user concurrency locks, SQL `JOIN`s, or a `pgwire` TCP server).

---

## [v0.2.0] — Native Sassembly `v1.2.1` (`.t1`) & Cross-Process SSD Persistence
- Ported core MVCC engine (`xmin`/`xmax`, `pg_xact` `O(1)` rollback, WAL LSN, `VACUUM`, `SELECT WHERE`, `COUNT`/`SUM`) to high-level Sassembly `v1.2.1` (`src/kosha.t1`) running natively on Apple Silicon `arm64` via `sassembly-build` + `sassembly-run`.
- Added capability-granted single-file SSD persistence (`YANTRA_FILES` → `कोषदत्तम्`, verified across cold OS restarts).

## [v0.1.0] — Pure Sassembly T0 (`RV64I`) MVCC Engine & UTF-8 SSQL Parser
- Initial 100% pure Sassembly (`src/*.sas`, `18.4 KB` ELF64) embedded MVCC database with native UTF-8 Sanskrit SQL (`SSQL`) parser, `pg_xact` `O(1)` rollback, WAL, and `VACUUM` (zero Python).
