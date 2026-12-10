# कोषDB (KoshaDB) `v0.9.9` vs. PostgreSQL `17.12` — PostgresBench-Style Performance Report

> **Methodology Reference:** Modeled after ClickHouse's open-source [**PostgresBench**](https://clickhouse.com/blog/postgresbench) philosophy — **100% reproducible scripts, real local PostgreSQL `17.12` + `pgbench` on matched hardware, exact result cross-verification, tail latencies (`P50`/`P95`/`P99`), and full disclosure of every architectural boundary and trade-off.**

---

## 1. Benchmark Architecture & Executive Summary

**कोषDB (`KoshaDB`) `v0.9.9`** is a unified multi-model database (**MVCC Relational + 256-Entry Inline-XOR Castagnoli CRC-32C + 8 Native PG Types + Dynamic `CREATE TABLE` + `JSONB ->>` + `pgvector` Vectors + Apache AGE Property Graphs + Hybrid GraphRAG + Extended Query `pgwire` v3.0 + `SCRAM-SHA-256` / `.pem` / `Ed25519` Auth, Tenant RLS & Hash-Chained Audit**) written **100% in pure Sanskrit Sassembly `v1.2.1` (`.t1`)** — **zero Python, zero C, zero Rust, zero OpenSSL, zero FPU/float dependencies** — compiled natively to Apple Silicon Mach-O `arm64`.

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

| Benchmark Tier (All Outputs Cross-Verified Identical) | कोषDB (`KoshaDB` `v0.9.9`) | PostgreSQL `17.12` (Same Host) | Winner & Factor |
|---|---:|---:|---|
| **Native Embedded TPC-B (`100K` 5-stmt txns, batch CRC-32C)** | **`5,000,000 TPS`** (`0.20 µs/txn`, timer-quantised; `10K` cold=`952K–1,000K TPS`; as measured for `v0.9.8`) | `6,857 TPS` (`-c 1`) / `22,724 TPS` (`-c 16`, per-tx `fdatasync`) | **KoshaDB** (embedded in-process); **PG17** (multi-client ACID `fdatasync`) |
| **Live TCP Wire TPC-B (`50` txns, Simple Query via `psql 17.12`)** | **`263–278 TPS`** (`0.18–0.19 s` over 3 runs, **`1.67M` insns**; `1.64M` in `v0.9.8`, `+1.9%`) | **`1,667 TPS`** (`0.03 s` in all 3 runs, native C TCP + WAL) | **PostgreSQL `17.12`** (KoshaDB wall time is `yantra-run` host I/O, and noisy) |
| **Live TCP Wire TPC-B (`500` txns sustained via `psql 17.12`)** | **`725–862 TPS`** (`0.58–0.69 s` over 3 runs, **`14.75M` insns = `29.1K`/txn**; `28.4K` in `v0.9.8`, `+2.2%` per session) | **`6,250 TPS`** (`0.08 s` in all 3 runs, native C TCP + WAL) | **PostgreSQL `17.12`** (awaits native Mach-O TCP in Sassembly) |
| **Live TCP Wire TPC-B (`50` txns, Extended `\bind` `PQexecParams`)** | **`294–556 TPS`** (`0.09–0.17 s` over 3 runs, **`2.77M` insns**; `2.67M` in `v0.9.8`, `+3.6%`; `2.39M` in `v0.9.6`, `+15.8%`) | **`2,500 TPS`** (`0.02 s` in all 3 runs, native C TCP + WAL) | **PostgreSQL `17.12`** (full Extended Query parity) |
| **Relational OLTP Workload A (`20` runs: MVCC + `JOIN` + `GROUP BY` + `ORDER BY`)** | **`10.0 ms`** avg (cold OS + 256-table CRC-32C SSD; `9.5–10.0 ms` over 3 runs) | `25.0 ms` avg (warm server; `24.5–25.5 ms`) | **KoshaDB (`2.50×` faster)** |
| **Relational Scale B (`1,000` inserts + index + `10,000` PK lookups + `CHECKPOINT`)** | **`14.0 ms`** avg (`175,075,000` sum; `14.0 ms` in all 3 runs) | `45.0 ms` avg (`42.0–45.0 ms`) | **KoshaDB (`3.21×` faster)** |
| **Relational Scale C (`4,000` inserts + index + `20,000` PK lookups + `CHECKPOINT`)** | **`25.0 ms`** avg (`800,150,000` sum; `25.0 ms` in all 3 runs) | `50.0 ms` avg (`48.0–51.0 ms`) | **KoshaDB (`2.00×` faster)** |
| **Complex Analytical SQL `Q1–Q5` (`400` complex queries/run)** | **`17.0 ms`** E2E (**`9.0 ms`** compute) | `39.0 ms` E2E (`17.47 ms` compute) | **KoshaDB (`2.29×` E2E / `1.94×` compute)** |
| **Mixed OLTP+OLAP `Q6` (`200` `UPDATE` + `100` `DELETE` + `VACUUM` + `JOIN`)** | **`8.0 ms`** | `25.0 ms` | **KoshaDB (`3.13×` faster)** |
| **Vector Similarity & ANN (`500×16d`: `50×` L2 + `50×` Cos + Index + `50×` KNN)** | **`23.0 ms`** E2E (**`18.0 ms`** compute; L2²=`20,799,129`) | `59.76 ms` compute (C `cube` + SQL Cos + GiST; L2²=`20,799,129`) | **KoshaDB (`3.32×` faster compute)** |
| **Property Graph (`500V/2,000E`: CSR + `100×` 2-hop + `50×` BFS + `50×` Dijk + PR)** | **`28.0 ms`** E2E (**`23.0 ms`** compute; `1,691` / `249`) | `3,259.19 ms` (`WITH RECURSIVE` 2-hop + BFS alone; `1,691` / `249`) | **KoshaDB (`142×` faster compute)** |
| **Active Memory Footprint (RSS)** | **`5.24–5.58 MB`** peak RSS (`1.59 MB` footprint) | `44.62–44.70 MB` active cluster RSS (Tiers 2–4) | **KoshaDB (`8.0–8.5×` less RAM)** |
| **Deterministic TCP Replay (`--events`)** | **Built-in (bit-exact retired steps & SHA-256)** | Not supported | **KoshaDB (Native)** |

> [!NOTE]
> **How the `v0.9.9` numbers were taken (measured `2026-12-10`):** every tier was run `3` times on the final merged `v0.9.9` build, one tier at a time, and the tables report the median, with the observed range where it matters. **The host was on AC power with `powermode 0` (Low Power Mode off)** before and after the runs, as for `v0.9.7` and `v0.9.8`; the load average was `2.9` before and `4.4` after (Claude Code and its tools were running; no other test work). **PostgreSQL's own figures were within a few percent of the `v0.9.8` day** (A `26.0` → `25.0 ms`, B `43.0` → `45.0`, C `48.0` → `50.0`; `pgbench` throughput within `1–4%`), so the ratios moved mostly with PostgreSQL: A `2.74×` → `2.50×`, B `3.07×` → `3.21×`, C `2.00×` both times. KoshaDB's Workload A moved from `9.5` to `10.0 ms` and C from `24.0` to `25.0 ms`; one step is one tick of the timer for the batch. The native instruction counts of those paths did not move (table below), and in 41 interleaved runs on the performance work's own build Workload A start-up did not move either (median `7.86 ms` against `7.91 ms` for `v0.9.8`; the journal's two writes account for about `0.54 ms` of the gap to `v0.9.4`'s `7.25 ms`, and the manifest is still probed twice). **The live `pgwire` sessions cost more than in `v0.9.8`**: 50 transactions `1,641,853` → `1,672,759` (`+1.9%`), 500 transactions `14,431,339` → `14,745,608` (`+2.2%`), Extended Query `2,673,023` → `2,769,808` (`+3.6%`), which is `15.8%` above `v0.9.6`'s `2,391,832`; see section 3.2. Workload A is `10.0 ms` here, `9.5 ms` in `v0.9.8`, `9.0 ms` in `v0.9.7` and `7.5 ms` in the `v0.9.4` report. The gap to `v0.9.4` is not in the instruction count; it was traced (on the `v0.9.8` lazy-loading work's own tree) to process start-up: the native binary grew from `7,810,304` to `12,351,104` octets by `v0.9.7` and a default run makes 9 refused reads and 9 writes against 2 and 8. The native binary is `11,822,720` octets in `v0.9.9` (`12,615,296` in `v0.9.8`, `−6.3%`), because the CLI is now built from shaken sources as the server is. KoshaDB wall-clock figures come from `/usr/bin/time`, which resolves `10 ms` across a 10- or 20-run batch, so per-run values are quantised to `0.5–1.0 ms`. PostgreSQL `pgbench` figures in the chart of section 3.1 are medians of the three runs; the latency table there is from the `v0.9.8` report.

**Deterministic retired-instruction counts** (`yantra-run` steps of the native CLI image), `v0.9.8` and `v0.9.9` images measured the same day the same way:

| Run | `v0.9.8` | `v0.9.9` | Change |
|---|---:|---:|---:|
| Default run | `2,573,903` | `2,573,928` | `0.0%` |
| `bench-ops` (after a default run) | `28,791,336` | `28,111,467` | `−2.4%` |
| `bench-ops 4000` | `103,127,714` | `100,457,451` | `−2.6%` |
| `xbench 0` (complex load) | `63,077,702` | `63,074,999` | `0.0%` |
| `vbench` | `127,961,460` | `127,960,151` | `0.0%` |
| `gbench` | `163,376,663` | `163,375,354` | `0.0%` |
| `tpcb 10000` | `31,422,041` | `30,740,778` | `−2.2%` (`+2.4%` over `v0.9.7`'s `30,029,058`) |

*(`tpcb 10000` is cheaper because a commit now hands up to 16 files to the journal without copying them (8 before); it stays above `v0.9.7` because the index image is journalled. The `bench-ops` saving is the index and department files no longer being rewritten when their content on disk is unchanged. **Keyed writes:** a write with a master key costs `1.90` times a plain write on the released `v0.9.8` build, not the `1.70` published with `v0.9.8` (CLI `insert` on 6,000 rows `162,442,984` plain against `309,243,947` keyed; the `1.70` was measured on the encryption work's own build). The ratio was not re-measured on the merged `v0.9.9` build.)*

---

## 2. Test Environment & Reproducibility

Every number in this report was measured locally with zero synthetic extrapolation:

- **Host:** Apple M5 Max (`18` CPU cores, `Darwin arm64`), local Apple SSD; on AC power with `powermode 0` for the `v0.9.7`, `v0.9.8` and `v0.9.9` runs (on battery in Low Power Mode for the `v0.9.5` and `v0.9.6` reports)
- **KoshaDB:** `v0.9.9` (`16` pure `.t1` engine modules, `18,345` lines, + the `5,627`-line TLS 1.3 module, the `5,412`-line dynamic-table SQL module and the `13,259`-line `pgwire` v3.0 Simple & Extended Query server = `42,643` lines; `541 KB` ELF64 (`553,685 B`, now built from shaken sources as the server is) → `11.3 MB` native Mach-O `arm64` (`11,822,720 B`); `949 KB` `pgwire` ELF64 (`971,808 B`, built without the routines the server cannot reach; the toolchain accepts about 1 MiB); CLI compile `5.78–5.85 s` over 3 runs, `6.17 s` for `v0.9.8`)
- **PostgreSQL:** Official Homebrew `PostgreSQL 17.12` + `pgbench 17.12` + `psql 17.12`, freshly initialized ephemeral cluster (`shared_buffers=256MB`, loopback `127.0.0.1`, `--auth=trust`)
- **Reproduce Everything With 5 Commands:**
  ```bash
  make test             # 59 verification groups (incl. SCRAM-SHA-256, .pem & Ed25519 auth, launcher, TLS in the server and the front end and passed through to several sessions, damaged pages, durability, overlapping transactions across sessions, files at rest, crash points and the commit journal, 32K pool and dynamic tables, extended protocol, unsupported statements, ringfence, RLS, audit, live psql 17.12 Simple + Extended \bind, Vector, Cypher, GraphRAG & replay)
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
    title "PostgreSQL 17.12 pgbench Throughput Across Scale & Concurrency (TPS, median of 3 runs, v0.9.9 report)"
    x-axis ["s1 c1", "s1 c8", "s1 c16", "s10 c1", "s10 c16"]
    y-axis "Transactions Per Second (TPS)" 0 --> 25000
    bar [6857, 10856, 9783, 6660, 22724]
    line [6857, 10856, 9783, 6660, 22724]
```

```mermaid
xychart-beta
    title "PostgreSQL 17.12 pgbench Scale-1 Tail Latencies (ms) — P50 vs P95 vs P99"
    x-axis ["1 Client", "8 Clients", "16 Clients"]
    y-axis "Latency (ms)" 0 --> 12
    line [0.144, 0.560, 1.106]
    line [0.162, 1.857, 5.079]
    line [0.184, 2.602, 7.635]
```
*(Bottom line = `P50`; Middle line = `P95`; Top line = `P99` — Scale-1 single-branch lock contention raises `P99` from `0.184 ms` to `7.635 ms` at `16` clients; at Scale 10 with 10 branches `P99` is back at `1.461 ms` at `23,558 TPS`. The latency chart and the table below are from the first of three runs in the `v0.9.8` report; for this report the TPS medians of three runs were recorded: s1 c1 `6,857.4`, s1 c8 `10,855.7`, s1 c16 `9,783.2`, s10 c1 `6,659.9`, s10 c16 `22,724.4` (`v0.9.8` medians `6,802.0` / `10,803.7` / `9,642.4` / `6,685.9` / `23,676.6`), within `1–4%` of the `v0.9.8` day.)*

| PostgreSQL `17.12` Configuration (`v0.9.8` report, first of 3 runs) | Dataset Size | Total Txns | Throughput (TPS) | Avg Latency | P50 Latency | P95 Latency | P99 Latency |
|---|---|---:|---:|---:|---:|---:|---:|
| `pgbench -s 1 -c 1 -j 1 -M prepared` | `100K` rows (~15 MB) | `67,790` | **`6,775.0 TPS`** | `0.148 ms` | `0.144 ms` | `0.162 ms` | `0.184 ms` |
| `pgbench -s 1 -c 8 -j 4 -M prepared` | `100K` rows (~15 MB) | `107,303` | **`10,730.4 TPS`** | `0.746 ms` | `0.560 ms` | `1.857 ms` | `2.602 ms` |
| `pgbench -s 1 -c 16 -j 8 -M prepared` | `100K` rows (1 branch lock) | `96,355` | **`9,642.4 TPS`** | `1.659 ms` | `1.106 ms` | `5.079 ms` | `7.635 ms` |
| `pgbench -s 10 -c 1 -j 1 -M prepared` | `1M` rows (~150 MB) | `66,893` | **`6,685.9 TPS`** | `0.150 ms` | `0.147 ms` | `0.163 ms` | `0.176 ms` |
| `pgbench -s 10 -c 16 -j 8 -M prepared` | `1M` rows (10 branches) | `235,414` | **`23,557.8 TPS`** | `0.679 ms` | `0.619 ms` | `1.059 ms` | `1.461 ms` |

### 3.2 KoshaDB TPC-B: `v0.8.1` → `v0.8.2` → `v0.8.3` → `v0.9.1` → `v0.9.5` → `v0.9.6` → `v0.9.7` → `v0.9.8` → `v0.9.9` Instruction Trajectory

Across **`v0.8.2` + `v0.8.3`**, profiling the live `pgwire` TCP path drove retired VM instructions per 50-txn TPC-B run down by **`10.8×`** (`15.26M` → `2.60M` → **`1.42M`**) and marginal per-transaction cost down from **`231,117` → `45,522` → `22,278` instructions/txn**:
- **`v0.8.2`:** Lazy startup + `1,408 B` page reads + dirty-page-only CRC-32C `COMMIT` (10 file writes → 1) + zero-alloc `फपा१/२/३` + O(1) `SELECT ... WHERE id = N` + full Extended Query Protocol (`'P'/'B'/'D'/'E'/'C'/'S'`).
- **`v0.8.3`:** **256-entry byte-table inline-XOR Castagnoli CRC-32C** + **fully unrolled `अष्टलेखः`/`अष्टपठनम्`** (`crc32c.t1`, also cutting native `arm64` 4K Scale C from `28.0 ms → 24.0 ms`!), zero-alloc `अङ्कप्रारूपम्`, O(1) `UPDATE t SET val1 = V WHERE id = ID` fast-path, and direct-MMIO wire framing (`तत्परप्रेषणम्`, `स्तम्भविवरणम्`, `आदेशप्रकारप्रेषणम्`, `'Q'` loop).
- **Wall clock is host I/O, not VM instructions (`v0.8.3` observation, re-checked on `v0.9.1`):** In `v0.8.3`, halving 500-txn VM instructions from `23.17M` (`v0.8.2`) → `11.44M` left wall time unchanged at `0.60 s` (`833.3 TPS`), which showed that `yantra-run`'s host-side per-byte `--record-events` logging (`115 KB` of byte events) plus 500 APFS `open/write/close` rewrites dominates live TCP wall time. The `v0.9.1` re-measurement supports the same reading from the other side: with the instruction count essentially unchanged (`11.49M`), the same 500 transactions took `0.28–0.39 s` across three runs (`1,282–1,786 TPS`), and the 50-txn run took `0.05–0.17 s`. Wall time moves by `2×–3×` between runs and sessions while the instruction count does not move at all. The `0.60 s` figure should therefore not be read as a fixed floor. On native Apple M5 Max `arm64` (`~3.5 GIPS`), `22,313` instructions/txn would execute in **`~6 µs/txn`**; that figure is an estimate from the instruction count, not a measurement.
- **`v0.9.1`:** Authentication, ringfencing, row-level security and audit were added to the `pgwire` server. The benchmark session runs without a role catalog, and the added checks raise the 50-txn run from `~1.42M` to `1,448,035` instructions (about `+2%`); marginal cost per transaction is `22,313` instructions (`v0.8.3`: `22,278`). An authenticated `SCRAM-SHA-256` login is a separate one-time cost of roughly `15–30M` instructions per session at the test iteration count and is not part of this benchmark.
- **`v0.9.4`:** The 50-txn run costs `1,451,342` instructions, the 500-txn run `11,511,580` (`22,356` per marginal transaction) and the Extended Query run `2,110,313`, the same counts as `v0.9.2`: the tenant checks added in `v0.9.4` sit on the vector and graph paths, which this workload does not use.
- **`v0.9.5`:** The 50-txn run costs `1,463,081` instructions, the 500-txn run `11,604,767` (`22,537` per marginal transaction) and the Extended Query run `2,122,050`, about `0.8%` more than `v0.9.4`. The increase was not profiled; the code added on this path is the start-policy check at session start and the bookkeeping for the larger page pool and transaction table. A database that stays within the first `8` pages and `128` transaction ids does not allocate the larger structures. Wall time for these runs (`0.14–0.20 s` for 50, `0.48–0.60 s` for 500) was taken in Low Power Mode and is `yantra-run` host I/O, as described above.
- **`v0.9.6`:** The 50-txn run costs `1,838,865` instructions, the 500-txn run `16,417,551` (`32,397` per marginal transaction, `+44%`) and the Extended Query run `2,391,832`. This is the first release in which the live path got more expensive by more than `1%`, and it is deliberate. Measured per statement on a 100-statement session against the `v0.9.5` server: a point `SELECT` `6.9K` → `10.1K` instructions, `UPDATE … WHERE id = n` `12.5K` → `17.7K`, `INSERT` `38.8K` → `43.9K`, `BEGIN`/`COMMIT` `1.5K` → `2.1K` each. The added work is (1) checking that a statement is one of the forms the server implements before running it (before, `DELETE FROM nosuch WHERE id = 101` deleted from table `t`), (2) keeping the whole query string so that a string with several statements runs all of them, and (3) a test on each socket read and write for whether the session is inside TLS. A first version of these changes cost `2,310,236` / `21,205,322` instructions; recognising the three common write forms by template, a character-class table and inlining the plain-socket write brought it to the figures above. Opening a large table got cheaper in the same release (a point lookup session on a full `32,768`-row table: `154,112,867` → `77,391,357` instructions).
- **`v0.9.7`:** The 50-txn run costs `1,761,619` instructions, the 500-txn run `15,700,405` (`30,975` per marginal transaction) and the Extended Query run `2,810,699`. Two things pull in opposite directions. The four everyday statements (`BEGIN`, `COMMIT`, `UPDATE t SET val1 = n WHERE id = n`, `SELECT * FROM t WHERE id = n`) are now recognised while the query text is read and run directly, with the same role and row checks; measured on its own that brought the runs to `1,556,625` and `13,691,361` (a point `SELECT` `10,063` → `8,785` instructions, the `UPDATE` `17,449` → `13,679`). Against that, a commit that changes more than one file now writes a journal first so that it is all-or-nothing (a transfer of two `UPDATE`s and an `INSERT`: `287,062` → `330,732` instructions on its own), `INSERT` checks for an existing id, and sessions keep the bookkeeping for failed transaction blocks and shared row changes. The Extended Query run does not use the fast path and is `18%` above `v0.9.6`. A point-lookup session on a full `32,768`-row table costs `2,560,676` instructions instead of `77,385,803`, because pages are loaded only when a statement needs them.
- **`v0.9.8`:** The 50-txn run costs `1,641,853` instructions (`−6.8%`), the 500-txn run `14,431,339` (`−8.1%`; `28,421` per marginal transaction) and the Extended Query run `2,673,023` (`−4.9%`). Replaying the same recorded sessions on the `v0.9.7` and `v0.9.8` images gives the same changes with identical output. The saving is in the commit: page and manifest buffers are handed to the one journal that now covers every store, without the `v0.9.7` page-image copy and CRC (measured on that work's own tree: 50 transactions `1,761,619` → `1,630,202`). Against it, the server checks the manifest CRC when it loads (about `4,800` instructions for an `88`-octet manifest), and the Extended Query path puts each bound parameter in as a value. The Extended Query run is still `11.8%` above `v0.9.6`: the `v0.9.7` increases in Describe of a `SELECT` (`+3,975` per message) and Execute of an `UPDATE` (`+3,896`) were not recovered. The server image is now built without the routines it cannot reach; that step alone left all three session counts unchanged. A point-lookup session on a full `32,768`-row dynamic table costs `76,875,673` instructions (`134.6M` in `v0.9.7`), and on a 6,000-row table `t` with a master key `9,987,307`.
- **`v0.9.9`: the sessions cost more than in `v0.9.8`.** The 50-txn run costs `1,672,759` instructions (`+1.9%`), the 500-txn run `14,745,608` (`+2.2%`; `29,051` per marginal transaction against `28,421`) and the Extended Query run `2,769,808` (`+3.6%`), `15.8%` above `v0.9.6`'s `2,391,832`. Replaying the same recorded sessions on the `v0.9.8` and `v0.9.9` images the same day gives identical output (md5) and the same direction: 50 transactions `1,641,853` → `1,672,759` (`+1.9%`), Extended Query `2,673,054` → `2,761,426` (`+3.3%`), a mixed 20-statement session `1,911,735` → `1,929,947` (`+1.0%`). The release has one saving on this path: Describe of a prepared `SELECT` on table `t` no longer puts the bound values into the text to look for a dynamic table (about `2,150` instructions per Describe against `5,020`); on the performance work's own build that brought the Extended Query run to `2,522,157`. The other parts merged into `v0.9.9` add more than it saves: typed parameters and the rule that Execute sends a RowDescription only after a Describe (about `+0.6K` to `+2.2K` per statement), the row-change and lazy-state report and the manifest-flag path under the front end, and the journalled one-file commit (`27,290` → `27,676` instructions per commit in a plain 50-transaction session). A Describe still costs more than `v0.9.6`'s `491` instructions.

```mermaid
xychart-beta
    title "Live pgwire 50-Txn TPC-B Instruction Reduction Across Releases (Millions — Lower is Better)"
    x-axis ["v0.8.1 (Eager 8-Page)", "v0.8.2 (Dirty-Page + Lazy)", "v0.8.3 (256-Table CRC + Fast-Path)", "v0.9.1-v0.9.5 (+ Auth & Audit)", "v0.9.6 (+ Statement Checks)", "v0.9.7 (+ Fast Path & Journal)", "v0.9.8 (Journal Without Copies)", "v0.9.9 (+ Every Commit Journalled & Typed Parameters)"]
    y-axis "Million Retired VM Instructions" 0 --> 16
    bar [15.26, 2.60, 1.42, 1.46, 1.84, 1.76, 1.64, 1.67]
    line [15.26, 2.60, 1.42, 1.46, 1.84, 1.76, 1.64, 1.67]
```

| Execution Path | Workload | Throughput (TPS) | Avg / Tail Latency & Retired VM Steps | Peak RSS | Durability Scope |
|---|---|---:|---|---:|---|
| **KoshaDB Native `arm64` (`tpcb 10000`, 20 cold runs; TPS and latency as measured for `v0.9.8`, RSS `v0.9.9`)** | `10,000` 5-stmt TPC-B txns + 8-page CRC-32C flush | **`952,381–1,000,000 TPS`** | avg `10.0–10.5 ms` \| P50 `10.0 ms` \| P95 `10.0 ms` \| P99 `10.0–20.0 ms` (per 10K batch over three runs) | **`5.58 MB`** | Batch CRC-32C checkpoint |
| **KoshaDB Native `arm64` (`tpcb 100000`, sustained; TPS as measured for `v0.9.8`, RSS `v0.9.9`)** | `100,000` 5-stmt TPC-B txns + 8-page CRC-32C flush | **`5,000,000 TPS`** | `0.02 s` total (**`0.20 µs/txn`**; `0.02 s` is two ticks of the `10 ms` timer, the same in all three runs; `0.03 s` in the `v0.9.7` report) | **`5.58 MB`** | Batch CRC-32C checkpoint |
| **Live TCP `psql 17.12` → KoshaDB `v0.8.1` (`50` txns, baseline)** | `50` Simple Query TPC-B txns over loopback TCP | `138.9 TPS` | `0.36 s` (`15,257,169` insns, `231.1K`/txn) | `~4 MB` | Per-`COMMIT` 8-page CRC-32C flush |
| **Live TCP `psql 17.12` → KoshaDB `v0.8.2` (`50` / `500` txns)** | Simple Query TPC-B txns over loopback TCP | `555.6` / `833.3 TPS` | `0.09 s` (`2.60M`) / `0.60 s` (`23.17M` = `45.5K`/txn) | `~4 MB` | Per-`COMMIT` dirty-page CRC-32C flush |
| **Live TCP `psql 17.12` → KoshaDB `v0.8.3` (`50` / `500` txns, as reported then)** | Identical `50` / `500` Simple Query TPC-B txns | `500–556` / `833.3 TPS` | `0.09–0.10 s` (`1.42M`) / `0.60 s` (`11.44M` = `22.3K`/txn) | `~4 MB` | Per-`COMMIT` 256-table CRC-32C flush |
| **Live TCP `psql 17.12` → KoshaDB `v0.9.5` (`50` / `500` txns, as reported then)** | Identical `50` / `500` Simple Query TPC-B txns | `250–357` / `833–1,042 TPS` | `0.14–0.20 s` (`1.46M`) / `0.48–0.60 s` (`11.60M` = `22.5K`/txn) | `~4 MB` | Per-`COMMIT` 256-table CRC-32C flush |
| **Live TCP `psql 17.12` → KoshaDB `v0.9.6` (`50` / `500` txns, as reported then, Low Power Mode)** | Identical `50` / `500` Simple Query TPC-B txns | `250–313` / `877–962 TPS` | `0.16–0.20 s` (`1.84M`) / `0.52–0.57 s` (`16.42M` = `32.4K`/txn) | `~5 MB` | Per-`COMMIT` 256-table CRC-32C flush |
| **Live TCP `psql 17.12` → KoshaDB `v0.9.7` (`50` / `500` txns, as reported then)** | Identical `50` / `500` Simple Query TPC-B txns | `313–833` / `1,316–1,724 TPS` | `0.06–0.16 s` (`1.76M`) / `0.29–0.38 s` (`15.70M` = `31.0K`/txn) | `~5 MB` | Per-`COMMIT` 256-table CRC-32C flush, journal for multi-file commits |
| **Live TCP `psql 17.12` → KoshaDB `v0.9.7` (`50` txns, Extended `\bind`, as reported then)** | `50` Extended Query (`PQexecParams` `'P'/'B'/'D'/'E'/'S'`) txns | `278–714 TPS` | `0.07–0.18 s` (`2.81M` insns; `v0.9.6`: `2.39M`) | `~5 MB` | Per-`COMMIT` 256-table CRC-32C flush |
| **Live TCP `psql 17.12` → KoshaDB `v0.9.8` (`50` / `500` txns, as reported then)** | Identical `50` / `500` Simple Query TPC-B txns | `278–625` / `1,087–1,136 TPS` | `0.08–0.18 s` (`1.64M`) / `0.44–0.46 s` (`14.43M` = `28.4K`/txn) | `~5 MB` | Per-`COMMIT` 256-table CRC-32C flush, one journal for every multi-file commit |
| **Live TCP `psql 17.12` → KoshaDB `v0.9.8` (`50` txns, Extended `\bind`, as reported then)** | `50` Extended Query (`PQexecParams` `'P'/'B'/'D'/'E'/'S'`) txns | `250–313 TPS` | `0.16–0.20 s` (`2.67M` insns; `v0.9.7`: `2.81M`, `v0.9.6`: `2.39M`) | `~5 MB` | Per-`COMMIT` 256-table CRC-32C flush, one journal for every multi-file commit |
| **Live TCP `psql 17.12` → KoshaDB `v0.9.9` (`50` / `500` txns, 3 runs)** | Identical `50` / `500` Simple Query TPC-B txns | **`263–278` / `725–862 TPS`** | **`0.18–0.19 s`** (**`1.67M`**, `+1.9%`) / **`0.58–0.69 s`** (**`14.75M` = `29.1K`/txn, `+2.2%`; `8.0×` fewer than `v0.8.1`**) | `~5 MB` | Per-`COMMIT` 256-table CRC-32C flush, every commit through the journal |
| **Live TCP `psql 17.12` → KoshaDB `v0.9.9` (`50` txns, Extended `\bind`, 3 runs)** | `50` Extended Query (`PQexecParams` `'P'/'B'/'D'/'E'/'S'`) txns | **`294–556 TPS`** | **`0.09–0.17 s`** (**`2.77M` insns**, `+3.6%`; `v0.9.8`: `2.67M`, `v0.9.6`: `2.39M`, `+15.8%`) | `~5 MB` | Per-`COMMIT` 256-table CRC-32C flush, every commit through the journal |
| **Live TCP `psql 17.12` → PostgreSQL `17.12` (`50` / `500` / Ext)** | Identical `50` / `500` / Extended `\bind` via `psql -f` | **`1,667` / `6,250` / `2,500 TPS`** (same in all 3 runs) | `0.03 s` / `0.08 s` / `0.02 s` (native C TCP) | `33.69 MB` | Per-`COMMIT` `fdatasync` WAL |

> [!IMPORTANT]
> **Transparent Disclosure on `pgbench` Multi-Client Concurrency:** `yantra-run --listen` accepts one connection per process, and `pgbench` always opens a second one, so `pgbench` cannot be pointed at `kosha_pg.elf` directly. It runs through the front end: `scripts/kosha-serve --front HOST:PORT --sessions N` starts one server process per client. Since `v0.9.7` single `SELECT`s from different sessions run side by side. Since `v0.9.8` transactions overlap as well: single-row statements on table `t` take row locks in the front end, and only `COMMIT`/`ROLLBACK` (the file write) runs one at a time; `--serial-transactions` restores the `v0.9.7` behaviour. Since `v0.9.9` `UPDATE t SET val1 = val1 ± n WHERE id = k` takes the row's lock at once, reads of other stores run beside transactions, and the server's TLS can be passed through to several sessions (every request then takes the turn alone). **The table below is the `v0.9.8` report's and was not re-measured on the `v0.9.9` build** (`pgbench` and the transfer checker through `--sessions` were run only on the sessions work's own build; see the `v0.9.9` CHANGELOG). It was not measured on the `v0.9.8` build either: it comes from the transactions work's own tree (3 runs, AC power, `powermode 0`, load average `2.9–4.4` from other work on the machine), with `v0.9.7` re-measured the same day; that day `v0.9.7` gave `106–110 TPS` for one TPC-B-like client against `135–140` in its own report, so the machine was slower. The last three rows were measured on the merge branch with that work applied, before the last merge fixes. These are not the `pgbench` TPC-B of the table above (that needs `100K` accounts in four tables), so PostgreSQL's `-c 8` / `-c 16` figures still have no like-for-like KoshaDB counterpart.

| `pgbench` through `kosha-front --sessions 16`, 1,011-row table `t` (TPS, all 3 runs) | Clients | `v0.9.7` (same day) | New code, `--serial-transactions` | New code, overlap (default) |
|---|---:|---:|---:|---:|
| Point `SELECT` | 8 / 16 | `5,499–5,911` / `5,311–5,395` | `6,056–6,108` / `5,402–5,422` | `5,764–6,087` / `5,197–5,419` |
| Four `SELECT`s and one `UPDATE` | 8 / 16 | `130–135` / `92–96` | `259–267` / `244–249` | `260–261` / `245–248` |
| TPC-B-like on table `t` (one hot row in every transaction) | 1 / 8 / 16 | `106–110` / `34` / `33` | `107–110` / `61–62` / `58` | `94–98` / `68–69` / `61` |
| TPC-B-like without the hot row | 8 / 16 | `68–69` / `64` | `127–129` / `120–121` | `151` / `147–150` |
| Merge branch: TPC-B-like | 8 | — | `61.9–62.9` | `68.3–68.8` |
| Merge branch: TPC-B-like without the hot row | 8 | — | `129.9–130.9` | `151.9–152.3` |
| Merge branch: point `SELECT` | 8 | — | `5,933–6,016` | `6,001–6,029` |

*(The hot row serialises the TPC-B-like transactions, so overlap gains `5–11%` there; without it the gain is `18–24%` over serial mode. At one client overlap is about `10%` below serial mode, because every `BEGIN` after a `COMMIT` takes a turn; in `v0.9.9` such a `BEGIN` takes no turn, and the CHANGELOG gives the remaining gap as `6–9%`. A transfer checker ran 7 runs (`436 s`) on the merge branch with 0 failures; with a master key it saw 7 serialization failures (`40001`) in 1,156 commits, which a client must retry, as with PostgreSQL. 100 and 250 simultaneous `psql` clients were all served in `4.6–5.1 s` and `11.3–12.4 s`, as in `v0.9.7`.)*

---

## 4. Tier 2 & 3 — Relational Scale & Complex SQL Analytics (`make bench` & `make bench-complex`)

### 4.1 End-to-End Workload Latency Comparison (`ms`, Lower is Better)

```mermaid
xychart-beta
    title "End-to-End Latency Comparison (ms — Lower is Better)"
    x-axis ["OLTP A (20-run)", "1K Scale B", "4K Scale C", "Complex Q1-Q5", "Mixed Q6", "Vector 500x16d"]
    y-axis "Milliseconds (ms)" 0 --> 95
    bar [10.0, 14.0, 25.0, 17.0, 8.0, 23.0]
    bar [25.0, 45.0, 50.0, 39.0, 25.0, 59.8]
```
*(Bar 1 = KoshaDB `v0.9.9` Native `arm64`; Bar 2 = Local PostgreSQL `17.12`; both on AC power, `powermode 0`. The vector pair compares KoshaDB end-to-end against PostgreSQL in-engine compute, as in the table in section 5.)*

### 4.2 Complex Analytical Queries `Q1–Q5b`: Pure Compute Breakdown (`ms`)

```mermaid
xychart-beta
    title "Complex SQL Q1-Q5b Pure Compute (ms — Lower is Better)"
    x-axis ["Q1 Hash JOIN", "Q2 GROUP BY", "Q3 B+Tree Range", "Q4 Top-20 Heap", "Q5b Subquery"]
    y-axis "Pure Compute (ms)" 0 --> 9
    bar [0.5, 1.0, 1.0, 3.0, 1.0]
    bar [2.91, 2.73, 3.39, 2.96, 5.40]
```
*(Bar 1 = KoshaDB, computed as total minus the `8.0 ms` reload baseline and therefore quantised to `1 ms` (`Q1` is under `1 ms` and drawn at `0.5`); Bar 2 = PostgreSQL `17.12` `clock_timestamp()`; both on AC power. The per-query figures in this chart and in the rows `Q1`–`Q5b` below are from the `v0.9.8` report; for `v0.9.9` the combined `Q1–Q5` and `Q6` figures were recorded (`9.0 ms` KoshaDB compute against `17.47 ms`, same reload baseline of `8.0 ms`), and the query code has not changed. On `Q4` the two are level, `2.96 ms` against about `3 ms`.)*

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

| Query (Exact Identical Checksum Verified) | KoshaDB Pure Compute (`Total − 8.0 ms` reload) | PostgreSQL `17.12` In-Engine (`clock_timestamp()`, median of 3) | Speedup |
|---|---:|---:|---:|
| **Q1 (`50×`): Hash `JOIN` + `WHERE` + Aggregate** (`401` / `8,516,605`) | **`~0–1.0 ms`** | `2.91 ms` | **`~3×` or more** |
| **Q2 (`50×`): `GROUP BY` + `HAVING AVG >= 17500` + Multi-Agg** (`3` / `10,513,500`) | **`~1.0 ms`** | `2.73 ms` | **`~2.7×`** |
| **Q3 (`200×`): B+Tree Range `BETWEEN 200 AND 700` + Filter** (`201` / `3,366,000`) | **`~1.0–2.0 ms`** | `3.39 ms` | **`~1.7–3.4×`** |
| **Q4 (`50×`): Top-20 `ORDER BY val1 DESC LIMIT 20`** (Binary Min-Heap, `20` / `497,150`) | **`~3.0 ms`** | `2.96 ms` | **Level** |
| **Q5a (`50×`): Correlated Above-Dept-Avg Subquery** (literal SQL, `500` / `10,628,750`) | **`~1.0–2.0 ms`** | `400.79 ms` *(SubPlan)* | **`~200–400×`** |
| **Q5b (`50×`): Decorrelated Above-Dept-Avg CTE/`JOIN`** (fair match, `500` / `10,628,750`) | **`~1.0–2.0 ms`** | `5.40 ms` | **`~2.7–5.4×`** |
| **Q1–Q5 Combined (`400` queries/run, fair Q5b)** | **`9.0 ms`** (`17.0 ms` E2E; `16.0–17.0 ms` over 3 runs) | `17.47 ms` (`17.43–17.69 ms`; `39.0 ms` E2E, `38.0–39.0 ms`) | **`1.94×` compute / `2.29×` E2E** (`2.17×` / `2.31×` in `v0.9.8`) |
| **Q6: Mixed OLTP+OLAP (`200` `UPDATE` + `100` `DELETE` + `VACUUM` + `JOIN`)** | **`8.0 ms`** E2E (`8.0 ms` in all 3 runs) | `25.0 ms` E2E (`25.0–27.0 ms`) | **`3.13×` E2E** |

*(Per-query KoshaDB compute is a difference of two timings that each resolve `1 ms`, so single queries are shown as the range seen over 3 runs, and the five ranges do not add up to the combined figure. The combined `Q1–Q5` figure is the reliable one; its move from `8.0` to `9.0 ms` is one timer step (reload baseline `7.0–8.0 ms` over the 3 runs). `Q6` at `8.0 ms` equals the reload baseline at this resolution, i.e. its compute cost is under `1 ms`.)*

---

## 5. Tier 4 — Multi-Model Vector (`pgvector`) & Property Graph (Apache AGE) (`make bench-vec-graph`)

### 5.1 Vector Benchmark Breakdown (`500×16d` — Where PostgreSQL `17.12`'s Time Goes)

```mermaid
pie showData
    title PostgreSQL 17.12 Vector Benchmark Breakdown (v0.9.8 report, 59.39 ms Total; 59.76 ms in this report vs KoshaDB 18.0 ms)
    "SQL Exact 50x Cosine (ms)" : 50.36
    "C-cube GiST Index Build (ms)" : 3.98
    "C-cube GiST 50x L2 (ms)" : 2.73
    "C-cube Exact 50x L2 (ms)" : 2.32
```

### 5.2 Property Graph Traversal (`500V / 2,000E` — Native CSR vs. SQL `WITH RECURSIVE`)

```mermaid
xychart-beta
    title "Property Graph 500V/2,000E Pure Compute (ms — Lower is Better, 142x Speedup)"
    x-axis ["KoshaDB v0.9.9 (CSR+MATCH+BFS+Dijk+PR)", "PostgreSQL 17.12 (2-Hop + BFS CTE)"]
    y-axis "Pure Compute (ms)" 0 --> 5000
    bar [23.0, 3259.2]
```

| Workload (Exact Verified Output) | KoshaDB `v0.9.9` (`सदिशकोषः` / `आलेखकोषः`) | PostgreSQL `17.12` (Same Host) | Speedup |
|---|---:|---:|---:|
| **Vector `500×16d`:** `50×` Exact L2 `<->` + `50×` Exact Cosine `<=>` + Index Build + `50×` Indexed Top-10 | **`23.0 ms`** E2E (**`18.0 ms`** compute after the `5.0 ms` spawn baseline, `4.0–5.0 ms` over 3 runs; L2²=`20,799,129`, IVFFlat `22,152,977`; `22.0–23.0 ms` over 3 runs) | **`59.76 ms`** compute (C `cube` L2 + SQL Cosine + GiST build + GiST; split in section 5.1 as measured for `v0.9.8`; L2²=`20,799,129`; `59.62–59.78 ms` over 3 runs) | **`3.32×` faster compute** (`3.30×` in `v0.9.8`) |
| **Graph `500V / 2,000E`:** CSR Build + `100×` 2-hop `MATCH` (`1,691`) + `50×` BFS `shortestPath` (`249`) + `50×` Dijkstra (`982`) + 10-iter PageRank | **`28.0 ms`** E2E (**`23.0 ms`** compute after the `5.0 ms` spawn baseline, which includes Dijkstra & PageRank; `28.0–29.0 ms` over 3 runs) | **`3,259.19 ms`** (`WITH RECURSIVE` `100×` 2-hop + `50×` BFS alone; `3,231.13–3,282.23 ms` over 3 runs) | **`142×` faster compute** (`146×` in `v0.9.8`) |

*(PostgreSQL's vector side uses the bundled `cube` extension with a GiST index and a SQL cosine expression, because the `pgvector` extension is not installed on this host. A `pgvector` build would be expected to be faster on the cosine step, which is `85%` of PostgreSQL's time here. The graph side compares KoshaDB's compiled CSR traversal against a `WITH RECURSIVE` query with no visited set, not against Apache AGE.)*

---

## 6. Resource Efficiency & Scale Growth (`v0.3 → v0.9.9`)

```mermaid
pie showData
    title Active RAM Footprint (RSS in MB — Lower is Better)
    "KoshaDB v0.9.9 (5.24 MB)" : 5.24
    "PostgreSQL 17.12 Cluster (44.67 MB)" : 44.67
```

```mermaid
pie showData
    title Binary & Package Footprint (MB — Lower is Better)
    "KoshaDB Native Mach-O (11.3 MB)" : 11.3
    "PostgreSQL 17.12 Homebrew Bottle (76.7 MB)" : 76.7
```

```mermaid
xychart-beta
    title "KoshaDB Row Capacity Scaling Across Releases (Tuples)"
    x-axis ["v0.3", "v0.4", "v0.5", "v0.6", "v0.7.0", "v0.7.2", "v0.8.0", "v0.9.4", "v0.9.5", "v0.9.6", "v0.9.7", "v0.9.8", "v0.9.9"]
    y-axis "Max MVCC Tuples" 0 --> 35000
    bar [64, 256, 256, 256, 1024, 4096, 4096, 4096, 32768, 32768, 32768, 32768, 32768]
    line [64, 256, 256, 256, 1024, 4096, 4096, 4096, 32768, 32768, 32768, 32768, 32768]
```

---

## 7. Honest Scorecard: Where KoshaDB Wins vs. Where PostgreSQL `17.12` Leads

| Dimension | कोषDB (`KoshaDB` `v0.9.9`) | PostgreSQL `17.12` |
|---|---|---|
| **Cold Boot & Single-Process Latency** | **Wins (`10.0 ms` cold OS + CRC-32C; `9.5 ms` in `v0.9.8`, `9.0 ms` in `v0.9.7`, `7.5 ms` in the `v0.9.4` report, all on mains)** | `25.0 ms` warm client round-trip (`26.0 ms` in `v0.9.8`, `24.0 ms` in `v0.9.7`, `23.0 ms` in the `v0.9.4` report) |
| **RAM & Binary Footprint** | **Wins (`5.24 MB` RSS, `541 KB` ELF64 / `11.3 MB` Mach-O, `5.78–5.85 s` build)** | `34–45 MB` RSS, `76.7 MB` bottle, multi-minute build |
| **Embedded In-Process Throughput & Analytics** | **Wins (`2.0×–3.2×` faster end to end; `5.0M TPS` batch)**; PostgreSQL is level on the single `Q4` Top-20 query | General-purpose client/server overhead |
| **Property Graph Traversal (BFS/Dijkstra/PageRank)** | **Wins (`142×` faster via native `O(V+E)` CSR)** | `WITH RECURSIVE` explores exponential paths without visited bitset |
| **Deterministic Replay & Zero Dependencies** | **Wins (`--events` bit-exact replay; zero C/Python/OpenSSL)** | Non-deterministic multi-process server |
| **Live TCP Wire Throughput (`psql` / `pgbench`)** | `263–862 TPS` for one client (`yantra-run` VM; wall time varies run to run; the sessions cost `1.9–3.6%` more instructions than in `v0.9.8`) | **Wins (`1,667–22,724 TPS` native C TCP)** |
| **High Concurrency (`-c 16` to `-c 256` clients)** | Several sessions through `kosha-front --sessions`: single `SELECT`s run side by side (about `6,000 TPS` at 8 clients) and transactions overlap with row locks, each `COMMIT` written one at a time (about `68 TPS` TPC-B-like, `152 TPS` without a hot row, at 8 clients); measured on the `v0.9.8` merge branch, not on this build (section 3); `val1 = val1 ± n` takes the row lock at once since `v0.9.9` | **Wins (`22,724 TPS` at `-c 16`, scales to `256+` clients)** |
| **Dataset Scale (`100 GB–500 GB` Disk-Bound)** | `32,768` rows in table `t` and `32,768` rows / `4 MB` across dynamic tables, all held in memory; `512` vectors, `512V/2,048E` graph | **Wins (unbounded multi-TB 8 KB `fdatasync` NVMe pages)** |
| **Full ANSI SQL Cost-Based Optimizer & Data Types** | 8 PG Types + `NULL` + `CREATE TABLE` with keys and a hash index, `INSERT` (multi-row, column list)/`UPDATE`/`DELETE` with `RETURNING`, `WHERE` with `LIKE`, `ORDER BY`, `DISTINCT`, `GROUP BY`, `HAVING`, aggregates and one inner join + `JSONB ->>` + Extended Query with up to 16 typed parameters, casts and `\gdesc`; a fixed set of statement forms, and an error for anything else | **Wins (40+ types, arbitrary CTEs, window functions, SQL:2023)** |
| **Authentication & Session Security** | `SCRAM-SHA-256` and `-PLUS`, `.pem` tokens (HMAC or `Ed25519`), signed-proxy ringfence, dept RLS, hash-chained audit, start policy, TLS 1.3 in the server (two cipher suites, `Ed25519` or ECDSA P-256 certificates, client certificates with up to two intermediate CAs and a revocation list) or at the front end, every engine file encrypted at rest with rollback detection (also of missing or emptied files and, with `--anchor`, of a whole directory put back) and a master key that can be rotated; damaged pages refused | **Wins on breadth (more cipher suites and key types, CRL/OCSP, GSS/LDAP, mature tooling)** |

---

## 8. Roadmap Derived Directly From This Benchmark (`v0.8.x` → `v1.0 GA`)

1. **✅ Shipped in `v0.8.1` — PostgreSQL Type System & Dynamic Catalog:** Added 8 native PG Type OIDs (`BIGINT`, `BOOL`, fixed-point `NUMERIC`, `TEXT`, `TIMESTAMP`, `UUID`, `JSONB` with live `->> 'key'`, `BYTEA`), SQL `NULL`, `CREATE/DROP TABLE`, and `pg_tables`.
2. **✅ Shipped in `v0.8.2` + `v0.8.3` — Live TCP Wire Acceleration (`10.8×` fewer VM insns) & 256-Entry Inline-XOR CRC-32C:** Replaced eager startup & 10-file `COMMIT` with lazy init, dirty-page-only 256-table inline-XOR Castagnoli CRC-32C `COMMIT`, unrolled uint64 codecs (speeding up 4K native Scale C from `28.0 ms → 24.0 ms`!), zero-alloc formatters, O(1) `SELECT`/`UPDATE` fast-paths, direct-MMIO wire framing, `SET`, and full Extended Query Protocol (`'P'`/`'B'`/`'D'`/`'E'`/`'C'`/`'S'`), cutting per-txn cost to **`22,278` instructions (`~6 µs` native `arm64`)** and reaching `yantra-run`'s host I/O floor (`833 TPS`).
3. **✅ Shipped in `v0.9.0` + `v0.9.1` — Enterprise Identity With No Measurable Throughput Cost:** `SCRAM-SHA-256`, passwordless `.pem` tokens, signed-proxy IPv4 ringfencing, tenant RLS and a hash-chained audit ring added about `2%` to the 50-txn instruction count (`1.42M` → `1.45M`) and left every native workload within timer resolution of `v0.8.3`.
4. **Native Mach-O TCP Sockets & Multi-Client `pgbench -c N` (→ `v1.0`):** Adopt native Mach-O socket execution + multi-accept TCP pooling as Sassembly OS networking lands (`v1.3+`) to lift live `pgwire` TCP throughput from `~800–1,800 TPS` (VM, 500-txn runs) → `10,000+ TPS` (native `arm64`). `v0.9.5` queued clients in `kosha-front`; `v0.9.6` serves several at once (`--sessions N`, one server process per client); `v0.9.7` lets single `SELECT`s run side by side; `v0.9.8` lets transactions overlap with row locks in the front end, while each `COMMIT` is still written one at a time; `v0.9.9` lets `val1 = val1 ± n` take the row lock at once and passes the server's TLS through to several sessions.
5. **Unbounded Multi-MB/GB Paged Storage & HNSW (→ `v1.0`):** `v0.9.5` raised the pool from `4,096` to `32,768` rows; `v0.9.6` reuses transaction ids (the old limit of `16,383` write transactions per database is gone) and lets dynamic tables grow to `32,768` rows; `v0.9.7` loads the pages of table `t` only when a statement needs them; `v0.9.8` does so also under `--sessions`, with a master key, and for tables of `1,024` rows or more without overflow pages; `v0.9.9` keeps loading lazily inside overlapping transactions and adds a hash index for dynamic-table keys. PostgresBench Scale 1 (`100K` accounts) and Scale 10 (`1M` accounts) still need storage that is not held whole in memory.
