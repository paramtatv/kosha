# कोषDB (KoshaDB) `v0.9.7` vs. PostgreSQL `17.12` — PostgresBench-Style Performance Report

> **Methodology Reference:** Modeled after ClickHouse's open-source [**PostgresBench**](https://clickhouse.com/blog/postgresbench) philosophy — **100% reproducible scripts, real local PostgreSQL `17.12` + `pgbench` on matched hardware, exact result cross-verification, tail latencies (`P50`/`P95`/`P99`), and full disclosure of every architectural boundary and trade-off.**

---

## 1. Benchmark Architecture & Executive Summary

**कोषDB (`KoshaDB`) `v0.9.7`** is a unified multi-model database (**MVCC Relational + 256-Entry Inline-XOR Castagnoli CRC-32C + 8 Native PG Types + Dynamic `CREATE TABLE` + `JSONB ->>` + `pgvector` Vectors + Apache AGE Property Graphs + Hybrid GraphRAG + Extended Query `pgwire` v3.0 + `SCRAM-SHA-256` / `.pem` / `Ed25519` Auth, Tenant RLS & Hash-Chained Audit**) written **100% in pure Sanskrit Sassembly `v1.2.1` (`.t1`)** — **zero Python, zero C, zero Rust, zero OpenSSL, zero FPU/float dependencies** — compiled natively to Apple Silicon Mach-O `arm64`.

```mermaid
flowchart LR
    HOST["Apple M5 Max (18 Cores, Darwin arm64, Local SSD)"] --> T1["Tier 1: PostgresBench TPC-B (make postgresbench)"]
    HOST --> T2["Tier 2: Relational Scale 1K & 4K (make bench)"]
    HOST --> T3["Tier 3: Complex SQL Q1-Q6 (make bench-complex)"]
    HOST --> T4["Tier 4: Vector 500x16d & Graph 500V/2000E (make bench-vec-graph)"]
    T1 --> V["Bit-Exact Result Cross-Check & P50/P95/P99 Audit"]
    T2 --> V
    T3 --> V
    T4 --> V
```

| Benchmark Tier (All Outputs Cross-Verified Identical) | कोषDB (`KoshaDB` `v0.9.7`) | PostgreSQL `17.12` (Same Host) | Winner & Factor |
|---|---:|---:|---|
| **Native Embedded TPC-B (`100K` 5-stmt txns, batch CRC-32C)** | **`5,000,000 TPS`** (`0.20 µs/txn`, timer-quantised; `10K` cold=`1,000K TPS`) | `6,731 TPS` (`-c 1`) / `23,344 TPS` (`-c 16`, per-tx `fdatasync`) | **KoshaDB** (embedded in-process); **PG17** (multi-client ACID `fdatasync`) |
| **Live TCP Wire TPC-B (`50` txns, Simple Query via `psql 17.12`)** | **`313–833 TPS`** (`0.06–0.16 s` over 3 runs, **`1.76M` insns**; `1.84M` in `v0.9.6`) | **`1,667–2,500 TPS`** (`0.02–0.03 s`, native C TCP + WAL) | **PostgreSQL `17.12`** (KoshaDB wall time is `yantra-run` host I/O, and noisy) |
| **Live TCP Wire TPC-B (`500` txns sustained via `psql 17.12`)** | **`1,316–1,724 TPS`** (`0.29–0.38 s` over 3 runs, **`15.70M` insns = `31.0K`/txn**; `32.4K` in `v0.9.6`) | **`5,556–6,250 TPS`** (`0.08–0.09 s`, native C TCP + WAL) | **PostgreSQL `17.12`** (awaits native Mach-O TCP in Sassembly) |
| **Live TCP Wire TPC-B (`50` txns, Extended `\bind` `PQexecParams`)** | **`278–714 TPS`** (`0.07–0.18 s` over 3 runs, **`2.81M` insns**; `2.39M` in `v0.9.6`) | **`2,500 TPS`** (`0.02 s`, native C TCP + WAL) | **PostgreSQL `17.12`** (full Extended Query parity) |
| **Relational OLTP Workload A (`20` runs: MVCC + `JOIN` + `GROUP BY` + `ORDER BY`)** | **`9.0 ms`** avg (cold OS + 256-table CRC-32C SSD; `8.5–9.0 ms` over 3 runs) | `24.0 ms` avg (warm server; `24.0–24.5 ms`) | **KoshaDB (`2.67×` faster)** |
| **Relational Scale B (`1,000` inserts + index + `10,000` PK lookups + `CHECKPOINT`)** | **`13.0 ms`** avg (`175,075,000` sum; `13.0 ms` in all 3 runs) | `38.0 ms` avg (`37.0–39.0 ms`) | **KoshaDB (`2.92×` faster)** |
| **Relational Scale C (`4,000` inserts + index + `20,000` PK lookups + `CHECKPOINT`)** | **`22.0 ms`** avg (`800,150,000` sum; `22.0 ms` in all 3 runs) | `45.0 ms` avg (`44.0–45.0 ms`) | **KoshaDB (`2.05×` faster)** |
| **Complex Analytical SQL `Q1–Q5` (`400` complex queries/run)** | **`15.0 ms`** E2E (**`8.0 ms`** compute) | `36.0 ms` E2E (`17.31 ms` compute) | **KoshaDB (`2.40×` E2E / `2.16×` compute)** |
| **Mixed OLTP+OLAP `Q6` (`200` `UPDATE` + `100` `DELETE` + `VACUUM` + `JOIN`)** | **`7.0 ms`** | `23.0 ms` | **KoshaDB (`3.29×` faster)** |
| **Vector Similarity & ANN (`500×16d`: `50×` L2 + `50×` Cos + Index + `50×` KNN)** | **`22.0 ms`** E2E (**`18.0 ms`** compute; L2²=`20,799,129`) | `58.99 ms` compute (C `cube` + SQL Cos + GiST; L2²=`20,799,129`) | **KoshaDB (`3.28×` faster compute)** |
| **Property Graph (`500V/2,000E`: CSR + `100×` 2-hop + `50×` BFS + `50×` Dijk + PR)** | **`27.0 ms`** E2E (**`23.0 ms`** compute; `1,691` / `249`) | `3,220.87 ms` (`WITH RECURSIVE` 2-hop + BFS alone; `1,691` / `249`) | **KoshaDB (`140×` faster compute)** |
| **Active Memory Footprint (RSS)** | **`4.95–5.34 MB`** peak RSS (`1.59 MB` footprint) | `33.91–44.03 MB` active cluster RSS | **KoshaDB (`6–9×` less RAM)** |
| **Deterministic TCP Replay (`--events`)** | **Built-in (bit-exact retired steps & SHA-256)** | Not supported | **KoshaDB (Native)** |

> [!NOTE]
> **How the `v0.9.7` numbers were taken (measured `2026-12-09`):** every tier was run `3` times on the final `v0.9.7` build, one tier at a time with nothing else running, and the tables report the median, with the observed range where it matters. **The host was on mains power with Low Power Mode off**, unlike the `v0.9.5` and `v0.9.6` reports (battery, Low Power Mode), so the milliseconds here compare with `v0.9.4` and earlier and not with those two (PostgreSQL's own `pgbench -c 1` is `6,731 TPS` here, `4,233 TPS` in the `v0.9.6` report and `6,577 TPS` in the `v0.9.4` report). Deterministic retired-instruction counts show what changed in the engine itself. **The native workloads are within `0.5%` of `v0.9.6`** (both measured the same way: default run `2,547,396` → `2,557,928`; 1K scale `24,937,605` → `24,892,004`; 4K scale `93,892,853` → `93,676,486`; complex load `63,217,584` → `63,074,317`; vector `128,101,138` → `127,959,469`; graph `163,516,341` → `163,374,672`; `tpcb 10000` `30,214,500` → `30,026,270`). **The live `pgwire` sessions**: 50 transactions `1,838,865` → `1,761,619` (`−4%`), 500 transactions `16,417,551` → `15,700,405` (`−4%`), Extended Query `2,391,832` → `2,810,699` (`+18%`); see section 3.2. Workload A is `9.0 ms` here against `7.5 ms` in the `v0.9.4` report, also on mains: the instruction count moved by under `1%` in between, the native binary grew from `9.0 MB` to `11.8 MB`, and the difference was not profiled. KoshaDB wall-clock figures come from `/usr/bin/time`, which resolves `10 ms` across a 10- or 20-run batch, so per-run values are quantised to `0.5–1.0 ms`. PostgreSQL `pgbench` figures are from the first of the three runs.

---

## 2. Test Environment & Reproducibility

Every number in this report was measured locally with zero synthetic extrapolation:

- **Host:** Apple M5 Max (`18` CPU cores, `Darwin arm64`), local Apple SSD; on mains power for the `v0.9.7` runs (on battery in Low Power Mode for the `v0.9.5` and `v0.9.6` reports)
- **KoshaDB:** `v0.9.7` (`15` pure `.t1` engine modules, `16,747` lines, + the TLS 1.3 module, the dynamic-table SQL module and the `12,064`-line `pgwire` v3.0 Simple & Extended Query server = `34,729` lines; `561 KB` ELF64 (`574,789 B`) → `11.8 MB` native Mach-O `arm64` (`12,351,104 B`); `856 KB` `pgwire` ELF64 (`877,000 B`); full compile `6.0–6.2 s`)
- **PostgreSQL:** Official Homebrew `PostgreSQL 17.12` + `pgbench 17.12` + `psql 17.12`, freshly initialized ephemeral cluster (`shared_buffers=256MB`, loopback `127.0.0.1`, `--auth=trust`)
- **Reproduce Everything With 5 Commands:**
  ```bash
  make test             # 44 verification groups (incl. SCRAM-SHA-256, .pem & Ed25519 auth, launcher, TLS in the server and the front end, several sessions, files at rest, 32K pool and dynamic tables, unsupported statements, ringfence, RLS, audit, live psql 17.12 Simple + Extended \bind, Vector, Cypher, GraphRAG & replay)
  make postgresbench    # Tier 1: TPC-B (KoshaDB native + PG17 pgbench -c 1/-c 8/-c 16 + live TCP psql wire)
  make bench            # Tier 2: Relational OLTP Workloads A, B (1K) & C (4K) vs PG 17.12
  make bench-complex    # Tier 3: Complex Analytical & Mixed OLTP/OLAP Queries Q1-Q6 vs PG 17.12
  make bench-vec-graph  # Tier 4: Vector (500x16d) & Property Graph (500V/2,000E) vs PG 17.12
  ```

---

## 3. Tier 1 — PostgresBench TPC-B OLTP Throughput & Tail Latencies (`make postgresbench`)

ClickHouse's PostgresBench centers on **`pgbench`'s 5-statement TPC-B banking transaction** (`UPDATE accounts`, `SELECT balance`, `UPDATE tellers`, `UPDATE branches`, `INSERT history`) reporting **TPS, Avg, P50, P95, and P99** latencies.

### 3.1 Official PostgreSQL `17.12` `pgbench` Throughput & Tail Latency Curves (`-M prepared`, `--log`)

```mermaid
xychart-beta
    title "PostgreSQL 17.12 pgbench Throughput Across Scale & Concurrency (TPS)"
    x-axis ["s1 c1", "s1 c8", "s1 c16", "s10 c1", "s10 c16"]
    y-axis "Transactions Per Second (TPS)" 0 --> 25000
    bar [6731, 10981, 9736, 6764, 23344]
    line [6731, 10981, 9736, 6764, 23344]
```

```mermaid
xychart-beta
    title "PostgreSQL 17.12 pgbench Scale-1 Tail Latencies (ms) — P50 vs P95 vs P99"
    x-axis ["1 Client", "8 Clients", "16 Clients"]
    y-axis "Latency (ms)" 0 --> 12
    line [0.143, 0.549, 1.081]
    line [0.163, 1.798, 5.043]
    line [0.284, 2.507, 7.649]
```
*(Bottom line = `P50`; Middle line = `P95`; Top line = `P99` — clearly showing Scale-1 single-branch lock contention raising `P99` from `0.284 ms` to `7.649 ms` at `16` clients, which disappears at Scale 10 with 10 branches where `P99` drops back to `1.450 ms` at `18,064 TPS`. Values are from the first of three runs; across the three, TPS varied by under `1%` in every configuration. The host was in Low Power Mode, so these are about `0.7×` the `v0.9.4` report's PostgreSQL figures.)*

| PostgreSQL `17.12` Configuration | Dataset Size | Total Txns | Throughput (TPS) | Avg Latency | P50 Latency | P95 Latency | P99 Latency |
|---|---|---:|---:|---:|---:|---:|---:|
| `pgbench -s 1 -c 1 -j 1 -M prepared` | `100K` rows (~15 MB) | `67,348` | **`6,730.7 TPS`** | `0.149 ms` | `0.143 ms` | `0.163 ms` | `0.284 ms` |
| `pgbench -s 1 -c 8 -j 4 -M prepared` | `100K` rows (~15 MB) | `109,818` | **`10,981.0 TPS`** | `0.729 ms` | `0.549 ms` | `1.798 ms` | `2.507 ms` |
| `pgbench -s 1 -c 16 -j 8 -M prepared` | `100K` rows (1 branch lock) | `97,333` | **`9,735.9 TPS`** | `1.643 ms` | `1.081 ms` | `5.043 ms` | `7.649 ms` |
| `pgbench -s 10 -c 1 -j 1 -M prepared` | `1M` rows (~150 MB) | `67,671` | **`6,763.9 TPS`** | `0.148 ms` | `0.145 ms` | `0.159 ms` | `0.173 ms` |
| `pgbench -s 10 -c 16 -j 8 -M prepared` | `1M` rows (10 branches) | `233,223` | **`23,344.2 TPS`** | `0.685 ms` | `0.627 ms` | `1.056 ms` | `1.450 ms` |

### 3.2 KoshaDB TPC-B: `v0.8.1` → `v0.8.2` → `v0.8.3` → `v0.9.1` → `v0.9.5` → `v0.9.6` → `v0.9.7` Instruction Trajectory

Across **`v0.8.2` + `v0.8.3`**, profiling the live `pgwire` TCP path drove retired VM instructions per 50-txn TPC-B run down by **`10.8×`** (`15.26M` → `2.60M` → **`1.42M`**) and marginal per-transaction cost down from **`231,117` → `45,522` → `22,278` instructions/txn**:
- **`v0.8.2`:** Lazy startup + `1,408 B` page reads + dirty-page-only CRC-32C `COMMIT` (10 file writes → 1) + zero-alloc `फपा१/२/३` + O(1) `SELECT ... WHERE id = N` + full Extended Query Protocol (`'P'/'B'/'D'/'E'/'C'/'S'`).
- **`v0.8.3`:** **256-entry byte-table inline-XOR Castagnoli CRC-32C** + **fully unrolled `अष्टलेखः`/`अष्टपठनम्`** (`crc32c.t1`, also cutting native `arm64` 4K Scale C from `28.0 ms → 24.0 ms`!), zero-alloc `अङ्कप्रारूपम्`, O(1) `UPDATE t SET val1 = V WHERE id = ID` fast-path, and direct-MMIO wire framing (`तत्परप्रेषणम्`, `स्तम्भविवरणम्`, `आदेशप्रकारप्रेषणम्`, `'Q'` loop).
- **Wall clock is host I/O, not VM instructions (`v0.8.3` observation, re-checked on `v0.9.1`):** In `v0.8.3`, halving 500-txn VM instructions from `23.17M` (`v0.8.2`) → `11.44M` left wall time unchanged at `0.60 s` (`833.3 TPS`), which showed that `yantra-run`'s host-side per-byte `--record-events` logging (`115 KB` of byte events) plus 500 APFS `open/write/close` rewrites dominates live TCP wall time. The `v0.9.1` re-measurement supports the same reading from the other side: with the instruction count essentially unchanged (`11.49M`), the same 500 transactions took `0.28–0.39 s` across three runs (`1,282–1,786 TPS`), and the 50-txn run took `0.05–0.17 s`. Wall time moves by `2×–3×` between runs and sessions while the instruction count does not move at all. The `0.60 s` figure should therefore not be read as a fixed floor. On native Apple M5 Max `arm64` (`~3.5 GIPS`), `22,313` instructions/txn would execute in **`~6 µs/txn`**; that figure is an estimate from the instruction count, not a measurement.
- **`v0.9.1`:** Authentication, ringfencing, row-level security and audit were added to the `pgwire` server. The benchmark session runs without a role catalog, and the added checks raise the 50-txn run from `~1.42M` to `1,448,035` instructions (about `+2%`); marginal cost per transaction is `22,313` instructions (`v0.8.3`: `22,278`). An authenticated `SCRAM-SHA-256` login is a separate one-time cost of roughly `15–30M` instructions per session at the test iteration count and is not part of this benchmark.
- **`v0.9.4`:** The 50-txn run costs `1,451,342` instructions, the 500-txn run `11,511,580` (`22,356` per marginal transaction) and the Extended Query run `2,110,313`, the same counts as `v0.9.2`: the tenant checks added in `v0.9.4` sit on the vector and graph paths, which this workload does not use.
- **`v0.9.5`:** The 50-txn run costs `1,463,081` instructions, the 500-txn run `11,604,767` (`22,537` per marginal transaction) and the Extended Query run `2,122,050`, about `0.8%` more than `v0.9.4`. The increase was not profiled; the code added on this path is the start-policy check at session start and the bookkeeping for the larger page pool and transaction table. A database that stays within the first `8` pages and `128` transaction ids does not allocate the larger structures. Wall time for these runs (`0.14–0.20 s` for 50, `0.48–0.60 s` for 500) was taken in Low Power Mode and is `yantra-run` host I/O, as described above.
- **`v0.9.6`:** The 50-txn run costs `1,838,865` instructions, the 500-txn run `16,417,551` (`32,397` per marginal transaction, `+44%`) and the Extended Query run `2,391,832`. This is the first release in which the live path got more expensive by more than `1%`, and it is deliberate. Measured per statement on a 100-statement session against the `v0.9.5` server: a point `SELECT` `6.9K` → `10.1K` instructions, `UPDATE … WHERE id = n` `12.5K` → `17.7K`, `INSERT` `38.8K` → `43.9K`, `BEGIN`/`COMMIT` `1.5K` → `2.1K` each. The added work is (1) checking that a statement is one of the forms the server implements before running it (before, `DELETE FROM nosuch WHERE id = 101` deleted from table `t`), (2) keeping the whole query string so that a string with several statements runs all of them, and (3) a test on each socket read and write for whether the session is inside TLS. A first version of these changes cost `2,310,236` / `21,205,322` instructions; recognising the three common write forms by template, a character-class table and inlining the plain-socket write brought it to the figures above. Opening a large table got cheaper in the same release (a point lookup session on a full `32,768`-row table: `154,112,867` → `77,391,357` instructions).
- **`v0.9.7`:** The 50-txn run costs `1,761,619` instructions, the 500-txn run `15,700,405` (`30,975` per marginal transaction) and the Extended Query run `2,810,699`. Two things pull in opposite directions. The four everyday statements (`BEGIN`, `COMMIT`, `UPDATE t SET val1 = n WHERE id = n`, `SELECT * FROM t WHERE id = n`) are now recognised while the query text is read and run directly, with the same role and row checks; measured on its own that brought the runs to `1,556,625` and `13,691,361` (a point `SELECT` `10,063` → `8,785` instructions, the `UPDATE` `17,449` → `13,679`). Against that, a commit that changes more than one file now writes a journal first so that it is all-or-nothing (a transfer of two `UPDATE`s and an `INSERT`: `287,062` → `330,732` instructions on its own), `INSERT` checks for an existing id, and sessions keep the bookkeeping for failed transaction blocks and shared row changes. The Extended Query run does not use the fast path and is `18%` above `v0.9.6`. A point-lookup session on a full `32,768`-row table costs `2,560,676` instructions instead of `77,385,803`, because pages are loaded only when a statement needs them.

```mermaid
xychart-beta
    title "Live pgwire 50-Txn TPC-B Instruction Reduction Across Releases (Millions — Lower is Better)"
    x-axis ["v0.8.1 (Eager 8-Page)", "v0.8.2 (Dirty-Page + Lazy)", "v0.8.3 (256-Table CRC + Fast-Path)", "v0.9.1-v0.9.5 (+ Auth & Audit)", "v0.9.6 (+ Statement Checks)", "v0.9.7 (+ Fast Path & Journal)"]
    y-axis "Million Retired VM Instructions" 0 --> 16
    bar [15.26, 2.60, 1.42, 1.46, 1.84, 1.76]
    line [15.26, 2.60, 1.42, 1.46, 1.84, 1.76]
```

| Execution Path | Workload | Throughput (TPS) | Avg / Tail Latency & Retired VM Steps | Peak RSS | Durability Scope |
|---|---|---:|---|---:|---|
| **KoshaDB Native `arm64` (`tpcb 10000`, 20 cold runs)** | `10,000` 5-stmt TPC-B txns + 8-page CRC-32C flush | **`1,000,000 TPS`** | avg `10.0 ms` \| P50 `10.0 ms` \| P95 `10.0 ms` \| P99 `10.0 ms` (per 10K batch, identical in all three runs) | **`5.34 MB`** | Batch CRC-32C checkpoint |
| **KoshaDB Native `arm64` (`tpcb 100000`, sustained)** | `100,000` 5-stmt TPC-B txns + 8-page CRC-32C flush | **`3,333,333 TPS`** | `0.03 s` total (**`0.30 µs/txn`**; `0.03 s` is three ticks of the `10 ms` timer, `0.02 s` in the `v0.9.4` report) | **`5.34 MB`** | Batch CRC-32C checkpoint |
| **Live TCP `psql 17.12` → KoshaDB `v0.8.1` (`50` txns, baseline)** | `50` Simple Query TPC-B txns over loopback TCP | `138.9 TPS` | `0.36 s` (`15,257,169` insns, `231.1K`/txn) | `~4 MB` | Per-`COMMIT` 8-page CRC-32C flush |
| **Live TCP `psql 17.12` → KoshaDB `v0.8.2` (`50` / `500` txns)** | Simple Query TPC-B txns over loopback TCP | `555.6` / `833.3 TPS` | `0.09 s` (`2.60M`) / `0.60 s` (`23.17M` = `45.5K`/txn) | `~4 MB` | Per-`COMMIT` dirty-page CRC-32C flush |
| **Live TCP `psql 17.12` → KoshaDB `v0.8.3` (`50` / `500` txns, as reported then)** | Identical `50` / `500` Simple Query TPC-B txns | `500–556` / `833.3 TPS` | `0.09–0.10 s` (`1.42M`) / `0.60 s` (`11.44M` = `22.3K`/txn) | `~4 MB` | Per-`COMMIT` 256-table CRC-32C flush |
| **Live TCP `psql 17.12` → KoshaDB `v0.9.5` (`50` / `500` txns, as reported then)** | Identical `50` / `500` Simple Query TPC-B txns | `250–357` / `833–1,042 TPS` | `0.14–0.20 s` (`1.46M`) / `0.48–0.60 s` (`11.60M` = `22.5K`/txn) | `~4 MB` | Per-`COMMIT` 256-table CRC-32C flush |
| **Live TCP `psql 17.12` → KoshaDB `v0.9.6` (`50` / `500` txns, as reported then, Low Power Mode)** | Identical `50` / `500` Simple Query TPC-B txns | `250–313` / `877–962 TPS` | `0.16–0.20 s` (`1.84M`) / `0.52–0.57 s` (`16.42M` = `32.4K`/txn) | `~5 MB` | Per-`COMMIT` 256-table CRC-32C flush |
| **Live TCP `psql 17.12` → KoshaDB `v0.9.7` (`50` / `500` txns, 3 runs)** | Identical `50` / `500` Simple Query TPC-B txns | **`313–833` / `1,316–1,724 TPS`** | **`0.06–0.16 s`** (**`1.76M`**) / **`0.29–0.38 s`** (**`15.70M` = `31.0K`/txn, `7.5×` fewer than `v0.8.1`**) | `~5 MB` | Per-`COMMIT` 256-table CRC-32C flush, journal for multi-file commits |
| **Live TCP `psql 17.12` → KoshaDB `v0.9.7` (`50` txns, Extended `\bind`, 3 runs)** | `50` Extended Query (`PQexecParams` `'P'/'B'/'D'/'E'/'S'`) txns | **`278–714 TPS`** | **`0.07–0.18 s`** (**`2.81M` insns**; `v0.9.6`: `2.39M`) | `~5 MB` | Per-`COMMIT` 256-table CRC-32C flush |
| **Live TCP `psql 17.12` → PostgreSQL `17.12` (`50` / `500` / Ext)** | Identical `50` / `500` / Extended `\bind` via `psql -f` | **`1,667–2,500` / `5,556–6,250` / `2,500 TPS`** | `0.02–0.03 s` / `0.08–0.09 s` / `0.02 s` (native C TCP) | `33.91 MB` | Per-`COMMIT` `fdatasync` WAL |

> [!IMPORTANT]
> **Transparent Disclosure on `pgbench` Multi-Client Concurrency:** `yantra-run --listen` accepts one connection per process, and `pgbench` always opens a second one, so `pgbench` cannot be pointed at `kosha_pg.elf` directly. It runs through the front end: `scripts/kosha-serve --front HOST:PORT --sessions N` starts one server process per client. Since `v0.9.7` single `SELECT`s from different sessions run side by side, while writes and transactions still take turns. Measured through `--sessions 16` on a 1,011-row table `t` (3 runs, mains power, on the sessions work before it was merged and while other work loaded the machine, so treat these as rough): a point `SELECT` at `-c 8` about `5,040 TPS` (`v0.9.6`: about `110`); four `SELECT`s and one `UPDATE` about `277 TPS` (`20`); a TPC-B-like transaction on table `t` about `77 TPS` at `-c 8` and `137 TPS` at `-c 1` (`35` and `137`). These are not the `pgbench` TPC-B of the table above (that needs `100K` accounts in four tables), so PostgreSQL's `-c 8` / `-c 16` figures still have no like-for-like KoshaDB counterpart.

---

## 4. Tier 2 & 3 — Relational Scale & Complex SQL Analytics (`make bench` & `make bench-complex`)

### 4.1 End-to-End Workload Latency Comparison (`ms`, Lower is Better)

```mermaid
xychart-beta
    title "End-to-End Latency Comparison (ms — Lower is Better)"
    x-axis ["OLTP A (20-run)", "1K Scale B", "4K Scale C", "Complex Q1-Q5", "Mixed Q6", "Vector 500x16d"]
    y-axis "Milliseconds (ms)" 0 --> 95
    bar [9.0, 13.0, 22.0, 15.0, 7.0, 22.0]
    bar [24.0, 38.0, 45.0, 36.0, 23.0, 59.0]
```
*(Bar 1 = KoshaDB `v0.9.7` Native `arm64`; Bar 2 = Local PostgreSQL `17.12`; both in Low Power Mode. The vector pair compares KoshaDB end-to-end against PostgreSQL in-engine compute, as in the table in section 5.)*

### 4.2 Complex Analytical Queries `Q1–Q5b`: Pure Compute Breakdown (`ms`)

```mermaid
xychart-beta
    title "Complex SQL Q1-Q5b Pure Compute (ms — Lower is Better)"
    x-axis ["Q1 Hash JOIN", "Q2 GROUP BY", "Q3 B+Tree Range", "Q4 Top-20 Heap", "Q5b Subquery"]
    y-axis "Pure Compute (ms)" 0 --> 9
    bar [0.5, 1.0, 1.0, 3.0, 1.0]
    bar [2.81, 2.72, 3.38, 2.99, 5.41]
```
*(Bar 1 = KoshaDB `v0.9.7`, computed as total minus the `7.0 ms` reload baseline and therefore quantised to `1 ms`; Bar 2 = PostgreSQL `17.12` `clock_timestamp()`; both on mains power. On `Q4` the two are level in this run, `2.99 ms` against about `2–3 ms`.)*

### 4.3 Optimization Trajectory: `Q4` Top-20 & `Q1–Q5` Combined Across Releases

```mermaid
xychart-beta
    title "Complex Query Optimization Trajectory (ms — v0.7.0 vs v0.7.1-v0.9.4 vs PG 17.12, as measured for the v0.9.4 report)"
    x-axis ["Kosha v0.7.0 (Sorted Insert)", "Kosha v0.7.1-v0.9.4 (Min-Heap)", "PostgreSQL 17.12"]
    y-axis "Milliseconds (ms)" 0 --> 40
    line [7.0, 3.0, 2.95]
    line [20.0, 15.0, 37.0]
```
*(Lower line = `Q4` Top-20 pure compute; Upper line = Combined `Q1–Q5` 400-query end-to-end wall clock. This chart keeps the `v0.9.4` report's figures, taken when the host ran about `1.4×` faster, because the `v0.7.0` point was never measured in Low Power Mode; the query code has not changed since `v0.7.1`.)*

| Query (Exact Identical Checksum Verified) | KoshaDB Pure Compute (`Total − 7.0 ms` reload) | PostgreSQL `17.12` In-Engine (`clock_timestamp()`) | Speedup |
|---|---:|---:|---:|
| **Q1 (`50×`): Hash `JOIN` + `WHERE` + Aggregate** (`401` / `8,516,605`) | **`~0–1.0 ms`** | `2.81 ms` | **`~3×` or more** |
| **Q2 (`50×`): `GROUP BY` + `HAVING AVG >= 17500` + Multi-Agg** (`3` / `10,513,500`) | **`~1.0–2.0 ms`** | `2.72 ms` | **`~1.4–2.7×`** |
| **Q3 (`200×`): B+Tree Range `BETWEEN 200 AND 700` + Filter** (`201` / `3,366,000`) | **`~1.0–2.0 ms`** | `3.38 ms` | **`~1.7–3.4×`** |
| **Q4 (`50×`): Top-20 `ORDER BY val1 DESC LIMIT 20`** (Binary Min-Heap, `20` / `497,150`) | **`~2.0–3.0 ms`** | `2.99 ms` | **Level (`1.0–1.5×`)** |
| **Q5a (`50×`): Correlated Above-Dept-Avg Subquery** (literal SQL, `500` / `10,628,750`) | **`~1.0–2.0 ms`** | `399.58 ms` *(SubPlan)* | **`~200–400×`** |
| **Q5b (`50×`): Decorrelated Above-Dept-Avg CTE/`JOIN`** (fair match, `500` / `10,628,750`) | **`~1.0–2.0 ms`** | `5.41 ms` | **`~2.7–5.4×`** |
| **Q1–Q5 Combined (`400` queries/run, fair Q5b)** | **`8.0 ms`** (`15.0 ms` E2E; `14.0–15.0 ms` over 3 runs) | `17.31 ms` (`36.0 ms` E2E) | **`2.16×` compute / `2.40×` E2E** |
| **Q6: Mixed OLTP+OLAP (`200` `UPDATE` + `100` `DELETE` + `VACUUM` + `JOIN`)** | **`7.0 ms`** E2E | `23.0 ms` E2E | **`3.29×` E2E** |

*(Per-query KoshaDB compute is a difference of two timings that each resolve `1 ms`, so single queries are shown as the range seen over 3 runs, and the five ranges do not add up to the combined figure. The combined `Q1–Q5` figure is the reliable one. `Q6` at `9.0 ms` equals the reload baseline at this resolution, i.e. its compute cost is under `1 ms`.)*

---

## 5. Tier 4 — Multi-Model Vector (`pgvector`) & Property Graph (Apache AGE) (`make bench-vec-graph`)

### 5.1 Vector Benchmark Breakdown (`500×16d` — Where PostgreSQL `17.12`'s `58.99 ms` Goes)

```mermaid
pie showData
    title PostgreSQL 17.12 Vector Benchmark Breakdown (58.99 ms Total vs KoshaDB 18.0 ms)
    "SQL Exact 50x Cosine (ms)" : 50.66
    "C-cube GiST Index Build (ms)" : 3.02
    "C-cube GiST 50x L2 (ms)" : 2.80
    "C-cube Exact 50x L2 (ms)" : 2.51
```

### 5.2 Property Graph Traversal (`500V / 2,000E` — Native CSR vs. SQL `WITH RECURSIVE`)

```mermaid
xychart-beta
    title "Property Graph 500V/2,000E Pure Compute (ms — Lower is Better, 140x Speedup)"
    x-axis ["KoshaDB v0.9.7 (CSR+MATCH+BFS+Dijk+PR)", "PostgreSQL 17.12 (2-Hop + BFS CTE)"]
    y-axis "Pure Compute (ms)" 0 --> 5000
    bar [23.0, 3220.9]
```

| Workload (Exact Verified Output) | KoshaDB `v0.9.7` (`सदिशकोषः` / `आलेखकोषः`) | PostgreSQL `17.12` (Same Host) | Speedup |
|---|---:|---:|---:|
| **Vector `500×16d`:** `50×` Exact L2 `<->` + `50×` Exact Cosine `<=>` + Index Build + `50×` Indexed Top-10 | **`22.0 ms`** E2E (**`18.0 ms`** compute after the `4.0 ms` spawn baseline; L2²=`20,799,129`, IVFFlat `22,152,977`; `21.0–22.0 ms` over 3 runs) | **`58.99 ms`** compute (C `cube` L2 `2.51 ms` + SQL Cosine `50.66 ms` + GiST build `3.02 ms` + GiST `2.80 ms`; L2²=`20,799,129`; `58.69–59.21 ms` over 3 runs) | **`3.28×` faster compute** |
| **Graph `500V / 2,000E`:** CSR Build + `100×` 2-hop `MATCH` (`1,691`) + `50×` BFS `shortestPath` (`249`) + `50×` Dijkstra (`982`) + 10-iter PageRank | **`27.0 ms`** E2E (**`23.0 ms`** compute, which includes Dijkstra & PageRank; `26.0–27.0 ms` over 3 runs) | **`3,220.87 ms`** (`WITH RECURSIVE` `100×` 2-hop `7.45 ms` + `50×` BFS `3,213.42 ms` alone; `3,180–3,286 ms` over 3 runs) | **`140×` faster compute** |

*(PostgreSQL's vector side uses the bundled `cube` extension with a GiST index and a SQL cosine expression, because the `pgvector` extension is not installed on this host. A `pgvector` build would be expected to be faster on the cosine step, which is `86%` of PostgreSQL's time here. The graph side compares KoshaDB's compiled CSR traversal against a `WITH RECURSIVE` query with no visited set, not against Apache AGE.)*

---

## 6. Resource Efficiency & Scale Growth (`v0.3 → v0.9.7`)

```mermaid
pie showData
    title Active RAM Footprint (RSS in MB — Lower is Better)
    "KoshaDB v0.9.7 (4.95 MB)" : 4.95
    "PostgreSQL 17.12 Cluster (44.03 MB)" : 44.03
```

```mermaid
pie showData
    title Binary & Package Footprint (MB — Lower is Better)
    "KoshaDB Native Mach-O (11.8 MB)" : 11.8
    "PostgreSQL 17.12 Homebrew Bottle (76.7 MB)" : 76.7
```

```mermaid
xychart-beta
    title "KoshaDB Row Capacity Scaling Across Releases (Tuples)"
    x-axis ["v0.3", "v0.4", "v0.5", "v0.6", "v0.7.0", "v0.7.2", "v0.8.0", "v0.9.4", "v0.9.5", "v0.9.6", "v0.9.7"]
    y-axis "Max MVCC Tuples" 0 --> 35000
    bar [64, 256, 256, 256, 1024, 4096, 4096, 4096, 32768, 32768, 32768]
    line [64, 256, 256, 256, 1024, 4096, 4096, 4096, 32768, 32768, 32768]
```

---

## 7. Honest Scorecard: Where KoshaDB Wins vs. Where PostgreSQL `17.12` Leads

| Dimension | कोषDB (`KoshaDB` `v0.9.7`) | PostgreSQL `17.12` |
|---|---|---|
| **Cold Boot & Single-Process Latency** | **Wins (`9.0 ms` cold OS + CRC-32C; `7.5 ms` in the `v0.9.4` report, both on mains)** | `24.0 ms` warm client round-trip (`23.0 ms` in the `v0.9.4` report) |
| **RAM & Binary Footprint** | **Wins (`4.95 MB` RSS, `561 KB` ELF64 / `11.8 MB` Mach-O, `6.0–6.2 s` build)** | `34–44 MB` RSS, `76.7 MB` bottle, multi-minute build |
| **Embedded In-Process Throughput & Analytics** | **Wins (`2.1×–3.4×` faster end to end; `3.3M TPS` batch)**; PostgreSQL is level or ahead on the single `Q4` Top-20 query | General-purpose client/server overhead |
| **Property Graph Traversal (BFS/Dijkstra/PageRank)** | **Wins (`140×` faster via native `O(V+E)` CSR)** | `WITH RECURSIVE` explores exponential paths without visited bitset |
| **Deterministic Replay & Zero Dependencies** | **Wins (`--events` bit-exact replay; zero C/Python/OpenSSL)** | Non-deterministic multi-process server |
| **Live TCP Wire Throughput (`psql` / `pgbench`)** | `278–1,724 TPS` for one client (`yantra-run` VM; wall time varies run to run) | **Wins (`1,667–23,344 TPS` native C TCP)** |
| **High Concurrency (`-c 16` to `-c 256` clients)** | Several sessions through `kosha-front --sessions`: single `SELECT`s run side by side (about `5,000 TPS` at 8 clients), writes and transactions one at a time (about `77 TPS` TPC-B-like at 8 clients) | **Wins (`23,344 TPS` at `-c 16`, scales to `256+` clients)** |
| **Dataset Scale (`100 GB–500 GB` Disk-Bound)** | `32,768` rows in table `t` and `32,768` rows / `4 MB` across dynamic tables, all held in memory; `512` vectors, `512V/2,048E` graph | **Wins (unbounded multi-TB 8 KB `fdatasync` NVMe pages)** |
| **Full ANSI SQL Cost-Based Optimizer & Data Types** | 8 PG Types + `NULL` + `CREATE TABLE` with `INSERT`/`UPDATE`/`DELETE`/`WHERE` + `JSONB ->>` + Extended Query; a fixed set of statement forms, and an error for anything else | **Wins (40+ types, arbitrary CTEs, window functions, SQL:2023)** |
| **Authentication & Session Security** | `SCRAM-SHA-256` and `-PLUS`, `.pem` tokens (HMAC or `Ed25519`), signed-proxy ringfence, dept RLS, hash-chained audit, start policy, TLS 1.3 in the server (one cipher suite, `Ed25519` or ECDSA P-256 certificates, client certificates) or at the front end, every engine file encrypted at rest with a master key that can be rotated | **Wins on breadth (many cipher suites and key types, revocation, GSS/LDAP, mature tooling)** |

---

## 8. Roadmap Derived Directly From This Benchmark (`v0.8.x` → `v1.0 GA`)

1. **✅ Shipped in `v0.8.1` — PostgreSQL Type System & Dynamic Catalog:** Added 8 native PG Type OIDs (`BIGINT`, `BOOL`, fixed-point `NUMERIC`, `TEXT`, `TIMESTAMP`, `UUID`, `JSONB` with live `->> 'key'`, `BYTEA`), SQL `NULL`, `CREATE/DROP TABLE`, and `pg_tables`.
2. **✅ Shipped in `v0.8.2` + `v0.8.3` — Live TCP Wire Acceleration (`10.8×` fewer VM insns) & 256-Entry Inline-XOR CRC-32C:** Replaced eager startup & 10-file `COMMIT` with lazy init, dirty-page-only 256-table inline-XOR Castagnoli CRC-32C `COMMIT`, unrolled uint64 codecs (speeding up 4K native Scale C from `28.0 ms → 24.0 ms`!), zero-alloc formatters, O(1) `SELECT`/`UPDATE` fast-paths, direct-MMIO wire framing, `SET`, and full Extended Query Protocol (`'P'`/`'B'`/`'D'`/`'E'`/`'C'`/`'S'`), cutting per-txn cost to **`22,278` instructions (`~6 µs` native `arm64`)** and reaching `yantra-run`'s host I/O floor (`833 TPS`).
3. **✅ Shipped in `v0.9.0` + `v0.9.1` — Enterprise Identity With No Measurable Throughput Cost:** `SCRAM-SHA-256`, passwordless `.pem` tokens, signed-proxy IPv4 ringfencing, tenant RLS and a hash-chained audit ring added about `2%` to the 50-txn instruction count (`1.42M` → `1.45M`) and left every native workload within timer resolution of `v0.8.3`.
4. **Native Mach-O TCP Sockets & Multi-Client `pgbench -c N` (→ `v1.0`):** Adopt native Mach-O socket execution + multi-accept TCP pooling as Sassembly OS networking lands (`v1.3+`) to lift live `pgwire` TCP throughput from `~800–1,800 TPS` (VM, 500-txn runs) → `10,000+ TPS` (native `arm64`). `v0.9.5` queued clients in `kosha-front`; `v0.9.6` serves several at once (`--sessions N`, one server process per client); `v0.9.7` lets single `SELECT`s run side by side, while writes and transactions still take turns.
5. **Unbounded Multi-MB/GB Paged Storage & HNSW (→ `v1.0`):** `v0.9.5` raised the pool from `4,096` to `32,768` rows; `v0.9.6` reuses transaction ids (the old limit of `16,383` write transactions per database is gone) and lets dynamic tables grow to `32,768` rows; `v0.9.7` loads the pages of table `t` only when a statement needs them. PostgresBench Scale 1 (`100K` accounts) and Scale 10 (`1M` accounts) still need storage that is not held whole in memory.
