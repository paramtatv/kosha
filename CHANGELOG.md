# Changelog — कोषDB (KoshaDB)

All notable changes to **KoshaDB** are documented in this file.

---

## [v0.9.29] — The CLI's Page Arrays Grow Once

`v0.9.28`'s re-measured embedded TPC-B (`tpcb`) was slower and larger than in `v0.9.10` (`13.58` against `5.66 MB` peak RSS). Timing the tags puts the step at `v0.9.23`, like the Workload B/C step. The cost is per run, not per transaction: `10,000` transactions cost `7.12M` VM instructions on `v0.9.22` and on `v0.9.28` alike. Two things make up the rest: the CLI grew its arrays one page at a time (fixed here), and the checkpoint of a fresh table creates `64` page files instead of `8` (not changed).

### Fixed
- **The CLI grows its row and index arrays to all 64 pages at once** (`src/kosha.t1`, `पृष्ठविस्तारः`). It grew the 5 row arrays and the 8 index arrays one page at a time, each time a row went to a page past the last one. Rows are placed on page `id mod 64` since `v0.9.23`, so a table reaches page 63 by its 64th row, and the arrays were copied 56 times as they grew towards 32,768 slots. Start-up did the same for every overflow page of an existing directory. Measured on `tpcb 1` from an empty directory:

| Part of the run | `v0.9.22` | `v0.9.28` | `v0.9.29` |
|---|---:|---:|---:|
| Start-up | `2.35M` | `2.35M` | `2.35M` |
| `1,000` inserts and their commit | `1.02M` | `6.25M` | `1.61M` |
| Index build | `9.40M` | `7.18M` | `7.18M` |
| Checkpoint | `8.01M` | `10.19M` | `10.19M` |
| Peak RSS | `5.17 MB` | `12.22 MB` | `7.30 MB` |

  `tpcb 10000`: `33.1M` → `28.5M` VM instructions; peak RSS as `make postgresbench` measures it `13.58` → `8.64 MB` (`v0.9.10`: `5.66 MB`). `find 5` on a directory filled by `tpcb`: `18.4M` → `13.7M`, `12.77` → `7.80 MB`. A table whose rows stay on pages 0–7 pays nothing more; one that reaches page 8 holds the arrays for all 64 pages. The output and every file written are identical to `v0.9.28` for `tpcb 10000` and `bench-ops` 1,000, 4,000 and 32,000. The server sized its arrays for 64 pages at start-up already.

### Cost
CLI image `563,085` octets (`−8`); the server image is unchanged.

### Known limits
- **Wall time did not change measurably.** `4.6M` VM instructions take well under `1 ms` natively (about `0.13 ns` each). The rest of the embedded TPC-B's gap to `v0.9.22` (about `15 ms` per run: `tpcb 1` `35.7` against `20.4 ms`, median of 15 runs at load 4–6) is its final checkpoint writing `64` page files instead of `8`. A measuring build that skips the writes of pages 8–63 runs `tpcb 1` in `19.1 ms`, so each of those page files costs about `0.30 ms` on this host. KoshaDB's own work for the `56` pages is about `0.8 ms` in all; the rest is the file write. The Sassembly runtime takes about `0.19 ms` for one small file write here, and a plain open, write and close of the same file takes about `0.11 ms` (measured from Perl). The TPS figures of `tpcb` mostly time this fixed part, not the transactions. *(Corrected after release: this entry first gave `0.38 ms` per page file, from two checkpoints timed under different load.)*

### Tests
- **`tests/groups/sessions2.sh`, case (a):** transaction A commits when the test releases it, not after a fixed 3 s sleep. On a loaded machine (load average 22–48, a psql call taking 1.3–1.6 s instead of 0.7 s) the sleep ran out before the check that A's row was not yet visible, and the check failed on `v0.9.28` (3 runs of 4) as on this release. Cases (b) to (f), where the other session waits in the foreground, keep fixed times, now 2.5–3× longer (6–10 s); the group takes about 30 s longer. Under that load the group then passed 2 runs of 2.

### Verification
- The full suite passes (`ALL 76`).

---

## [v0.9.28] — The Index Sort on 64 Pages

Workloads B and C of `make bench` took twice as long on `v0.9.27` as on `v0.9.10` (B `16.0` → `31.0 ms`, C `26.0` → `44.0 ms`). Timing the engine of every tag from `v0.9.10` on (each run from an empty directory, as `tests/bench.sh` does) puts the whole step at `v0.9.23`, which made the CLI place rows on page `id mod 64`. Two things came with it: the index sort became slow on that layout (fixed here), and a fresh table is `64` small files instead of `8` (not changed).

### Fixed
- **The CLI's index sort uses Knuth's gaps** (`src/btree.t1`, `सूचीक्रमः`): 1, 4, 13, 40, … instead of N/2, N/4, …. The halving gaps compare only elements an even distance apart until the last pass. The index is built page by page, and with rows spread by `id mod 64` the keys arrive as 64 interleaved runs, which that sequence handles badly. VM instructions for `bench-ops N` on an empty directory:

| `N` | `v0.9.22` | `v0.9.27` | `v0.9.28` |
|---:|---:|---:|---:|
| 1,000 | `25.6M` | `31.2M` | `30.6M` |
| 4,000 | `96.5M` | `139.7M` | `96.2M` |
| 16,000 | `430.7M` | `586.5M` | `348.8M` |
| 32,000 | `1,139M` | `1,312M` | `710M` |

  The output and every file written are identical to `v0.9.27` at 1,000, 4,000 and 32,000 rows. Every CLI command that builds the index gains; the server does not use this sort.
- **Equal keys are ordered by page and slot.** The CLI does not refuse a duplicate id, and the order of two rows with the same key was whatever the sort's gaps left, so `find` could return either. It now returns the row stored first.

### Changed
- **`BENCHMARKS.md` section 1.1: every tier re-run on `v0.9.28`** (`2026-12-15`, 3 runs each, medians). Against PostgreSQL `17.12`: Workload A `9.5` / `23.5 ms`, B `29.0` / `41.0`, C `37.0` / `46.0`, `Q1–Q5` `18.0` / `36.0` end to end (`8.0` / `17.50` compute), `Q6` `8.0` / `23.0`, vector `18.0` / `58.98` compute, graph `23.0` / `3,224.54`. The `v0.9.10` report stays below it.
- `docs/reference.md`: the line count of `src/btree.t1` (`847`) and the total (`45,615`; the codebase heading said `45,484`).

### Cost (measured `2026-12-15`)
Workloads B and C, medians of 3 × 10 runs: `v0.9.10` `16.0` / `26.0 ms`, `v0.9.27` `31.0` / `44.0 ms`, `v0.9.28` `29.0` / `37.0 ms`. CLI image `563,093` octets (`+464`); the server image is unchanged.

### Known limits
- **A fresh small table is `64` page files.** A table of `1,000` rows loaded from empty writes `64` files of about 660 octets instead of `8` of 5,040. On this host creating a small file costs about `0.15 ms` and deleting one about `0.06 ms` (measured outside KoshaDB), about `12 ms` per run of Workload B including the benchmark's own `rm -rf` between runs. This is the cost of the `v0.9.21` layout, under which a commit rewrites about 1/64 of the table; it is not changed here.
- The embedded TPC-B (`tpcb`) is slower and larger than in `v0.9.10` (`3.33M` against `5.0M TPS` sustained, `13.58` against `5.31–5.62 MB` peak RSS). Not looked into; the 64-page layout is the likely cause.
- The live wire sessions cost about `14–20%` more VM instructions than in `v0.9.10`; not profiled.

### Tests
- `tests/groups/limits.sh` (step 1f): key 201 is in that table twice, the row `bench-ops` wrote (`13015`) and the row `crash-sim` recovered (`99000`); `find 201` now expects the row stored first. `v0.9.27` returned the other one.

### Verification
- The full suite passes (`ALL 76`). One earlier run stopped in group `crash2` (Test 46) without a message; it did not happen again in 8 runs of that group alone, 4 on this build and 4 on `v0.9.27`, nor in the next full run.

---

## [v0.9.27] — The Statement an Execute Runs

`kosha-front --sessions` classified an extended-protocol request by the statements its Binds named. The server does not work that way: it keeps one current statement, the one the next Execute runs, with the values of the last Bind, whatever the portal names. A Parse makes its text the current statement; a Bind or a Describe of a named statement makes that one current. So a request could run an `UPDATE` that none of its Binds named, in a turn shared with readers or in no turn at all, and the other sessions kept reading the old value. Seven such forms were found and checked; six of them failed on `v0.9.26`.

### Fixed
- **A request is classified by what its Executes run** (`scripts/kosha-front`, `note_message`). The front end keeps a copy of the server's state for each session: the class of the current statement and the values of the last Bind. Each message updates it as the server would:
  - a Parse makes its text current (and files it under its name);
  - a Bind of a named statement, or a Describe of one, makes that statement current; the unnamed name leaves the current one;
  - a Close of a named statement makes it "other";
  - an Execute runs the current statement, its `$n` replaced by the value of the last Bind.
- **A request that only runs an earlier portal** (Execute and Sync, no Bind) needed no turn at all; it now takes the turn its statement needs.
- **A batch that ends in a Flush** is still "other", but its Parses are now noted: a statement Parsed again in such a batch kept its earlier class.
- **Names are cut to 31 octets, as the server cuts them:** two names that share their first 31 octets are one statement.
- **After an error**, the current statement and the bound values are unknown too: a Parse the server skips still makes its text current (`v0.9.26` held the Parsed names as "other").
- A request with Binds but no Execute runs nothing and now needs no turn (it took the turn of the statements it Bound).

### Cost (measured `2026-12-13`)
`pgbench` through `kosha-front --sessions 8 --durable off`, simple, extended and prepared protocol, 1 and 8 clients, 3 rounds: every median within `3.4%` of `v0.9.26`, inside the spread of the runs (see BENCHMARKS.md). The front end notes each message as it did each Parse.

### Known limits
- The server's way differs from PostgreSQL's: PostgreSQL keeps each portal apart and drops them at the end of a transaction, and an Execute runs its own portal. A client that relies on two open portals at once gets the last one Bound. The front end now follows the server; changing the server is left for later.

### Tests
- New group `c27_current` (Test 76), `tools/sessions/current_check.py` (new). Each case writes a row; session B, which read the row before, must read the new value:
  1. `P s UPDATE`, `B "p" s`, Sync; then `E "p"`, Sync;
  2. the same inside `BEGIN .. COMMIT`;
  3. `P s SELECT`, Sync; `P s UPDATE`, Flush, Sync; then `B s`, `E`, Sync;
  4. `P g SELECT`, `B g`, `P s UPDATE`, `E`, Sync;
  5. `P s UPDATE`, Sync; then `P g SELECT`, `B g`, `D S s`, `E`, Sync;
  6. `P g SELECT`, `B g`, `P s UPDATE`, Sync; then `E`, Sync;
  7. two names that share their first 31 octets, a `SELECT` and an `UPDATE`; then a Bind of the first.
  On `v0.9.26` cases 1 and 3–7 fail (case 2 passes because `COMMIT` takes the turn alone).
- `tools/sessions/batch_error_check.py` can be imported by other checks.

### Verification
- The full suite passes (`ALL 76`).

---

## [v0.9.26] — Prepared Statements After an Error

`kosha-front --sessions` decides each request's turn from the statements it names. For a Bind it uses what the statement's name was last Parsed as. After an error the server skips every message up to the Sync, a Parse too, so the name keeps what it named before. The front end noted such a Parse anyway. A client that prepared `s` as an `UPDATE`, then in one batch ran a statement that failed and Parsed `s` again as a `SELECT`, then Bound `s`, had its `UPDATE` run in a turn shared with readers. The other sessions were not brought up to date and kept reading the old value. This was so in every release with `--sessions`.

### Fixed
- **A name Parsed in a request that drew an error is held as "other"** (the turn alone, table `t` locked) until it is Parsed again (`scripts/kosha-front`). The front end keeps the names each request Parses until its ReadyForQuery; if an ErrorResponse came before it, those names are marked. This also covers a transaction that holds the turn alone, whose messages pass straight through.
- **A request's Parses are all noted.** The front end stopped reading a batch at a Bind whose key it could not read (NULL, not an integer, binary) and so did not note the Parses after it. The server refuses each of those Binds with an error, so it skips those Parses too, and the rule above now holds such names as "other".
- **A request stopped while it waits for its turn** (cancel, `statement_timeout`) was never sent, but its Parses had been noted: those names are held as "other" too.

### Cost (measured `2026-12-13`)
`pgbench` through `kosha-front --sessions 8 --durable off`, simple and extended protocol, 1 and 8 clients: no run of `v0.9.26` was slower than `v0.9.25` beyond the spread of the runs (see BENCHMARKS.md). Each request now keeps a short list of the names it Parses.

### Tests
- New group `b26_batch` (Test 75), `tools/sessions/batch_error_check.py` (new):
  1. `s` prepared as an `UPDATE`, re-Parsed as a `SELECT` after an error, then Bound: the row changes and another session reads the new value;
  2. the same inside a transaction that holds the turn alone, then `ROLLBACK`;
  3. a Parse of `s` after a Bind with a NULL key, which the server refuses: the Parse is skipped and `s` is still the `SELECT`.
  On `v0.9.25` cases 1 and 2 fail (the other session reads the old value).

### Verification
- The full suite passes (`ALL 75`).

---

## [v0.9.25] — Commits Leave Their Journal (`--durable off`)

Under `kosha-front --sessions`, every commit wrote its journal `कोषदैनिकी`, then the files it names, then emptied the journal again: three file writes for a one-page `UPDATE`. The emptying was there so that the front end could take a full journal as the sign of a commit stopped half-way. With `--durable off` the journal is now left on disk, and the front end tells a stopped commit from the server process that ended while it held the write turn.

### Changed
- **The server leaves the journal after a commit** when the front end runs it with `--durable off` (`src/pgwire.t1` `कोषरक्षणम्`). A commit now writes the journal and the files it names: two writes for a one-page `UPDATE`. The server's time in journal file calls per one-row `UPDATE` fell from about `178 µs` to `95 µs` (200 traced updates).
- **A left journal never undoes a later write.** A journal is finished again whenever a process finds it whole: at the login of a new session and at a full reload. A write that does not go through a journal (a row of a small dynamic table outside a transaction) would then be undone by an older journal of another process. So:
  - the front end sets flag `65536` in its `r` message when the last write turn left a journal (`TURN_JOURNAL_LEFT`);
  - a server process that holds the turn alone then empties the journal before its first write outside a journal (`src/security.t1` `दैनिकीशेषनिर्धारणम्`, `दैनिकीसहभागनिर्धारणम्`);
  - when no `r` message is sent, nobody else has written since this process did, and it knows the journal's state itself.
- **A stopped commit is found from the process, not from the journal.** When a server process ends with a status other than 0 while it holds the write turn, the front end makes every session read everything again (as a full journal did before); the first process that then holds the turn alone finishes the journal. The stats file has a new counter, `stopped_writes`.
- **`--durable fsync` and `full` are unchanged:** the journal is still emptied after each commit, between the flushes.
- Server image `1,017,352` → `1,017,520` octets (about `3,180` octets of room left). CLI image `+8` octets.

### Cost (measured `2026-12-13`)
`pgbench` through `kosha-front --sessions 8 --durable off`, one 64-page directory of 1,000 rows, 3 rounds, medians:

| TPS | `v0.9.24` | `v0.9.25` | Change |
|---|---:|---:|---:|
| `upd`, 1 client | `903` | `1,002` | `+11.0%` |
| `upd`, 8 clients | `653` | `689` | `+5.5%` |
| `txn`, 1 client | `317` | `330` | `+4.1%` |
| `txn`, 8 clients | `419` | `435` | `+4.0%` |
| `sel`, 1 / 8 clients | `2,710` / `6,521` | `2,656` / `6,628` | no change (reads do not touch the journal) |

### Known limits
- A server process still empties the journal once, before the first write of the WAL file `कोषअग्रलेखः` after its first commit.
- Each session's server process writes one line of its event log (`pg.<n>.log`, which `yantra-run --listen` needs) per statement it receives: one more file write per statement.
- The page-40 rewrite at login noted in `v0.9.24` is now explained: the base directory's last commit, made by a server without the front end, left a one-page journal, which each new session's process finished once at its login. With `--durable off` every new session's process now finishes the left journal once at its login, rewriting that commit's files with the same content.
- A full reload in a turn shared with other readers reads through a whole journal, and the process keeps doing so at each turn it is told to reload in until it holds the turn alone.

### Tests
- New group `j25_journal` (Test 74):
  - an `UPDATE` leaves a whole journal under `--durable off` and an emptied one under `--durable fsync`;
  - `tools/sessions/journal_check.py` (new): session A commits a transaction that changes table `t` and a dynamic table (its journal is left); session B sets that dynamic-table row outside a transaction; a new session must read B's value. Without flag `65536` the check fails (30 of 30 reads wrong);
  - `tools/crash/sweep_sessions.py --durable off` (new option): a session's server process ended at points inside its `COMMIT`; the session connected throughout and a new server see the same state, all of the commit or none. A full sweep by hand (37 stop points) had 0 failures.
- The existing session crash sweep (`crash2`) runs under the front end's default `--durable fsync`, so it did not cover a left journal.

### Verification
- The full suite passes (`ALL 74`).

---

## [v0.9.24] — The Front End Trusts the Server's Write Report

A time breakdown of a one-row `UPDATE` at one client (1.50 ms in `v0.9.23`) showed that the largest single part, `0.39 ms`, was `kosha-front` looking at the data files after each write turn. It listed all of them and read and checksummed every file written in the last 10 ms. The server already reports which pages of table `t` it wrote; the front end now uses that report.

### Changed
- **After a write turn, the changed pages of table `t` come from the server's `w` report** (`scripts/kosha-front`, `Stores.look_reported`).
  - The front end still looks at the data directory itself, the commit journal, the other stores' files (manifest, dynamic tables, vectors, graph, text, roles) and the reported pages' own files, by name.
  - It falls back to looking at every file, as before, when:
    - the directory changed since the last full look, or changed in the last 10 ms (a file made or removed, including the front end's own logs and stats file);
    - the journal was left full (a commit stopped half-way);
    - the turn was a login (no report is asked for yet) or began by reading everything again;
    - no report was asked for (`--serial-transactions` or `--exclusive-reads` with one client).
  - The server writes files in place (its machine has no rename), so an unchanged directory means no file was made or removed.
  - Server image unchanged.
- **`--full-looks`** (hidden) keeps the old way, for tests and measurement.
- The stats file has a new counter, `light_looks`.

### Where the time went (measured `2026-12-13`, `v0.9.23`, one client, one-row `UPDATE`, 1.50 ms)

| Part | ms |
|---|---:|
| front end: look at the data files after a write | `0.39` |
| front end: relaying, about 19 socket reads per transaction | `0.16` |
| server: VM code (about 150K VM instructions) | `0.35` |
| server: file writes (page, `कोषअग्रलेखः`, `कोषदैनिकी`) | `0.29` |
| server: socket output, one system call per octet | `0.20` |
| `pgbench`, kernel, loopback | `0.11` |

### Cost (measured `2026-12-13`)
`pgbench` through `kosha-front --sessions 8 --durable off`, one 64-page directory of 1,000 rows, 3 rounds, medians:

| TPS | `--full-looks` | `v0.9.24` | Change |
|---|---:|---:|---:|
| `upd`, 1 client | `716` | `918` | `+28.2%` |
| `upd`, 8 clients | `544` | `642` | `+18.0%` |
| `txn`, 1 client | `298` | `320` | `+7.5%` |
| `txn`, 8 clients | `372` | `423` | `+13.7%` |
| `sel`, 1 / 8 clients | `2,694` / `6,594` | `2,706` / `6,719` | no change |

### Known limits
- One-row `UPDATE`s are still slower at 8 clients than at one.
- The rest of the 1.5 ms is in the server: socket output costs one system call per octet, which only the Sassembly runtime can change; three files are written per commit, even with `--durable off`.
- A login rewrites one page file with the same content (seen on page 40 of the test directory); not explained yet. It costs nothing at login, since that turn looks at every file anyway.
- `--durable fsync` and `full` were not measured again.

### Tests
- New group `l24_look` (Test 73):
  - `tools/sessions/look_check.py` (new): two sessions; one writes, the other reads at its next statement. The same row updated 30 times each way, a row on each of the 64 pages, a dynamic table made and filled row by row, deletes and `DROP TABLE`. It passes with the new look (which was used) and with `--full-looks`.
  - `stale_check.py` with 8 sessions reads nothing stale; `pgbench` `UPDATE`s from 4 clients keep the sum exact, and more than 90% of their write turns take the new look.
  - Two deliberately broken versions of the new look (reported pages ignored; other stores' files not looked at) each fail `look_check`.

### Verification
- The full suite passes (`ALL 73`).

---

## [v0.9.23] — The CLI Places Rows by `id mod 64`

Since `v0.9.21` the server has placed rows of table `t` on page `id mod 64`, but the CLI still used `id mod 8`. The CLI now uses the same 64 pages. Work on this found three server problems with tables whose rows are all on pages 8–63; they are fixed here.

### Changed
- **The CLI places a new row on page `id mod 64`** (`src/kosha.t1`, `पृष्ठचयनम्`), or on the next page with room (512 rows). Pages are created as they are needed. A new directory holds rows 101–103 on pages 37–39.
- **The CLI reads a page file faster** (`पृष्ठपठनम्`). It used to zero its 20,600-octet buffer one octet at a time before each file, about `0.6M` VM instructions per file whatever its size; one assignment now does it.
- **The server skips pages that cannot hold a short range** (`src/pgwire.t1`, `पंक्तिआवश्यकता`). For a `BETWEEN` of fewer than 64 keys, a page is loaded only if its key-mod-64 mask in the page summary meets the range. Rows spread by `id mod 64` give every page nearly the full key range, so the smallest/largest test alone loaded all pages.
- **A table under 1,024 rows gets no page-summary file** (`सारलेखनम्`). Before, any row on pages 8–63 caused one.
- **Errors about pages 8–63 name the file** (`src/security.t1`, `गुप्तदोषः`): page 42 is shown as `कोषपृष्ठम्४२` instead of a raw octet (`कोषपृष्ठम्*`). The name on disk and in the encryption is unchanged.
- Server image `1,017,352` octets (`+792`). About `3.3K` octets of room are left. CLI image `562,621` octets (`+176`).

### Fixed
- **An open transaction could fail with `40001` when another session committed** to a table with no rows on pages 0–7 (`सूचीनवीकरणम्`). A home-page bitmap of 0 was read in its old meaning, "all eight pages", and the server reloaded everything. This was present since `v0.9.21` for tables the server filled from empty: 2 failures in 6 trials on `v0.9.22`, 0 in 8 now.

### Cost (measured `2026-12-13`)
VM instructions per CLI command on a directory of 1,000 rows:

| Command | `v0.9.22` | `v0.9.23` |
|---|---:|---:|
| `find`, 64 pages | `60.5M` | `19.6M` |
| `find`, 8 pages | `21.0M` | `15.9M` |
| `insert` / `update` | `34–35M` (8 pages) | `30–32M` |

Server, `BETWEEN 4990 AND 5010` on 6,000 rows: `21.25M` → `7.7M`.

### Known limits
- **Directories written by an older CLI keep their layout.** Their rows move only when the server updates them (`v0.9.22`).
- A range of 64 or more keys still loads every page of a 64-page table.
- In a table whose rows are all on pages 8–63, the first commit that brings a page 0–7 into use still reloads everything; a transaction open at that moment that has written may get `40001` once.
- The `40001` fix has no deterministic test; the failure depends on timing.
- `tde-status` prints pages 8–63 with ASCII digits (`कोषपृष्ठम्62`), unlike the error messages.
- `pgbench` TPS and the `--durable` modes were not measured again.

### Tests
- Tests that assumed the 8-page CLI layout now expect the 64-page one: Test 30, `bench-ops`, `b10_correct`, `verify3`, `limits` (manifest format 2, 8,248 octets), `tde`, `tde2`, `durable3`.
- Tests of old directories use new fixtures made by the `v0.9.22` CLI (`tests/fixtures/rows8_*_v0922.tgz`, 71 KB): `m22_move`, `lazy2`, `sessions3`, `a10_sessions`, and the old-layout part of Test 30.
- `tools/crash/legacy_journal.py` reads page names 8–63.

### Verification
- The full suite passes (`ALL 72`).

---

## [v0.9.22] — Existing Rows Move to 64 Pages

`v0.9.21` placed new rows of table `t` on 64 pages, but rows of older directories stayed on pages 0–7, where each commit rewrites an eighth of the table. The server now moves such a row to its 64-page place the first time it updates it.

### Changed
- **An `UPDATE` through the server moves a row that is not on page `id mod 64` to that page** (`src/pgwire.t1`, `पंक्तिगृहगमनम्`), if the page has room (512 rows).
  - It is called from the four `UPDATE` paths of table `t`, after the row is changed.
  - Under lazy loading the target page is loaded first.
  - Other sessions are told of the move as a delete from the old page and an insert on the new one (row-change records 3 and 1), so their copies stay right.
  - Both pages are written in the same commit. The file format does not change: page files list their own rows, and the CLI finds a moved row on its new page.
- Server image `1,016,560` octets (`+1,728`). About `4.1K` octets of room are left.

### Cost (measured `2026-12-12`)
VM instructions per statement, direct connection, a CLI-filled directory (rows on page `id mod 8`):

| Statement | `v0.9.21` | `v0.9.22` |
|---|---:|---:|
| first `UPDATE` of an old row (it moves) | `480K` | `706K` |
| later `UPDATE`s of that row | `483K` | `90K` |

After every row has been updated once, `pgbench` through `kosha-front --sessions 8 --durable off` runs `upd` at `654` TPS (1 client) and `512` (8 clients), the same as a directory filled by `v0.9.21`.

### Known limits
- **Only rows that are updated move.** Rows that are only read or never touched stay on pages 0–7.
- The CLI's own inserts still use `id mod 8`.
- **A small table gets a page-summary file once a row is on pages 8–63.** That rule dates from when such pages meant more than 4,096 rows. `v0.9.21` already does this for small tables its server fills; now a CLI-filled table does too, after its first moved row.
- The commit that moves a row writes two pages and the manifest, so under `--durable full` it is journaled and takes two flushes instead of one.
- `--durable fsync` and `full` TPS were not measured again.

### Tests
- New group `m22_move` (Test 72):
  - In a CLI-filled directory, `UPDATE`s through the server move rows 201 and 250 to pages 9 and 58. The CLI finds them there with the new values, the old page is one row (40 octets) smaller and the row count is unchanged.
  - 4 `pgbench` clients under `kosha-front --sessions 4` keep the sum exact while rows move (3,523 transactions, sum `+3,523`), and pages 0–7 shrink.
- `lazy2`: the check that a small table gets no summary file updates id 64, which is on page 0 under both placements.
- `tools/crash/sweep_pg.py`, `single-file` scenario: row 102 is moved by the preparing statement, so the stopped commit still changes one file.
- `d14_durable`: row 102 is moved before the 160 counted commits. The limit is 162 flushes: two for the moving commit and at most one for each of the others.

### Verification
- The full suite passes (`ALL 72`).
- 8 sessions on a CLI-filled directory of 1,000 rows: `upd` 5,400 transactions, sum `+5,400`; `txn` 3,759 transactions, sum unchanged; 0 failed.

---

## [v0.9.21] — Smaller Pages for Commits: Table `t` on 64 Pages; the Front End Measures the File Clock

A commit rewrites the page that holds a changed row, and until this release table `t` was kept on 8 pages, so each page held an eighth of the table. The server now places new rows on 64 pages. The front end no longer reads again every file written in the last 2 seconds at every turn; it measures how fine the file clock is and uses a window of a few ticks. Together: about `1.6×` the TPS of `v0.9.20` for one-row `UPDATE`s and `1.6–1.8×` for transactions.

### Changed
- **The server places a new row of table `t` on page `id mod 64`, or the next page with room** (`src/pgwire.t1`, `पंक्तिस्थापनम्`). Up to `v0.9.20` it used page `id mod 8`, and pages 8–63 only once those were full.
  - The file format does not change. Every page file holds the rows that are on it, so `v0.9.20` and the CLI read directories this server writes, and this server reads old directories.
  - The CLI still places rows by `id mod 8`.
- **VM instructions per statement**, direct connection, table `t` with ids 1–1,000 (or 1–4,000) inserted through the server:

| Statement | `v0.9.20` | `v0.9.21` |
|---|---:|---:|
| one-row `UPDATE`, 1,000 rows | `483K` | `136K` (`3.6×` fewer) |
| one-row `UPDATE`, 4,000 rows | `1.90M` | `0.50M` (`3.8×` fewer) |
| one-row `INSERT`, 1,000 rows | `460K` | `115K` |
| point `SELECT`; `COUNT(*)` | `45K`; `130K` | the same |
| session start, 1,000 rows | `3.34M` | `4.12M` (`+0.78M`) |
| session start, 4,000 rows | `13.8M` | `14.6M` (`+0.71M`) |

- **`kosha-front` measures the file clock of the data directory at start** (`racy_window`).
  - It writes a probe file (`.front-clock.tmp`, removed again) for up to 0.3 s and reads its modification times back.
  - A file changed within 4 steps of that clock (at least 10 ms, plus the largest gap seen between a file time and the system clock) is still compared by content at the next look.
  - On a coarse clock (fewer than 4 different times, or a step of 1 s or more) the window stays 2 s, as before.
  - On the test machine (APFS) the steps are 4–15 µs and the window is 10 ms. The start log says which: `files changed in the last 10 ms are compared by content at the next look (file clock fine)`.
  - Up to `v0.9.20` every file changed in the last 2 s was opened, read and checksummed at every look. With 64 page files written in turn this was most of the cost of a one-row commit. Measured with `sample`: the front end spent 3× as long in `open`, and the 64-page server alone ran one-row `UPDATE`s at `378` TPS against `430` for `v0.9.20`.
- `.gitattributes`: the scripts under `tools/` (test, crash-sweep and code generators, Python) are left out of GitHub's language statistics. `scripts/kosha-front` still counts.
- Server image `1,014,832` octets (`−216`).

### Cost (measured `2026-12-12`)
`pgbench -n -T 10`, 3 rounds, `v0.9.20` and `v0.9.21` (each with its own server and front end) taking turns, through `kosha-front --sessions 8 --durable off`. Table `t` held ids 1–1,000, inserted through that version's server; every run checked `UPDATE 1`. Load average 5–6.

| TPS | `v0.9.20` | `v0.9.21` | Change |
|---|---:|---:|---:|
| `upd`, 1 client | `415` (`412–427`) | `653` (`602–655`) | `+57%` |
| `upd`, 8 clients | `355` (`334–355`) | `500` (`478–514`) | `+41%` |
| `txn`, 1 client | `169` (`166–174`) | `269` (`257–276`) | `+59%` |
| `txn`, 8 clients | `195` (`193–200`) | `346` (`335–348`) | `+77%` |

The ranges do not overlap. `--durable fsync` and `full` were not measured again. A commit still writes one page file, so the number of flushes is the same.

### Known limits
- **Existing directories keep their rows where they are.** Rows on pages 0–7 stay there, and `UPDATE`s of them cost what they did in `v0.9.20`. Only rows inserted by this server are spread over 64 pages. Moving old rows needs a pass that moves row versions, row-change lists and checksums between pages; it is not written.
- **A session start costs about `0.75M` more instructions**, because 64 page files are looked at instead of 8. Under the front end a server process pays it once. A direct connection pays it at every connection (about 2 ms).
- The CLI's own inserts still use `id mod 8`.

### Tests
- Test 30 and the `tde` group expected a row inserted by the server on page 11 or 8. It is now on page 25 (7001 mod 64) or 9 (5001 mod 64).
- In `verify3` and `b10_correct` an `INSERT` of a new id no longer needs the damaged page 11, so it is written. The statements are now an `UPDATE` of id 5999 and an `INSERT` of id 5999, which must read page 11. The checks that a damaged page sends nothing and writes nothing are unchanged.
- The `sessions` group checks the new start line and that the probe file is gone.

### Verification
- The full suite passes (`ALL 71`).
- The `v0.9.20` server reads and updates a directory of 1,000 rows written by this server: the same `COUNT(*)` and `SUM`, and rows on pages 39 and 52 found and updated.

---

## [v0.9.20] — Room in the Server Image: Short Names for Globals Other Modules Name Qualified

`v0.9.19` left the globals that another module names as `मण्डलॱनाम` with their long names. This release renames them as well, in the global's own module and in every qualified use. The sources keep their names and the image does not change.

### Changed
- **`tools/build/shake --short-names` renames a global's qualified uses with it.** In every module, a word `<module>ॱ<name>` that names the renamed global becomes `<module>ॱ<short name>`.
- A qualified use no longer keeps a global's long name. A global keeps its name only when:
  - another module uses the same word bare;
  - the word is spelled like a language word;
  - the short name would not be shorter.
- A qualified word whose module part names another module (`अष्टकॱमुद्रणम्`, for example) is not changed.
- The globals of all modules are renamed before any copy is written, because the short name of a global can appear in another module's copy.
- For the server: 539 globals renamed (462 in `v0.9.19`); 547 routines and 1,201 parameters/locals as before.
- `build/shake.elf` is rebuilt (`73,784` octets).

### Room in the image (measured `2026-12-12`, filler statements in the server's entry routine until status `1024`)

| Build copies | Largest image built | First refused at about |
|---|---:|---:|
| `v0.9.18` | `1,018,152` | `1,018,250` |
| `v0.9.19` | `1,019,952` | `1,020,000` |
| `v0.9.20` | `1,020,656` | `1,020,736` |

That is about `700` octets more than `v0.9.19`. The server image is `1,015,048` octets, so about `5.6K` octets of room remain.

### Known limits
- **Three public globals keep their names** because other modules use the same word bare:
  - `अधिकारकोषःॱभूमिकाविभागः` (also used in `सुरक्षा`);
  - `गतिकपृच्छाॱपरिवर्तितम्` (a word in four modules);
  - `गतिकपृच्छाॱफलगणः` (also a global of `सदिशकोषः`).
- New global names are 4 letters (12 octets).

### Verification
- `build/kosha_pg.elf` and `build/kosha_t1.elf` are the same octets as in `v0.9.19`.
- In the server's build copies, every qualified use of a global from the input modules has a short name except the three above.
- The full suite passes (`ALL 71`).

---

## [v0.9.19] — Room in the Server Image: Short Names for Globals in the Build Copies

The next changes to commits (smaller pages, or a journal that commits append to) need room in the server image. `sassembly-build` counts the names it keeps as well as the code. This release gives globals short names in the copies the server is built from, as `v0.9.11` did for routines, parameters and locals. The sources keep their names and the image does not change.

### Changed
- **`tools/build/shake --short-names` also renames module-level globals** (`चरः NAME` and `सार्वजनिक चरः NAME`) in the build copies, when:
  - no other module uses the name, bare or as `मण्डलॱनाम`. A qualified use blocks the rename even from the global's own module;
  - the name is not spelled like a language word;
  - the new name is shorter.
- New names are `षग` or `षघ` and two letters. They are checked against every word of the input, so no new name is spelled like an existing word. As before, quoted text (`उक्तम् … इति`) and comments are not changed.
- For the server: 462 globals renamed; 547 routines and 1,201 parameters/locals as before. The build step's message ends with `, N globals`.
- `build/shake.elf` is rebuilt (`73,648` octets).

### Room in the image (measured `2026-12-12`)
Filler statements were added to the server's entry routine until `sassembly-build` refused the image (status `1024`).

| Build copies | Largest image built | First refused at about |
|---|---:|---:|
| `v0.9.18` (routines, parameters, locals) | `1,018,152` | `1,018,250` |
| `v0.9.19` (and globals) | `1,019,952` | `1,020,000` |

That is about `1.8K` octets more. The `v0.9.18` notes estimated `3K`, and that estimate was wrong. The server image is `1,015,048` octets, so about `4.9K` octets of room remain (about `3.1K` before).

### Known limits
- **The 82 public globals that other modules name qualified keep their names** (about `2.4K` octets of names). Shortening them needs the same rename in every module that names them.
- New global names are 4 letters (12 octets). Shorter names would free a little more.

### Verification
- `build/kosha_pg.elf` and `build/kosha_t1.elf` are the same octets as in `v0.9.18`.
- Test 68 (`s11_names`) also requires that globals were renamed. It builds the CLI image with and without short names and checks that the two are the same octets.
- The full suite passes (`ALL 71`).

---

## [v0.9.18] — What a Commit Costs, Measured; One Pass over the Table per Page Write

A profile of one-row writes found where the time goes. This release removes one of the two passes over table `t` that every page write made, and records what was measured and what was tried and not adopted. The page files are the same octets as before; only the server image changes (`1,015,048` octets, `+152`). The CLI image is unchanged.

### Measured (`2026-12-12`, 1,000-row table `t`, one client, `--durable off`)
- **A one-row `UPDATE` took `2.63 ms`:** the server's VM `1.37 ms` interpreting, `0.33 ms` in file system calls (mostly `open` and `close`), `0.1 ms` sending, and `0.8 ms` waiting for the next message (the round trip through `kosha-front` and the client); the front end used `0.44 ms` of CPU.
- **A commit costs about 485 VM instructions per row of table `t`, whatever it changed.** The table is spread over 8 page files, and a commit rewrites the whole page that holds a changed row and computes its CRC-32C (about `56` instructions per octet). One-row `UPDATE`, `INSERT` and `DELETE` each cost about `530K` instructions on 1,000 rows and `2.1M` on 4,000 rows; ten `UPDATE`s in one transaction cost about the same as one. Writing the file itself is cheap.
- **Finding a row by `id` scans the table:** about `36` instructions per row on the `SELECT * … WHERE id = n` and `UPDATE` paths, about `130` on the general `SELECT` path (`SELECT val1 FROM t WHERE id = n`: `150K` on 1,000 rows).
- **`ROLLBACK` reads the whole store again** (`3.25M` instructions on 1,000 rows).
- The number of past transactions does not matter: a 1,000-row table filled in one transaction costs the same as one filled in 1,000.

### Changed
- **A page write finds the rows of its page in one pass over the row arrays instead of two** (`src/pgwire.t1`, the page writer). VM instructions per one-row write: `530K` → `483K` on 1,000 rows, `2.09M` → `1.90M` on 4,000 (`−9%`).

### Cost (measured `2026-12-12`)
`pgbench -n -T 10`, 3 rounds, `v0.9.17` and `v0.9.18` servers taking turns, through `kosha-front --sessions 8 --durable off` on table `t` with ids 1–1,000 (every run checked `UPDATE 1`); load average `5.4–7.1`. Medians, range in brackets:

| TPS | `v0.9.17` | `v0.9.18` | Change |
|---|---:|---:|---:|
| `upd`, 1 client | `406` (`390–407`) | `421` (`395–442`) | `+3.6%` |
| `upd`, 8 clients | `338` (`335–342`) | `344` (`339–358`) | `+1.8%` |
| `txn`, 1 client | `160` (`160–169`) | `168` (`166–176`) | `+4.8%` |
| `txn`, 8 clients | `189` (`178–193`) | `196` (`194–201`) | `+3.7%` |

The `upd` ranges overlap; the `txn` gain is outside the spread of the runs.

### Tried and not adopted
- **A faster CRC-32C for page writes.** Measured costs in the VM: a call about `30` instructions, a read from a table about `25`, an inline XOR about `5`. Four octets per step through calls cost more than the octet loop (`553K` instructions per write); taking the CRC from the values as they are written saved `1%` in a loop (`+920` octets of image) and did not fit in the image unrolled (status `1024`).

### Known limits
- **Commits cost in proportion to the table, not to the change.** Fewer octets per commit needs smaller pages (the overflow pages 8–63 used from the start, a change of the file layout) or a journal that commits append to with pages written later. Both need room in the server image: an image of `1,017,072` octets still built, and the exact limit is not known (status `1024` above it); the global-name renaming that would free about `3K` comes first (`v0.9.19`: it freed about `1.8K`, and the limit was measured at about `1,018,200` octets before it).
- The front end makes `open` calls on every commit even with `--durable off`; not yet looked at.

### Verification
- The page files written by the `v0.9.17` and `v0.9.18` servers for the same statements (`UPDATE`, `INSERT`, `DELETE`, a multi-statement transaction) are identical on tables of 3, 250, 1,000 and 4,000 rows, and the `v0.9.17` server reads the new pages. The full suite passes (`ALL 71`).

---

## [v0.9.17] — Column Types the Server Would Not Keep, Refused in the Front End (`kosha-front --sessions`)

**Earlier releases accepted column types they did not keep as declared, without an error.** The server reads a column type by its first one or two letters and keeps no size or precision. Measured on `v0.9.16`: `SMALLINT` stored `99999` and `INTEGER` stored `3000000000` (both are kept as `BIGINT`); `VARCHAR(3)` and `CHAR(3)` stored `'abcdef'`, and `CHAR` was not padded; `NUMERIC(4,1)` stored `12345.67` (shown as `12345.6700`); `REAL` and `DOUBLE PRECISION` rounded `1.23456789` to `1.2346`; `DATE`, `TIME` and `TIMESTAMPTZ` were stored as `TIMESTAMP`; `INTERVAL` and `INET` as integers; `SERIAL` generated no values; any other name became `TEXT`. `CREATE TABLE IF NOT EXISTS tc (…)` made a table named `if`; `CREATE TEMP TABLE` and `CREATE UNLOGGED TABLE` made nothing and answered `CREATE TABLE`; `CREATE TABLE … AS SELECT` made a table with no columns. Every `ALTER TABLE` other than `… DEPT <n>` (`ADD COLUMN`, `RENAME`, …) was answered `SET` and did nothing, and `ALTER INDEX`, `ALTER SEQUENCE`, `ALTER USER` and `ALTER ROLE … WITH PASSWORD` were answered `ALTER ROLE` and did nothing (the password was not changed). This release refuses these in `scripts/kosha-front` under `--sessions` only; **a direct connection to the server, the CLI and TLS pass-through sessions behave as before.** The server and CLI images are the same octets as in `v0.9.16`.

### Fixed
- **`CREATE TABLE` accepts only the types the server keeps as declared:** `BIGINT` / `INT8`, `INTEGER` / `INT` / `INT4` (kept as `BIGINT`, see Known limits), `BOOLEAN` / `BOOL`, `NUMERIC` / `DECIMAL` without a precision, `TEXT`, `VARCHAR` / `CHARACTER VARYING` without a length, `TIMESTAMP` without a precision, `UUID`, `JSONB` and `BYTEA`, and `DATE` and `JSON`, which are kept as `TIMESTAMP` and `JSONB` as without the front end (see Known limits). Any other column type is refused with `0A000`, and the message says why and which type to use (for example `column a: type SMALLINT is not supported: it would be stored as BIGINT without the range of a smallint; use BIGINT`).
- **`CREATE TABLE IF NOT EXISTS`, `CREATE TEMP | TEMPORARY | UNLOGGED TABLE`, `CREATE TABLE … AS` and `CREATE TABLE … (LIKE …)` are refused** (`0A000`).
- **Only the `ALTER` forms the server implements go through:** `ALTER TABLE <name> DEPT <n>`, `ALTER VECTOR | NODE <id> DEPT <n>`, `ALTER ROLE <name> LOCK | UNLOCK | PASSWORD '…'`. The rest are refused (`0A000`); the message shows only the first three words of the statement, so it never repeats a password.
- As for the statements of `v0.9.16`, a refusal inside a transaction fails it (`25P02` until it ends; `COMMIT` answers `ROLLBACK`), in simple and extended protocol and inside a string of several statements.

### Known limits
- Only under `kosha-front --sessions` (and `kosha-serve --front … --sessions N`); see above.
- **`INTEGER` / `INT` / `INT4` are still accepted and kept as `BIGINT`:** a value past the `integer` range is stored, and clients are told the column is `bigint` (OID 20). Refusing them would refuse almost every schema.
- **`NUMERIC` keeps four decimals and rounds** (`1.23456` is stored as `1.2346`) without an error; 14 digits before the point, past which it is an error. `BIGINT` allows 18 digits.
- **`DATE` is kept as `TIMESTAMP`:** a value is shown as `2026-01-01 00:00:00`, a time given with it is kept, and `WHERE d = '2026-01-01'` finds only the rows at midnight; clients are told the column is `timestamp`. **`JSON` is kept as `JSONB`,** and both keep the text as written (spacing and duplicate keys included; `->>` takes the last of duplicate keys); clients are told `jsonb`.
- `ALTER ROLE` of a role that does not exist and `ALTER TABLE <name> DEPT <n>` of a table that does not exist are still answered without doing anything. A quoted column name with a space is refused by the server ("constraint not supported").

### Verification
- Test 71 (`f16_front`) gains 42 checks (109 in all, 67 before): each refused type, `CREATE TABLE` form and `ALTER`, in simple and extended protocol and inside a transaction; that a refusal does not show a password; that every type on the list (`DATE` and `JSON` included) is accepted, with `NOT NULL`, `UNIQUE`, `PRIMARY KEY` and a table `PRIMARY KEY (…)`; that `ALTER TABLE … DEPT` and `ALTER ROLE … LOCK` still go through. The full suite passes (`ALL 71`).

---

## [v0.9.16] — Statements the Server Misread, Checked in the Front End; Cancel and `statement_timeout` (`kosha-front --sessions`)

**Earlier releases could silently roll back or commit an open transaction.** The server picks `BEGIN`, `COMMIT`, `ROLLBACK` and `ALTER` by the first letter of the statement (`B`, `C` not followed by `R`, `R`, `A`). Inside a transaction, `RESET`, `RELEASE`, `REINDEX` and `ROLLBACK TO SAVEPOINT` therefore rolled the whole transaction back, and `CHECKPOINT` committed it, each answered without an error. `ABORT` was answered `ALTER ROLE`; `END` and `START TRANSACTION` were refused. This release fixes it in `scripts/kosha-front` under `--sessions` only; **a direct connection to the server, the CLI and TLS pass-through sessions still behave as before.** The server and CLI images are the same octets as in `v0.9.15`.

### Fixed
- **Statements that start with A, B, C or R are checked before the server sees them.** `ABORT`, `END` (each with optional `WORK` / `TRANSACTION`) and `START TRANSACTION` are sent on as `ROLLBACK`, `COMMIT` and `BEGIN`. `RESET` is answered by the front end. `BEGIN` with options (`ISOLATION LEVEL`, `READ ONLY`, `DEFERRABLE`), `COMMIT` / `ROLLBACK AND CHAIN`, `ROLLBACK TO SAVEPOINT`, `RELEASE`, `CHECKPOINT`, `REINDEX` and any other such statement the server does not support are refused with `0A000`, in simple and extended protocol and inside a string of several statements.
- **A refused statement inside a transaction fails it, as in PostgreSQL.** Every later statement gets `25P02` until the transaction ends, and `COMMIT` (or `END`) then rolls it back and answers `ROLLBACK`.

### Added
- **`SHOW`, `current_setting()`, `version()`, `current_schema()`, `current_database()` and `now()` are answered by the front end** (simple and extended protocol, text and binary results). `SET` / `RESET` of the settings shown are kept per session; `SET client_encoding` to anything but `UTF8` is refused.
- **Login sends the `ParameterStatus` messages clients expect** (`server_encoding`, `client_encoding`, `DateStyle`, `TimeZone`, `IntervalStyle`, `integer_datetimes`, `standard_conforming_strings`, `application_name`; the server sends `server_version`) before the first `ReadyForQuery`, and a cancel key of the front end's own for each session (the server sent the same fixed key to every session).
- **Cancel requests and `statement_timeout` end a wait.** A statement waiting for a row lock another transaction holds, or for its turn, ends with `57014` ("canceling statement due to user request" or "… statement timeout"). `statement_timeout` is taken from `SET`, from the startup packet or from `options=-c statement_timeout=…`; a `SET` applies from the next statement.

### Known limits
- Only under `kosha-front --sessions` (and `kosha-serve --front … --sessions N`); see above.
- A statement already running in the server is not stopped by a cancel request or `statement_timeout`; only waits are.
- `SET` of a name the front end does not track is still sent to the server, which accepts any name without checking it. `client_encoding` in the startup packet is not checked. `pg_catalog` and `information_schema` are not offered.
- `RESET` in a string of several statements is refused.

### Verification
- New Test 71 (`f16_front`, `tools/proto/front_check.py` on raw protocol): the login parameters and cancel key; each local answer in simple and extended protocol; each A/B/C/R form mapped or refused, inside and outside a transaction, with nothing kept after a failed transaction; `statement_timeout` and cancel requests ending a row-lock wait and a turn wait with `57014`. The full suite passes (`ALL 71`).

---

## [v0.9.15] — One Full Flush per Commit; Reads Wait for the Commits They See (`kosha-front --durable`)

`v0.9.14` made each commit under `--durable full` wait for three `F_FULLFSYNC` calls, and released the turn of a write before its last flush, so another session could read a commit that was not yet on the disk. Only `scripts/kosha-front` changes: the server and CLI images are the same octets as in `v0.9.14`.

### Changed
- **The flushes inside a commit keep its order; one flush at the end makes it durable.** Under `full`, the journal flush (`'f'` 1) and the flush of the files before the journal is emptied (`'f'` 2) now end with `F_BARRIERFSYNC` (0.2–0.3 ms on this machine): what was written before it reaches the medium before what is written after it, which is all a power loss needs to leave either a whole journal or files already flushed. The commit is made durable by one `F_FULLFSYNC` (about 3 ms) after the turn ends. On a file system without barriers `F_FULLFSYNC` is used in their place. `fsync` mode is unchanged apart from the order below.
- **No answer is passed on before the commits it could have seen are flushed.** A write turn takes a mark before it hands the turn on; every answer of a later turn (a read included) and of a statement run without a turn waits until that mark is flushed. The first session to wait flushes for every mark taken so far; the others wait for that flush. Before, a session could read a commit that a power loss would then remove.
- A transaction that runs alone takes a mark for each answer it passes on; the group flush does no `F_FULLFSYNC` when no file changed and no barrier was issued since the last one, so `SELECT`s inside it cost no flush.
- `--stats-file` gains `durable_marks`, `durable_groups` (group flushes) and `durable_full_flushes`; `durable_files` now counts only the flushes inside commits.

### Known limits
- **Commits of several sessions are not flushed together on macOS.** A barrier issued while an `F_FULLFSYNC` is under way waits for it (measured: `0.18 ms` alone, `3.8 ms` during one), so the next commit cannot finish its writes during the flush of the last one, and each commit gets its own `F_FULLFSYNC` (8 clients: `14,283` commits, `14,283` full flushes). PostgreSQL groups commits because a commit only appends to its WAL; KoshaDB writes the pages in place inside the commit, which needs the barriers. Grouping needs a journal that commits append to, with the pages written later.
- As in `v0.9.14`: a server process without `--sessions`, the CLI and TLS pass-through sessions flush nothing.

### Cost (measured `2026-12-12`)
`pgbench -n -T 10`, 3 runs each (medians, range in brackets), through `kosha-front --sessions 8` on table t with ids 1–1,000, the workloads of the corrected `v0.9.14` table. AC power, `powermode 0`; the load average reached `8.2` from other work on the machine (`3.2–6.4` for the `v0.9.14` figures), so the machine was busier than for the `v0.9.14` column.

| TPS | `full`, `v0.9.14` | `full`, `v0.9.15` | `fsync`, `v0.9.14` | `fsync`, `v0.9.15` | PostgreSQL `fsync_writethrough` |
|---|---:|---:|---:|---:|---:|
| `upd`, 1 client | `69` | `131` (`130–131`) | `349` | `334` (`309–338`) | `286` |
| `upd`, 8 clients | `61` | `153` (`152–154`) | `317` | `290` (`283–311`) | `1,246` |
| `txn`, 1 client | `56` | `91` (`88–92`) | `160` | `145` (`137–146`) | `250` |
| `txn`, 8 clients | `62` | `126` (`124–129`) | `185` | `163` (`160–172`) | `1,243` |
| `sel`, 1 / 8 clients | `2,657` / `5,376` | `2,601` / `4,761` | `2,658` / `5,366` | `2,204` / `4,710` | `40,618` / `142,050` |

- **`full`: about 1.9× faster at one client and 2.5× at 8**; at one client it is about 2× below PostgreSQL with `fsync_writethrough`, at 8 clients about 8× below.
- **`fsync` measured `4–18%` lower.** The machine was busier during this run, and reads may now wait for a flush; the two were not separated. Not re-measured on a quiet machine.
- [BENCHMARKS.md](./BENCHMARKS.md) gains section 3.3 with these figures, the corrected `v0.9.14` ones and `--durable off`, and a scorecard row; the rest of that report is still the `v0.9.10` one.

### Verification
- Test 70 (`d14_durable`) gains a fourth part: 8 clients make 20 one-row commits each under `--durable full`; every commit is counted and there is at most one `F_FULLFSYNC` per commit. The power-loss sweep passes with the barriers in place (it takes the state at each flush, barrier or full, as a point a power loss can return to).

---

## [v0.9.14] — Commits on the Disk Before They Are Answered (`kosha-front --durable`)

`v0.9.13` found that a `COMMIT` was never flushed to the disk: the Sassembly `v1.2.1` runtime has no `fsync`, so a committed transaction survived the end of a process but not a power loss. Under `kosha-front --sessions` (and so `kosha-serve --front … --sessions N`) the front end now flushes for the server, and a statement is answered only when what it wrote is on the disk.

### Changed
- **The commit journal is flushed before any file it names is written, and those files before the journal is emptied.** The server sends the front end a private message (`'f'` 1 after the journal write, `'f'` 2 before the journal is emptied) and waits for its answer; the front end `fsync`s the journal, or every file that changed, and the directory each time. A power loss can then leave a whole journal that repairs the files, or files already flushed, never a commit half on the disk.
- **A write turn's answers are held back until its files are flushed.** Files written outside the journal (the dynamic-table store while it has up to 512 rows and 16 KiB of values) and the emptied journal are flushed before the front end passes on the `CommandComplete` and `ReadyForQuery` of that turn.
- **`--durable fsync|full|off`** (`kosha-front`, and `kosha-serve` passes it on). `fsync` is the default: `fsync()` as PostgreSQL's default does. `full` adds `fcntl(F_FULLFSYNC)` on macOS, through the drive's own cache (PostgreSQL's `wal_sync_method = fsync_writethrough`). `off` is the behaviour before `v0.9.14`. A failed flush stops the front end (exit status 70) instead of answering the commit, as PostgreSQL stops on a failed `fsync`.
- Messages of the client that were already sent on to the server while it waited for a flush (the rest of an extended-protocol batch after a `COMMIT`) are kept and read in order.

### Known limits
- **Only under the front end with `--sessions`.** A server process run without it (one direct connection), the CLI, and TLS pass-through sessions (`--engine-tls --sessions`, where the server reads its socket through TLS) still flush nothing. A flush call in the Sassembly runtime (requested for a later Sassembly release) would cover them.
- Each write turn costs at least one flush, and a commit through the journal three (journal, files, then the emptied journal with the answers). Group commit (one flush for the commits of several sessions) is not done, so `--durable full` does not gain from more clients; PostgreSQL does (see Cost).
- The power-loss sweep treats each file write as whole: old or new content. A write cut short inside a file is left to the CRC-32C of the pages and the journal's sums, as before.
- **Server image:** `1,014,896` octets (`1,012,960` in `v0.9.13`); about `2K` octets remain below the limit. CLI image `562,445` (`560,997`).

### Cost (measured `2026-12-12`; corrected after the release)
**The table first published with `v0.9.14` was wrong.** It was measured on a new data directory whose table t has only ids 101–103, so almost every `UPDATE` matched no row and wrote nothing; it showed `3,718 TPS` for `upd` at one client and "about 13×" for `full`. The figures below are measured on a table t filled with ids 1–1,000 (each run checked that an `UPDATE` reports `UPDATE 1`).

`pgbench -n -T 10`, 3 runs each (medians, range in brackets), through `kosha-front --sessions 8`, the same day as PostgreSQL `17` with the same scripts on a 1,011-row table (`initdb` defaults). AC power, `powermode 0`; the load average was `3.2–6.4` from other work on the machine, so the figures are this machine on this day, not a quiet host. `upd` is `UPDATE t SET val1 = val1 + 1 WHERE id = :a` (autocommit, `a` in 1–1,000); `txn` is `BEGIN`, an `UPDATE`, a `SELECT`, an `UPDATE` of another row, `COMMIT`; `sel` is a point `SELECT`.

| TPS | `off` | `fsync` (default) | `full` | PostgreSQL default | PostgreSQL `fsync_writethrough` |
|---|---:|---:|---:|---:|---:|
| `upd`, 1 client | `401` (`400–421`) | `349` (`339–354`) | `69` (`69–69`) | `19,528` | `286` |
| `upd`, 8 clients | `339` (`338–352`) | `317` (`306–321`) | `61` (`60–61`) | `69,801` | `1,246` |
| `txn`, 1 client | `168` (`167–168`) | `160` (`156–160`) | `56` (`55–56`) | `7,814` | `250` |
| `txn`, 8 clients | `190` (`182–192`) | `185` (`185–186`) | `62` (`60–62`) | `26,115` | `1,243` |
| `sel`, 1 / 8 clients | `2,602` / `5,193` | `2,658` / `5,366` | `2,657` / `5,376` | `41,156` / `143,459` | `40,618` / `142,050` |

- **Writes are limited by the server, not by the flush:** with `off`, a one-row `UPDATE` runs at about `400 TPS`, about 50× below PostgreSQL's default.
- **`fsync` (the default) costs `13%` on single-statement writes at one client, `5%` on the transaction, and `3–6%` at 8 clients.** Reads are unchanged. On macOS `fsync()` does not empty the drive's cache, which is also true of PostgreSQL's default; the front end's counters gave `210,032` `fsync` calls in `15.3 s`, `0.07 ms` each.
- **`full` survives a power loss on macOS and costs about 6× on single-statement writes and 3× on the transaction at one client.** At one client it is about 4× below PostgreSQL with `fsync_writethrough` (`69` against `286`, `56` against `250`); at 8 clients about 20× below (`61` against `1,246`), because KoshaDB flushes each commit alone and PostgreSQL's group commit flushes several at once.
- Without `--durable full`, neither KoshaDB nor PostgreSQL (with its defaults) on macOS is safe from a power loss with the drive's cache on.

### Verification
- Test 70 (`d14_durable`): the power-loss sweep (`tools/crash/powerloss.py`) builds every mixture of old and new files a power loss between two flushes can leave, over single-row, multi-row, update, delete and dynamic-table commits, and requires table t to be as at one of the two flushes; the control run without the journal flush finds torn and unreadable states (15 of 58 on the development build). A `COMMIT` inside an extended-protocol batch; `--durable fsync`, `full` and `off`.

---

## [v0.9.13] — `CREATE ROLE` and `DROP ROLE` as in PostgreSQL

### Fixed
- **`CREATE ROLE` after 16 roles.** Once 16 role slots had ever been used, `CREATE ROLE` answered `CREATE ROLE` and made nothing: `DROP ROLE` did not free a slot, and the statement ignored the catalog's refusal. A slot emptied by `DROP ROLE` is now used again, and when all 16 slots hold roles the answer is `ERROR 54000 too many roles: at most 16`.
- **A reused slot keeps nothing of the dropped role.** The lock, the failed-login count, the limits, the SCRAM salt, StoredKey and ServerKey, the PEM key and its version are cleared, both when a role is dropped and when its slot is taken again. A new role does not log in with the dropped role's password.
- **`kosha auth-init` on a full catalog** printed the role count as if the role had been made. It now prints `अधिकारप्रारम्भः | 0` and exits with status 1.

### Changed
- **`CREATE ROLE` of an existing name is `ERROR 42710 role "name" already exists`**, as in PostgreSQL; it used to change that role. `ALTER ROLE` changes a role. The name in the message is folded to lower case, as PostgreSQL folds an unquoted name.
- **`DROP ROLE` of the session's own role is `ERROR 55006 current user cannot be dropped`**, as in PostgreSQL.
- **`DROP ROLE` switches off the ring-fence rules that name the role**, so they cannot apply to a later role of the same name. A rule for `all` stays. PostgreSQL instead refuses to drop a role that other objects depend on (`2BP01`); KoshaDB has no statement that drops a rule, so refusing would make such a role permanent.
- Line count: `45,359` lines of `.t1` (`45,224` in `v0.9.12`).

### Known limits
- **A `COMMIT` is not flushed to the disk.** The Sassembly `v1.2.1` native runtime never calls `fsync`, `fdatasync` or `fcntl(F_FULLFSYNC)` (checked on the translated server binary: its file calls are `open`, `read`/`pread`, `write`/`pwrite`, `lseek`, `ftruncate`, `close`, `unlink`, `mkdir`). A committed transaction survives the end of the process, because the operating system holds the written data, but not a power loss or an operating-system crash. PostgreSQL flushes its WAL before it answers `COMMIT`. The crash sweeps (`tools/crash/`) end the process; they do not model a power loss.
- **Roles:** at most 16. A ring-fence rule switched off by `DROP ROLE` still counts against the 16 rules. A session whose role is dropped and created again under the same name continues as the new role (it looks its role up by name when another process changes the catalog; read from the code, not run); in PostgreSQL the new role is a different role.
- **Server image:** `1,012,960` octets (`1,009,544` in `v0.9.12`); the limit is about `1,016,900`, so about `3.9K` octets remain. CLI image `560,997` (`559,677`).

### Verification
- Test 69 (`r13_roles`): 16 roles, then `54000`; `42710` (also inside a transaction, which then fails until `ROLLBACK`); `55006`; two roles dropped and their slots taken again, with the old passwords refused and the dropped roles refused; a `TRUST` rule for a dropped role does not let in the next role of that name; `auth-init` on a full catalog.

---

## [v0.9.12] — The Build Step in Sassembly

`make build` no longer needs Python. The build step that writes the source copies the images are compiled from (routines the image never calls left out, short names with `--short-names`, the module checks) is now a Sassembly program.

### Changed
- `tools/build/shake.py` is replaced by `tools/build/shake.t1`, compiled to `build/shake.elf` (68,368 octets, committed; the Makefile rebuilds it when the source changes) and run by the shell wrapper `tools/build/shake` with the same options: `--entry MODULE ROUTINE`, `--out DIR`, `--list`, `--short-names`.
- Its messages start with `shake:` instead of `shake.py:`. The summary and the refusals go to standard error and the `--list` output to standard output, as before.
- The image runs under `YANTRA_FILES=/` so that the paths given on the command line work as they do in a shell; the wrapper passes the working directory with `--root`. A source file larger than 8 MiB is refused with "cannot read" (the largest source, `src/pgwire.t1`, is about 1.1 MB).
- A refused run (a module problem or a missing entry) leaves no output directory behind, as before.

### Verification
- The copies are octet for octet those `shake.py` wrote: the server sources with `--short-names` (35 routines left out, 543 routines and 1,197 parameters/locals renamed), the CLI sources with and without `--short-names`, both `--list` outputs, and six other entry routines chosen at random with `--short-names`. The refusals give the same messages for an ASCII digit in a module name, a missing import, a first line without `मण्डलम्`, a routine without a closing `इति`, a module given twice and an unknown entry. A copy whose text did not change is not written again.
- The server and CLI images built through the new step are the committed ones (`1,009,544` and `559,677` octets).
- Test 68 also checks that `build/shake.elf` is what `tools/build/shake.t1` compiles to and that the Makefile calls no Python.
- Not changed: the optional front end `scripts/kosha-front`, the test suite and its helpers (`tools/crash`, `tools/sessions`, `tools/tde`, `tools/proto`, `tools/tests`) and the source generators (`tools/tls`, `tools/ed25519`, `tools/dyn`) are still Python. They are not part of `make build`. (`tools/build/acc.py`, `tools/build/pack.py` and `tools/readme/render.py` were removed from `main` before this release.)

---

## [v0.9.11] — Room in the Server Image (Short Names in the Build Copies), Describe Answers with the Execute's Error, `DROP ROLE`, `val2` Updates in Overlapping Transactions, a Loud Build Check

A small release. Two pieces of the planned work are in it; the rest waits for room in the server image (see *Known limits*).

### Fixed
- **Room in the server image.** `sassembly-build` refused the server image (status 1024) once it passed about 1,009,500 octets, far below the 1 MiB the project had assumed: the compiler counts the names it keeps as well as the code. `tools/build/shake.py --short-names` gives module-private routines, parameters and locals short names in the build copies it already writes for the server; the sources keep their names. Names that are also words of another module, that are spelled like a language word, or that appear in quoted text (`उक्तम् … इति`) or comments are not renamed. A build of the same sources with and without short names gives the same octets (checked on the server for routine names and on the CLI by Test 68). The limit moves to about 1,016,900 octets.
- **Describe answers with its Execute's error.** A Describe of a statement that will fail now answers the error the Execute would give, instead of NoData: `42703` for an unknown column of `t`, `42P01` for a missing table, `0A000` for a refused form of `t` once the values are bound, the dynamic table's own error for a refused select list, and `42501` for a table the role may not read (no audit entry is written). It still runs nothing.
- **`DROP ROLE`** answers the tag `DROP ROLE` (it answered `DROP TABLE`); a role that does not exist is `42704`; `DROP ROLE IF EXISTS` is accepted.
- **Test 51 stopped without a message under load** (reproduced in 4 of 4 runs at load 45): an inserting session waited behind other sessions' `COMMIT` turns, and a checker needed 50 commits in 4 s. The tests now allow for it (Tests 51 and 60, `tests/groups/sessions3.sh`, `a10_sessions.sh`).

### Added
- **`UPDATE t SET val2 = n`, `val1 = val2 ± n` and `val2 = val1 ± n`** with `WHERE id = k`, inside overlapping transactions under `kosha-front --sessions` and in both protocols; out of range is `22003`, and a role below ADMIN cannot move a row out of its department (`42501`).
- **Weak password verifiers are reported at login** to the operator: under `kosha-front --sessions` as a new private message `v` that the front end logs, in a single-process server as a line on its own output. Clients see nothing new. Under SCRAM the server never sees the password, so it cannot upgrade a verifier itself; `kosha auth-weak` and `ALTER ROLE … PASSWORD` remain the remedy.
- **`shake.py` refuses its input loudly**, before writing anything, when a module listed for the image has an ASCII digit in its name (`sassembly-build` would leave it out of the image without a word), is defined twice, or is imported but not listed.
- **`KOSHA_BENCH_PORT_BASE`** moves every benchmark port (unset: the ports are as before), and `tests/bench.sh` compiles into a temporary directory instead of overwriting `build/kosha_t1.elf`.
- Test groups 66 (`e11_proto`), 67 (`x11_sessions`) and 68 (`s11_names`): **`ALL 68`**.

### Changed
- `kosha_pg.elf`: 1,007,936 → 1,009,544 octets (+1,608: sessions forms and the verifier report +1,120, Describe errors and `DROP ROLE` +488 after five cold command tags were packed). `kosha_t1.elf` is unchanged (559,677). No on-disk format change.
- The psql session replays are unchanged: Simple 50 and Extended 50 give the same instruction counts as `v0.9.10`, and the output is the same.
- The README is now a short landing page (merged before this release); the long reference is `docs/reference.md`. The release-label check of the suite reads the version from the README's banner and from the heading of `docs/reference.md`, and the reference's line counts are those of this release (`45,224` lines).
- Findings that are not changes: the `+1.6%` of one `Ed25519`/`Ed25519` TLS case in `v0.9.10` is run-to-run noise (about ±0.5%; `v0.9.10` is about 2.5% cheaper than `v0.9.8` there); the `+7,888` instructions of the `v0.9.8` CLI between two days came from a longer path to the image (58 octets × 4 passes × 34 instructions per octet), not from the database.

### Upgrading from `v0.9.10`
- Nothing to do: no file format changed.
- Tests edited on purpose: `tests/groups/proto.sh` (Test 42 expects `tag DROP ROLE`), `strict.sh`, `sessions3.sh` and `a10_sessions.sh` (timing under load).
- Building needs `python3` as before (`tools/build/shake.py`).

### Known limits
- **Sessions:** every `COMMIT`/`ROLLBACK`, every autocommit write, DDL, writes to other stores (dynamic tables, vectors, graph, text, roles), logins, and any statement other than the single-row shapes (and the rest of its transaction) still run one at a time. A transfer that reads a row and then writes a computed value without `FOR UPDATE` still upgrades locks and draws many `40P01`; use `val1 = val1 ± n` or `FOR UPDATE`. Transfers that take two rows in opposite orders get `40P01`, as in PostgreSQL. `val1 = val2` and `val2 = val1` without `± n` are refused (the `val1 = <digits>` fast path would read them wrongly), and so are other expressions; `val2 = n`, `val1 = val2 ± n`, `val2 = val1 ± n`, `val1 ± n` and `val2 ± n` need `WHERE id = k`. `SELECT SUM(val2) …` and `SELECT SUM(val1) … WHERE id > k` are "statement not supported". Clients must retry on `40001`, as with PostgreSQL: an insert still gets it when all 64 pages are full, and a transaction with more than 32 changes gets it when a page fills (the case of a page over 512 rows only because of other sessions' rows cannot happen: a stress run gave 0 × `40001`), and a manifest over 131,200 octets still makes the server read every page again. The cost of re-reading a large manifest was not measured; throughput before and after the insert and page-log fixes could not be measured reliably on the shared machine. Overlap at one client was `6–9%` below `--serial-transactions` in `v0.9.9`: the row-change report costs about `76,000` instructions per transaction, and the server's output reaches the front end in pieces of a few octets. A buffered send path was built and measured and **not adopted**: the host's socket device takes one octet per store, so the client still receives pieces, and the buffered server cost `+94%` instructions on the Simple Query session of 50 transactions and `+65%` on the Extended one. With TLS pass-through every request takes the turn alone; letting the server report each statement's class over type-251 records would be a new exchange per statement, estimated at `1.5–2.5 KB` of server image and about 200 lines of front end, and was not made in `v0.9.10` or `v0.9.11` (it also needs a change to the turn protocol that Test 50 depends on). Under load, a session that inserts can wait behind other sessions' `COMMIT` turns for seconds (seen in Test 51 at load 45; the test now allows for it). `pgbench` with more clients than `--sessions` fails at the SSL exchange after the 64 s queue timeout. A runaway statement runs up to 10¹² instructions. Changes made by the CLI while the front end runs are seen at the next turn. `SELECT` without `ORDER BY` can return rows in a different order in different sessions.
- **Direct connections** (no front end) are still dropped after 30 s idle. This is the host runner's limit (`W-377`, no setting).
- **Roles (fault, not fixed):** once 16 role slots have ever been used, `CREATE ROLE` answers success but creates nothing: `DROP ROLE` does not free a slot, and the caller ignores the failure code (reproduced; the fix needs about 200–500 octets of image and must clear a reused slot's SCRAM verifier so a new role cannot log in with the dropped role's password). `CREATE ROLE` of an existing name updates that role (read from the code, not run).
- **Role statements in transactions:** the `40001` path (another session's catalog change while a role transaction has unsaved changes) cannot be reached through `kosha-front`: another session's `CREATE ROLE`, and a refused write that writes an audit entry, wait until the open role transaction ends. A catalog change made by the CLI (`auth-unlock`) during the transaction is not detected: no `40001`, and the `COMMIT` succeeds; whether it overwrote the CLI's change was not determined. A login under `--sessions` waits for an open role transaction to end. After a rollback of more than 64 audit entries the ring holds 64 entries as before, with different sequence numbers.
- **Damaged files:** a keyed directory holds every answer until the statement ends (a large keyed `SELECT` costs `16%` more instructions); in a plain directory answers are held while pages are lazy. A RowDescription already sent for a Describe of a portal is not taken back when the Execute then fails on a damaged page (found on the correctness work's own build, before the extended-protocol work's Describe design was merged; not checked on the merged build). Damage to the manifest found after a statement has started has no test of its own. Directories from before `v0.7.0` keep a checkpoint counter in manifest word 32 whose low 8 bits can look like a bitmap, so a missing page there may not be required; no such directory was available to test. With the extended protocol the host sometimes resets the connection after the `FATAL` (about 1 in 6 runs of the case, also on `v0.9.9`).
- **TLS inside the server:** no AES-CCM suites. No RSA server key (a CRT RSA-2048 signature is estimated at `434M` instructions or more, above the ~300M limit; not changed in this release) and no RSA client key; RSA anchors only at 2,048 bits, no RSA-PSS; no SHA-384 or SHA-512 certificate signatures (`ecdsa-with-SHA384`, `sha384WithRSA`) and no P-384. At most three sent certificates; no certificate policies; revocation is the fingerprint list, read when a server process starts. Name constraints: the RFC 5280 rule that applies `rfc822Name` constraints to an `emailAddress` attribute of the subject when there is no `subjectAltName` email is not applied; self-issued intermediates are not exempted (stricter than RFC 5280: a self-issued key-rollover intermediate outside a permitted `directoryName` is refused); `directoryName` is compared octet for octet, not after RFC 4518 string preparation; the CN is not checked against `dNSName` constraints; `iPAddress` and URI constraints are not evaluated; the cost of the constraint check alone was not isolated. An `Ed25519`-signed certificate with a to-be-signed part over 1,024 octets, and any certificate over 4,096 octets, is refused. Names are compared octet for octet. Validity dates are checked only when `.clock` exists. A P-256 client certificate under a P-256 CA costs `77.67M` instructions per handshake on the TLS work's own build (`79.48M` on the released `v0.9.9`); `Ed25519` under `Ed25519` `87.51M` on the released `v0.9.9`. AES-256-GCM costs `3.7` times ChaCha20-Poly1305 to seal. `SCRAM-SHA-256-PLUS` is not offered for an `Ed25519`-signed certificate. A role literally named `@tls` would share signatures with the front end. **Constant time on a real CPU:** the dudect-style test found no timing difference (no |t| ≥ 4.5) for X25519, P-256 k·G, ECDSA signing, AES-128-GCM, AES-256-GCM or ChaCha20-Poly1305, at a resolution of about `2–5 µs` at the median crop and `6–17 µs` over all samples, on a loaded machine; a difference of a few hundred nanoseconds would not be seen. This is not a claim of constant time.
- **Encryption at rest:** keyed writes cost about `1.71` times a plain write (`bench-ops 6000` `2.01` on a fresh directory, `1.81` on a populated one): every page write is encrypted once, and the index file changes on every `insert` or `update` (in plain directories too) and is encrypted each time; an incremental index would be a larger format change. Keyed `status` (`1.76×`, reads only) was not addressed. The one-file `KOSHAJ1S` writer was kept (merging it into `KOSHAJS2` would save about 1.3K octets but add copies to every keyed one-file `COMMIT`). A put-back of a copy taken after the last `--anchor` line, put-backs between runs without `--anchor`, plain directories (no write-order table), and anything done with the master key are not detected. Files never recorded are not tracked; a deleted or replaced file is noticed when it is read, not at start. A directory still carrying a format-2 marker can be returned to the pre-upgrade behaviour by putting back that marker and deleting the table. After a damaged or older audit log the next audited action starts a new chain, and from then on only `--anchor` shows the break. `tde-status` per-file lines judge tags only. An unrecognised role catalog still loads as "no roles". With a key, a page written inside a commit journal is read once more by the next session.
- **Durability:** a single-process server leaves its last journal on disk and the next start applies it again (idempotent). Under `--sessions` with a key the journal is emptied after each commit with an encrypted 64-octet write. A damaged journal met in a shared turn is left alone until the next turn held alone. CLI single-file saves whose buffer is copied use the general journal format. The host writes a file in one call, so stops inside a write cannot be made; the sweeps damage the journal and the named files after the fact. With `--coarse 12 --torn` the `role` and `role-txn` scenarios, and keyed `single-file`, fail in the harness ("no stop left a journal", "not the state before the commit"); the same happens with the `v0.9.9` harness on `v0.9.9`, the suite never runs them coarse, and the full runs pass. `tools/crash/sweep_shared.py` now bisects on "a journal is left, `COMMIT` answered, or a data file already differs" because the shorter window of the sealed journal made the old predicate land after it.
- **Dynamic tables:** `INSERT … SELECT` and joins with table `t` are refused (the join was not attempted: about 1.4K octets of the dynamic-table image budget were left). `ORDER BY` a JSONB column is `0A000` (it needs jsonb's ordering of types and containers). An expression is parsed again for every row: `SELECT COUNT(*) FROM big WHERE v + 1 > 8` costs `200.7M` instructions on 32,768 rows (about `6,100` a row) against `12.7M` for a simple comparison; compiling an expression once per statement needs word arrays, about 35K octets of image in a first version. Refused (`0A000` unless stated): `IS [NOT] NULL` in the select list or `RETURNING`, `ORDER BY` an expression or its position, `GROUP BY` an expression, `UPDATE … SET col = expression` (`22P02 invalid value`), `CASE`, `CAST` and `::`, functions other than `COALESCE`, `LOWER`, `UPPER`, `LENGTH`, more than one aggregate `ORDER BY` key, `COUNT(DISTINCT col)` (`42703`), subqueries, `DISTINCT ON`. Differences from PostgreSQL in answered queries: `NUMERIC` prints four decimals (`110.5000`), `INT` columns and expressions are described as int8 (PostgreSQL: int4), function items are named `?column?` (PostgreSQL: `lower`, `length`, …), `ILIKE` folds ASCII only, untyped literals in expressions are not coerced (`tags->>'lvl' > 1` is `42883`, as in PostgreSQL). The overflow check above 999,999,999,999,999,999 and the 64 KiB `54000` have no test of their own. `RETURNING` of an `UPDATE` without an index returns rows in row order. `TIMESTAMP` takes no time zone. 8 columns, 16 tables, 32,768 rows, simple-query statements up to 512 octets. Files beyond the end of a compacted store stay on disk as 40-octet headers and are reused when the store grows. An untyped number bound to `name = $n` is sent as text for any table; whether a dynamic table with an integer column called `name` accepts it was not tested.
- **Table `t`:** a fixed set of statement forms. A `JOIN` with `GROUP BY`, aggregates or `ORDER BY` takes the forms `t` already has: `GROUP BY val2`, `ORDER BY val1 DESC`, at most 64 rows for `ORDER BY`; `budget` must be written `d.budget` (a bare `budget` is `42703`); `SELECT *` with `GROUP BY` answers `42803`, as PostgreSQL does. Lazy loading does not help when keys are spread randomly over pages, and the first session after a CLI write pays a full load.
- **Extended protocol:** ParameterDescription infers types only from `$n::type` and `name = $n` (`UPDATE t SET name = $1 WHERE id = $2` without Parse OIDs reports `25,25`, PostgreSQL `25,23`; int4 is not inferred from `id`, `val1` or `val2` because a dynamic table may have a text column `id`); a Parse OID the server does not know (such as 1082 date) is reported as 25 and the value decides (PostgreSQL 17 refuses an unknown OID with `42704`). Type inference from table `t`'s columns worked on a work build (`25,23`) but needed about 1.2–1.5K octets of image and was taken out. An untyped `name = $n` on a dynamic table whose `name` column is an integer fails with `22P02`. Before Bind, a Describe sends only the errors no value can change (`42P01`, `42501`) and NoData otherwise; `SELECT *` on `t` with a refused `WHERE` is described and fails at Execute. A RowDescription sent for a Describe of a portal stays sent when the Execute then meets a damaged page and the session ends with `FATAL XX001` (the Describe is answered before the Execute runs, as in PostgreSQL). Casts are accepted but not applied: the sizes of `numeric(p,s)`, `varchar(n)` and `timestamp(p)` are dropped, not enforced; `::date` (no date type) and `::text[]` (no arrays) are refused. `\gdesc` prints `???` for types outside 16, 17, 19, 20, 21, 23, 25, 700, 701, 1042, 1043, 1114, 1700, 2950, 3802. A statement in a multi-statement string, or a single statement over 512 octets, is still limited to 512 octets (raising it would change Test 31b).
- **Cost against older releases: the `pgwire` sessions still cost more instructions than in `v0.9.8`.** On the merged build the Simple Query session of 50 transactions is `+1.95%`, the 500-transaction session `+2.3%` and the Extended Query session `+2.4%` (replay; `+2.7%` in `make postgresbench`) above `v0.9.8`, and the Extended Query session is `14.8%` above `v0.9.6`'s `2,391,832`. About `+350` instructions per `COMMIT` remain from the `v0.9.9` one-file journal (three writes instead of one), and about `+21` per message was not located on the performance work's build; the other parts' additions per message were not profiled. The octet loop of `सरलपठनम्`, about 47% of a Simple transaction's instructions, was not rewritten. Packing the 17 remaining literal runs with `tools/build/pack.py` would save `4,360` octets of image but cost `+1.6%` instructions on Simple sessions, and was not done. Workload A start-up was not changed by the code (41 interleaved runs on the performance work's build: median `7.14 ms` against `7.43 ms` for `v0.9.9` and `6.47 ms` for `v0.9.4`; the default run's code path did not change, so the difference is noise); the journal's two writes account for about `0.54 ms` of the gap to `v0.9.4`, and removing the duplicate manifest probe (tens of µs expected) was not done.
- **Weak password verifiers** cannot be upgraded by the server: under SCRAM it never sees the password. A login with a verifier below 4,096 iterations is now reported to the operator, except with `--tls-passthrough`; policy 2 makes the owner set a new password, which does not undo an exposure. `v0.9.7` reads policy 2 as 0.
- **Server image:** `sassembly-build` refuses the server image (status 1024) at about 1,009,500 octets with the sources' own names. The build copies now give module-private routines, parameters and locals short names, which moves the limit to about 1,016,900 octets (the image itself does not change). This release's image is 1,009,544 octets, so about 7K octets remain. Shortening global names in the copies would add about 3K more; a first attempt changed 24 octets of the image (it renamed inside quoted text) and was not adopted. The stream work on `pgwire` session cost, keyed writes and durability, TLS and dynamic tables planned for this release waits for that room and is not in `v0.9.11`.
- **Benchmark scripts:** `make bench` with `KOSHA_BENCH_PORT_BASE` set was checked for syntax and by Test 67 only, not run end to end. `tests/run_tests.sh` has no `ERR` trap, so a failing assertion stops the suite without a message.
- **Measured only on a loaded machine:** `pgbench` through `--sessions` at 8 and 16 sessions and the transfer checker were run on `v0.9.10` at load averages 15–69 (27 `pgbench` runs and 20 checker runs: 0 failures, 0 × `40001`, 0 × `40P01`); the throughput figures are too noisy for `BENCHMARKS.md`, whose `kosha-front --sessions` table is still the `v0.9.8` report's. 100 and 250 simultaneous `psql` clients were not measured. Nothing was measured in Low Power Mode.
- Not reproduced or not explained: the `pgbench` abort at `COMMIT` (tried again, not reproduced) and the `v0.9.2` `make bench` failure (carried from earlier releases).



### Verification
- Full suite on the release tree: exit 0, last line "ALL 68 KOSHADB v0.9.11 SECURITY + SCRAM + PEM + RINGFENCE + RELATIONAL + VECTOR + GRAPH TESTS PASSED!".
- Instruction counts, measured `2026-12-11` on the release build: the psql session replays give Simple 50 `1,673,881` and Extended 50 `2,738,132`, the same as `v0.9.10`, and the mixed session `1,931,030` (`v0.9.10`: `1,931,482`), with the same output; the CLI workloads give the same counts as `v0.9.10`. No measured path changed, so the four benchmark tiers were not run again for this release: the figures in `README.md` and `BENCHMARKS.md` are `v0.9.10`'s.

---

## [v0.9.10] — Closing the `v0.9.9` Known Limits: No Answer Before a FATAL, Missing Pages Refused, Role Statements in Transactions, Describe Without Running, Real Parameter Types & More Casts, Expressions & JSONB Compared by Value in Dynamic Tables, `AES-256-GCM` & Name Constraints, One Encryption per Keyed Write

The `v0.9.9` notes ended with a list of known limits. This release works through that list; what is left of it is under *Known limits*. Several answers change: a statement that meets a damaged page sends nothing before the `FATAL`, a missing or cut-short page file is refused in a directory without a key, role statements run inside transactions, a Describe no longer runs the statement, ParameterDescription carries the real parameter types, and JSONB keys, groups and joins compare by value in dynamic tables. Keyed multi-file commits write a new journal (`KOSHAJS2`) that `v0.9.9` cannot apply. Read *Changed* and *Upgrading* first.

### Fixed
- **A statement that met a damaged page sent its answer before `FATAL XX001`.** Reproduced on `v0.9.9`: a 6,000-row directory, page 11 left on disk by a warm-up session (lazy loading), one bit of the page flipped, then one statement in a new session. Before the `FATAL`, `SELECT * FROM t WHERE id = 5999` sent `SELECT 0`, `INSERT INTO t VALUES (7001, 1, 1)` sent `INSERT 0 1`, `SELECT COUNT(*) FROM t` sent the row `5632` and `SELECT 1`, and `UPDATE`/`DELETE` of row 5999 sent `UPDATE 0`/`DELETE 0`. A keyed directory (the page fails its tag) gave the same answers. Now only the `FATAL` is sent, in simple queries, in strings of several statements (none of them is answered), in the extended protocol, and in plain and keyed directories; nothing is written. While a statement could still meet a damaged page its answer is held: in a TLS session the TLS write buffer is cut back to a mark set at the start of the statement; in a plain session the answer is packed 8 octets to a word and sent when the statement ends. The answer is held only while pages are still on disk (lazy), with a key, or when the security state is not 1, and the hold ends once the last lazy page is loaded. For an extended-protocol Execute the `FATAL` goes out at the Sync (sent at the end of the Execute, it left the Sync unread and the host reset the connection). Cost under *Changed*.
- **A missing or cut-short page file was read as an empty page in a directory without a key.** Reproduced on `v0.9.9` in five cases (page 11 removed, page 3 removed, page 11 cut to 20 octets, page 0 cut to 39 octets, page 5 emptied): the server answered `COUNT(*)` with `5632` or `5488` instead of `6000`, and the next `INSERT` wrote the page again, so the rows that had been on it were lost. The manifest bitmaps (`पृष्ठचित्रम्` for pages 0..7, `उच्चपृष्ठचित्रम्` for pages 8..63) have a bit set only for a page that holds rows. When the bit is set and the file is missing, shorter than 40 octets or of an impossible length, the server sends `FATAL XX001` and leaves the directory unchanged (checked with `shasum`); the CLI prints `गुप्तदोषः | 6 | कोषपृष्ठम्` and writes nothing. A fresh directory, a small directory whose overflow pages were never created, and an older-format directory (bitmap 0) are served as before.
- **The `FATAL` text said "encrypted" in plain directories.** It now reads "data file is damaged, cut short or missing; refusing to serve this data directory" without a key; the keyed text is unchanged. The code is still `XX001`.
- **Two open transactions inserting into the same nearly full page: one got `40001`.** The check counted rows that other sessions' open transactions had added to the page. The page-full checks are removed; an insert may make a page hold more than 512 rows for a moment, and before the next message's deferred work the session moves its own most recent insert on that page to the first page with room (bringing an overflow page into use, or loading a lazy page, when needed). Only when no page has room does the transaction get `40001`. `40001` per 1,200 transactions, `pgbench --failures-detailed`:

  | Workload | `v0.9.9` | `v0.9.10` |
  |---|---|---|
  | 2 inserts per transaction, 3,900 rows, 8 clients | `15` / `22` / `17` | `0` / `0` |
  | 2 inserts and an `UPDATE` per transaction, 8 clients | `53` / `31` | `0` |
  | TPC-B-like, no hot row, 8 clients | `11` | `0` |
  | same, 16 clients | `39` | `0` |
  | `txn_check.py` mode `insert`, 8 threads, 20 s | 1 serialization failure | `0` |

  Measured on the sessions work's own build; throughput could not be compared reliably on the shared machine (runs varied by more than 30%).
- **A manifest over 1,280 octets made the server read every page again**, which under open transactions gives `40001`. The manifest-only re-read (flag `128`) now grows its buffer to 131,200 octets. Test 51 (f) scenario with a 1,344-octet manifest (one client inserting 1,500 rows, 7 clients running 300 transactions each): `v0.9.9` 2,095 of 2,100 processed, 5 × `40001`; now 2,100 of 2,100, 0.
- **`page_reloads` under overlapping `pgbench`** (cause not found in `v0.9.9`). The front end kept the row changes of the last 48 page epochs per page; a session more than 48 writing turns behind on a page had to read the page file. TPC-B-like at 16 clients on 1,011 rows: 26 page reloads in one run, all on page 1, each 49 to 94 epochs behind. `LOG_KEEP` is now 160 and `CHANGES_PER_PAGE` 240 (below `CHANGES_PER_TURN`, 480). Page reloads, 1,200 transactions: 16 clients `20`, `28`, `26` → `0`, `0`; 8 clients `0`, `0`, `0`.
- **A Describe of a `SELECT` ran it once with its output discarded.** Reproduced on `v0.9.9`: psql `\gdesc` of `SELECT * FROM led WHERE id = 650` as a role of department 1 on a department-2 table added one refusal record (`dan|4`) to the audit log, two after the real `SELECT`, and printed table `t`'s columns. Now a Describe of a statement or a portal is answered from the statement's words without running it: no audit record, lock or page load; the same `\gdesc` adds no record and answers NoData. Each kind of `SELECT` is described with the column sender its executor uses: `current_user` → `user`; `pg_tables` → `tablename|cols|rows`; `pg_roles` and the vector search → `id|dist`; `cypher()` → `vid|hops|val`; `graphrag()` → `id|val1|name`; `SELECT 42` and `SELECT $1` → `?column?`; table `t`, joins and aggregates from the select list; dynamic tables as before. `v0.9.9` described `pg_roles`, `cypher()`, joins with `GROUP BY` and `SELECT $1` as `t`'s three columns. A script of 13 Describes: `7,479,992` → `3,813,541` instructions; a Describe of a `SELECT` on `t` costs `3,680` instructions (Test 54 limit `4,500`).
- **ParameterDescription always reported 0 parameters.** It now has the real count and types: from Parse, from a cast (`$1::int8` → 20, `$1::smallint` → 21), from `name = $n` (25), else 25. `SELECT id FROM t WHERE id = $1` → `1 25`; with Parse OIDs `2 25,23`. A `$n` inside quotes or `$$` is not counted.
- **An untyped parameter that looked like a number was a number in `UPDATE t SET name = $1`** (`\bind 12345` gave `0A000`; `pgbench -M extended` and `-M prepared` with `UPDATE t SET name = :k` processed 0 of 20). An untyped `name = $n` parameter is now text: `UPDATE 1` and the name `12345`; the same `pgbench` runs through `kosha-front --sessions 4`: 20 of 20, 0 failed.
- **A leading `+` and integer ranges.** `v0.9.9`: `[23] "+101"` → `22P02`, `[23] "99999999999"` and `[21] "40000"` → `SELECT 0`. Now `+101` (typed, untyped, or a cast literal such as `'+101'::int`) is 101 and `+-101` is `22P02`; out-of-range values are `22003 smallint out of range`, `integer out of range` or `bigint out of range` (`2147483648` and `-2147483649` as int4, `40000` as int2, `9223372036854775808` as int8, `'99999'::smallint`).
- **`\gdesc`:** column names written `E'…'` are unescaped (`E'a\\b''q'` → `a\b'q`); a `\gdesc` of 15 columns works (psql's query is longer than 512 octets); types 21, 700, 701, 1042, 1043 and 19 are named (`smallint`, `real`, `double precision`, `character`, `character varying`, `name`) instead of `???`.
- **Dynamic-table SQLSTATEs now match PostgreSQL 17:** `GROUP BY COUNT(*)`, `GROUP BY g, SUM(n)` and `WHERE COUNT(*) > 1` `42703` → `42803`; `GROUP BY 1` on an aggregate item and `RETURNING COUNT(*)`/`SUM(n)` `0A000` → `42803`; `INSERT INTO s (id, h, id)` `0A000` → `42701` "column specified more than once"; `\u0000` in JSONB `22P02` → `22P05` "unsupported Unicode escape sequence" (`\u0001` is still accepted, as in PostgreSQL).
- **JSONB in dynamic tables compared by spelling outside `=`/`<>`.** Reproduced on `v0.9.9`: `'3.000'` inserted after `'3'` into a JSONB `PRIMARY KEY` was accepted; `WHERE k = '3.0'` found no row; `GROUP BY` a JSONB column and a join on JSONB = JSONB were refused with `0A000`. The normal form now spells numbers as jsonb does (trailing fraction zeros dropped, `-0.0e5` → `0`, so `1.0 = 1`) and is used by `=` and `<>`, the `UNIQUE`/`PRIMARY KEY` check and its index hash, key lookups, `GROUP BY`, `DISTINCT` and the join. These cases now give PostgreSQL's answers (`23505` for the duplicate key). Values are still stored and printed as written.
- **The keyed `role` crash-sweep failure listed in `v0.9.9`** was in the harness, not the engine. Reproduced on `v0.9.9` (1, 1 and 0 failures in three full keyed runs, each "no stop left a journal in the journal file", all 27 to 30 crash stops correct): a password login's random nonce changes the session length by a few instructions, and the keyed check accepted a journal stop only if the single stop before it gave the old rows. `tools/crash/sweep_pg.py` now accepts it when either of the two stops before it does. With the fixed harness: 0 failures on `v0.9.9` and on this release (27 stops).
- **Benchmark scripts:** `tests/postgresbench.sh` and `tests/bench.sh` summed the RSS of every process on the machine whose command line contained `postgres:`, not only the benchmark's own cluster, so another PostgreSQL running at the same time raised the PostgreSQL RSS and the "less RAM" ratios. They now count the benchmark's postmaster (from `pgdata/postmaster.pid`) and its children. When no other PostgreSQL runs, both counts cover the same processes: on a test cluster the old sum gave `68,144 KB` and the new one `61,456 KB`, the difference being the measuring shell and `awk`, which the old sum also matched. The higher figures of this release (`61.81 MB` in `make postgresbench`, `65.53 MB` in `make bench`, against `33.45 MB` and `44.67 MB` published for `v0.9.9`) are therefore not caused by the new count. They are PostgreSQL's own resident memory on the day of measurement, which varies between days; the cause was not looked into further, and the "less RAM" ratio moves with it.

### Added
- **Role statements inside transactions.** `CREATE`, `ALTER` and `DROP ROLE` and `CREATE RINGFENCE RULE` inside `BEGIN … COMMIT|ROLLBACK`, including the implicit transaction of a multi-statement string, are no longer refused with `25001`. The catalog is changed in memory and its save is held; `COMMIT` saves it in the same journal commit as the rows. On `ROLLBACK`, an error or the end of the session the catalog is read again from disk, the audit entries written since `BEGIN` (at most the 64 the ring holds) are added again and saved, so the chain stays intact and the attempt stays logged, and the session's own role is looked up again by name. Under `kosha-front --sessions` a login by another session waits until the role transaction ends (about 4 s in the test, the length of the open transaction); if another session's catalog change arrives while this session has unsaved role changes, they are dropped and the transaction ends with `40001`.
- **`UPDATE t SET val2 = val2 + n` and `val2 - n WHERE id = k`**, as the `val1` form: simple and extended protocol, inside and outside transactions, and as a single-row write under `--sessions`. A result out of range is `22003`. With row-level security active and a role below ADMIN, a new `val2` outside the role's department is `42501` with an audit record.
- **Table `t`:** `JOIN` with `GROUP BY val2` (and `HAVING`), with `COUNT`/`SUM`/`MIN`/`MAX`/`AVG`, and with `ORDER BY val1 DESC [LIMIT n]`, e.g. `SELECT t.id, d.budget … ORDER BY val1 DESC`. A row of `t` whose department does not exist is not counted, as in the plain join (with one row in department 99: `COUNT` over `t` `4`, over the join `3`).
- **Casts:** `::double precision`, `::character varying(n)`, `::varchar(n)`, `::char(n)`, `::numeric(p,s)`, `::timestamp(p)`, `::jsonb`, `::json`, `::timestamp`, `::uuid`, `::bytea`, `::real`, `::float4`, `::smallint`, on parameters and literals. `::date` is `0A000 cast to type date is not supported` and `::text[]` `0A000 cast to type text[] is not supported` (`v0.9.9`: `0A000` WHERE form or `42601`).
- **Dynamic tables:**
  - expressions in the select list, `WHERE` and `RETURNING`: `+ - * /`, unary minus, parentheses, `||`, column against column, any comparison between two expressions, `COALESCE`, `LOWER`, `UPPER`, `LENGTH` and `->>`, with bound parameters. `INT` and `NUMERIC` mix as in PostgreSQL; `INT / INT` truncates. An expression item with `GROUP BY` must use grouped columns (`42803`). Describe gives int8, numeric or text and the name `?column?` unless the item has an alias. New errors as PostgreSQL gives them: `22012` division by zero, `42883` no operator for these types (`name + 1`, `LOWER(id)`), `42804` `COALESCE` types do not match, `54000` value over 64 KiB;
  - `ILIKE` and `NOT ILIKE` (ASCII case folding), `->>` in `WHERE` (`WHERE j->>'k' = 'x'`), `INSERT … DEFAULT VALUES` (with `RETURNING`; a `NOT NULL` column is `23502`);
  - `DISTINCT` with `GROUP BY`, aggregates, `HAVING` and expression items (rows already sent are kept in a hash table; `LIMIT` and `OFFSET` count distinct rows; an `ORDER BY` item outside the select list is `42P10`);
  - `GROUP BY` a JSONB column and joins on JSONB (see *Fixed*); a join with `WHERE name = d.dname` (column against column) is evaluated (`v0.9.9`: `22P02`).
- **TLS inside the server:**
  - `TLS_AES_256_GCM_SHA384` (0x1302): SHA-384 as a mode of the existing SHA-512 of `src/ed25519.t1`, HMAC and HKDF with 48-octet secrets, the AES-256 key expansion and 14 rounds in the bit-sliced AES. ChaCha20-Poly1305 is chosen whenever offered, else AES-128-GCM, else AES-256-GCM, so a client offering AES-256-GCM alone now connects (`v0.9.9`: alert 40 handshake_failure). ECDSA P-256 still signs and verifies SHA-256 as `ecdsa_secp256r1_sha256` requires;
  - name constraints (RFC 5280 4.2.1.10) of intermediate CAs and of the anchor, applied to every certificate below them: `directoryName` (the subject and `directoryName` entries of `subjectAltName`; the base must be a leading run of whole RDNs, compared octet for octet), `dNSName` and `rfc822Name` (ASCII case ignored). A name of a form with permitted subtrees must be inside one; a name inside an excluded subtree is refused; a `subjectAltName` entry of a form that is not checked (iPAddress, URI, otherName) is refused when the constraints name that form; a subtree with `minimum`/`maximum`, or constraints that cannot be read, refuse the chain. A violation ends the handshake with alert 42 bad_certificate. `nameConstraints` and `subjectAltName` are now understood extensions, so a critical one is no longer "unknown critical extension". A P-256 client certificate under a constrained intermediate (subject and 3 `subjectAltName` entries against 6 subtrees) costs `99,354,121` instructions per session;
  - `tools/tls/dudect.py`: a dudect-style timing test of each primitive on the native runtime (Welch's t over fixed and random secrets, with a planted-leak control). Results under *Verification*.
- **Tools:** `sweep_pg.py` scenario `role-txn` (`BEGIN; UPDATE; CREATE ROLE; COMMIT`); `txn_check.py` mode `insert`; `tools/proto/ext_client.py` prints `params n oid,oid,…` when n > 0; `tools/tls/ctcheck.py` primitive `gcm256`; `tools/tls/ref.py` does AES-256; `tools/tls/run_tests.sh` builds 16 vector programs (12 before) with SHA-384, HMAC-SHA384 (RFC 4231 cases 1–2), Expand-Label with SHA-384 and AES-256-GCM vectors (GCM test cases 13–16), and 22 new live cases; `tools/dyn/t1x.py` has `hot`, `cold` and `pack7` header directives (cold array reads behind a call, 7-bit packed messages; the other generated files are unchanged).
- **Test groups: 65** (`ALL 65`). New: sessions (60, `a10_sessions`), damaged and missing pages and role transactions (61, `b10_correct`), `TLS_AES_256_GCM_SHA384` and name constraints (62, `c10_tls`), extended protocol and table `t` (63, `f10_proto`), the sealed keyed journal (64, `p10_perf`), dynamic tables (65a–65e, `d10_dyn`).

### Changed
- **No answer before the `FATAL`** (see *Fixed*). In keyed directories, and in plain directories while pages are still lazy, a statement's answer leaves only when the statement ends. Instructions per run, `v0.9.9` against this release (correctness work's own build):

  | Workload | `v0.9.9` | `v0.9.10` | Change |
  |---|---|---|---|
  | Eager OLTP, 6,000 rows, 220 statements | `155,077,944` | `155,091,862` | `+0.01%` |
  | Eager large `SELECT` | `30,992,746` | `30,992,826` | `+80` |
  | Lazy OLTP | `130,960,102` | `131,836,855` | `+0.67%` |
  | Lazy large `SELECT` | `29,596,266` | `29,596,907` | `+641` |
  | Keyed lazy OLTP | `481,939,011` | `482,815,964` | `+0.18%` |
  | Keyed lazy large `SELECT` | `94,740,060` | `109,958,533` | `+16%` |

  A keyed directory always holds the answer, which explains the last row. A large undamaged answer is identical, octet for octet, to `v0.9.9`'s (md5).
- **Missing or cut-short page files are refused without a key**, and the plain `FATAL` text is new (see *Fixed*).
- **Role statements follow the transaction** (`v0.9.9`: `25001`). Under `--sessions` a login waits while another session has a role transaction open.
- **Extended protocol:** a Describe (statement or portal) of a `SELECT` never runs it; some descriptions differ from `v0.9.9` and are now right; a statement the server cannot describe answers NoData. ParameterDescription has the real count and OIDs. `22P02` messages name the parameter's type (`bigint`, `smallint`, `real`, `double precision`, …; `v0.9.9` said `integer` for every integer type). New `22003 smallint|integer|bigint out of range` and the two `0A000` cast refusals. A leading `+` is accepted on integer and numeric values. psql's `\gdesc` query (it starts `SELECT name AS "Column",`) may be up to `4,607` octets, the extended-protocol limit; every other simple-query statement keeps the 512-octet limit.
- **Under `--sessions`:** an insert inside an overlapping transaction may land on another page than its home page. The front end keeps 160 page epochs of row changes (at most 64 pages × 160 entries) and accepts `val2 = val2 ± n` as a single-row statement.
- **TLS:** a client offering only `TLS_AES_256_GCM_SHA384` connects. A chain through a CA with `nameConstraints` is evaluated: accepted when the names satisfy them, else alert 42 (`v0.9.9` refused every such intermediate with alert 43 unsupported_certificate, and ignored constraints on the anchor, so a chain `v0.9.9` accepted under a constrained anchor can now be refused). A critical `subjectAltName` is accepted. The TLS module no longer carries its own SHA-256 compression: it uses the one in `src/crypto.t1` (new public routine `शाआरम्भः`, which also replaces its three inline copies of the start values) and the SHA-512 of `src/ed25519.t1`. That removed `8,488` octets of server image before the new suite and name constraints were added (about `2,000–2,250` and `3,640` octets), and made handshakes cheaper (instructions, TLS work's own build):

  | Session | `v0.9.9` | `v0.9.10` |
  |---|---|---|
  | P-256 client certificate under a P-256 CA | `79,636,932` | `77,670,825` |
  | P-256 client certificate under an RSA-2048 CA | `103,182,430` | `101,430,119` |
  | Client certificate with two intermediate CAs | `116,762,215` | `114,058,074` |
  | ECDSA P-256 server certificate | `47,090,990` | `45,210,860` |

  Seal of 1,024 octets: AES-256-GCM `2,510,530`, AES-128-GCM `2,002,338`, ChaCha20-Poly1305 `679,395` (these single-operation figures now include about `55K` of one-time set-up of the `Ed25519` module, which the test's `setup` now calls). A session with a 3,000-octet line each way and a KeyUpdate: AES-256 `65,124,382`, AES-128 `60,324,816`; a handshake and one record each way over AES-256 with ALPN `53,268,869`.
- **Keyed writes: one encryption per image.** A multi-file commit in an encrypted directory encrypted the whole `KOSHAJN2` journal, then encrypted every image again for its own file, and wrote the write-order table after each file. Such a commit now writes a sealed journal `KOSHAJS2`: the `KOSHAJN2` layout whose records are already the format-3 encrypted images of their files, each with its own key, write number and tag; the journal file itself is not encrypted again. The journal write is the commit point; each sealed image is then written into its file, and the write-order table `गुप्तक्रमाः` once, after the last file. All files of one such commit carry the same write number (they were consecutive). At start a `KOSHAJS2` journal is checked with the `KOSHAJN2` length and sum rules, and every image must open with its own key and must not be older than the write the table records; otherwise the journal is dropped. A re-key (fixed write number) or a held marker write uses the `v0.9.9` path, and one-file keyed commits still use `KOSHAJ1S`. Separately, the CLI no longer encrypts and writes the index file `कोषवृक्षः` and department file `कोषविभागः` when the file on disk is a format-3 image whose write number the table records and whose plaintext equals the new image (CLI only; the routine is not in the server image). The index file changes on every `insert` and `update`, in plain directories too, so this mostly helps the department file. Keyed/plain instructions, CLI, same secret and commands (performance work's own build):

  | Command | `v0.9.9` plain | `v0.9.9` keyed | ratio | `v0.9.10` plain | `v0.9.10` keyed | ratio |
  |---|---|---|---|---|---|---|
  | `bench-ops 6000`, fresh directory | `123,213,596` | `323,720,667` | `2.63` | `123,212,993` | `247,165,202` | `2.01` |
  | `insert` on 6,000 rows | `162,459,831` | `309,264,012` | `1.90` | `162,458,628` | `277,482,616` | `1.71` |
  | `update` | `162,663,914` | `309,501,511` | `1.90` | `162,663,017` | `277,759,665` | `1.71` |
  | `insert` (second) | `160,696,558` | `307,582,201` | `1.91` | `160,695,355` | `275,777,345` | `1.72` |
  | `status` | `84,700,622` | `148,901,796` | `1.76` | `84,700,316` | `148,901,557` | `1.76` |
  | `bench-ops 6000` on the 6,002-row directory | `291,758,571` | `637,077,868` | `2.18` | `291,757,980` | `528,381,240` | `1.81` |

  Outputs are identical for plain and keyed, and for `v0.9.9` and this release.
- **Cost of a session over `pgwire`** (instructions, merged build, `2026-12-11`; the `psql` TPC-B sessions of `make postgresbench`, and the same recorded sessions replayed on the `v0.9.8`, `v0.9.9` and `v0.9.10` images the same day, with identical output md5):

  | Session | `v0.9.8` | `v0.9.9` | `v0.9.10` | Against `v0.9.8` | Against `v0.9.9` |
  |---|---|---|---|---|---|
  | 50 transactions, Simple Query (replay) | `1,641,853` | `1,672,759` | `1,673,881` | `+1.95%` | `+0.07%` |
  | 50 transactions, Extended Query (replay) | `2,673,054` | `2,761,426` | `2,738,132` | `+2.4%` | `−0.8%` |
  | Mixed 20-statement session (replay) | `1,911,735` | `1,929,947` | `1,931,482` | `+1.0%` | `+0.08%` |
  | 500 transactions, Simple Query (`make postgresbench`) | `14,431,339` | `14,745,608` | `14,757,080` | `+2.3%` | `+0.08%` |
  | 50 transactions, Extended Query (`make postgresbench`) | `2,673,023` | `2,769,808` | `2,746,514` | `+2.7%` | `−0.8%` |

  The performance work made four changes on this path: the fast path for `UPDATE t SET val1 = n WHERE id = k` now runs before the `val1 = val1 ± n` parser (Extended `UPDATE` had gone from `10,563` to `13,586` instructions in `v0.9.9`); two per-message calls are guarded inline; the plain socket is tested first in the send routine; a one-file `COMMIT` writes its single image without the 16-slot loop (`−67` instructions per `COMMIT`). On that work's own build the Extended Query session was `2.0%` below `v0.9.8` and the Simple Query sessions `1.2–1.4%` above it. **The merged build does not keep that gain:** the other parts' additions on the per-message path took most of it back (they were not profiled one by one), and one of the guarded calls belonged to the Describe capture path that the merge removed. The sessions remain above `v0.9.8` (see *Known limits*).
- **CLI native workloads** (instructions, `v0.9.8`, `v0.9.9` and `v0.9.10` images measured the same day): every run is within `0.01%` of `v0.9.9`: default run `2,573,928` → `2,573,937`, `bench-ops` `28,113,303` → `28,111,512`, `bench-ops 4000` `100,461,123` → `100,457,496`, `xbench 0` `63,078,671` → `63,075,023`, `vbench` `127,961,987` → `127,960,175`, `gbench` `163,377,190` → `163,375,378`, `tpcb 10000` `30,744,450` → `30,740,823` (`v0.9.8` `31,422,925`).
- **Dynamic tables:** the extra cost of `v0.9.9` on scans and plain inserts is recovered (cold array reads moved behind a call outside routines marked `hot`; a single-comparison `WHERE` calls `cond()` directly; `produce()` and `collect()` no longer call `rowat()`). Instructions (dynamic-table work's own build; `v0.9.9` measured in the same run):

  | Measure | `v0.9.8` | `v0.9.9` | `v0.9.10` |
  |---|---|---|---|
  | One full scan with `WHERE`, 32,768 rows | `12.8M` | `16.65M` | `12.68M` |
  | Session with `SELECT COUNT(*) FROM big WHERE v > 7`, 32,768 rows | `75.18M` | `80.23M` | `76.07M` |
  | 2,000 `INSERT`s without keys in one transaction | `74.27M` | `79.47M` | `75.85M` |
  | One scan of 2,000 rows (Test 65e) | `1.277M` | `1.588M` | `1.335M` |

  Statements refused in `v0.9.9` with `0A000`, `42703` or `22P02` are answered (see *Added*); JSONB `=`, `<>`, `UNIQUE` and lookups compare by value, so a `UNIQUE` or `PRIMARY KEY` JSONB column refuses a value equal by number (`'1.0'` after `'1'`). Forms now read as expressions can give an expression error (`42883`, `42804`, `22012`) where they gave "invalid value" or "WHERE form not supported"; `WHERE NOT;` and `WHERE id = 1 OR;` still give "WHERE form not supported".
- **Server image** `build/kosha_pg.elf`: `1,007,936` octets (`971,808` in `v0.9.9`, `+36,128`); the toolchain accepts `1,047,213`, so `39,277` octets are left. Measured on each work's own build: sessions `+4,648`, correctness `+7,840`, TLS `−2,592`, dynamic tables `+13,624`, extended protocol `+7,416` (the removed Describe capture routines pay for part of it), keyed journal `+5,280`. **CLI image** `build/kosha_t1.elf`: `559,677` octets (`553,685`, `+5,992`).
- `kosha-serve --help` names the three suites in order of preference and the name-constraint rules.

### Upgrading from `v0.9.9`
- **Keyed multi-file commits write a `KOSHAJS2` journal.** `v0.9.9` directories are read and upgraded on the next write; the `KOSHAJN2` and `KOSHAJ1S` journals are still read and applied. A non-empty `KOSHAJS2` journal exists only between the journal write and its emptying (a process ended mid-commit, or a single-session server, which empties the journal before its next write). `v0.9.9` reads such a journal as an encrypted image, fails, and **drops it** without halting: measured on the stop right after the journal write, `v0.9.9` starts with the old rows (sum 20) where this release starts with the new rows (sum 80), and if some of the files had already been written, `v0.9.9` leaves a torn commit. **Before going back to `v0.9.9`, start the directory once with `v0.9.10`, so that it applies or drops any journal.** Data files, the write-order table and the empty journal (64 octets) keep the `v0.9.9` format.
- **A plain directory with a missing or cut-short page file that the manifest says holds rows is refused** (`v0.9.9` served the other rows and lost the page's rows at the next write). Run the CLI (`status`) on a copy before upgrading.
- **Dynamic tables:** no file format changed. A store may hold JSONB keys that are equal by value but spelled differently (`'1'` and `'1.0'` under `UNIQUE`); they stay, a lookup returns both rows, and a new equal value is refused with `23505`. A store used by this release and then by `v0.9.9` compares JSONB by spelling again, so `v0.9.9` may accept a value this release refused.
- **Role catalog and audit log** keep their `v0.9.9` formats; a directory written by this release with role transactions is read by `v0.9.9` as before.
- **Clients:** review against *Changed*: no rows or tag before a `FATAL`, NoData for a Describe the server cannot describe (or of a table the role may not read), non-zero ParameterDescription, `22P02` texts naming the type, `22003` ranges, JSONB keys and groups by value, the new dynamic-table SQLSTATEs.
- **TLS:** a client-certificate chain under an anchor with `nameConstraints` is now checked against them and can be refused. Run `scripts/kosha-front`, `scripts/kosha-serve` and `build/kosha_pg.elf` of the same release.
- Tests changed on purpose: Test 42 (`proto.sh`, role statements in transactions), Test 53 (`proto3.sh`: the untyped `name` `UPDATE` is `UPDATE 1`; `'q'::int8` names `bigint`), Test 50 (`tls3.sh` step 7: a CA with `nameConstraints` is accepted), Test 38 (`tfixes.sh`: `SELECT COUNT(*) FROM t JOIN depts d ON t.val2 = d.id` was listed as refused and now answers `3`), Tests 39a (`dyn.sh`), 44b–44e (`dyn2.sh`), 44h–44i (`dyn3.sh`): statements `v0.9.9` refused that now run were replaced by forms still refused, or their expected answers and SQLSTATEs updated.

### Known limits
- **Sessions:** every `COMMIT`/`ROLLBACK`, every autocommit write, DDL, writes to other stores (dynamic tables, vectors, graph, text, roles), logins, and any statement other than the single-row shapes (and the rest of its transaction) still run one at a time. A transfer that reads a row and then writes a computed value without `FOR UPDATE` still upgrades locks and draws many `40P01`; use `val1 = val1 ± n` or `FOR UPDATE`. Transfers that take two rows in opposite orders get `40P01`, as in PostgreSQL. `val2 = n`, `val1 = val2 + n`, `val2 = val1 + n` and other expressions are refused; `val1 ± n` and `val2 ± n` need `WHERE id = k`. `SELECT SUM(val2) …` and `SELECT SUM(val1) … WHERE id > k` are "statement not supported". Clients must retry on `40001`, as with PostgreSQL: an insert still gets it when all 64 pages are full, or when a page is over 512 rows only because of other sessions' rows (only the session's own most recent insert is moved; not seen in any run), and a manifest over 131,200 octets still makes the server read every page again. The cost of re-reading a large manifest was not measured; throughput before and after the insert and page-log fixes could not be measured reliably on the shared machine. Overlap at one client was `6–9%` below `--serial-transactions` in `v0.9.9`: the row-change report costs about `76,000` instructions per transaction, and the server's output reaches the front end in pieces of a few octets. A buffered send path was built and measured and **not adopted**: the host's socket device takes one octet per store, so the client still receives pieces, and the buffered server cost `+94%` instructions on the Simple Query session of 50 transactions and `+65%` on the Extended one. With TLS pass-through every request takes the turn alone; letting the server report each statement's class over type-251 records would be a new exchange per statement, estimated at `1.5–2.5 KB` of server image and about 200 lines of front end, and was not made. `pgbench` with more clients than `--sessions` fails at the SSL exchange after the 64 s queue timeout. A runaway statement runs up to 10¹² instructions. Changes made by the CLI while the front end runs are seen at the next turn. `SELECT` without `ORDER BY` can return rows in a different order in different sessions.
- **Direct connections** (no front end) are still dropped after 30 s idle. This is the host runner's limit (`W-377`, no setting).
- **Role statements in transactions:** the path where another session's catalog change arrives while a role transaction has unsaved changes (`40001`) is not tested. A login under `--sessions` waits for an open role transaction to end. Only the audit entries the ring holds (64) are added again after a rollback. `DROP ROLE` answers the tag `DROP TABLE` (PostgreSQL: `DROP ROLE`), as in `v0.9.9`.
- **Damaged files:** a keyed directory holds every answer until the statement ends (a large keyed `SELECT` costs `16%` more instructions); in a plain directory answers are held while pages are lazy. A RowDescription already sent for a Describe of a portal is not taken back when the Execute then fails on a damaged page (found on the correctness work's own build, before the extended-protocol work's Describe design was merged; not checked on the merged build). Damage to the manifest found after a statement has started has no test of its own. Directories from before `v0.7.0` keep a checkpoint counter in manifest word 32 whose low 8 bits can look like a bitmap, so a missing page there may not be required; no such directory was available to test. With the extended protocol the host sometimes resets the connection after the `FATAL` (about 1 in 6 runs of the case, also on `v0.9.9`).
- **TLS inside the server:** no AES-CCM suites. No RSA server key (a CRT RSA-2048 signature is estimated at `434M` instructions or more, above the ~300M limit; not changed in this release) and no RSA client key; RSA anchors only at 2,048 bits, no RSA-PSS; no SHA-384 or SHA-512 certificate signatures (`ecdsa-with-SHA384`, `sha384WithRSA`) and no P-384. At most three sent certificates; no certificate policies; revocation is the fingerprint list, read when a server process starts. Name constraints: the RFC 5280 rule that applies `rfc822Name` constraints to an `emailAddress` attribute of the subject when there is no `subjectAltName` email is not applied; self-issued intermediates are not exempted (stricter than RFC 5280: a self-issued key-rollover intermediate outside a permitted `directoryName` is refused); `directoryName` is compared octet for octet, not after RFC 4518 string preparation; the CN is not checked against `dNSName` constraints; `iPAddress` and URI constraints are not evaluated; the cost of the constraint check alone was not isolated. An `Ed25519`-signed certificate with a to-be-signed part over 1,024 octets, and any certificate over 4,096 octets, is refused. Names are compared octet for octet. Validity dates are checked only when `.clock` exists. A P-256 client certificate under a P-256 CA costs `77.67M` instructions per handshake on the TLS work's own build (`79.48M` on the released `v0.9.9`); `Ed25519` under `Ed25519` `87.51M` on the released `v0.9.9`. AES-256-GCM costs `3.7` times ChaCha20-Poly1305 to seal. `SCRAM-SHA-256-PLUS` is not offered for an `Ed25519`-signed certificate. A role literally named `@tls` would share signatures with the front end. **Constant time on a real CPU:** the dudect-style test found no timing difference (no |t| ≥ 4.5) for X25519, P-256 k·G, ECDSA signing, AES-128-GCM, AES-256-GCM or ChaCha20-Poly1305, at a resolution of about `2–5 µs` at the median crop and `6–17 µs` over all samples, on a loaded machine; a difference of a few hundred nanoseconds would not be seen. This is not a claim of constant time.
- **Encryption at rest:** keyed writes cost about `1.71` times a plain write (`bench-ops 6000` `2.01` on a fresh directory, `1.81` on a populated one): every page write is encrypted once, and the index file changes on every `insert` or `update` (in plain directories too) and is encrypted each time; an incremental index would be a larger format change. Keyed `status` (`1.76×`, reads only) was not addressed. The one-file `KOSHAJ1S` writer was kept (merging it into `KOSHAJS2` would save about 1.3K octets but add copies to every keyed one-file `COMMIT`). A put-back of a copy taken after the last `--anchor` line, put-backs between runs without `--anchor`, plain directories (no write-order table), and anything done with the master key are not detected. Files never recorded are not tracked; a deleted or replaced file is noticed when it is read, not at start. A directory still carrying a format-2 marker can be returned to the pre-upgrade behaviour by putting back that marker and deleting the table. After a damaged or older audit log the next audited action starts a new chain, and from then on only `--anchor` shows the break. `tde-status` per-file lines judge tags only. An unrecognised role catalog still loads as "no roles". With a key, a page written inside a commit journal is read once more by the next session.
- **Durability:** a single-process server leaves its last journal on disk and the next start applies it again (idempotent). Under `--sessions` with a key the journal is emptied after each commit with an encrypted 64-octet write. A damaged journal met in a shared turn is left alone until the next turn held alone. CLI single-file saves whose buffer is copied use the general journal format. The host writes a file in one call, so stops inside a write cannot be made; the sweeps damage the journal and the named files after the fact. With `--coarse 12 --torn` the `role` and `role-txn` scenarios, and keyed `single-file`, fail in the harness ("no stop left a journal", "not the state before the commit"); the same happens with the `v0.9.9` harness on `v0.9.9`, the suite never runs them coarse, and the full runs pass. `tools/crash/sweep_shared.py` now bisects on "a journal is left, `COMMIT` answered, or a data file already differs" because the shorter window of the sealed journal made the old predicate land after it.
- **Dynamic tables:** `INSERT … SELECT` and joins with table `t` are refused (the join was not attempted: about 1.4K octets of the dynamic-table image budget were left). `ORDER BY` a JSONB column is `0A000` (it needs jsonb's ordering of types and containers). An expression is parsed again for every row: `SELECT COUNT(*) FROM big WHERE v + 1 > 8` costs `200.7M` instructions on 32,768 rows (about `6,100` a row) against `12.7M` for a simple comparison; compiling an expression once per statement needs word arrays, about 35K octets of image in a first version. Refused (`0A000` unless stated): `IS [NOT] NULL` in the select list or `RETURNING`, `ORDER BY` an expression or its position, `GROUP BY` an expression, `UPDATE … SET col = expression` (`22P02 invalid value`), `CASE`, `CAST` and `::`, functions other than `COALESCE`, `LOWER`, `UPPER`, `LENGTH`, more than one aggregate `ORDER BY` key, `COUNT(DISTINCT col)` (`42703`), subqueries, `DISTINCT ON`. Differences from PostgreSQL in answered queries: `NUMERIC` prints four decimals (`110.5000`), `INT` columns and expressions are described as int8 (PostgreSQL: int4), function items are named `?column?` (PostgreSQL: `lower`, `length`, …), `ILIKE` folds ASCII only, untyped literals in expressions are not coerced (`tags->>'lvl' > 1` is `42883`, as in PostgreSQL). The overflow check above 999,999,999,999,999,999 and the 64 KiB `54000` have no test of their own. `RETURNING` of an `UPDATE` without an index returns rows in row order. `TIMESTAMP` takes no time zone. 8 columns, 16 tables, 32,768 rows, simple-query statements up to 512 octets. Files beyond the end of a compacted store stay on disk as 40-octet headers and are reused when the store grows. An untyped number bound to `name = $n` is sent as text for any table; whether a dynamic table with an integer column called `name` accepts it was not tested.
- **Table `t`:** a fixed set of statement forms. A `JOIN` with `GROUP BY`, aggregates or `ORDER BY` takes the forms `t` already has: `GROUP BY val2`, `ORDER BY val1 DESC`, at most 64 rows for `ORDER BY`; `budget` must be written `d.budget` (a bare `budget` is `42703`); `SELECT *` with `GROUP BY` is refused. Lazy loading does not help when keys are spread randomly over pages, and the first session after a CLI write pays a full load.
- **Extended protocol:** ParameterDescription infers types only from `$n::type` and `name = $n` (`UPDATE t SET name = $1 WHERE id = $2` without Parse OIDs reports `25,25`, PostgreSQL `25,23`; int4 is not inferred from `id`, `val1` or `val2` because a dynamic table may have a text column `id`); a Parse OID the server does not know (such as 1082 date) is reported as 25. A Describe of a `SELECT` on a table the role may not read answers NoData (PostgreSQL: a permission error); so does a Describe the server cannot recognise (a missing table, a `WHERE` form table `t` refuses such as `id = $1 AND val1 > $2`, `SELECT 'abc'`). Casts are accepted but not applied: the sizes of `numeric(p,s)`, `varchar(n)` and `timestamp(p)` are dropped, not enforced; `::date` (no date type) and `::text[]` (no arrays) are refused. `\gdesc` prints `???` for types outside 16, 17, 19, 20, 21, 23, 25, 700, 701, 1042, 1043, 1114, 1700, 2950, 3802. A statement in a multi-statement string, or a single statement over 512 octets, is still limited to 512 octets (raising it would change Test 31b).
- **Cost against older releases: the `pgwire` sessions still cost more instructions than in `v0.9.8`.** On the merged build the Simple Query session of 50 transactions is `+1.95%`, the 500-transaction session `+2.3%` and the Extended Query session `+2.4%` (replay; `+2.7%` in `make postgresbench`) above `v0.9.8`, and the Extended Query session is `14.8%` above `v0.9.6`'s `2,391,832`. About `+350` instructions per `COMMIT` remain from the `v0.9.9` one-file journal (three writes instead of one), and about `+21` per message was not located on the performance work's build; the other parts' additions per message were not profiled. The octet loop of `सरलपठनम्`, about 47% of a Simple transaction's instructions, was not rewritten. Packing the 17 remaining literal runs with `tools/build/pack.py` would save `4,360` octets of image but cost `+1.6%` instructions on Simple sessions, and was not done. Workload A start-up was not changed by the code (41 interleaved runs on the performance work's build: median `7.14 ms` against `7.43 ms` for `v0.9.9` and `6.47 ms` for `v0.9.4`; the default run's code path did not change, so the difference is noise); the journal's two writes account for about `0.54 ms` of the gap to `v0.9.4`, and removing the duplicate manifest probe (tens of µs expected) was not done.
- **Weak password verifiers** are still not upgraded by the server; policy 2 makes the owner set a new password, which does not undo an exposure. `v0.9.7` reads policy 2 as 0.
- **Toolchain:** a module whose name contains an ASCII digit is left out of the image without an error (Test 45 checks the server modules).
- **Benchmark scripts:** the fixed ports (15543–15548, 15449–15451) collide when two benchmark runs share a machine, and `tests/bench.sh` recompiles `build/kosha_t1.elf` in place.
- **Not measured on the released `v0.9.9` build or on this build:** `pgbench` through `--sessions` at 8 and 16 sessions, the transfer checker (`txn_check.py`, plain and keyed) and 100 and 250 simultaneous `psql` clients (the `kosha-front --sessions` table in `BENCHMARKS.md` is still the `v0.9.8` report's). The benchmark figures that `BENCHMARKS.md` had labelled as measured for `v0.9.8` (native `tpcb` throughput, PostgreSQL `pgbench` P50/P95/P99, per-query complex times, vector/graph breakdowns, the native footprint) were re-measured on this build; the PostgreSQL RSS of the old wire row (`33.69 MB`) has no counterpart in the new outputs. Nothing was measured in Low Power Mode.
- Not reproduced or not explained: the `pgbench` abort at `COMMIT` and the `v0.9.2` `make bench` failure (carried from earlier releases); one earlier whole-suite run of the keyed-journal work stopped in Test 51 (`sessions3`) with no message and passed alone and in the next full run (counted as load-dependent; cause not found); the released `v0.9.8` CLI counted `7,888` instructions more on `2026-12-10` than in the `v0.9.9` measurement, in plain and keyed runs alike (ratios unaffected; cause not looked at); one `Ed25519`/`Ed25519` TLS case is `+1.6%` against `v0.9.8` while the others did not move (cause not looked at).

### Verification
- `make test`: `ALL 65` groups, 90 check lines, exit status 0 on the merged build (`2026-12-11`). Before it passed, Test 38 (`tests/groups/tfixes.sh`) was corrected: it listed `SELECT COUNT(*) FROM t JOIN depts d ON t.val2 = d.id` as refused, and the extended-protocol work made that join with an aggregate work, so the test now expects `3`.
- Six parts of this release were developed on their own copies of `v0.9.9` and merged; one more checked the released `v0.9.9` build. Figures say where they were measured; **a figure from a part's own build is not a measurement of the merged build.** While merging, the extended-protocol work's design (a Describe never runs the statement) replaced the Describe capture path, so the correctness work's and the performance work's edits to that path were dropped. Each part's own whole-suite run (`ALL 59` plus its new group run alone) exited 0, except the extended-protocol work, which ran Tests 42, 53, 54 and its own group only.
- Released `v0.9.9` build (`make build` reproduces `971,808` and `553,685` octets), AC power, `powermode 0`, load average 3.3–60 from other work (instruction counts do not depend on it): keyed writes `1.90×` a plain write (CLI `insert` on 6,000 rows `162,434,629` plain against `309,238,837` keyed; `status` and `find` `1.77×`; `bench-ops 6000` `2.63×`, up from `2.55×` on `v0.9.8` because the plain run got `4.6%` cheaper). `tools/tls/run_tests.sh` passes (all 74 live tests and the generator byte-for-byte check); the `v0.9.9` P-256 table holds within `0.2%` (P-256 client certificate under a P-256 CA `79,479,832`, two intermediates `115,641,336`, RSA anchor `103,189,139`, ECDSA server certificate `47,088,263`); `ctcheck.py` one count per primitive (ECDSA one per DER shape). Crash sweeps, 0 failures in every one: CLI plain, all 11 scenarios (4,621 runs); CLI with the key outside the directory, all 11 (12,741 runs), **including `freeze-aborted` with a key (63 writes, 1,183 runs) and cut-short files in an encrypted directory (9–33 cases per scenario) for the first time**; server plain and keyed `--torn`, 7 scenarios with `role` (1,571 and 3,122 sessions; 3–18 cut-short file cases per scenario with a key); sessions, 177 stops; `sweep_shared.py` plain and keyed.
- Correctness work's own build: Test 61 3 of 3 standalone runs (it fails on `v0.9.9` at its first damaged-page case); `sweep_pg.py --torn` full runs `role` (plain 10 stops, keyed 27), `role-txn` (11 and 31), `single-file` plain and keyed: 0 failures; `sweep.py --journal-checks` plain and keyed, all 10 scenarios: 0 failures; `audit-verify` 1 after role commits and rollbacks; role transactions also checked under `kosha-front --sessions 4`.
- Keyed-journal work's own build, master key outside the directory: `sweep.py --journal-checks --key-file` `insert`, `update`, `delete`, `update-encrypted` (174–178 runs each, `KOSHAJS2` journals of 625–713 octets), `freeze-full` (342 writes, 6,996 runs), `sweep_pg.py --scenario transfer --key-file --torn` (340 sessions): 0 failures. An intermediate build failed them (a status array of length 0 written at element 0 faulted recovery at start-up); the results are from the fixed build.
- TLS work's own build: `tools/tls/run_tests.sh` 284 PASS, 0 FAIL, `LIVE 96/96`; `ctcheck.py` one count each: X25519 `11,527,492`, P-256 k·G `12,727,580`, AES-128-GCM seal/open `2,002,338` / `2,004,456`, AES-256-GCM seal `2,510,530`, ChaCha20-Poly1305 `679,395` / `681,480`, ECDSA `14,727,002`–`14,727,032` over 4 DER shapes. `dudect.py`, 109,890 samples per primitive: max |t| over 5 crops X25519 `0.95`, P-256 k·G `1.23`, ECDSA signing `1.69`, AES-128-GCM `1.63`, AES-256-GCM `2.06`, ChaCha20-Poly1305 `1.69`; the planted 10 µs control `11.89` at the median crop (`4.26` over all samples).
- Sessions work's own build: Test 60 and Tests 31, 49, 50, 51 passed with the final server and front end; the `v0.9.10` changes add `0.07%` and `0.25%` instructions to the Simple and Extended Query sessions of 50 transactions on that build.
- Dynamic-table work: every expected output of Tests 65a–65d was produced by KoshaDB and compared with PostgreSQL 17 (SQLSTATEs compared; `NUMERIC` scale and int8/`?column?` descriptions differ as listed).
- Extended-protocol work: `pgbench -M extended` and `-M prepared` through `--sessions 4`, 20 of 20; audit log unchanged by `\gdesc`.
- GitHub's language bar counts the engine as Assembly (76.4%); the `.gitattributes` overrides of `v0.9.9` are applied.
- Benchmarks (merged build, median of 3 runs per tier, `2026-12-11`, **on AC power, `powermode 0`**, load average 2.8–4.0): Workload A `11.5 ms` against PostgreSQL `17.12` `27.5 ms` (`2.39×`), B `16.0` / `46.0` (`2.88×`), C `26.0` / `51.0` (`1.96×`), complex Q1–Q5 `18.0` / `41.0` (`2.28×`; compute `9.0` / `18.10`, `2.01×`), Q6 `9.0` / `29.0` (`3.22×`), vector `24.0` E2E, `19.0` compute against `60.75` (`3.20×`), graph `25.0` compute against `3,396.00` (`136×`). KoshaDB's wall-clock figures are `1.0–2.0 ms` above the `v0.9.9` report (A `10.0` → `11.5`, B `14.0` → `16.0`, C `25.0` → `26.0`, graph `28.0` → `30.0`; the complex tier's spawn-and-reload baseline `8.0` → `9.0`) while the native instruction counts did not move (above); PostgreSQL's own figures moved the same way (A `25.0` → `27.5`, Q1–Q5 `39.0` → `41.0`, Q6 `25.0` → `29.0`, `pgbench` `-s 10 -c 16` `22,724` → `21,465 TPS`). The cause of the KoshaDB step was not measured; the native Mach-O is printed as `12M` (`11.3 MB` in `v0.9.9`). Live wire, one client: `263–556 TPS` (50 transactions, median `294`), `714–820` (500, median `725`), `250–278` (Extended Query, median `263`); PostgreSQL `1,667` / `5,556` / `2,500 TPS`. KoshaDB peak RSS `5.31 MB` (`1.67 MB` footprint; `5.62 MB` in `make postgresbench`); PostgreSQL `61.81 MB` (`make postgresbench`) and `65.53 MB` (`make bench`) (higher than the `v0.9.9` report's `33.45` / `44.67 MB`; this is PostgreSQL's resident memory on the day, not the new count, see Fixed). CLI compile `6.26 s` (`5.82 s`). Full tables in [BENCHMARKS.md](./BENCHMARKS.md).

---

## [v0.9.9] — Closing the `v0.9.8` Known Limits: `val1 = val1 ± n` & Lazy Loading in Overlapping Transactions, Every Commit Journalled, Deleted Files & Put-Back Directories Detected at Rest, TLS Pass-Through with Sessions, Faster P-256, an Index & `DISTINCT`/`HAVING`/`LIKE`/`RETURNING` for Dynamic Tables, 16 Typed Parameters & `\gdesc`, Damaged Pages Refused

The `v0.9.8` notes ended with a list of known limits. This release works through that list; what is left of it is under *Known limits*. A check of the released `v0.9.8` build also found a fault that lost committed rows when a row page was damaged in a directory without a key (`v0.9.7` has it too); it is fixed. Several answers change (a damaged page or a missing recorded file now stops the process, Execute without Describe sends no RowDescription, JSONB `=` compares values, casts and typed parameters, new dynamic-table statement forms), so read *Changed* and *Upgrading* first.

### Fixed
- **A damaged row page in a directory without a key was read as an empty page.** Reproduced on `v0.9.8`: one flipped bit in `कोषपृष्ठम्११` (368 rows) of a 6,000-row table, or the file cut to 100 octets; `SELECT * FROM t WHERE id = 5999` answered `SELECT 0`, `SELECT COUNT(*) FROM t` answered `5632`, and `INSERT INTO t VALUES (7001, 1, 1)` answered `INSERT 0 1` and rewrote the page as an 80-octet page holding one row: the 368 committed rows were lost, with no message. The CLI did the same (`status` 5,632 keys, `find 5999` "not found"; even `make run` rewrote the page). A page whose format word or CRC-32C fails now stops the process as a failed encryption tag does: the server answers `FATAL XX001` and closes the socket, the CLI prints `गुप्तदोषः | 6 | कोषपृष्ठम्`, and nothing is written. Through `kosha-front --sessions` the session gets `XX001` and the directory is not changed. With a master key this path already worked.
- **A commit of one file was written directly** and a write cut short left a damaged file with nothing to repair it from (reproduced on `v0.9.8` with `sweep_pg.py single-file --torn`: the file cut in half, emptied or missing cannot be repaired). Every commit now goes through `कोषदैनिकी`. A row page or manifest image is written as the whole journal and then into its file; with a key the journal is the file's encrypted image followed by `KOSHAJ1S` and the target number ("sealed"), so it is encrypted once. Cost per commit, psql Simple Query session of 50 transactions: plain `27,290` → `27,676` instructions (`+1.4%`), keyed `419,531` → `423,578` (`+0.96%`).
- **The role catalog, ring-fence rules and audit log were outside the commit.** `कोषअधिकारः`, `कोषपरिमण्डलः` and `कोषसुरक्षालेखः` are now written as one commit; `कोषनीतिः`, `कोषजालताला`, `कोषसत्रगणकः` and `कोषप्रतिनिधिगणकः` are each a one-file commit. A new sweep scenario `role` (auth-init, password login, `CREATE ROLE`) shows the role with its password, or no role, at every stop.
- **Two sessions in shared turns both applied a journal left by an ended process.** Reproduced on `v0.9.8` (the `v0.9.8` notes listed it as not reproduced): both processes applied it in 6 of 6 runs, plain and keyed; with a key, one session was disconnected in 3 of 6 runs (5 of 6 in `tools/crash/sweep_shared.py`) with `गुप्तदोषः | 9 | गुप्तक्रमाः`, because the two processes wrote disagreeing write-order tables, and in one run the next `INSERT` was lost. A process in a shared turn now never writes a journal; it reads file images through it, and the next turn held alone finishes it. Same set-up: 0 failures in 6 plain and 6 keyed runs, one application per journal.
- **A deleted data file was not compared with the write-order table.** Reproduced on `v0.9.8` (keyed): `rm कोषपृष्ठम्५`, then `select 0`, showed the rows of the other pages as if nothing were missing; after `tde-rekey`, deleting `कोषलेखकुञ्जी` made `audit-verify` print only `लेखपरीक्षा | 0 | 1 | 0`, which reads as a tampered log. A file whose write the table records and which is missing, emptied (0 octets) or replaced by a plain file is now refused (`गुप्तदोषः | 9 | <name>`; server `FATAL` "encrypted data file failed its integrity check"). The audit-chain key `कोषलेखकुञ्जी` is now tracked. A refused login counter `कोषसत्रगणकः` gave the FATAL "server policy requires the host clock"; it gives the integrity FATAL now.
- **Lazy loading stopped at the first overlapping transaction.** Reproduced on `v0.9.8`: at the first `BEGIN` that may overlap, the process loaded every page of table `t`. The server now reports whether every page is in memory in a private message `'l'`; the front end lets a statement inside an overlapping transaction run without a turn only when it is, and takes a shared turn otherwise. `BEGIN; SELECT; UPDATE; COMMIT` on 6,000 rows, `--sessions 8`, per process: plain `23,393,127` → `4,045,420` instructions, keyed `96,115,469` → `20,449,988`. Transfer checker with `forupdate` on a lazy 6,000-row directory: `30.4` → `63.8` commits/s.
- **In keyed directories every server process's first write made every other session reload everything** (the `full_reloads 14` per run listed as unexplained in `v0.9.8`). The key marker `कोषगुप्तिः` is written again at each process's first encrypted write, and the front end took it for an unknown change. It is no longer counted as a store. Keyed transfer checker, 12 s: `full_reloads` `34` → `0`.
- **A read of another store inside an overlapping transaction took table `t` alone**, so two sessions holding `t` shared waited for each other and one got `40P01`. Reproduced with the `v0.9.8` transaction code: `pgbench -c 4 -t 10` with `BEGIN; UPDATE` own row of `t`; `SELECT abal FROM pa WHERE aid = 1`; a one-row join of `t` and `depts`; `COMMIT` processed 10 of 40 transactions, 30 × `40P01`, in simple, extended and prepared mode. A single read-only `SELECT` that does not name `t` now takes a shared turn and no table lock; `SELECT .. FROM t [INNER] JOIN d .. ON a = b WHERE t.id = k` takes a shared row lock like `SELECT .. FROM t WHERE id = k`. Same script: 40 of 40 in every mode, front-end `deadlocks` 0.
- **Execute sent a RowDescription whether or not a Describe came first.** Reproduced on `v0.9.8`: Parse, Describe of the statement, Bind, Execute of the `t JOIN depts` query sent two RowDescriptions; `pgbench -c 4` with a vector `SELECT` aborted in all three modes with "server sent data ("D" message) without prior row description ("T" message)"; a Describe of a vector query answered the columns of table `t` (`id|val1|val2`). Execute now sends a RowDescription only after a Describe of the portal, as PostgreSQL does; a Describe of the statement is answered at once with ParameterDescription and RowDescription or NoData; a Describe of the portal without Execute is answered at Sync. The columns are the real ones for vectors, graph paths, `SELECT <n>`, `current_user` and `pg_tables`.
- **`tools/tls/gen.py` no longer reproduced `src/tls13.t1`**: the keep-alive record type 250 of `v0.9.8` was written into the source by hand, so `tools/tls/run_tests.sh` failed its first check and a regeneration would have dropped the keep-alive. The generator has it now; `gen.py --check src/tls13.t1` passes and the suite runs it (Test 55).
- **Test harness race** (the cause of the `v0.9.8` Test 25 flake, reproduced 2 times in 37 runs): a server's error file still held the previous server's `socket: listening` line, so the wait could end before the new server listened; `psql` got "connection refused" and the new server waited 30 s for nobody. Each server's error file is now emptied before it starts, in every group. With that change, 30 of 30 runs under the same load passed.
- **A rewrite of the manifest `कोषसूची` under `--sessions` made every other session reload everything, and an open transaction that had written rows then got `40001`.** A commit that brings a page into use or takes a new transaction id rewrites the manifest (new bitmaps and transaction states, same size); the front end counted that as a change of table `t`. Reproduced on the merged build before the fix: the mixed `pgbench -c 4` script 3, 2 and 2 failed transactions in three runs, TPC-B-like at 16 clients `54`, `51` and `56` of `4,800` (the released `v0.9.8` showed about `1.1%`). The front end now reports a manifest-only change (flag `128`, statistic `manifest_reloads`) and the server re-reads the manifest alone (magic and CRC checked; bitmaps, next transaction id, sequence numbers and transaction states taken; the open transaction's written pages kept). Same runs: 0 failed.

### Added
- **`UPDATE t SET val1 = val1 + n` and `val1 - n WHERE id = k`**, also with a negative `n` or a bound parameter. A result outside `0..2,147,483,647` is `22003 integer out of range` and the row keeps its value. Under `--sessions` it is a single-row write that takes the row's exclusive lock at once, so a transfer needs no `SELECT` first. Transfer checker, 8 sessions, 12 s: `40P01` `2,802` → `260` (0 with keys taken in order), commits `54.2/s` → `185.9/s` (`211.8/s` in key order). `pgbench` TPC-B-like with `val1 = val1 + :delta`, 8 clients: `87.2 TPS` overlapping against `73.5` with `--serial-transactions` (mean of 3 runs on a loaded machine; `v0.9.8` aborted at the first transaction). `txn_check.py` has a new mode `increment`.
- **TLS pass-through with `kosha-front --sessions`** (`kosha-serve --front … --engine-tls --sessions N`). Each server process ends TLS for its own client and tells the front end in records of private type 251 when a request has ended (`'Z'`, transaction status and the octets taken); the front end sends message `80877198` with the `.turn` number before the SSLRequest, and its `'r'`, `'k'` and `'X'` in 251 records. Every request takes the turn alone and a transaction holds it to its end, as `--exclusive-reads --serial-transactions` in clear. The master key of `--key-file` reaches each process on standard input and is not written to a file. Checked with `psql` `verify-full` and `channel_binding=require`, a P-256 client certificate, `pgbench -c 3` in all three modes, a 35 s idle session and `--sign-address`.
- **Encryption at rest:** `kosha audit-head` prints `गुप्तक्रमाः | <next write number>` in encrypted directories; `kosha-serve --anchor` and `--anchor-cmd` record `<time> W <n>` lines beside the audit heads, and at start a directory whose number is smaller than the last recorded one gives "ALERT: the write-order table of the data directory is OLDER than the one anchored …" and exit status 3 unless `--force`. The `--anchor-only` state file has two lines (head and order).
- **Dynamic tables:**
  - a hash index for `PRIMARY KEY` and `UNIQUE`, one per process, used for uniqueness checks of `INSERT`, multi-row `INSERT` and single-row `UPDATE`, and for `WHERE key = literal` when `WHERE` is only `AND` terms and gives every key column with `=` (`SELECT`, `UPDATE`, `DELETE`). It is built at the first uniqueness check, or at the fourth such lookup in a process (the eighth for a lazily loaded text key). Inserts in one transaction (instructions):

    | Rows | Keys | `v0.9.8` | `v0.9.9` |
    |---|---|---|---|
    | 2,000 | `PRIMARY KEY` | `160.4M` | `104.9M` |
    | 2,000 | 2 × `UNIQUE` | `548.0M` | `111.2M` |
    | 8,000 | 2 × `UNIQUE` | `10,805.9M` | `407.1M` |
    | 32,768 | `PRIMARY KEY` | `18,558.0M` | `1,521.9M` |
    | 32,768 | 2 × `UNIQUE` | `139,737.8M` | `1,625.9M` |

    A session with 16 point lookups on a 32,768-row store: `262.8M` → `162.2M` (`INT PRIMARY KEY`), `523.9M` → `414.6M` (lazy text key);
  - `DISTINCT` (with `ORDER BY` and `LIMIT`; ordering by a column outside the select list is `42P10`), `HAVING` (also without `GROUP BY`; an ungrouped column is `42803`), `LIKE` / `NOT LIKE` (`%`, `_` as one UTF-8 character, backslash escapes; a non-`TEXT` column is `42883`), multi-row `INSERT` (all rows or none, tag `INSERT 0 n`), column-list `INSERT` (missing columns `NULL`; an unknown column `42703`, too many values `42601`), `RETURNING` for `INSERT`, `UPDATE` and `DELETE` (`*`, columns, aliases), `ORDER BY` an aggregate (written out or by position), `GROUP BY n`. Results equal PostgreSQL 17's on the comparison scripts except message texts, `NUMERIC` printed with four decimals, and the SQLSTATEs under *Known limits*;
  - JSONB `=` and `<>` compare both sides in jsonb's own spelling (no white space except one space after `:` and `,`, members ordered by name length then octets, last duplicate kept, strings escaped as PostgreSQL prints them, numbers as `numeric` prints them: `1e2` → `100`, `1.50` stays). Values are still stored as written. Reproduced on `v0.9.8`: `WHERE d = '{ "a":2, "b":{"c":3,"d":4}, "zz":1 }'` did not find the stored `{"zz":1,"b":{"d":4,"c":3},"a":2}`; it does now.
- **Extended protocol:**
  - Bind takes up to 16 parameters and `2,048` octets of values; Parse text and named-statement slots up to `2,048` octets. A 17th value is `54000`, `$10` with 9 values `08P01 … ($1 to $16 are available)` (`v0.9.8`: `54000` for both, at 4 parameters and 256 octets);
  - parameter type OIDs from Parse are kept, for unnamed and named statements: integer (20, 21, 23), numeric (700, 701, 1700) and boolean (16; `true`/`false`/`t`/`f`/`yes`/`no`/`y`/`n`/`on`/`off`/`1`/`0`) values are checked (`22P02 invalid input syntax for type …`); text (25, 1043, 1042, 19) values stay text, so `UPDATE t SET name = $1` with type 25 and `12345` works (`v0.9.8`: `0A000`);
  - casts `::text ::varchar ::int ::int2 ::int4 ::int8 ::integer ::smallint ::bigint ::float ::float4 ::float8 ::real ::numeric ::decimal ::bool ::boolean` (any case) on parameters and literals, in both protocols. Reproduced on `v0.9.8`: every `::int` or `::bigint` gave `0A000 WHERE form not supported`, `4242::text` `0A000`;
  - psql `\gdesc` (`v0.9.8`: "statement not supported"). A Describe of a statement runs the `SELECT` once with its output discarded, so the columns are exact for every kind of `SELECT`.
- Tools: `tools/crash/sweep_shared.py` (left journal and two shared readers), `sweep_pg.py` scenario `role`, cut-short files on encrypted directories and key-file scenarios in `tools/crash/sweep.py`, `txn_check.py` mode `increment`, steps `PARSE`, `BIND`, `DESC S|P`, `EXEC`, `SHOWALL` and typed statements in `tools/proto/ext_client.py`, ECDSA verification vectors in `tools/tls/mktest.py`.
- `.gitattributes` makes GitHub count `*.t1` and `*.sas` (Sassembly) as Assembly and `build/**` as generated, so the language bar no longer shows the engine as Python or SAS.
- Test groups: 59 (`ALL 59`). New: TLS pass-through with sessions (50), sessions (51), durability (52), extended protocol (53), Describe cost (54), damaged pages and generator check (55), dynamic tables (44g–44k).

### Changed
- **A damaged row page, or a missing, emptied or plain-replaced file whose encrypted write was recorded, stops the process** (`FATAL XX001`; CLI `गुप्तदोषः | 6` or `| 9`) where `v0.9.8` served the rest of the data. A missing login counter was read as 0 and is now refused. On a plain directory the FATAL text also says "encrypted data file failed its integrity check".
- **Execute without a Describe sends no RowDescription** (see *Fixed*); clients that relied on the `v0.9.8` behaviour must send Describe. New error texts: `22P02 invalid input syntax for type integer|numeric|boolean`, `54000 statement or parameters too long (2,048 octets; 16 parameters of 2,048 octets together)`, `08P01 … ($1 to $16 are available)`. Statements that `v0.9.8` refused for a cast now run.
- **Dynamic tables:** `INSERT INTO d VALUES (1, 'x')` on a wider table inserts with `NULL` in the missing columns (`v0.9.8`: `42601`); a multi-row `INSERT`'s tag is `INSERT 0 n`; `RETURNING` sends RowDescription and DataRows before the tag; JSONB `=` and `<>` compare values (so values stored before compare by the new rule); JSONB with `\u0000` is refused with `22P02` (`v0.9.8` accepted it); the refusal texts no longer list the newly supported forms (`statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries or expressions)`, `WHERE form not supported for a dynamic table (no expressions or subqueries; at most 16 comparisons)`). Keyed inserts and repeated key lookups are much cheaper (see *Added*); a full 32,768-row scan with a `WHERE` costs about `3.8M` instructions more (about `+117` a row), `COUNT(*)` without `WHERE` about `+1.9M`, a plain `INSERT` without a key about `5%` more (2,000 rows `95.9M` → `100.6M`), and a single `INSERT` into a large keyed store builds the index once (about `41M` at 32,768 rows, against one scan of about `13M`).
- **Under `--sessions`:** a statement inside an overlapping transaction on a process that has pages on disk takes a shared turn (same answers); a `BEGIN` after the session's own `COMMIT` takes no turn (`shared` turns at one client `546` → `3` per run; `statements_without_turn` counts it); `TURN_RESIDENT` is no longer sent (the server still accepts it). A journal left by an ended process now stays on disk through shared reads until the next write turn; `v0.9.8` emptied it at the first reader.
- **TLS pass-through:** `kosha-serve --engine-tls --sessions N` starts instead of exiting with status 2. In this mode `sslmode=disable` gets `FATAL 28000 …use sslmode=require`, there are no parallel `SELECT`s, a client record of type 250 or 251 ends the session, and a server that has not seen message `80877198` answers a 251 record with alert 10. The front end's start line says "TLS passed through: every request takes the turn alone, a transaction to its end".
- **P-256 in the server's TLS** uses ten 26-bit limbs, a Montgomery product specialised for p, Jacobian coordinates and width-5 wNAF (instructions):

  | Measure | `v0.9.8` | `v0.9.9` |
  |---|---|---|
  | Session, P-256 client certificate under a P-256 CA | `184,920,560` | `79,636,932` |
  | Client certificate with two intermediate CAs | `221,056,530` | `116,762,215` |
  | P-256 client certificate under an RSA-2048 CA | `156.4M` | `103,182,430` |
  | Session, ECDSA P-256 server certificate | `59,542,159` | `47,090,990` |
  | ECDSA verification | `66,927,485` | `14,352,860` |
  | ECDSA signature | `27,247,775` | `14,792,869` |

  The comb table is built at the first signature in a process (about `0.8M` instructions, included above). AES-128-GCM seal of 1,024 octets `2,146,147` → `1,944,302` (`3.1` times ChaCha20-Poly1305's `624,581`; `3.4` times before).
- **Commits and the journal:** the journal file now holds, after a one-file commit, the row page or manifest image (plain) or the sealed image followed by `KOSHAJ1S` (keyed). Role catalog, ring-fence rules and audit log are saved as one commit. A commit hands up to 16 files to the journal without copying them (8 before): CLI `tpcb 10000` `31,419,185` → `30,746,341` instructions. Without a master key the index file `कोषवृक्षः` and department file `कोषविभागः` are not rewritten when their content on disk is unchanged (`bench-ops 6000` `129,148,138` → `123,214,932`). `गुप्तक्रमस्थापनम्` never lowers the next write number.
- **Describe of a prepared `SELECT` on table `t`** no longer puts the bound values into the text to look for a dynamic table: about `2,150` instructions per Describe against `5,020` in `v0.9.8` (`491` in `v0.9.6`). On the performance work's own build that brought the psql Extended Query TPC-B session of 50 transactions to `2,522,157` instructions (`2,673,054` in `v0.9.8`), but the other parts of this release add more than it saves (typed parameters and the RowDescription rules about `+0.6K` to `+2.2K` per statement, the lazy-state report and manifest flag under the front end, the journalled one-file commit).
- **Cost of a session over `pgwire` is higher than in `v0.9.8`** (instructions, the `psql` TPC-B sessions of `make postgresbench`, merged build; the same recorded sessions replayed on the `v0.9.8` and `v0.9.9` images give identical output):

  | Session | `v0.9.6` | `v0.9.8` | `v0.9.9` |
  |---|---|---|---|
  | 50 transactions, Simple Query | `1,838,865` | `1,641,853` | `1,672,759` (`+1.9%`) |
  | 500 transactions, Simple Query | `16,417,551` | `14,431,339` | `14,745,608` (`+2.2%`) |
  | 50 transactions, Extended Query | `2,391,832` | `2,673,023` | `2,769,808` (`+3.6%`) |

  A replayed 20-statement mixed session: `1,911,735` → `1,929,947` (`+1.0%`).
- CLI native workloads, `v0.9.8` and `v0.9.9` images measured the same day: default run `2,573,903` → `2,573,928`; `xbench 0`, `vbench`, `gbench` unchanged (`63,074,999`, `127,960,151`, `163,375,354`); `tpcb 10000` `31,422,041` → `30,740,778` (`−2.2%`; `+2.4%` over `v0.9.7`'s `30,029,058`); `bench-ops` `28,791,336` → `28,111,467` (`−2.4%`), `bench-ops 4000` `103,127,714` → `100,457,451` (`−2.6%`).
- **Server image** `build/kosha_pg.elf`: `971,808` octets (`898,224` in `v0.9.8`). The toolchain accepts about 1 MiB (1,047,213 octets accepted). Error and column texts of `src/pgwire.t1` that are not on every statement are sent through the packing routine. **CLI image** `build/kosha_t1.elf` `553,685` octets (`588,085`): the CLI is now built from shaken sources, as the server is (`build/t1_src/`). Native CLI binary `11,822,720` octets (`12,615,296`).
- **Correction to the `v0.9.8` notes:** keyed writes cost `1.90` times a plain write on the released `v0.9.8` build, not `1.70` (CLI `insert` on 6,000 rows `162,442,984` plain against `309,243,947` keyed; `status` `1.77×`; `bench-ops 6000` `2.55×`). The `1.70` was measured on the encryption work's own build. The `ctcheck.py` counts published for `v0.9.8` are each `338` below the released build's (they were measured before RSA verification was added); the AES-128-GCM / ChaCha20-Poly1305 ratio of `3.4` stands.
- **Note on older sections:** the native CLI binary sizes given as "MB" in `[v0.9.6]` and `[v0.9.7]` are right when read as MiB (2^20 octets), and their "KB" figures are KiB: `10.8 MiB` (`11,360,384` octets), `11.8 MiB` (`12,351,104`), `515 KiB` (`526,997` octets, CLI), `561 KiB` (`574,789`). `7,810,304` octets in `v0.9.4` is `7.4 MiB`. KB and MB in this file are 1,024 and 1,048,576 octets.

### Upgrading from `v0.9.8`
- **A directory that `v0.9.8` served with a damaged row page, or (keyed) with a missing, emptied or plain-replaced recorded file, is refused by this release.** Run the CLI (`status`) on a copy before upgrading; rows on a damaged page were already invisible to `v0.9.8`.
- **The journal `कोषदैनिकी` has new contents after a one-file commit.** A `v0.9.8` binary that meets a sealed journal drops it: that is safe once the target was written, but in the one-write window between journal and target `v0.9.8` would roll the commit back. Stop every process cleanly before going back to `v0.9.8`, so that no journal is left.
- **The write-order table** `गुप्तक्रमाः` now also tracks the audit-chain key `कोषलेखकुञ्जी` (state 2: tracked, no marker write), and a file it records must exist. Backups of keyed directories must include `कोषलेखकुञ्जी` and every recorded file.
- **Dynamic tables:** no file format changed; the index and its counter `sgen` live in each process's memory and are not stored. Stored JSONB values are not rewritten; they compare by the new rule. A value containing `\u0000` stored by `v0.9.8` is kept.
- **Run `kosha-front` and `build/kosha_pg.elf` of the same release.** The front end now relies on the server's `'l'` message, on its manifest re-read (flag `128`; an older image would not re-read the manifest at all) and on type-251 records under TLS pass-through; it no longer sends `TURN_RESIDENT`.
- Scripts that read `kosha audit-head` must allow the extra line `गुप्तक्रमाः | n` in encrypted directories; `--anchor` files gain `W n` lines, and the `--anchor-only` state file has two lines.
- Review client code against *Changed*: RowDescription only after Describe, typed and cast parameters, JSONB `=`, the new dynamic-table answers and tags.

### Known limits
- **Sessions:** every `COMMIT`/`ROLLBACK`, every autocommit write, DDL, writes to other stores (dynamic tables, vectors, graph, text, roles), logins, and any statement other than the single-row shapes (and the rest of its transaction) still run one at a time; reads of other stores now run beside transactions. A transfer that reads a row and then writes a computed value without `FOR UPDATE` still upgrades locks and draws many `40P01` (8,351 in a 45 s checker run on `v0.9.8`); use `val1 = val1 ± n` or `FOR UPDATE`. Transfers that take two rows in opposite orders get `40P01`, as in PostgreSQL. `val2` cannot be set from an expression, and `val1 ± n` needs `WHERE id = k`. Overlap at one client is `6–9%` below `--serial-transactions`: the row-change report costs about `76,000` instructions per transaction (`2.8%`; its full-page checksum is what catches an unreported change), and the server's output reaches the front end in pieces of a few octets. Clients must retry on `40001`, as with PostgreSQL: on `v0.9.8` the transfer checker saw `8` in each of two keyed runs of about 1,200 commits, and `pgbench` TPC-B-like at 16 clients `1.1%` of transactions; a rewrite of the manifest no longer causes it (see *Fixed*). Inserts of two open transactions into the same nearly full page still fail one of them with `40001` (8 clients each inserting: `16` → `10` per 1,200 transactions; `18–19` → `8–9` with spread-out keys). A manifest over 1,280 octets (a next transaction id above about 150) still makes the other sessions reload everything. In 2 of 6 overlapping `pgbench` runs at 8 clients one page was read again (`page_reloads 1`); cause not found. With TLS pass-through every request takes the turn alone, and `pgbench` with more clients than `--sessions` fails at the SSL exchange after the 64 s queue timeout (as in clear). A runaway statement runs up to 10¹² instructions. Changes made by the CLI while the front end runs are seen at the next turn. `SELECT` without `ORDER BY` can return rows in a different order in different sessions.
- **Direct connections** (no front end) are still dropped after 30 s idle. This is the host runner's limit (`W-377`, no setting); the server has no timer and cannot leave a wait without an arriving octet.
- **Role statements are not transactional**; they are refused where they could be undone (`25001`). The catalog is saved from about 27 places (logins, counters, lock-outs), `ROLLBACK` would have to reload it and lose login counters changed meanwhile, and under `--sessions` a pending change would be dropped when another session writes the catalog.
- **TLS inside the server:** no `AES-256-GCM` (it needs SHA-384 and an AES-256 key schedule; SHA-384 alone is estimated at 8,000–10,000 octets of image) or AES-CCM; AES-128-GCM costs 3.1 times ChaCha20-Poly1305. No RSA server key (a CRT RSA-2048 signature is now estimated at 434M instructions or more with a faster product, above the ~300M limit) and no RSA client key; RSA anchors only at 2,048 bits, no RSA-PSS, no SHA-384/512. At most three sent certificates; no name constraints (a CA carrying them is refused as an unknown critical extension, "tls alert unsupported certificate") or policies; revocation is the fingerprint list, read when a server process starts. An `Ed25519`-signed certificate with a to-be-signed part over 1,024 octets, and any certificate over 4,096 octets, is refused. Names are compared octet for octet. Validity dates are checked only when `.clock` exists. A P-256 client certificate under a P-256 CA costs `79.6M` instructions per handshake (`86.48M` for `Ed25519` under `Ed25519`, measured on `v0.9.8`). `SCRAM-SHA-256-PLUS` is not offered for an `Ed25519`-signed certificate (libpq cannot compute the binding). A role literally named `@tls` would share signatures with the front end.
- **Encryption at rest:** writes cost about 1.9 times as many instructions with a key: each image is encrypted for the journal and again for its file, and the index file is re-encrypted with a fresh nonce on every commit (`92.7M` per commit keyed against `20.7M` plain; without the journal encryption keyed `bench-ops` went from `324M` to `228M` in a measured variant); both fixes change the format and were not made. A put-back of a copy taken after the last `--anchor` line, put-backs between runs without `--anchor`, plain directories (no write-order table), and anything done with the master key are not detected. Files never recorded (plain directories, files written before `v0.9.8`) are not tracked; a deleted or replaced file is noticed when it is read, not at start. A directory still carrying a format-2 marker can be returned to the pre-upgrade behaviour by putting back that marker and deleting the table. After a damaged or older audit log, the next audited action starts a new chain, and from then on only `--anchor` shows the break. `tde-status` per-file lines judge tags only. An unrecognised role catalog still loads as "no roles". With a key, a page written inside a commit journal is read once more by the next session.
- **Damaged files:** a statement that meets a damaged page (or a failed tag) sends its answer, computed without that page, before `FATAL XX001` (a `SELECT` its rows, an `INSERT` `INSERT 0 1` although nothing was written). A page file that is missing or shorter than 40 octets is still read as an empty page in a plain directory. The FATAL text says "encrypted" also for plain directories.
- **Durability:** a single-process server leaves its last journal on disk and the next start applies it again (idempotent; `+436K` instructions at a keyed start). Under `--sessions` with a key the journal is emptied after each commit with an encrypted 64-octet write. A damaged journal met in a shared turn is left alone until the next turn held alone. CLI single-file saves whose buffer is copied use the general journal format, which costs more. The host writes a file in one call, so stops inside a write cannot be made; the sweeps damage the journal and the named files after the fact instead. `freeze-aborted` with a key and cut-short files in an encrypted directory were run on the durability work's own build only (the released `v0.9.8` tools could not run them). One keyed `role` sweep run had one failure that could not be reproduced (8 of 8 repairs on the kept stop; likely the server not listening within the sweep's 8 s wait).
- **Dynamic tables:** one inner join with one `=` between columns of the same type, not with table `t`. JSONB `1.0 = 1` is false (PostgreSQL: true); `GROUP BY`, `DISTINCT`, `ORDER BY` and `UNIQUE` on a JSONB column use the stored text, and a key with a JSONB column is not used for lookups. Refused: expressions, subqueries, `->>` in `WHERE`, `DISTINCT` with `GROUP BY` or aggregates (PostgreSQL accepts it), `DISTINCT ON`, `ILIKE`, `INSERT … SELECT`, `DEFAULT VALUES`, `RETURNING` expressions, more than one aggregate ordering key or one in a join. SQLSTATEs that differ from PostgreSQL: `GROUP BY` on an aggregate and `RETURNING` an aggregate `0A000` (`42803`), `INSERT (id, id)` `0A000` (`42701`), `\u0000` `22P02` (`22P05`). `RETURNING` of an `UPDATE` without an index returns rows in row order. `NUMERIC` prints four decimals. `TIMESTAMP` takes no time zone. 8 columns, 16 tables, 32,768 rows, simple-query statements up to 512 octets. Files beyond the end of a compacted store stay on disk as 40-octet headers and are reused when the store grows (the host has no delete).
- **Table `t`:** a fixed set of statement forms; `JOIN` cannot be combined with `GROUP BY`, aggregates or `ORDER BY` (estimated at 1,000–2,000 octets of image, which the release did not have). Lazy loading does not help when keys are spread randomly over pages, and the first session after a CLI write pays a full load.
- **Extended protocol:** an untyped parameter (OID 0, no cast) that looks like a number is still a number, so `UPDATE t SET name = $1 \bind 12345` is still `0A000`; ParameterDescription reports 0 parameters; a leading `+` is refused for integer types and int2/int4 ranges are not checked; `::double precision`, `::varchar(n)`, `::jsonb`, `::timestamp` and other casts are left in the text. A Describe of a `SELECT` statement runs it once with output discarded, so any side effect, such as an audit record, happens one extra time. `\gdesc` does not unescape `E'…'` column names, is refused for about 12 or more columns (512-octet simple-query limit), and prints `???` for types other than 23, 20, 25, 16, 1700, 1114, 2950, 3802, 17. Simple-query text is still limited to 512 octets.
- **Cost against older releases:** the Extended Query session is `15.8%` above `v0.9.6` and `3.6%` above `v0.9.8` on the merged build (on the performance work's own build it was `5.4%` above `v0.9.6`: login, `BEGIN`/`COMMIT` and the select-list Describe added in `v0.9.7`); Simple Query sessions are `1.9–2.2%` above `v0.9.8`; `tpcb 10000` is `2.4%` above `v0.9.7` (the index image is journalled); Workload A start-up did not move on the performance work's build (median `7.86 ms` against `7.91 ms` for `v0.9.8` and `7.25 ms` for `v0.9.4` in 41 interleaved runs; the journal's two writes account for about `0.54 ms` of the gap, and the manifest is still probed twice).
- **Weak password verifiers** are still not upgraded by the server; policy 2 makes the owner set a new password, which does not undo an exposure. `v0.9.7` reads policy 2 as 0.
- **Toolchain:** a module whose name contains an ASCII digit is left out of the image without an error (Test 45 checks the server modules).
- `Ed25519`, `X25519`, P-256 and AES-128-GCM run a constant number of instructions (`ctcheck.py`, 16 inputs each; ECDSA signing varies only with the public DER shape); constant time on a real CPU was not measured.
- Not reproduced and still unexplained: the `pgbench` abort at `COMMIT` (now 0 in 30 iterations, 99 runs and 28 more runs on `v0.9.8`) and the `v0.9.2` `make bench` failure (30 clean iterations).

### Verification
- `make test`: `ALL 59` groups, 80 check lines, exit status 0 on the final build (`2026-12-10`).
- Six parts of this release (one with a follow-up) were developed on their own copies of `v0.9.8` and merged; one more checked the released `v0.9.8` build. Figures say where they were measured; **a figure from a part's own build is not a measurement of the merged build.** Faults found while merging and fixed: under TLS pass-through with `--sessions` the server sent the private message `'l'` in clear, so the client saw "unexpected response from server; first received character was l" (it is not sent in that mode, where every request takes the turn alone); two new test groups shared the scratch directory `p3_live`; the test-harness race above (each server's error file is now emptied before it starts, in every group); a Describe-cost test expected a RowDescription at Execute without Describe, which the extended-protocol work removed to match PostgreSQL.
- Released `v0.9.8` build (`make -B build` reproduces `898,224` and `588,085` octets), AC power, `powermode 0`, load average 5–12 from other work: TLS handshake costs within `0.5%` of the published figures (`LIVE 74/74`); `ctcheck.py` one count per input class, each `+338`; crash sweeps 0 failures: CLI plain all 11 scenarios (2,969 runs), CLI with a key outside the directory (7,290 runs, **`freeze-full` with a key for the first time**: 157 writes, 3,437 runs), server plain and keyed `--torn` (1,122 and 2,135 sessions), sessions 177 stops; transfer checker 5 runs, 0 failures, totals preserved; 100 and 250 simultaneous `psql` clients all served (`5.6–6.0 s`, `13.7–14.3 s`); `pgbench` through `--sessions`, 8 clients: TPC-B-like `62.25–62.93 TPS`, no hot row `140.09–142.65`, select-only `4,763–4,823`, 7–20% below the published figures on a loaded machine (published on an idle one); whether the build or the load caused the gap is not known. Whole suite 3 of 3 runs passed; nothing stopped after Test 24 (the `v0.9.8` report fits the harness race; inferred, not reproduced).
- Crash sweeps on the durability work's own build: CLI `--journal-checks` 10 scenarios plain and keyed, `freeze-full` plain (203 writes, 2,987 runs) and keyed (352 writes, 7,235 runs), server `--torn` 7 scenarios including `single-file`, `all-stores`, `role`, `grown-table` (1,570 sessions plain), sessions 177 stops, `sweep_shared.py` 6 of 6: 0 failures, except the one keyed `role` failure under *Known limits*. The suite's samples (Tests 46 and 52) are part of the final suite run.
- Sessions work's own build: transfer checker modes default, `forupdate`, `increment`, `increment` extended and in key order, 0 failures in every run; `pgbench` TPC-B-like at 8 clients, no failed transaction and no `40P01`.
- TLS work's own build: `tools/tls/run_tests.sh` 232 PASS, 0 FAIL, including the generator byte-for-byte check; `ctcheck.py`: X25519 `11,534,400`, P-256 `k·G` `12,672,766`, AES-128-GCM seal/open `1,944,302` / `1,946,420`, ChaCha20-Poly1305 `624,581` / `626,666`, one count each; 13 ECDSA vector slices.
- Dynamic-table statement forms compared with PostgreSQL 17 on the same scripts; `RETURNING`, multi-row `INSERT` with bound parameters, `LIKE` with a bound pattern and `DISTINCT` checked by hand over the extended protocol (not in the suite).
- Performance work: every session output, CLI output and data directory without a key compared by md5 or `diff -r` with `v0.9.8`: identical.
- Extended-protocol work: `pgbench` (17.12) through `--sessions 4`, 1 client, 10 of 10 in each mode; psql `\gdesc`, `\bind` and casts on `t`, `COUNT(*)`, vectors and the join.
- Benchmarks (merged build, median of 3 runs per tier, `2026-12-10`, **on AC power, `powermode 0`**, load average 2.9–4.4): Workload A `10.0 ms` against PostgreSQL `17.12` `25.0 ms` (`2.50×`), B `14.0` / `45.0` (`3.21×`), C `25.0` / `50.0` (`2.00×`), complex Q1–Q5 `17.0` / `39.0` (`2.29×`; compute `9.0` / `17.47`, `1.94×`), Q6 `8.0` / `25.0` (`3.13×`), vector `18.0` / `59.76` compute (`3.32×`), graph `23.0` / `3,259.19` (`142×`). PostgreSQL's own figures were within a few percent of the `v0.9.8` day (A `26.0` → `25.0`, B `43.0` → `45.0`, C `48.0` → `50.0 ms`; `pgbench` within 1–4%). Live wire, one client: `263–278 TPS` (50 transactions), `725–862 TPS` (500), `294–556 TPS` (Extended Query); PostgreSQL `1,667` / `6,250` / `2,500 TPS`. Peak RSS `5.24 MB` (`5.32 MB` in `v0.9.8`). CLI compile `5.82 s` (`6.17 s`). Full tables in [BENCHMARKS.md](./BENCHMARKS.md).
- Not measured on the merged build: the keyed-write ratio, TLS handshake costs and `ctcheck.py`, the crash sweeps beyond Tests 46 and 52, `pgbench` and the transfer checker through `--sessions`, anything in Low Power Mode.

---

## [v0.9.8] — Closing the `v0.9.7` Known Limits: Overlapping Transactions, Bound Parameters as Values, One Commit Journal for Every Store, Dynamic-Table Keys, Joins & Aggregates, Lazy Loading in Every Configuration, `AES-128-GCM` & Certificate Chains, Rollback Detection at Rest, a Smaller Server Image

The `v0.9.7` notes ended with a list of known limits. This release works through that list; what is left of it is under *Known limits*. Several answers change (bound parameters, role statements in a transaction, dynamic-table constraints, client certificates), and a keyed data directory written by this release cannot be read by `v0.9.7`, so read *Changed* and *Upgrading* first.

### Fixed
- **Bound parameters were pasted into the statement text.** Reproduced on `v0.9.7`: `UPDATE notes SET body = '$1' WHERE id = 99` with the value `pwned', id = '77` ran with two assignments. A parameter is now put in as a value: `NULL`, a number, a vector literal, a boolean word or a quoted literal. A value cannot close its literal and no keyword search sees inside it; `O'Brien` and a password containing a quote work.
- **A bound text value stored into a dynamic table lost the octet after each quote** (`it's;` stored as `it';`; found while merging): values arrive with their quotes as sent and the dynamic-table parser undoubled `''`. Only a quote typed in the statement is undoubled now. A bare number bound to a `TEXT` column is accepted and passes the same type checks.
- **Several `Execute` messages before one `Sync` were separate commits.** Reproduced: Execute, Execute (duplicate key), Execute, Sync left the first and third rows. The Executes of a batch are now one transaction; an error skips the rest of the batch and takes it back.
- **The server did not check the manifest CRC.** Reproduced: with one octet flipped it served the table and its next commit wrote over the damaged file; cut to 20 octets, it showed an empty table and wrote over it. A short, unknown or mismatching manifest now ends the session with `FATAL XX001` and the file is not touched (about 4,800 instructions per load for an 88-octet manifest).
- Over-long statements and parameters (a fifth parameter, more than 256 octets of values, a statement or Parse text over 512 octets) were cut off without a word and the cut statement ran. They are now `54000`. A parameter with no bound value stayed in the text as `$n`; it is now `08P01`. Describe of a statement used the values of an earlier Bind.
- **`ALTER ROLE` answered PostgreSQL clients with the command tag `SET`** (PASSWORD, LOCK/UNLOCK, and the forced password change). It answers `ALTER ROLE`. Found when a test assertion that could not fail was made strict.
- **A server process that sent `FATAL` kept its socket open** (data file failed its integrity check, newer format), so a directly connected client waited until the host's 30 s idle limit. It now ends the session at once and writes nothing on the way out; `kosha-front` also ends a session on `FATAL` or `PANIC`. The login-time case was checked; the mid-session case was not reproduced directly.
- **`kosha-front`: two sessions ending together could leave the page summary older than its recorded write number**, and the next process refused the directory. Processes wrote the summary and the write-order table at exit without a turn. A session's end now takes the turn alone until its server process has exited. In a keyed 6,000-row `--sessions 8` run that failed 6 of 6 times, 0 of 4 failed.
- Under `--sessions`, commits that went through the journal were not reported as row changes, so every other session read the pages again (2,399 page reloads per TPC-B-like run at 8 clients); a fast-path `UPDATE` was not reported either; rows inserted by another session did not enter the key table (found by reading, not reproduced). All three are fixed.
- Under `--sessions` a busy server process spent its 4×10⁹-instruction budget after about 4,000 requests on a 6,000-row table (about 80 s) and all clients saw "server closed the connection". The budget is now 10¹² with `--sessions` (front end, `kosha-serve`, `Makefile`), and a client whose process ends gets `FATAL 57P01`.
- With `kosha-front --sessions`, a journal left by a session that ended inside its `COMMIT` was finished only at the next process start; the front end did not know the file. The next session's turn now finishes it.
- With `--key-file` and TLS inside the server, the launcher wrote the master key into its temporary input file. The input window is now assembled on a pipe; the temporary file holds TLS material only.
- The launcher decided whether to offer `SCRAM-SHA-256-PLUS` from the certificate's key type; it follows the certificate's signature algorithm now, so an `Ed25519` key under an ECDSA CA gets `-PLUS`.
- `tpcb` on a non-empty database created duplicate keys and `bench-ops` refused. Both now start above the largest existing key and refuse only when the table would exceed 32,768 rows.
- `make bench` could fail with a bare `Error 1` (reproduced with port 15543 in use). It now prints the failing step, its output and a port hint.

### Added
- **Overlapping transactions under `kosha-front --sessions`.** Inside `BEGIN … COMMIT`, single-row statements on table `t` (`INSERT … VALUES (k, …)`, `UPDATE … WHERE id = k`, `DELETE … WHERE id = k`, `SELECT … WHERE id = k [FOR UPDATE]`, simple and extended protocol) take a row lock in the front end until the transaction ends. Deadlocks are answered `40P01`, a wait beyond `--lock-timeout` (default 60 s) `55P03`. The server merges other sessions' row changes inside a transaction and answers `40001` when it cannot. Only `COMMIT`/`ROLLBACK` takes the turn alone. `--serial-transactions` restores the `v0.9.7` behaviour; `kosha-serve` passes `--lock-timeout` and `--serial-transactions` on to the front end. A single `SELECT` outside a transaction takes no lock and sees committed rows only. The stats file gains `lock_waits`, `deadlocks`, `lock_timeouts`, `statements_without_turn`.
- **One commit journal for every store.** A checkpoint or `COMMIT` that changes several files writes their new images into the new file `कोषदैनिकी` in one write, then the files, then empties the journal. Covered: row and overflow pages, manifest, index and department files, text, vector, graph and dynamic-table stores. A start applies a whole journal and drops a damaged one. Because the journal no longer lives in the WAL file, a torn journal cannot take WAL records with it.
- **Lazy page loading under `--sessions`, with a master key, and for tables of 1,024 rows or more without overflow pages.** Point-lookup session (instructions): plain 6,000 rows `20,753,738` → `2,040,574`; keyed 6,000 rows `165,262,816` → `17,466,554`; `--sessions 8` per process, plain `37,669,915` → `3,605,145`, keyed `161,092,642` → `29,787,601`; 3-row database `219,735` → `220,176`. With a key the summary holds encryption tags, and pages are decrypted only when needed.
- **Dynamic tables:**
  - `PRIMARY KEY`, `UNIQUE`, `NOT NULL` (column or table form, up to 4 keys): `23505` / `23502` on `INSERT` and `UPDATE`, kept across a restart;
  - `WHERE` with `OR`, `NOT`, parentheses, `IN`, `BETWEEN`, three-valued logic, up to 16 comparisons; `<`, `>` on `TEXT`, `TIMESTAMP`, `UUID`, `BYTEA`; `ORDER BY` up to 8 columns (NULLs as in PostgreSQL), `LIMIT` and `OFFSET`;
  - `GROUP BY` up to 8 columns; `COUNT(*)`, `COUNT(col)`, `SUM`, `MIN`, `MAX`, `AVG`, also through Bind/Describe;
  - `TIMESTAMP`, `UUID`, `JSONB`, `BYTEA` values checked (`22007`, `22008`, `22P02`) and stored in one form; `->>` reads the top-level object with escapes, `\uXXXX`, nested values as text;
  - one inner equi-join per statement, including a self-join, with `WHERE`, grouping, ordering and limits over both tables (over 262,144 pairs is `54000`);
  - a compact row-file format; opening a full 32,768-row store `134,553,700` → `76,870,917` instructions. The `v0.9.7` format is still read.
- **TLS inside the server:**
  - `TLS_AES_128_GCM_SHA256`, for clients that do not offer ChaCha20-Poly1305 (which is still preferred); bit-sliced AES and a fixed-sequence GHASH, no table read at a secret index;
  - client certificates with `Ed25519` or ECDSA P-256 keys, up to two intermediate CAs, and an `Ed25519`, P-256 or RSA-2048 trust anchor (RSA: verification of `sha256WithRSAEncryption`, exponent 65537);
  - `basicConstraints`, `pathLenConstraint`, `keyUsage`, `extendedKeyUsage` and unknown critical extensions are checked; validity periods for every sent certificate when the clock is known;
  - `kosha-serve --tls-client-crl FILE`: up to 64 revoked certificates as PEM or SHA-256 fingerprint lines (`certificate_revoked`).
- **TLS pass-through is kept alive**: after 10 s of silence the front end puts an empty record of private type 250 between client records; the server drops it before decryption.
- **Encryption at rest:**
  - image format 3: the HMAC-SHA256 tag now covers the header and a Poly1305 hash of the plaintext instead of the whole plaintext; sizes are unchanged;
  - rollback detection: the new file `गुप्तक्रमाः` records a write number per file; an older file, an old-format file with a recorded write, or a deleted or damaged table gives state 9 (`FATAL XX001`); a marker above format 3 gives state 8 (`FATAL 55000 data files are in format N; this server reads formats up to 3`);
  - `kosha-serve --rekey NEWKEYFILE`, `--decrypt`, `--encrypt` (offline; refused while a launcher serves the directory unless `--force`; an interrupted run is finished by the same command; the journal of a finished run is removed);
  - start policy 2 (`kosha auth-policy <clock> 2`, `kosha-serve --weak-change`): a role below 4096 iterations may log in but every statement is `28000 password change required` until it runs `ALTER ROLE <own name> PASSWORD '<new>'`.
- **Server build step.** `make build` compiles copies of the server sources with every routine the server cannot reach blanked out (`tools/build/shake.py`); error texts are sent through one routine (`tools/build/pack.py`). The sources are unchanged.
- Tools: `tools/sessions/txn_check.py` (transfer checker), `tools/crash/sweep_sessions.py`, `tools/tls/ctcheck.py` (instruction counts per secret input), `tools/tests/assert_lint.py` (assertions that `set -e` ignores), `tools/tde/make_v097_files.py`, `tools/proto/ext_client.py`.
- Test groups: 53 (`ALL 53`). New: extended protocol (42), TLS (43), dynamic tables (44a–44f), server image (45), crash and journal (46), lazy loading (47), assertion lint (48), overlapping transactions (49), encryption at rest (33c). The suite now stops every process it started under its test directory when it exits.

### Changed
- **`'$1'` inside a quoted literal is the text `$1`**, as in PostgreSQL; write `name = $1`. Binary-format parameters are refused (`0A000`), a zero octet in a value is `22P02`.
- **`CREATE | ALTER | DROP ROLE` and `CREATE RINGFENCE RULE` are refused with `25001`** inside `BEGIN …`, in a query string with several statements, and after the first Execute of a batch. `psql -c "CREATE ROLE a …; CREATE ROLE b …;"` is now an error.
- **Dynamic tables:** constraints in `CREATE TABLE` are enforced (all were accepted and none enforced); `REFERENCES`, `CHECK`, `FOREIGN KEY`, `DEFAULT`, `COLLATE`, `GENERATED` are refused (`0A000`; they were dropped silently); invalid `TIMESTAMP`/`UUID`/`JSONB`/`BYTEA` values are refused and valid ones normalised (a date alone becomes midnight); `->>` returns `NULL` where the old scan found text inside a nested object or string; a repeated `LIMIT` or `OFFSET` is refused; error texts changed. `tables-check` and `tables-repair` moved to a CLI-only module.
- **Client certificates are checked more strictly**: `extendedKeyUsage` without `clientAuth`, `keyUsage` without `digitalSignature`, or an unknown critical extension were accepted and are refused. The CertificateRequest lists two signature algorithms and `signature_algorithms_cert`.
- **Under `--sessions`, transactions overlap by default**, and a reader beside an open transaction no longer waits (Test 31 (b) changed). New answers clients can see: `40P01`, `55P03`, `40001`.
- **Keyed directories use format 3 and a marker of format 3.** `tde-encrypt` now rewrites images of the older format instead of skipping them. An audit log older than its recorded write is reported as a damaged log (`audit-verify` 0) and the data stays served; any other older file stops the process.
- New file `कोषदैनिकी` in every data directory (8 octets idle, 64 encrypted); the WAL file no longer carries a journal. A multi-file commit does one more write than its file count plus one to empty the journal. The CLI checkpoint now changes the index file, department file and text store together with the rows.
- `कोषपृष्ठसार` appears in more data directories; `kosha-front` does not count it or `गुप्तक्रमाः` as a changed store.
- **Server image** `build/kosha_pg.elf`: `898,224` octets after the build step and packing (`877,000` in `v0.9.7`). Without the build step the merged sources give `922,984`. `make build` now needs `python3` and writes `build/pg_src/`. CLI image `build/kosha_t1.elf` `588,085` octets (`574,789`), native CLI binary `12,615,296` octets (`12,351,104`). **The toolchain limit is 1 MiB of image, not the ~963,000 octets stated for `v0.9.7`**: real code of 1,047,213 octets was accepted and 1,049,437 refused; the `v0.9.7` figure came from padding with dummy routines, which is refused earlier for a reason not found.
- **Cost of a session over `pgwire`** (instructions, the `psql` TPC-B sessions of `make postgresbench`; `v0.9.6` and `v0.9.7` as published, `v0.9.8` on the merged build):

  | Session | `v0.9.6` | `v0.9.7` | `v0.9.8` |
  |---|---|---|---|
  | 50 transactions, Simple Query | `1,838,865` | `1,761,619` | `1,641,853` (`−6.8%`) |
  | 500 transactions, Simple Query | `16,417,551` | `15,700,405` | `14,431,339` (`−8.1%`) |
  | 50 transactions, Extended Query | `2,391,832` | `2,810,699` | `2,673,023` (`−4.9%`) |

  Replaying the same recorded sessions on the `v0.9.7` and `v0.9.8` images gives the same changes and identical output checksums (Simple, Extended and a 20-statement mixed session; the mixed one `1,902,290` → `1,911,735`, `+0.5%`). Commits are cheaper because page and manifest buffers go to the journal without a copy and CRC. **The Extended Query session is still `11.8%` above `v0.9.6`**: the `v0.9.7` increases in Describe of a `SELECT` (+3,975 per message) and Execute of an `UPDATE` (+3,896) were not recovered.
- **Keyed writes cost 1.70 times a plain write** (2.54 times in `v0.9.7`; CLI `insert` on 6,000 rows `401,273,977` → `268,068,881` instructions; `status` 2.72× → 1.77×; `bench-ops 6000` 4.04× → 2.38×; measured on the encryption work's own build).
- CLI native workloads, `v0.9.7` and `v0.9.8` images measured the same day the same way: default run `2,557,928` → `2,573,903` (`+0.6%`); `xbench 0`, `vbench`, `gbench` unchanged (`63,074,914`, `127,960,066`, `163,375,269`); **`tpcb 10000` `30,029,058` → `31,419,253` (`+4.6%`)**: a commit of more than 8 files falls back to copying into the journal. `bench-ops` after a default run is not comparable: `v0.9.7` refused it at once, `v0.9.8` runs it (`28,789,942`; `bench-ops 4000` `103,124,926`).
- **Workload A (`9.0 ms` in `v0.9.7` against `7.5 ms` in `v0.9.4`): cause found, not recovered.** The instruction count did not move; `status` alone grew by 0.32 ms, the native binary grew from 7,810,304 to 12,351,104 octets, and a default run makes 9 refused reads and 9 writes against 2 and 8 in `v0.9.4` (key probes, the journal). One refused read was removed; the difference is not measurable. In this release's runs Workload A is `9.5 ms`, on a day when PostgreSQL was also slower (see *Verification*).

### Upgrading from `v0.9.7`
- **A keyed directory written by this release cannot be read by `v0.9.7`**; it refuses with its misleading "key missing" message (state 3) and changes nothing. The way back is `tde-decrypt` (or `kosha-serve --decrypt`) with this release. A `v0.9.7` keyed directory is read as it is; files move to format 3 as they are written, and `tde-encrypt` rewrites the rest.
- A dynamic-table store changed by this release cannot be read by `v0.9.7`. Values stored before are not converted: a timestamp stored as `2026-03-01` or an upper-case UUID does not equal the same literal typed now.
- `v0.9.7` cannot finish a journal left in `कोषदैनिकी`; this release finishes a `v0.9.7` journal in the WAL file. Backups must include `कोषदैनिकी`, or be taken while no process runs.
- `kosha-serve --sessions` and `make serve-pg` with sessions use 10¹² instructions per process unless `PG_STEPS` is set.
- Review client scripts against *Changed*: quoted `'$1'`, role statements in one string, dynamic-table constraints, client certificates.

### Known limits
- **Sessions:** every `COMMIT`/`ROLLBACK`, every autocommit write, DDL, writes to other stores (dynamic tables, vectors, graph, text, roles), logins, and any statement other than the single-row shapes above (and the rest of its transaction) still run one at a time. `UPDATE t SET val1 = val1 + n` is not supported, so a transfer without `FOR UPDATE` upgrades locks and draws many `40P01`. Overlap at one client is about 10% below `--serial-transactions`. A process stops loading lazily after its first overlapping transaction (it loads every page then). With a master key, one checker run saw 7 `40001` answers in 1,156 commits; a client must retry, as with PostgreSQL. A runaway statement runs up to 10¹² instructions. Changes made by the CLI while the front end runs are seen at the next turn. `SELECT` without `ORDER BY` can return rows in a different order in different sessions. In keyed directories the front end counts `full_reloads 14` per run (also in `v0.9.7`); cause unknown.
- **Direct connections** (no front end) are still dropped after 30 s idle. This is the host runner's limit (`W-377`, no setting); the server has no timer and cannot leave a wait without an arriving octet.
- **Role statements are not transactional**; they are refused where they could be undone (`25001`).
- **TLS inside the server:** no `AES-256-GCM` or AES-CCM; AES-128-GCM costs 3.4 times ChaCha20-Poly1305 (`2,145,809` against `623,913` instructions for 1,024 octets). No RSA server key (signing is estimated at 710M instructions, about 3.7 s, per handshake) and no RSA client key; RSA anchors only at 2,048 bits, no RSA-PSS, no SHA-384/512. At most three sent certificates; no name constraints or policies; revocation is the fingerprint list, read when a server process starts. An `Ed25519`-signed certificate with a to-be-signed part over 1,024 octets, and any certificate over 4,096 octets, is refused. Names are compared octet for octet. Validity dates are checked only when `.clock` exists. A P-256 client certificate under a P-256 CA costs `184.9M` instructions per handshake (about 1 s; `86.48M` for `Ed25519` under `Ed25519`). `SCRAM-SHA-256-PLUS` is not offered for an `Ed25519`-signed certificate (libpq cannot compute the binding). Pass-through does not combine with `--sessions`. A role literally named `@tls` would share signatures with the front end.
- **Encryption at rest:** writes cost about 1.7 times as many instructions with a key. Putting back the whole directory (files and write-order table together) is not detected; a deleted file is not compared with the table; the audit-chain key file is not tracked; a directory still carrying a format-2 marker can be returned to the pre-upgrade behaviour by putting back that marker and deleting the table. After a damaged or older audit log, the next audited action starts a new chain, and from then on only `--anchor` shows the break. `tde-status` per-file lines judge tags only. An unrecognised role catalog still loads as "no roles". With a key, a page written inside a commit journal is read once more by the next session (its summary carries no version mark because the file is encrypted later).
- **Durability:** a commit of one file is written directly and is not protected against a cut-short write. Role, ring-fence and audit files are outside the commit. Two sessions holding a shared turn could both apply a left-over journal (identical content; not reproduced). The host writes a file in one call, so stops inside a write cannot be made; the sweeps damage the journal and the named files after the fact instead. Not run: `freeze-full` with a key; `freeze-aborted` with a key; cut-short files on an encrypted directory.
- **Dynamic tables:** no index (2,000 keyed `INSERT`s: `57.6M` instructions without a key, `125.9M` with `INT PRIMARY KEY`, `300.0M` with two `UNIQUE` columns; not measured beyond 2,000 rows). One inner join with one `=` between columns of the same type, not with table `t`. `JSONB` `=` compares stored text. Refused: `DISTINCT`, `HAVING`, expressions, subqueries, `LIKE`, `->>` in `WHERE`, `RETURNING`, column-list or multi-row `INSERT`, `GROUP BY n`, ordering by an aggregate. `TIMESTAMP` takes no time zone. 8 columns, 16 tables, 32,768 rows, statements up to 512 octets. Some refusals carry a less exact SQLSTATE than PostgreSQL. Files beyond the end of a compacted store stay on disk.
- **Table `t`:** a fixed set of statement forms; `JOIN` cannot be combined with `GROUP BY`, aggregates or `ORDER BY`. Lazy loading does not help when keys are spread randomly over pages, and the first session after a CLI write pays a full load.
- **Extended protocol:** at most 4 parameters and 256 octets of values; parameter type OIDs are ignored and `$1::text` is not understood; a `name` value that looks like a number is refused for table `t`; Execute sends a RowDescription when no Describe of the portal came first; `\gdesc` answers "statement not supported".
- **Weak password verifiers** are still not upgraded by the server; policy 2 makes the owner set a new password, which does not undo an exposure. `v0.9.7` reads policy 2 as 0.
- **Toolchain:** a module whose name contains an ASCII digit is left out of the image without an error (Test 45 checks the server modules).
- `Ed25519`, `X25519`, P-256 and AES-128-GCM run a constant number of instructions; constant time on a real CPU was not measured.
- Not reproduced and still unexplained: the `pgbench` abort at `COMMIT` (0 in 30 iterations and in 99 runs), the `v0.9.2` `make bench` failure (30 clean iterations), and one whole-suite run that stopped after Test 24 during the encryption work (log lost; passed in the next three runs).

### Verification
- `make test`: `ALL 53` groups, 69 check lines, exit status 0 on the final build (`2026-12-10`).
- Eight parts of this release were developed on their own copies of `v0.9.7` and merged. Figures below say where they were measured; **a figure from a part's own build is not a measurement of the merged build.** Faults found while merging and fixed: the quote lost from bound text in dynamic tables; `गुप्तक्रमाः` counted as a store, which made every keyed commit a full reload and caused `40001`; sessions ending without a turn; lazy loading meeting turnless statements (a process now loads every page at its first overlapping `BEGIN`); the summary of an encrypted page written inside a journal.
- About 136 assertions that `set -e` ignored were rewritten (120 in the lazy-loading work, 16 in new groups while merging). This exposed the `ALTER ROLE` tag, a `SCRAM-SHA-256-PLUS is not offered` message the TLS test did not expect, and a vector check in `tde.sh` that could never match.
- Crash sweeps (journal work's own build): the CLI sweep with 36 journal-damage cases per plain scenario and 23 per encrypted one, 11 scenarios with the key absent or inside the directory (including `freeze-full`: 73 writes, 1,529 runs) and 8 with the key outside the directory; the server sweep, 6 scenarios plain and keyed (1,119 and 1,348 server sessions); the sessions sweep, 177 stops inside a `COMMIT`; 0 failures. Repeated on a merge of the journal, dynamic-table and protocol work (server plain and keyed, sessions 42 stops, full CLI sweep): 0 failures. The suite's sample (Test 46) is part of the final suite run.
- Transfer checker `tools/sessions/txn_check.py`: 5 runs, 11 min, on the transactions work's own build; 7 runs, 436 s, on the merge branch with that work applied (before the last merge fixes). Total preserved, no lost update, no dirty read, CLI count and sum equal, 0 failures in every run; `40001` 0 except 7 in the keyed run.
- TLS (TLS work's own build): FIPS 197 C.1, the four AES-128 GCM cases, 21 ECDSA verification and 44 AES-GCM vector cases; `openssl s_client -ciphersuites TLS_AES_128_GCM_SHA256` (KeyUpdate, 20,000 octets each way); `psql` over AES-128-GCM with `channel_binding=require`; RSA chains with certificates made by `openssl`. `ctcheck.py`, 16 inputs each: one instruction count for X25519, P-256 fixed-base multiplication, AES-128-GCM and ChaCha20-Poly1305 seal and open; ECDSA signing varies by 15 instructions per extra octet of the public DER encoding only.
- `pgbench` through `kosha-front --sessions 16` (transactions work's own build, 3 runs, mains, Low Power Mode off, load average 2.9–4.4; `v0.9.7` re-measured the same day, at 106–110 TPS for one TPC-B-like client against 135–140 published, so the machine was slower): TPC-B-like, 8 clients, `34` → `68–69 TPS` (serial mode `61–62`); without a hot row `68–69` → `151`; four `SELECT`s and one `UPDATE` `130–135` → `260–261`; select-only `5,499–5,911` → `5,764–6,087`. On the merge branch, 8 clients: TPC-B-like `68.3–68.8`, no hot row `151.9–152.3`, select-only `6,001–6,029`. 100 and 250 simultaneous `psql` clients: all served (`4.6–5.1 s`, `11.3–12.4 s`).
- Benchmarks (merged build, median of 3 runs per tier, `2026-12-10`, **on AC power, `powermode 0`**, nothing else running): Workload A `9.5 ms` against PostgreSQL `17.12` `26.0 ms` (`2.74×`), B `14.0` / `43.0` (`3.07×`), C `24.0` / `48.0` (`2.00×`), complex Q1–Q5 `16.0` / `37.0` (`2.31×`; compute `8.0` / `17.39`, `2.17×`), Q6 `8.0` / `25.0` (`3.13×`), vector `18.0` / `59.39` compute (`3.30×`), graph `23.0` / `3,365.44` (`146×`). **PostgreSQL itself measured `5–13%` slower than in the `v0.9.7` runs** (A `24.0` → `26.0`, B `38.0` → `43.0`, C `45.0` → `48.0 ms`) while KoshaDB's instruction counts are flat, so the machine was slower that day and the milliseconds do not compare directly with `v0.9.7`. Live wire, one client: `278–625 TPS` (50 transactions), `1,087–1,136 TPS` (500), `250–313 TPS` (Extended Query); PostgreSQL `1,667–2,500` / `5,556–6,250` / `1,667–2,500 TPS`. Peak RSS `5.29–5.32 MB` (`4.95 MB` in `v0.9.7`). Full tables in [BENCHMARKS.md](./BENCHMARKS.md).
- Measured by the final suite on the merged build: point-lookup session on 6,000 rows `2,051,505` instructions plain (the first session, which loads the table, `20,759,086`) and `9,987,307` keyed (`86,323,630`); 2,000 rows without overflow pages `1,170,664` (`7,160,011`); full 32,768-row dynamic store `76,875,673`.
- Not measured on the merged build: the keyed-write ratio, TLS handshake costs and `ctcheck.py`, the crash sweeps beyond Test 46, `pgbench` through `--sessions`, anything in Low Power Mode.

---

## [v0.9.7] — Closing the `v0.9.6` Known Limits: Atomic Checkpoints, Dynamic-Table `UPDATE`/`DELETE`, Select Lists & Unique Keys, Lazy Page Loading, Parallel Reads, Client Certificates & `SCRAM-SHA-256-PLUS`, Key Rotation

The `v0.9.6` notes ended with a list of known limits. This release works through that list. It also fixes one fault that list had only suspected (a checkpoint that was not atomic) and changes several answers the server used to give, so read *Changed* before upgrading.

### Fixed
- **A checkpoint or a commit that wrote several files was not atomic.** Reproduced on `v0.9.6` by ending the process between two file writes: an uncommitted `update` stayed visible, a deleted row disappeared without its transaction, and a transfer over `pgwire` (two `UPDATE`s and an `INSERT` in one `BEGIN … COMMIT`) was left half applied. The new images of all changed pages and the manifest are now written first, as one file, into the WAL file; the real files follow, and a start that finds a complete journal applies it again. A stop at any point leaves either the state before or the state after. A commit that changes one file is written directly, as before. No file format changed.
- **`SELECT` on a dynamic table ignored `WHERE` and the select list**, and `SELECT COUNT(*)` returned every row. `SELECT` on a damaged dynamic-table store returned the rows it could read (639 of 900 in the test) with no error.
- **`SELECT id, val1 FROM t` returned all three columns**; `HAVING` was not checked; more than 32 groups and more than 64 rows under `ORDER BY val1 DESC` were cut off silently; `LIMIT 0` returned one row; an empty statement sent through the extended protocol listed table `t`.
- **`INSERT` into `t` did not check for an existing id.** It now returns `23505` and changes nothing.
- **`CREATE ROLE <name> ADMIN` created a READER**: `ADMIN` was not a known word and unknown words were ignored. `ADMIN` is now accepted for `SUPERUSER`. `CREATE ROLE` and `CREATE RINGFENCE RULE` answered with the tag `CREATE TABLE`; they now answer `CREATE ROLE` and `CREATE RULE`.
- **A WAL longer than 4,096 octets was read back without decryption** during recovery under a master key.
- **`psql \bind` `SELECT`s on dynamic tables failed** with "data without prior row description": Describe always sent the three columns of `t`.
- With a master key, the ringfence rules, the audit log, the start policy, the login counters and the trusted-proxy key were still plain files; `tde-status` and `tde-encrypt` skipped files above 2 MB and the segment and chunk files of a grown dynamic-table store; deleting the marker file made an encrypted directory look plain. All three are fixed (see *Added*).
- The server and the CLI disagreed on two visibility rules (a deleter id beyond the status table; which id a save takes when none is committed). The server now follows the CLI.
- `bench-ops` on a database that already holds its keys added duplicates; it now refuses and adds nothing.

### Added
- **Dynamic tables: `UPDATE`, `DELETE`, `WHERE`, select lists, `LIMIT`.** `UPDATE name SET col = v[, …] [WHERE …]`, `DELETE FROM name [WHERE …]`, and `SELECT *|COUNT(*)|col|col->>'key', … FROM name [WHERE …] [LIMIT n]`, where `WHERE` is up to four terms joined by `AND` (`= <> != < > <= >=`, `IS [NOT] NULL`). Role and department checks are those of `INSERT`. Anything else on a dynamic table is an error (`0A000`, `42703`, `42P01`, `42601`, `22P02`). A full store is compacted before the next write.
- **`tables-check` and `tables-repair` (CLI).** `tables-check` lists each store file that fails its check and writes nothing. `tables-repair` rebuilds the store from the sound files: rows of a failing row file are dropped, values of a failing value file become `NULL`, and the counts are printed.
- **Lazy page loading for table `t`.** A server no longer reads every page at the start of a session. A file with the key range of each page lets a point or `BETWEEN` statement load only the pages it needs: a point lookup on a full 32,768-row table went from `77,385,803` to `2,560,676` instructions. Used only for databases with overflow pages, without a master key, and without `--sessions`.
- **Single `SELECT`s from different sessions run side by side** under `kosha-front --sessions`; writes and transactions still run one at a time. A session applies the row changes other sessions report and re-reads a page only when its checksum disagrees.
- **Idle clients are kept.** The front end feeds an idle client's server process every 10 s, so a client may stay idle longer than the runtime's 30 s. `--idle-timeout` and `--idle-in-transaction-timeout` (default 300 s) end idle clients on purpose.
- **A query string with several statements is one transaction**, as in PostgreSQL: an error undoes the earlier statements of the string. After an error inside `BEGIN … COMMIT` the block is failed: further statements return `25P02` and `COMMIT` answers `ROLLBACK`.
- **TLS inside the server:**
  - client certificates (`kosha-serve --tls-client-ca FILE`, `--tls-require-client-cert`): an `Ed25519` certificate signed by the given CA may log in only as the role in its CN, and the role's password is still checked;
  - ECDSA P-256 server certificates next to `Ed25519`, and with them `SCRAM-SHA-256-PLUS` (`psql "channel_binding=require"`);
  - `HelloRetryRequest`, for clients that do not send an `x25519` share at first;
  - the private key reaches the server through its input window and is no longer written into the data directory;
  - `kosha-serve --front HOST:PORT --engine-tls` passes the client's TLS through the front end to the server, with the client address signed by the front end, so remote clients can use the server's own TLS;
  - `kosha-front --make-cert DIR --cert-type rsa|ed25519|ecdsa`.
- **Encryption at rest:**
  - every remaining engine file is encrypted with a master key (rules, audit log, policy, counters, proxy key); audit heads are still computed over the entries themselves, so recorded heads and anchors stay valid;
  - `tde-rekey` changes the master key and `tde-decrypt` returns a directory to plain files. Both keep a journal, can be run again after an interruption, and never leave a file that neither key opens;
  - a directory whose marker is missing but whose files are encrypted is recognised (marker restored with the right key, refused otherwise);
  - the role catalog is written without its older inner layer (the one that reused a keystream);
  - with a master key the launcher and the front end no longer record client traffic in `pg.log` / `pg.<n>.log`; `--record-log` asks for it.
- New test groups: table `t` over the wire (38), dynamic-table statements (39a–39e), crash points (40), sessions on a table with overflow pages (41), plus additions to the TLS, files-at-rest and sessions groups. `tools/crash/` holds the full crash sweeps, `tools/sessions/` the stale-read check, `tools/dyn/` the generator for the dynamic-table modules.

### Changed
- **`SELECT COUNT(*) FROM t` returns one column.** It used to return count and sum; ask for `SELECT COUNT(*), SUM(val1) FROM t`. Named integer columns are sent as `int8`, `AVG` as numeric with four decimals, and aggregates over no rows are `NULL`.
- **A duplicate id is an error**, and inside `BEGIN … COMMIT` that error now fails the whole transaction. Scripts that inserted the same id twice, or relied on statements after an error still being applied, behave differently.
- **`->>` columns are named `?column?`** (was `val`), `NUMERIC` rounds at four decimals (it truncated), and a bound text parameter that is not quoted in the statement is refused with `22P02` (it was stored as an empty value).
- **A keyed data directory is not readable by `v0.9.6` once this release has written to it** (the marker has a new length; an older binary would otherwise read the now-encrypted rules and catalog as absent). The way back is `tde-decrypt`.
- **The server takes its TLS key and certificate only through the input window.** `.tls_key` / `.tls_cert` files left in a data directory are ignored; `kosha-serve --tls-cert/--tls-key` does the handover.
- With `--key-file`, a copy of the master key now sits in a private temporary file (mode 600, outside the data directory) while the server runs, because the key, the TLS key and the certificate travel in one input-window file.
- `kosha-front` listens with a backlog of 512 and, in queueing mode, ends a client that is idle for 30 s (`--idle-timeout`).
- **Cost of a session over `pgwire`** (instructions; `psql` TPC-B sessions of the benchmark):

  | Session | `v0.9.5` | `v0.9.6` | `v0.9.7` |
  |---|---|---|---|
  | 50 transactions, Simple Query | `1,463,081` | `1,838,865` | `1,761,619` |
  | 500 transactions, Simple Query | `11,604,767` | `16,417,551` | `15,700,405` |
  | 50 transactions, Extended Query | `2,122,050` | `2,391,832` | `2,810,699` |

  The everyday statements are recognised while the query text is read, which on its own brought the first two rows to `1,556,625` and `13,691,361`; the checkpoint journal and the session bookkeeping added in the same release take part of that back. **The Extended Query session costs 18% more than in `v0.9.6`**: it does not use the new fast path and pays for the journal and the select-list handling.
- `bench-ops` after a default run now refuses (the default run stores keys 101–103, which `bench-ops` would insert again); run it on an empty data directory.
- Images: `build/kosha_t1.elf` `561 KB` (`574,789` octets; `515 KB` before), `build/kosha_pg.elf` `856 KB` (`877,000` octets; `712 KB` before), native CLI binary `11.8 MB` (`10.8 MB` before). **The toolchain refuses a server image somewhere above 963,000 octets** (found while merging; status 1024). To stay under it, SHA-256 is a four-rounds-per-pass loop, the `tde-*` commands live in a module that only the CLI links (`src/tde_admin.t1`), and the TLS, P-256 and `Ed25519` arithmetic shares routines. That costs speed in places: ECDSA signing takes 27.2M instructions (18.6M unrolled), a TLS handshake 49.4M (46.9M before the shrink, 60.4M in `v0.9.6`).

### Upgrading from `v0.9.6`
- Without a master key no file needs converting, and `v0.9.6` can still read the directory, with two exceptions: a dynamic-table store that this release has compacted or repaired, and a crash that leaves a checkpoint journal in the WAL file (an older binary ignores the journal and sees what `v0.9.6` would have seen after that crash).
- With a master key: the first write converts the marker, after which `v0.9.6` refuses the directory. Run `make cli ARGS="tde-encrypt"` once to encrypt the files that used to stay plain.
- Review client scripts against *Changed*.
- In-server TLS started by hand (without `kosha-serve`) no longer finds its key in the data directory.

### Known limits
- **Sessions:** writes and transactions run one at a time; only single `SELECT`s share. Several `Execute` messages before one `Sync` are separate commits. Role statements inside a multi-statement string are saved at once and are not undone by a later error. Changes made by the CLI while the front end runs are seen at the next write turn. A direct connection (no front end), and a connection in `--engine-tls` pass-through mode, is still dropped after 30 s idle. Lazy page loading is off under `--sessions`, so each session loads the whole table once. `SELECT` without `ORDER BY` can return rows in a different order in different sessions.
- **TLS inside the server:** one cipher suite (`TLS_CHACHA20_POLY1305_SHA256`); `TLS_AES_128_GCM_SHA256` was not implemented because a constant-time AES was not achieved in this round, so clients restricted to AES suites cannot connect. No RSA certificates. Client certificates: `Ed25519` only, chain depth 1, no revocation, key-usage or extended-key-usage checks, validity dates checked only when `.clock` exists. `SCRAM-SHA-256-PLUS` is offered only with an ECDSA certificate (libpq cannot compute the binding for an `Ed25519` one). Pass-through does not combine with `--sessions`. A role literally named `@tls` would share signatures with the front end.
- **Encryption at rest:** writes still cost about 2.5 times as many instructions with a key. `tde-rekey` and `tde-decrypt` are offline commands; the launcher has no option for them. The journal file of those commands stays behind (the runtime has no delete). A replayed older copy of an encrypted file still passes its tag. An unrecognised role catalog still loads as "no roles".
- **Durability:** the journal covers row pages and the manifest. The text store, vectors, the graph, dynamic tables and the department table are written after the row commit, not atomically with it. A torn write of the journal file itself was not modelled. The server crash sweep stopped at file-write boundaries only; the sweep with the key kept outside the directory was not run.
- **Dynamic tables:** no key uniqueness; no `ORDER BY`, `OR`, `GROUP BY`, aggregates other than `COUNT(*)`, joins, column-list or multi-row `INSERT`; statements up to 512 octets; `TIMESTAMP`, `UUID`, `JSONB` and `BYTEA` contents are not validated; `->>` matches `"key"` anywhere and does not handle escapes. Opening a full store costs about 134M instructions per session. Files beyond the end of a compacted store stay on disk.
- **Table `t`:** a fixed set of statement forms (see the `v0.9.6` notes plus the select list); `JOIN` cannot be combined with `GROUP BY`, aggregates or `ORDER BY`. Lazy loading does not help when keys are spread randomly over pages, and the first session after a CLI write pays a full load (about 11% more than before). The server does not verify the manifest CRC on load. `tpcb` on a non-empty database still creates duplicate keys.
- **Extended protocol:** bound parameters are substituted into the statement text, so a text parameter must be written `'$1'` in the statement. This is an injection surface for applications that pass untrusted text as parameters; it is not fixed.
- **Weak password verifiers cannot be upgraded automatically.** Under `SCRAM` the server never sees the password; `ALTER ROLE <name> PASSWORD` remains the only way, `auth-weak` lists the roles.
- `Ed25519`, `X25519` and P-256 run a constant number of instructions; constant time on a real CPU was not measured.
- One `pgbench` client aborted at `COMMIT` once during development of the sessions work and did not recur; unexplained. The `make bench` failure reported for `v0.9.2` is still unexplained (no recurrence).

### Verification
- `make test`: 44 groups, 56 check lines, exit status 0 on the final build (`2026-12-09`).
- Each of the six parts of this release was developed and tested on its own copy of `v0.9.6`, then merged. **The merge itself produced three faults that the suite, or a check written for the purpose, caught and that are fixed:** concurrent sessions on a table with overflow pages lost rows (lazy page loading together with shared row changes; now Test 41), the TLS pass-through path called a front-end routine whose arguments had changed, and the fast path for everyday statements bypassed the failed-transaction check.
- Checked with tools that share no code with the engine: `psql 17.12` (`verify-full`, client certificates, `channel_binding=require`, `\bind`), `openssl s_client` (`-starttls postgres`, `-cert`, `-groups P-256:X25519`), `pgbench 17.12` through `--sessions`, PostgreSQL 17 itself as the reference for nine multi-statement cases, `tools/tde/check_files.py`, RFC 6979 vectors for ECDSA.
- Crash sweeps (`tools/crash/`): the process was ended after every file write of 15 scenarios, and at arbitrary instruction counts in 8 of them, including a transaction-id pass on a full 32,768-row table (71 write boundaries, 20 arbitrary stops) and an encrypted directory; 0 failures. These ran on the durability work before the merge; the suite's sample (Test 40) passes on the final build.
- Instruction counts of the native workloads against `v0.9.6` (same method for both, fresh directory): default run `2,547,396` → `2,557,928` (`+0.4%`); `bench-ops` `24,937,605` → `24,892,004`; `bench-ops 4000` `93,892,853` → `93,676,486`; `xbench 0` `63,217,584` → `63,074,317`; `vbench` `128,101,138` → `127,959,469`; `gbench` `163,516,341` → `163,374,672`; `tpcb 10000` `30,214,500` → `30,026,270`.
- Benchmarks (median of 3 runs per tier, **on mains power, Low Power Mode off**, the first such run since `v0.9.4`): Workload A `9.0 ms` against PostgreSQL `17.12` `24.0 ms` (`2.67×`), B `13.0` / `38.0` (`2.92×`), C `22.0` / `45.0` (`2.05×`), complex Q1–Q5 `15.0` / `36.0` (`2.40×`), Q6 `7.0` / `23.0` (`3.29×`), vector `18.0` / `58.99` compute (`3.28×`), graph `23.0` / `3,220.87` (`140×`). Live wire, one client: `313–833 TPS` (50 transactions), `1,316–1,724 TPS` (500), `278–714 TPS` (Extended Query); PostgreSQL `1,667–2,500` / `5,556–6,250` / `2,500 TPS`. Workload A was `7.5 ms` in the `v0.9.4` report, also on mains; the instruction count has moved by under 1% since then, the native binary has grown from `9.0 MB` to `11.8 MB`, and the difference was not profiled. Full tables in [BENCHMARKS.md](./BENCHMARKS.md).
- Several sessions through `kosha-front --sessions 16` (3 runs, mains, measured on the sessions work before the merge while other work loaded the machine): point `SELECT` at 8 clients about `5,040 TPS` (`v0.9.6`: about `110`); four `SELECT`s and one `UPDATE` about `277 TPS` (`20`); TPC-B-like on table `t` about `77 TPS` (`35`); one client `137 TPS` (unchanged). 100 and 250 simultaneous clients were all served.
- Not measured or not re-measured: the session throughput figures above on the final merged build (where lazy loading is off under `--sessions`, as it was in that work's own build); TLS throughput beyond one session (`76,103,175` instructions for the 50-transaction session with an `Ed25519` certificate, measured before the merge); anything in Low Power Mode.

---

## [v0.9.6] — Closing the `v0.9.5` Known Limits: Several Sessions at Once, TLS 1.3 Inside the Server, All Data Files Encrypted at Rest, Transaction-Id Reuse, 32,768-Row Dynamic Tables & Errors for Unsupported SQL

### Fixed
- **`ROLLBACK` gave any session full rights.** `ROLLBACK` reloads the stores, and the reload also reset the session to the built-in level-3 identity. A READER could send `ROLLBACK;` and then `INSERT` or `CREATE ROLE`. Present in every release with roles (`v0.9.0`–`v0.9.5`). The session identity is now set once per connection and survives a reload. **Upgrade if you use roles.**
- **Writes that named another table changed table `t`.** `DELETE FROM nosuch WHERE id = 101` deleted row 101 of `t`; `UPDATE nosuch …` and `INSERT INTO nosuch …` wrote to `t` as well. Any statement beginning with `I`, `U` or `D` was run as one of the three (`DO 101` deleted row 101). The key was "the first number after `WHERE`", so `DELETE FROM t WHERE id > 102` deleted row 102. A write is now run only if its whole text is a form the server implements (see *Changed*); everything else is an error and changes nothing.
- **Statements the server does not implement returned rows of table `t`.** `SELECT version()`, `SHOW …`, `VACUUM`, `SELECT * FROM nosuch`, `SELECT nosuchcol FROM t` all listed `t`. `WHERE id > n` was answered as `id = n`, `WHERE val1 = n` as `val1 >= n`, `WHERE name = '…'` and anything after an `AND`/`OR` were ignored, and `ORDER BY id` sorted by `val1`. These now return `ERROR` with SQLSTATE `0A000`, `42P01` or `42703`.
- **Only the first statement of a query string ran.** `psql -c "BEGIN; INSERT …; COMMIT;"` ran `BEGIN` and dropped the rest without a message, leaving the session inside a transaction. Every statement of a Simple Query string now runs, in order, up to the first error. A `;` inside `'…'` or `$$…$$` does not split.
- **A statement longer than 512 octets was cut short and run.** It is now refused with `ERROR 54000 "statement too long"`; a query string may be 8,192 octets.
- **An empty query string listed table `t`.** It now gets `EmptyQueryResponse`.
- **All prepared statements shared one slot.** A second `Parse` replaced the first whatever its name, so `pgbench -M prepared` executed the wrong statement. Up to 16 named statements are kept per session; `Bind`/`Describe`/`Close` find them by name, and an unknown name is `ERROR 26000`.
- **The WAL was lost without a message once it passed 4,096 octets.** After 15 uncheckpointed commits the recovery buffer was smaller than the file, the host refused the read, and the next start overwrote the log: 15 committed inserts gone. Recovery now reads up to 57,400 octets (204 records) and the engine checkpoints before the log can grow past that. Staging holds 1,024 records instead of 128, and no longer drops records when full.
- **At transaction id 16,384 an insert was reported as stored and was not.** Ids are now reused (see *Added*), so the limit is not reached.
- **Dynamic tables lost rows past 512 and the whole catalog past about 36,000 octets.** 600 inserts all answered `INSERT 0 1`; rows 513–600 were dropped, and after a restart no table loaded at all. Also: a 17th table, a 9th column and a value past the 16,384-octet pool were dropped silently, `CREATE TABLE` of an existing name appended columns to it, and `DROP TABLE` never freed anything. Each case now either works or returns an error (see *Added*).
- **"Encryption at rest" covered only the role catalog.** The master key encrypted `कोषअधिकारः` and keyed the audit chain; row pages, the manifest, the WAL, the index, `TEXT` values, dynamic tables, vectors, the graph and the Raft log were plain files. They are now encrypted when a master key is present (see *Added*).

### Added
- **Several sessions at once (`kosha-serve --front HOST:PORT --sessions N`).** The front end starts one server process per client on the same data directory, up to `N` at a time, and passes a turn between them: one statement at a time, or one whole `BEGIN … COMMIT`. A server re-reads its state when another session has had the turn since. `pgbench -c 8` runs in simple, extended and prepared mode. This is interleaving, not parallel execution.
- **TLS 1.3 inside the server (`src/tls13.t1`, pure `.t1`).** `kosha-serve --tls-cert CERT --tls-key KEY` without `--front` makes the server process itself answer `SSLRequest` and speak TLS: `TLS_CHACHA20_POLY1305_SHA256`, `x25519`, an `Ed25519` certificate. `psql "sslmode=verify-full sslrootcert=…"` and `openssl s_client -starttls postgres` connect to it. With `--front` the front end still terminates TLS, as before.
- **All data files encrypted at rest.** With a master key, each file is written as `KOSHATDE` | epoch | sequence | `HMAC-SHA256` tag | ChaCha20 ciphertext, with keys derived per file name. The tag is checked before any octet is used. A data directory that is encrypted is refused without its key, with the wrong key, or when a file fails its tag (CLI message, or `FATAL 55000` / `XX001` over `pgwire`); nothing is written in that state. `tde-status` lists each file's state, `tde-encrypt` converts a plain database, and a plain database given a key is read as it is and encrypted file by file as it is written. Without a key, files are byte-identical to `v0.9.5`.
- **Transaction ids are reused.** When the counter passes 1,023 and no transaction is open, the engine removes dead rows, rewrites every row under id 1 and resets the counter. Each step is one file write and leaves the same visible rows, so an interrupted pass is completed later. The manifest stays under 8,248 octets and the file format is unchanged. `txn [n]` shows the counter or runs `n` empty transactions.
- **Dynamic tables up to 32,768 rows and 4 MB of values.** Rows past 512 go to segment files of 64 rows, values past 16,384 octets to 4,096-octet chunks, each with its own CRC; only changed files are written. `DROP TABLE` frees rows, values, names and the table slot. A full store, a 17th table, a 9th column and an existing name return `ERROR` (`54000`, `54011`, `42P07`); a store that fails its checks returns `XX001` on writes instead of being treated as empty.
- **Start policy that does not live in the data directory.** `kosha-serve --strict` also hands the policy to every server it starts, through the name of the machine's input window. Deleting the policy file no longer weakens a running installation.
- **Audit anchor checked against an off-host copy (`--anchor-check-cmd CMD`).** At start the launcher compares the audit log with the heads the command prints (for example over `ssh`); a mismatch, a failing command, or no head for a non-empty log stops the start with status 3 unless `--force`.
- **`tools/tde/check_files.py DATA_DIR [KEY_FILE]`** decrypts every encrypted file with an independent RFC 8439 ChaCha20 written in Python and recomputes each tag with Python's `hmac`; it writes nothing. The test suite runs it on a 6,000-row encrypted database.
- **`Ed25519` key generation and signing with a fixed instruction count.** Scalar multiplication uses fixed 4-bit windows and a masked table read; conditional steps are masks. Twelve different seeds each took exactly the same number of instructions.
- New test groups: several sessions, hardening (30 simultaneous clients, 4,300 `psql` inserts into overflow pages, policy and anchor checks), data files at rest, transaction-id reuse and WAL limits, TLS inside the server, dynamic tables, unsupported statements.

### Changed
- **What the server accepts on table `t` is now exact.** Reads: `SELECT <columns> FROM t` with `WHERE id = n`, `WHERE id BETWEEN a AND b`, `WHERE val1 >= n` or `WHERE val1 > n`; optional `JOIN depts d ON …`, `GROUP BY val2 [HAVING …]`, `ORDER BY val1 DESC`, `LIMIT k`. Writes: `INSERT INTO t VALUES (n, n, n)`, `UPDATE t SET val1 = n | name = '…' WHERE id = n`, `DELETE FROM t WHERE id = n`. Scripts that relied on the old behaviour (a multi-row `VALUES`, a negative number, `WHERE id > n`, a table alias) now get an error where they used to get a wrong result.
- Opening a large table over `pgwire` costs about half as much: a point lookup on a full 32,768-row table went from `154,112,867` to `77,391,357` instructions as measured by the dynamic-tables test group (page buffers sized in one step, a four-octets-per-step CRC for databases above 400,000 octets, rows decoded in place).
- `kosha-serve --tls-cert/--tls-key` no longer needs `--front`.
- **Statements over `pgwire` cost more instructions than in `v0.9.5`,** because each one is checked before it runs and socket input and output pass through code that can also speak TLS: a point `SELECT` `6.9K` → `10.1K`, `UPDATE … WHERE id = n` `12.5K` → `17.7K`, `INSERT` `38.8K` → `43.9K`. A session of 50 TPC-B transactions went from `1,463,081` to `1,838,865` instructions (`+26%`), 500 transactions from `11,604,767` to `16,417,551` (`+41%`), the Extended Query run from `2,122,050` to `2,391,832` (`+13%`). Session start got cheaper (`339,238` → `213,453`).
- `src/tls13.t1` is new and is linked into the server image only. The images grew from `428 KB` / `424 KB` to `515 KB` (`526,997` octets, CLI) / `712 KB` (`728,816` octets, server); the native CLI binary from `9.0 MB` to `10.8 MB`.

### Upgrading from `v0.9.5`
- No file needs converting. Without a master key every file is written as before.
- **If you use a master key:** files become encrypted as they are next written; run `make cli ARGS="tde-encrypt"` (with the key available) to convert the rest at once. Afterwards a `v0.9.5` binary cannot read the data directory, and the directory cannot be opened without the key.
- A dynamic-table store that has grown past 512 rows is seen as empty by a `v0.9.5` binary, and a write from it would overwrite the catalog. Do not run older binaries on such a directory.
- Review client scripts against *Changed*: statements that used to "work" by accident now return errors.
- If you used roles on any earlier release, treat rights granted to READER and WRITER roles as having been unenforced (see the first item under *Fixed*).

### Known limits
- **Sessions take turns.** `--sessions` does not execute statements in parallel, a long transaction holds every other session, and a server re-reads all stores after another session's write. A server process whose client is idle for more than 30 s exits (a runtime limit), and that client's next statement fails.
- **A query string with several statements is not one transaction.** Statements before an error stay applied unless the string itself contains `BEGIN`.
- **TLS inside the server is minimal:** one cipher suite, `x25519` only, an `Ed25519` certificate of at most 8,192 octets, no `HelloRetryRequest`, no client certificates, no `SCRAM-SHA-256-PLUS`. A handshake costs about 60M instructions. The key seed sits in the data directory (mode 600) while the launcher runs and is removed when it stops. Per-connection randomness is derived from the install secret (`.entropy` or the master key), a persisted counter and the host clock; without a secret TLS is not offered. The server listens on loopback and does not learn the client's address, so remote clients still need `kosha-front --sign-address`.
- **Encryption at rest:**
  - Still plain: the audit log (role names, addresses), ringfence rules, the trusted-proxy key, the start policy, counters, and the socket event log `pg.log`, which holds statement text when the client did not use TLS.
  - Writes cost about three times as many instructions with a key (the tag is `HMAC-SHA256` over the whole file); a commit on a full 20 KB page costs about 16M.
  - No command changes the key or decrypts a directory. Deleting the marker file while the key is present is not detected.
  - `tde-status` and `tde-encrypt` cover files up to 2 MB and do not list the segment and chunk files of a grown dynamic-table store (those files are encrypted when written).
  - The role catalog's older inner layer, which reuses a keystream, is still there underneath the new one.
- **Transaction-id reuse** rewrites every page and the index once per 1,023 write transactions; its cost on a full table was not measured, and an interrupted pass was simulated by a stop hook, not by killing the process. **An ordinary checkpoint is still not atomic:** a crash between a page write and the manifest write can leave rows under an id the manifest does not know (reasoned from the code, not reproduced, not fixed).
- **Dynamic tables:** opening a full store costs about 345M instructions per session; there is no repair tool for a store reported damaged; `UPDATE` and `DELETE` are not implemented for them; `SELECT … ->> 'key' … WHERE` ignores the `WHERE`; statements on them are not validated the way statements on `t` are.
- **Table `t` over `pgwire`:** the select list is checked but not applied (`SELECT id, val1 FROM t` returns all three columns); `HAVING` is not validated; keys are not unique (`INSERT` does not check for an existing id); an empty statement sent through the extended protocol still lists `t`; every session loads all pages (a point lookup on a full table is about 77M instructions).
- **`--strict` through the input window** protects only servers started by the launcher. **The off-host anchor check** is as trustworthy as the host the command reads from.
- **Weak password verifiers are refused, not upgraded:** the server never sees the password under `SCRAM`, so each such role needs `ALTER ROLE <name> PASSWORD`.
- **`Ed25519` signing:** the instruction count is constant; constant wall-clock time on a real CPU was not measured.
- Two differences between the server and the CLI were seen and left alone: the server marks transaction 1 committed when it saves, and it treats a deleter id beyond the status table as "deleted" where the CLI treats it as "visible". `bench-ops` on a database that already has rows creates duplicate keys.
- **The one unexplained `make bench` failure reported for `v0.9.2` is still unexplained** (no recurrence).

### Verification
- `make test`: 40 groups, 45 check lines, exit status 0 on the final build (`2026-12-09`).
- Checked with tools that share no code with the engine: `psql 17.12` (`sslmode=verify-full`, wrong CA refused, `SCRAM-SHA-256` inside TLS, `\bind`), `openssl s_client -starttls postgres`, `pgbench 17.12 -c 8` through `--sessions`, and `tools/tde/check_files.py` (its ChaCha20 is checked against the RFC 8439 block vector; 16 of 16 encrypted files of a 6,000-row database verified).
- Instruction counts of the native workloads against `v0.9.5`, all within `0.1%`: default run `2,545,339` → `2,547,396`; `bench-ops` `24,930,866` → `24,936,007`; `bench-ops 4000` `93,875,516` → `93,889,657`; `xbench 0` `61,143,208` → `61,144,817`; `vbench` `125,972,716` → `125,974,312`; `gbench` `161,387,919` → `161,389,515`; `tpcb 10000` `27,230,805` → `27,235,950`.
- Benchmarks (median of 3 runs per tier; **host on battery in macOS Low Power Mode, as for `v0.9.5`; a run on mains power was not done**): Workload A `10.5 ms` against PostgreSQL `17.12` `32.0 ms` (`3.05×`), B `17.0` / `52.0` (`3.06×`), C `30.0` / `64.0` (`2.13×`), complex Q1–Q5 `21.0` / `53.0` (`2.52×`), Q6 `10.0` / `32.0` (`3.20×`), vector `27.0` / `88.34` compute (`3.27×`), graph `35.0` / `4,733.09` (`135×`). Live wire, one client: `250–313 TPS` (50 transactions), `877–962 TPS` (500), `263–294 TPS` (Extended Query); PostgreSQL `1,250` / `3,571–4,545` / `1,250–1,667 TPS`. Full tables in [BENCHMARKS.md](./BENCHMARKS.md).
- Not measured: throughput of several sessions through `--sessions` (`pgbench -c 8` was run for correctness only), TLS throughput (one `psql` session with a handshake took `0.52 s`, about 62M instructions), the front end under more than 30 simultaneous clients, and anything on mains power.

---

## [v0.9.5] — Closing the `v0.9.4` Known Limits: `Ed25519` Keys, 32,768-Row Pool, Master Key Never in the Data Directory, Server-Enforced Start Policy & TLS Front End

### Fixed
- **The master key sat in the data directory while the server ran.** `kosha-serve --key-file` now hands the key to the machine through its input window (`YANTRA_INPUT`): it is read from the file you name and is never written into the data directory, not even during a session. A copy left there by an earlier release is removed at start. `scripts/kosha-psql` does the same when `KOSHA_KEY_FILE` is set.
- **Lock expiry, proxy freshness and the per-address throttle silently did nothing when the server was started without the launcher.** A start policy stored in the data directory (`कोषनीतिः`) is now enforced by the server itself at every login: with `clock` on, a server that has no host clock refuses all logins and says why. A policy file that is present but damaged turns both rules on.
- **Roles with a 64-iteration password verifier could keep logging in indefinitely.** With `strong` on, the server refuses a password login for any role below 4096 iterations, with a message that names the fix. The launcher also prints how many such roles exist at every start. (A verifier cannot be upgraded automatically: the server never sees the password under `SCRAM`.)
- **A database stopped showing new rows after about 127 CLI write commands, and became unreadable after about 150.** The transaction-status table held 128 ids and the manifest was read into a 1,280-octet buffer. Both now grow on demand to `16,384` ids; a small database is stored and read exactly as before. Past the last id a write is refused with `लेनदेनसीमा` instead of being stored invisibly.
- **The `pgwire` server ignored any page holding more than 34 rows.** A page file larger than its fast `1,408`-octet buffer was skipped, because the host refuses a buffer smaller than the file and the larger-buffer fallback never ran: a 1,000-row database showed `COUNT = 0` over `psql`. The fallback now runs.
- **A row past the pool limit was dropped while the client was told it was stored.** The CLI now prints `कोषःपूर्णः <id>` and `pgwire` sends `ERROR 54000 "row pool full"`.
- **An oversized signature or `SCRAM` proof stopped the server abnormally.** A base64 field longer than 88 characters ran past a 64-octet buffer before the length check (reachable before authentication; it ended that one session's server process). Both fields are now length-checked before they are decoded.
- **Password logins failed over TLS.** A client on an encrypted connection sends the `SCRAM` header `y,,`; the server accepted only `n,,`. It now accepts both and checks that the `c=` field of the final message repeats the header, as RFC 5802 requires.
- **A signal to `kosha-serve` did not stop the server.** The launcher waited for the server in the foreground, so `SIGTERM` was acted on only after the server exited by itself (up to 30 s), leaving a server listening. The server now stops at once.

### Added
- **`Ed25519` keys (`src/ed25519.t1`, RFC 8032, with FIPS 180-4 `SHA-512`, pure `.t1`).** `keygen-ed <user> <secret | -> [level] [dept]` derives a key pair, stores only the **public** key in the role catalog and writes the private seed to `<user>.pem`. `auth-token` and `scripts/kosha-psql --key` then sign a single-use token `KOSHA-EDS-V1:<version>:<nonce>:<signature>`. Unlike the shared `HMAC` key of `keygen`, nothing in the data directory can produce such a token. A role's key version tells the kind (`32768` and above are `Ed25519`); a token of the other kind is refused. Verification rejects `S >= L`, non-canonical keys and keys not on the curve. Cost: about `34M` instructions per login.
- **Row pool of `32,768` rows (64 pages of 512).** A key still starts at page `key mod 8` and fills pages `0..7` exactly as before; only when all eight are full do rows go to overflow pages `8..63` (files `कोषपृष्ठम्८` … `कोषपृष्ठम्६३`). The manifest keeps its old format until an overflow page is in use, then switches to magic `1263489865` with one more word.
- **`auth-policy [<clock 0|1> <strong 0|1>]`** shows or sets the start policy; `kosha-serve --strict` sets both rules.
- **`kosha-serve --anchor-cmd CMD`** pipes each new audit head to a command (for example `ssh loghost 'cat >> kosha.heads'`), so a copy can live on another machine. If the command fails the launcher says that the head was not copied.
- **`scripts/kosha-front`** — a host-side front end (Python standard library) for the things the machine cannot do:
  - **TLS:** answers the PostgreSQL `SSLRequest` (`sslmode=require`, `verify-full`) and PostgreSQL 17 direct TLS (`sslnegotiation=direct`); `--require-tls` turns plain clients away; `--make-cert DIR` creates a self-signed certificate with `openssl`.
  - **Queueing:** any number of clients may connect at once; they are served one at a time, in turn.
  - **Signed client addresses (`--sign-address`):** each client's real IPv4 address is signed with the trusted-proxy key and forwarded, which is what the ringfence rules and the per-address throttle act on. Address claims sent by the client itself are removed.
  - It refuses to listen on anything but loopback without `--sign-address`: unsigned, the server would see every remote client as `127.0.0.1` and apply the loopback ringfence rules to it.
  - `kosha-serve --front HOST:PORT [--tls-cert … --tls-key …] [--require-tls] [--sign-address]` starts both.
- **`tools/ed25519/`** — the generator of `src/ed25519.t1` and its 36-check vector test (the test suite verifies that the generator reproduces the committed module).

### Changed
- `पृच्छानिष्पादनम्` (the query dispatcher) is no longer at the compiler's local-variable limit: the statements that begin with `C` moved to `चवर्णनिष्पादनम्`. Measured afterwards, 35 more locals are accepted and 40 are not.
- The server placed rows strictly by `key mod 8`; it now uses the same placement as the CLI and records each row's page.
- The engine image is 14 modules (`src/ed25519.t1` is new); the images grew from `352 KB` / `346 KB` to `428 KB` / `424 KB`.

### Upgrading from `v0.9.4`
- No file needs converting. Role catalogs, vector, graph and page files are read as they are, and a database that stays within 4,096 rows and 127 write transactions is written in the old formats.
- A `v0.9.4` binary cannot read a database once it uses an overflow page or more than about 150 transaction ids. Do not run older binaries on such a data directory.
- If you used `--key-file`: nothing to do. The launcher removes the staged copy the old release may have left.
- Proxies and scripts that built `client_ip` / `proxy_seq` / `proxy_sig` themselves keep working; `kosha-front --sign-address` can replace them.
- To require the launcher's clock and strong verifiers from now on: `scripts/kosha-serve --strict` once (undo with `make cli ARGS="auth-policy 0 0"`).

### Known limits
- **Still one session at a time.** The runtime serves one TCP client per process. `kosha-front` queues simultaneous clients; it does not run them in parallel, and `pgbench -c N` with `N > 1` does not work.
- **TLS ends at the front end.** The hop from `kosha-front` to the server is plain text on loopback, the server itself still speaks no TLS, and the front end is Python with OpenSSL, outside the "pure `.t1`" engine. `SCRAM` channel binding (`SCRAM-SHA-256-PLUS`) is not offered.
- **The start policy lives in the data directory.** It stops a server from running unprotected by accident; someone who can write the data directory can delete the policy file (and could alter the data anyway).
- **Weak verifiers are refused, not upgraded.** Each affected role needs `ALTER ROLE <name> PASSWORD` from an ADMIN. `strong` does not apply to key logins.
- **The audit anchor is only as safe as where it is kept.** `--anchor-cmd` makes an off-host copy possible; nothing checks that the remote copy is itself protected, and the check at start still reads the local anchor file.
- **`Ed25519` signing is not constant time** (double-and-add over the secret bits). Signing happens on the client that holds the key, not in the server; verification uses only public data. Key generation leaves the seed in process memory until the CLI exits.
- **Transaction ids are not reused.** A database accepts `16,383` write transactions (each CLI write command uses one; `pgwire` sessions use none), and the manifest grows by 8 octets per id.
- **Dynamic `CREATE TABLE` tables are still limited to 512 rows in total**; the larger pool is table `t`.
- **Large tables are slow to open over `pgwire`:** a session on a full 32,768-row table costs about 160–176M instructions, mostly page loading, and every checkpoint rewrites the whole index file (about 786 KB at full size).
- **WAL staging holds 128 records and recovery reads 73.** Bulk inserts (`bench-ops`) bypass the WAL and are durable only after the checkpoint.
- **Not tested:** overflow pages under TDE; reaching the overflow pages purely through thousands of `psql` inserts (only the single-insert edge case is tested).
- **The one unexplained `make bench` failure reported for `v0.9.2` is still unexplained.** It did not recur in 31 further runs, including 6 with the engine image being rebuilt concurrently.

### Verification
- `make test`: all `33` groups pass on this build (new groups: start policy and launcher, `Ed25519` keys, `kosha-front`, `32,768`-row pool).
- `tools/ed25519/mktest.py`: `36` checks pass (RFC 8032 test vectors for key derivation, signing and verification, SHA-512 vectors, and rejection of altered messages, signatures and keys). `tools/ed25519/gen.py` reproduces `src/ed25519.t1` byte for byte.
- All four benchmark tiers were run `3` times on this build; all `12` runs completed and every cross-checked result matches PostgreSQL `17.12`. The host was on battery in Low Power Mode, so both engines are about `1.4×` slower than in the `v0.9.4` report and the absolute figures are not comparable with it; the ratios are (Workloads A/B/C `3.00×` / `3.19×` / `2.14×`).
- Retired-instruction counts for the native workloads are within `0.1%` of `v0.9.4` (for example 4K scale `93,840,829` → `93,875,516`, graph `161,387,780` → `161,387,919`); the live 50-transaction `pgwire` run went from `1,451,342` to `1,463,081` (`+0.8%`). The `v0.9.4` and `v0.9.5` native engines timed back to back on the same host show no difference outside run-to-run spread.
- Not covered by a test: overflow pages together with TDE; `kosha-front` under many simultaneous clients (tested with 6 queued clients); `Ed25519` timing behaviour.

---

## [v0.9.4] — Closing the `v0.9.3` Known Limits: Tenant Boundary for Vectors & Graph Data, Per-Address Admin Throttle, Host Launcher

### Fixed
- **Vectors and graph data had no tenant boundary.** Every vector, graph vertex and graph edge now has an owning department (`0` = shared). A non-ADMIN session reads shared items and its own department's, creates items in its own department, and can overwrite only its own. Vector searches (exact and IVFFlat), `MATCH` traversals and both shortest-path queries skip what the session may not see; an edge counts only if it and both its endpoints are visible. A refused write is audited and answers `access denied`.
- **`graphrag()` returned the text of any row.** The text for a key is now sent only if the session may read the row of table `t` with that key; otherwise the column is `NULL`.
- **`cypher()` `CREATE` did not check the write level.** It arrives inside a `SELECT`, so a READER could create vertices and edges. It now needs WRITER, like `INSERT`.
- **Guessing the last ADMIN's password locked the ADMIN out.** With a host clock, failures against the last usable ADMIN are counted per client address: five failures lock that address for 60 s, and the administrator still logs in from any other address or from the loopback. Only an ADMIN login clears an address's count.
- **`SELECT 1` returned table `t`'s columns with zero rows.** `SELECT <integer>` with nothing after it now returns the literal in one column.
- **Roles created before `v0.9.2` kept a 64-iteration verifier with no way to list or fix them.** `auth-weak` lists every role below 4096 iterations, and `ALTER ROLE <name> PASSWORD '<pw>'` (ADMIN) sets a new verifier at 4096 iterations under a fresh salt.

### Added
- **`scripts/kosha-serve`** — the host launcher behind `make serve-pg`. It creates `.entropy` from `/dev/urandom` if the data directory has none, writes `.clock` every second while the server runs, and optionally:
  - `--key-file PATH` keeps `kosha_master.pem` outside the data directory: copied in for the run, removed afterwards. A data directory used this way refuses to start without the key.
  - `--anchor FILE` checks the audit log against the last head recorded in that file before the server starts, and appends the new head after each session. A log that was rewritten or rolled back between runs stops the launcher (exit 3; `--force` overrides).
  - `--loop` serves one client after another.
- **`ALTER VECTOR <id> DEPT <n>`** and **`ALTER NODE <id> DEPT <n>`** (ADMIN) move an item to a department; `0` makes it shared again.
- **`VERSION`** — one file holds the release number. The benchmark scripts and the launcher read it, and the test suite fails if the README title, the newest CHANGELOG section or any script names a different release.

### Changed
- Vector and graph files that contain owned items use new formats (`कोषसदिशः` magic `1447379797`, `कोषआलेखः` magic `1196576841`) that append the departments. A store in which everything is shared is still written in the previous format, byte for byte.
- `make serve-pg` now needs both images (it uses the CLI for the audit check) and runs `scripts/kosha-serve`.
- The test `ALTER ROLE carol PASSWORD 'ignored'` (which used to be a no-op) now changes the password, so that test uses a different unrecognised word.

### Upgrading from `v0.9.3`
- Existing vectors, vertices and edges are **shared** after the upgrade: every role can still read them. Assign them with `ALTER VECTOR` / `ALTER NODE` where they belong to one tenant.
- Run `make cli ARGS="auth-weak"` and reset each listed role with `ALTER ROLE <name> PASSWORD '<pw>'`.
- A `v0.9.3` binary cannot read a vector or graph file once it contains owned items: it treats the file as absent and would overwrite it on the next write. Do not run older binaries on a data directory after tenants have written vectors or graph data.

### Known limits
- **The master key is inside the data directory while the server runs.** The runtime cannot open files outside `YANTRA_FILES`, so `--key-file` protects the key at rest only. An interrupted launcher (`kill -9`) leaves the staged copy behind; the next start with the same `--key-file` removes it on exit.
- **Anchoring happens between sessions.** A rewrite made while one session is open is caught at the next start, not immediately, and only if the anchor file is somewhere the attacker cannot write.
- **Lock expiry and proxy-signature freshness still depend on the launcher writing `.clock`.** A server started some other way has no clock and applies neither.
- **The per-address throttle has 8 slots.** If more than 8 addresses are guessing at the last ADMIN at once, the role-wide 60 s lock applies again. Without a proxy every client is `127.0.0.1`, so the throttle is then one shared lock, as before.
- **Shared items are writable only by ADMIN and by department-0 roles.** A non-ADMIN that tries to attach an edge to another department's vertex is refused, which tells it that the vertex id exists.
- **The IVFFlat centroids are trained on all vectors**, so one tenant's data slightly influences which lists another tenant's search probes. Results are still filtered per tenant.
- **Edges keep their creator's department**; there is no statement to reassign an edge.
- **`पृच्छानिष्पादनम्` (the query dispatcher) is at a compiler limit**: adding one more local variable to it makes `sassembly-build` reject the module (status 1601). New statement handlers must go into their own routines, as the ones in this release do.
- Not attempted, still on the roadmap: asymmetric `Ed25519` keys, more than one client per server process, TLS, and tables beyond the 4,096-row pool. The first is a feature of its own; the others are limits of the runtime or of the storage design.
- The one unexplained `make bench` failure reported for `v0.9.2` has not recurred and is still unexplained.

### Verification
- **29/29** test groups pass (`make test`) on the final build. New groups: tenant boundary for vectors, graph vertices, edges and `graphrag` text (Test 24); `auth-weak`, `ALTER ROLE … PASSWORD` and the per-address throttle for the last ADMIN (Test 25); the `kosha-serve` launcher, including external key staging and the audit anchor check (Test 26); and a release-label check that fails when a script or document names a different version than `VERSION`.
- All four benchmark scripts were run `3` times each on this build; all `12` runs exited `0` and the verified checksums are unchanged. `BENCHMARKS.md` and the README tables now carry these `v0.9.4` figures.
- The intermittent benchmark failure seen once on `v0.9.3` did not recur in those `12` runs; its cause was not found.

---

## [v0.9.3] — Audit Log Verification Against an Externally Recorded Head

### Added
- **`audit-verify <entries> <hex>`** checks the log against a head recorded earlier with `audit-head` and prints a fourth field: `1` the log still contains that entry with that digest (it extends the recorded log), `0` it does not or the log now has fewer entries (rewritten or rolled back), `2` that entry has left the 64-entry ring and can no longer be checked. This is the check that catches a rewrite by someone who holds both the log and `kosha_master.pem`, provided the head was stored somewhere they cannot write. Because the ring keeps 64 entries, a head must be recorded at least once every 64 events to stay checkable. Plain `audit-verify` prints the same three fields as before.

### Verification
- **26/26** test groups pass (`make test`). New checks: an older and a newer recorded head both verify; a wrong digest, a head with a higher entry count than the log, and an older log file put back all fail; a head 64 entries old reports `2`.

---

## [v0.9.2] — Closing the `v0.9.1` Known Limits: Full-Strength Verifiers, Timed Lockout, Single-Use Proxy Signatures, Keyed Audit Chain & Tenant Isolation on Write

Addresses the limits listed under `v0.9.1` and four gaps found while fixing them. Two changes need action on upgrade; see **Upgrading**.

### Fixed
- **Default-strength passwords were unusable.** `auth-init` at its default of 4096 `PBKDF2` iterations needed more than 800M instructions and never finished inside the step ceilings the Makefile and tests used, so every working setup used 64 iterations. `SHA-256` compression is now one allocation-free routine with inline xor and rotate, and `PBKDF2` keeps the two `HMAC` pad blocks as midstates (two compressions per iteration, no allocation). 4096 iterations now cost `215.7M` instructions (`0.08 s` native, `1.0 s` in the emulator).
- **`CREATE ROLE ... PASSWORD` used 64 iterations.** It now uses 4096, PostgreSQL's default.
- **`make run` / `make cli` step ceiling.** Raised from 10M to `CLI_STEPS` (1,000M); `serve-pg` / `replay-pg` use `PG_STEPS` (4,000M) so a session can create several roles.
- **`SCRAM` salt derived from the role name.** The salt is now `HMAC-SHA256(install secret, name || index || iterations || login counter || previous salt)`, where the install secret is the TDE master key and/or the host pool `.entropy`. It differs between installs and changes on every password change.
- **`INSERT INTO t` ignored the row's department.** A non-`ADMIN` role can now insert only rows of its own department; anything else is `42501` and is audited.
- **`pg_roles` listed every account to every role.** A non-`ADMIN` session now sees only its own row. (`pg_audit_log` was already `ADMIN`-only.)
- **Dynamic tables had no tenant boundary.** `ALTER TABLE <name> DEPT <n>` gives a table to one department: other non-`ADMIN` roles cannot `SELECT` from it or `INSERT` into it and do not see it in `pg_tables`. Department `0` (the default) means shared, as before.
- **Locks could not expire.** The launcher (`make serve-pg`) now writes epoch seconds to `.clock` in the data directory once a second, and the server reads it at login. An auto-lock records its time and expires after 900 s. A file that is absent or not a plausible time is ignored, so no expiry is granted on garbage.
- **Unlimited online guessing against the last `ADMIN`.** With a clock, the last usable `ADMIN` is auto-locked too, for 60 s. Without a clock it is still never auto-locked.
- **Reusable proxy signature.** The signature now covers a sequence number (`proxy_seq`) that the server accepts at most once (it keeps the highest accepted value in `कोषप्रतिनिधिगणकः`). With a clock, a microsecond-epoch sequence number more than 300 s from now is refused as well.
- **Unkeyed audit chain.** With a TDE master key the chain is a MAC chain: `HMAC-SHA256(K, entry)` with `K = HMAC-SHA256(master key, "AUD1")`. Rewriting the file and recomputing plain hashes no longer yields a log that verifies. New `audit-head` prints `<entries> <hex digest>` so the head can be recorded outside the data directory.
- **Old audit files stuck as "not intact".** New offline `audit-reseal` re-chains the retained entries under the current keying and records a `RESEAL` event (type 8). It covers `v0.9.0` logs that wrapped without an anchor, `v0.9.1` logs written before the chain was keyed, and a file that failed its checksum (which restarts empty).
- **`make bench` could stop with a bare `Error 1`.** One run in nine failed that way during the `v0.9.1` re-measurement and it could not be reproduced. The workload loops now report the failing iteration, its exit status and the raw timer output. The cause of that one failure is still unknown.

### Changed
- A forwarding proxy now sends `options='-c client_ip=<ip> -c proxy_seq=<n> -c proxy_sig=<sig>'`, and `auth-proxy-sign <user> <ipv4> <seq>` takes the sequence number. Microseconds since the epoch is the convention for `<seq>`.
- New CLI commands: `audit-reseal`, `audit-head`. New SQL: `ALTER TABLE <name> DEPT <n>`.
- `भूमिकाताला` (lock state) now holds `0` open, `1` locked by an administrator (never expires), `2` auto-locked with no clock, or the epoch second of an auto-lock.

### Upgrading from `v0.9.1`
- **Audit log with TDE:** the existing chain was written unkeyed and now reports not intact. Inspect it, then run `audit-reseal` once.
- **Proxies:** a `v0.9.1` signature without `proxy_seq` is refused.
- Existing roles keep their old salt and iteration count until their password is set again.

### Known limits
- Lock expiry and proxy freshness depend on the host writing `.clock`. If the launcher does not, behaviour is as in `v0.9.1` (locks stay until cleared; the last `ADMIN` is not auto-locked).
- With a clock, five bad passwords lock the only `ADMIN` for 60 s, so a remote peer can keep that account locked for as long as it keeps trying. `auth-unlock` (offline) still works.
- The audit MAC key is derived from `kosha_master.pem`, which normally sits in the same data directory. The MAC chain protects against someone who can write the audit file but not read the key; against someone who has both, only a head recorded elsewhere (`audit-head`) detects a rewrite. Without TDE the chain is plain `SHA-256` as before.
- With neither TDE nor `.entropy` provisioned, the salt key is zero and the salt is only as unpredictable as the login counter.
- Vectors, `TEXT` values and graph data have no tenant boundary; only table `t` rows and dynamic tables do.
- A replay (`--events`) reads `.clock` as it is at replay time; keep the file with the data directory snapshot when bit-exact replay of a login matters.

### Verification
- **26/26** test groups pass (`make test`). New checks: a default-strength (4096) role logs in over official `psql 17.12`; installs with different entropy pools store different verifiers for the same password and identical pools store identical ones; a lock expires at exactly 900 s (60 s for the last `ADMIN`) and not one second earlier, and an implausible clock file grants nothing; a forwarded login replayed with the same sequence number is refused, as is a signature presented with another or no sequence number; a tenant cannot insert a row of another department, sees only itself in `pg_roles`, and cannot read, write or list another department's dynamic table until it is reassigned; the audit chain does not verify without the master key; `audit-head` changes with every entry; a damaged log verifies again after `audit-reseal`.
- All four benchmark tiers re-run on the new build: results are inside the run-to-run spread reported for `v0.9.1`.

---

## [v0.9.1] — Security Hardening of the `v0.9.0` Perimeter (review fixes)

Fixes ten defects found in review of `v0.9.0`. Three of them change how the CLI and clients are used; see **Changed**.

### Fixed
- **Ringfence address spoofing.** The session address was taken from a client-supplied `client_ip`. The socket device serves the loopback only and has no peer-address register, so the address is now `127.0.0.1` unless a trusted proxy signed it (see **Changed**). An unsigned or wrongly signed claim is refused with `28000`.
- **`SCRAM-SHA-256` replay.** The server nonce was the constant `k91srv` and the `r=` in client-final was not checked. The nonce is now derived per login from a persisted counter (`कोषसत्रगणकः`) and the role's `ServerKey`, and client-final must echo it exactly.
- **Reusable passwordless tokens.** A `KOSHA-PEM-V1` token is now single-use: its nonce must be a number strictly greater than the last one accepted for the role.
- **Low-entropy keys.** `tde-init` used 8 bits of its seed and `keygen` 16 bits, both with default seeds. Keys are now `HMAC-SHA256` of a caller-supplied secret of at least 32 octets; there are no defaults.
- **Tenant RLS on `UPDATE`.** The department check ran only on the fixed-offset fast path. It now runs on the general `UPDATE ... SET val1` loop and on `UPDATE ... SET name = '...'`.
- **`CREATE ROLE` options read from the password.** Options are parsed word by word and parsing stops at `PASSWORD` or the first quote.
- **Statement hijacking.** `CREATE`/`ALTER`/`DROP` and `current_user`/`pg_roles`/`pg_audit_log`/`pg_tables` were matched as substrings anywhere in the query. They are now matched as keywords in position. `ALTER ROLE x <anything>` no longer locks the role; only `LOCK` does.
- **Audit log after 64 events.** `audit-verify` returned "intact" unchecked once the ring wrapped. The chain now carries an anchor across wraps and is always verified. A file that fails its magic or CRC-32C check is reported as not intact.
- **Remote lockout of the only admin.** The last usable `ADMIN` role is never auto-locked. Other roles still lock after five failures.
- **Passwords longer than 64 octets.** The verifier is now derived from the whole password.

### Changed
- `tde-init <secret>` and `keygen <user> <secret> [level] [dept]` take a secret of at least 32 octets, for example `"$(head -c 32 /dev/urandom | xxd -p -c 64)"`. With no secret they read a host-provided pool file `.entropy` in the data directory. A short secret is refused and nothing is written.
- New CLI commands: `auth-unlock <user>` (offline unlock), `auth-proxy-init <secret>` (writes the proxy key `कोषप्रतिनिधिकुञ्जी`) and `auth-proxy-sign <user> <ipv4>` (prints the signature).
- A forwarding proxy passes the client address as `options='-c client_ip=<ip> -c proxy_sig=<sig>'`.
- `scripts/kosha-psql` sends a microsecond clock reading as the token nonce.

### Known limits
- The machine has no clock, so a lock cannot expire; it is cleared by `ALTER ROLE ... UNLOCK` or `auth-unlock`. The last admin is exempt from lockout, so its password can be guessed online without limit.
- The proxy signature is fixed per (user, address); whoever can read the proxy-to-server hop can reuse it for that same user and address.
- The audit chain is unkeyed. It detects edits to the retained 64 entries, not a rewrite of the whole chain by someone who can write the file.
- A v0.9.0 audit file that had already wrapped has no anchor and verifies as not intact.

### Verification
- **24/24** test groups pass (`make test`). New checks: a recorded login replayed against the next server state is refused; a token presented twice is refused the second time; spoofed and mis-signed addresses are refused; three `UPDATE` spellings against another tenant's row all return `UPDATE 0`; a password containing `superman1 dept7 writer` yields a `READER`; `CREATE TABLE user_roles` creates a table; five bad logins do not lock the last admin; the audit chain verifies after 110 entries and a damaged file does not.

---

## [v0.9.0] — Enterprise Identity, Roles, IPv4 CIDR Ringfencing, `SCRAM-SHA-256`, Passwordless `.pem` Key Auth & Hash-Chained Audit Log (`ZERO OpenSSL`)

**Release Highlights:** KoshaDB `v0.9.0` adds a complete, PostgreSQL-compatible security perimeter across `kosha_pg.elf` and `kosha_t1.elf` — **100% pure Sassembly `v1.2.1` (`13,178` lines across 14 `.t1` modules), zero OpenSSL, zero C, zero Rust, zero Python**.

### Added
- **Pure-`.t1` Cryptography Stdlib (`src/crypto.t1` — `गूढलेखः`):**
  - FIPS 180-4 `SHA-256` (`शा२५६`), RFC 2104 `HMAC-SHA256` (`प्रमाणीकरणम्`), RFC 2898 `PBKDF2-HMAC-SHA256` (`कुञ्जीव्युत्पादनम्`), constant-time byte comparison (`समकालतुलना`), RFC 4648 `Base64` (`षष्ट्यक्षरलेखः`/`षष्ट्यक्षरपठनम्`), and `.pem` armor encoder/parser (`पेमलेखः`/`पेमपठनम्`).
- **Identity, Roles & Salted `SCRAM-SHA-256` (`src/auth_catalog.t1` — `अधिकारकोषः`):**
  - Persisted to ChaCha20-encrypted + Castagnoli CRC-32C `कोषअधिकारः` (`StoredKey` + `ServerKey` only — **zero plaintext passwords on disk**).
  - Real RFC 7677 `SCRAM-SHA-256` wire handshake certified against unmodified official **`psql 17.12`**, with 5-failure auto-lockout.
  - SQL DDL & Introspection: `CREATE ROLE ... [SUPERUSER|WRITER|READER] [DEPT N] [PASSWORD '...']`, `ALTER ROLE ... LOCK|UNLOCK`, `DROP ROLE ...`, `SELECT current_user;`, `SELECT * FROM pg_roles;`, `SELECT * FROM pg_audit_log;`.
- **Passwordless `.pem` Private-Key Auth & `kosha_master.pem` TDE (`src/security.t1`, `scripts/kosha-psql`):**
  - CLI commands: `tde-init`, `auth-init`, `keygen <user> [seed] [level] [dept]`, `auth-token <pem> <user> <nonce>`, `audit-verify`.
  - `./scripts/kosha-psql --key bot_ci.pem -U bot_ci ...` signs short-lived `KOSHA-PEM-V1` challenge tokens for passwordless `psql 17.12` access; rotating a key (`keygen`) immediately revokes all prior `.pem` files.
- **4-Layer Ringfencing & Hash-Chained Audit Log:**
  - Ordered IPv4 CIDR rules (`CREATE RINGFENCE RULE <prio> <role|all> <cidr> <DENY|TRUST|SCRAM|PEM>`, `कोषपरिमण्डलः`), live RBAC (`42501`), Tenant RLS (`DEPT N` isolation across `SELECT`, `UPDATE`, and fast-paths), and `SHA-256` hash-chained `कोषसुरक्षालेखः`.

### Verification
- **22/22** KoshaDB test suites pass (`make test`), adding Tests 18–22 certifying `SCRAM-SHA-256`, zero plaintext passwords on disk, passwordless `.pem` access + key rotation revocation, IPv4 CIDR `10.0.0.0/8` vs `192.168.1.50` ringfencing, Tenant RLS + RBAC `42501`, `kosha_master.pem` TDE, `pg_audit_log`, and bit-exact `--events` replay.
- **Pravaha `v0.6.0`** full-stack zero-copy integration passes (`./tests/run_tests.sh`).

---

## [v0.8.3] — 256-Entry Inline-XOR Castagnoli CRC-32C, Unrolled Binary Codecs & Sub-23K Instruction Live `pgwire` TPC-B (`10.8×` vs. `v0.8.1`)

**Release Highlights:** KoshaDB `v0.8.3` halves live TCP TPC-B retired instructions *again* (`45,522` → **`22,278` marginal instructions/txn** — **`10.8×` fewer than `v0.8.1`**) while accelerating native `arm64` 1K/4K storage checkpoints (`15.0 ms` = **`3.00×` faster** & `24.0 ms` = **`2.04×` faster** than PostgreSQL `17.12`) via a 256-entry inline-XOR Castagnoli CRC-32C byte table, fully unrolled uint64 codecs, O(1) `UPDATE` fast-path, zero-alloc decimal formatting, and direct-MMIO wire framing.

### Optimized
- **256-Entry Inline-XOR Castagnoli CRC-32C & Fully Unrolled `अष्टलेखः`/`अष्टपठनम्` (`src/crc32c.t1`):**
  - Derives the full 256-entry Castagnoli (`0x82F63B78`) byte lookup table once lazily from the 16-entry nibble table and inlines XOR (`(a + b) - ((a & b) << 1)`) with zero helper calls inside the checksum loop — cutting dirty-page `COMMIT` instructions **`3.3×`** (`20,369` → `6,220` insns) and cutting native `arm64` 4K Scale C from `28.0 ms` → **`24.0 ms`** (`2.04×` faster than PG `17.12`).
- **O(1) `UPDATE t SET val1 = V WHERE id = ID` Fast-Path & Zero-Alloc Formatters (`src/pgwire.t1`):**
  - Eliminated keyword/quote scans on standard `UPDATE` statements, removed per-call heap allocation in `अङ्कप्रारूपम्` (`फअङ्काः`) and `पृष्ठलेखनम्` (`रक्षणस्थितिः` + single-step slice grow), and deferred `अङ्कप्रारूपम्` past `BEGIN`/`COMMIT` in `आदेशप्रकारप्रेषणम्`.
- **Direct-MMIO Hot-Path Wire Framing (`src/pgwire.t1`):**
  - Eliminated nested `एकप्रेषणम्` / `बृहद्वर्णः` / `एकग्रहणम्` wrapper calls in `चतुरष्टप्रेषणम्`, `द्व्यष्टप्रेषणम्`, `तत्परप्रेषणम्`, `स्तम्भविवरणम्`, `दत्तपङ्क्तिप्रेषणम्`, `आदेशप्रकारप्रेषणम्`, and the `'Q'` message reader loop.

### Measured Results (Apple M5 Max, Darwin `arm64`)
- **50-Txn Live TCP TPC-B (`psql 17.12`):** `15,257,169` (`v0.8.1`) → `2,597,040` (`v0.8.2`) → **`1,417,226` instructions** (**`10.8×` reduction**).
- **500-Txn Sustained Live TCP TPC-B (`psql 17.12`):** `23,174,228` (`v0.8.2`) → **`11,442,364` instructions (`22,278` marginal insns/txn = `~6 µs` on native `arm64`)**; wall time held steady at `0.60 s` (`833.3 TPS`), proving KoshaDB has reached `yantra-run`'s host-side per-byte `--record-events` + APFS rewrite ceiling.
- **Native `arm64` Scale Workloads vs. PostgreSQL `17.12`:** Workload B (1K) **`15.0 ms`** vs. `45.0 ms` (**`3.00×` faster**); Workload C (4K) **`24.0 ms`** vs. `49.0 ms` (**`2.04×` faster**).
- **Verification:** **17/17** KoshaDB suites (`make test`, Test 17 tightened to `< 500K` insns at `355,730`) + **Pravaha `v0.6.0`** full-stack zero-copy integration pass.

---

## [v0.8.2] — Live TCP Wire TPC-B Acceleration (`4×–6×`) & Full PostgreSQL Extended Query Protocol (`'P'/'B'/'D'/'E'/'C'/'S'`)

**Release Highlights:** KoshaDB `v0.8.2` eliminates the two dominant bottlenecks in the live `pgwire` v3.0 TCP server (`src/pgwire.t1`) — eager startup zeroing (`3.70M` insns) and full 10-file `COMMIT` writes — cutting retired VM instructions by **`5.87×`** and lifting live official `psql 17.12` TCP throughput by **`4.0×–6.0×`** (`138.9 TPS` → **`555.6–833.3 TPS`**) with **zero durability loss**, while adding full **PostgreSQL Extended Query Protocol (`'P'/'B'/'D'/'E'/'C'/'S'`)** and `SET ...` session support.

### Added & Optimized
- **Lazy Subsystem Startup & Fast `1,408 B` Page Reads (`src/pgwire.t1`):**
  - Deferred `पाठकोषः` (`TEXT`) and `विभागभारणम्` (`depts`) disk loads until first touched, removed the unused `4,096`-row startup clear loop, and switched `पृष्ठभारणम्` to a `1,408 B` fast buffer (with automatic `20,600 B` fallback for pages > 34 rows).
  - **Result:** 1-query live TCP startup dropped from **`3,701,327` → `320,923` retired VM instructions (`11.5×` reduction)**.
- **Dirty-Page-Only Castagnoli CRC-32C `COMMIT` (`मलिनपृष्ठम्[0..7]`):**
  - Tracks per-page and per-subsystem dirty bits (`सूचीमलिनम्`, `पाठमलिनम्`, `सदिशमलिनम्`, `आलेखमलिनम्`, `सारणीमलिनम्`, `लेखशून्यम्`) so steady-state `UPDATE ...; COMMIT;` writes **1 dirty Castagnoli CRC-32C page file** instead of all 10 files (8 pages + `कोषसूची` + `कोषपाठः`), preserving strict per-`COMMIT` crash durability.
- **Zero-Alloc Formatters & O(1) `WHERE id = N` Fast-Path:**
  - Replaced per-row stack-buffer zeroing in `दत्तपङ्क्तिप्रेषणम्` with reusable module buffers (`फपा१`/`फपा२`/`फपा३`), added an O(1) prefix fast-path for `SELECT * FROM t WHERE id = <N>` bypassing 15+ keyword scans, and added `SET ...` session command support.
- **Full PostgreSQL Extended Query Protocol (`'P'` Parse, `'B'` Bind, `'D'` Describe, `'E'` Execute, `'C'` Close, `'S'` Sync):**
  - Parses parameterized SQL (`$1..$4`), binds text parameters, emits `ParseComplete ('1')`, `BindComplete ('2')`, `ParameterDescription ('t')`, `RowDescription ('T')` / `NoData ('n')`, `DataRow ('D')`, `CommandComplete ('C')`, `CloseComplete ('3')`, and `ReadyForQuery ('Z')` on `Sync`. Certified directly against official `psql 17.12` `\bind` (`PQexecParams`).

### Measured Before vs. After Benchmarks (`make postgresbench` vs. Local PostgreSQL `17.12`, Apple M5 Max)
- **50-Txn Live TCP Wire TPC-B (Simple Query via `psql 17.12`):** `0.36 s` (`138.9 TPS`, `15,257,169` insns) → **`0.09 s` (`555.6 TPS`, `2,597,040` insns — `4.0×` faster wall-clock, `5.87×` fewer VM instructions)**.
- **500-Txn Sustained Live TCP Wire TPC-B (`2,000` SQL stmts via `psql 17.12`):** **`0.60 s` (`833.3 TPS`, `23,174,228` insns = `46.3K`/txn)** vs. PG `17.12` `0.09 s` (`5,555.6 TPS`).
- **50-Txn Live Extended Query TPC-B (`\bind` `PQexecParams` via `psql 17.12`):** **`0.08 s` (`625.0 TPS`, `3,179,111` insns)** vs. PG `17.12` `0.02 s` (`2,500.0 TPS`).
- **Test Suite:** Expanded to **17/17** suites (`tests/run_tests.sh`), adding Test 17 certifying `\bind` Extended Query, `SET`, cold SSD CRC-32C persistence, `< 1M` instruction regression gate (`389,715` insns), and bit-exact `--events` replay, plus Pravaha `v0.6.0` zero-copy cross-verification.

---

## [v0.8.1] — PostgreSQL Type System (8 PG Types + `NULL` + `JSONB ->>`) & Dynamic `CREATE TABLE` / `DROP TABLE` Catalog (`सारणीकोषः`)

**Release Highlights:** KoshaDB `v0.8.1` adds a dynamic `pg_class` / `pg_attribute` schema catalog (`src/schema_catalog.t1`) supporting user-defined `CREATE TABLE` / `DROP TABLE` DDL and **8 native PostgreSQL data types + SQL `NULL`** with genuine `pgwire` Type OIDs over official **`psql 17.12`** — **100% pure Sassembly `v1.2.1` (`9,779` lines across 11 engine modules + `pgwire` TCP server), zero Python, zero C, zero Rust, zero FPU**.

### Added
- **Dynamic `pg_class` / `pg_attribute` Schema Catalog (`src/schema_catalog.t1` — `सारणीकोषः`):**
  - Up to `16` concurrent user-defined tables × `8` typed columns × `512` rows + `16 KB` variable-length value pool, persisted durably to `कोषसारणयः` with Castagnoli CRC-32C (`magic "SCHM"`).
  - Native `CREATE TABLE <name> (col1 TYPE1, ...)`, `DROP TABLE <name>`, and `SELECT * FROM pg_tables;` system catalog introspection over live `psql 17.12`.
- **8 Native PostgreSQL Data Types + SQL `NULL` (with Genuine `pgwire` v3.0 Type OIDs):**
  - Signed **`BIGINT` / `INT` (`OID 20`)**: full negative & positive 64-bit integers + signed `WHERE col0 = -42` filtering.
  - **`BOOLEAN` (`OID 16`)**: `true`/`false` parsed and formatted as PostgreSQL `'t'` / `'f'`.
  - Exact Fixed-Point **`NUMERIC` / `DECIMAL` (`OID 1700`)**: scale-4 deterministic decimal (`12345.6789`, `-99.5000`) with zero floating-point drift.
  - Variable-Length UTF-8 **`TEXT` / `VARCHAR` (`OID 25`)**: full Devanagari (`पाणिनिः`) & ASCII support.
  - **`TIMESTAMP` / `DATE` (`OID 1114`)**, **`UUID` (`OID 2950`)**, **`BYTEA` (`OID 17`, `\xdeadbeef`)**, and **`JSONB` / `JSON` (`OID 3802`)** with live **`col->>'key'` path extraction**!
- **Certification & Regression Verification:**
  - All **16/16** KoshaDB test suites pass (`make test`), including live `psql 17.12` 8-type `CREATE TABLE` / `INSERT` / `SELECT` / `WHERE id = -42` / `meta->>'role'` / `pg_tables` / `DROP TABLE`, cold OS `kosha_t1.elf type-test` CRC-32C reload, bit-exact `--events` replay, and Pravaha `v0.6.0` zero-copy cross-verification.

---

## [v0.8.0] — Native `pgvector` (`सदिशकोषः`) + Apache AGE Property Graph (`आलेखकोषः`) + Hybrid GraphRAG over Official `psql 17.12`

**Release Highlights:** KoshaDB `v0.8.0` evolves into a **Unified Multi-Model Database** combining **MVCC Relational Tables (`4,096` rows)**, **`pgvector`-compatible Vector Similarity & `IVFFlat` ANN (`src/vector_store.t1`)**, **Apache AGE-compatible Property Graphs & `cypher()` (`src/graph_store.t1`)**, and **Native Hybrid GraphRAG** — **100% pure Sassembly `v1.2.1` (`8,162` lines, 10 engine modules + `pgwire` TCP server), zero Python, zero C, zero Rust, zero FPU/float dependencies**.

### Added
- **`pgvector`-Compatible Vector Engine (`src/vector_store.t1` — `सदिशकोषः`):**
  - Up to `512` quantized `int16` vectors × `32` dimensions (offset-binary `+32768`, zero FPU), persisted to `कोषसदिशः` with Castagnoli CRC-32C.
  - Operators: `<->` L2 Squared Distance, `<=>` Cosine Distance (`0.0000`–`2.0000` via deterministic Newton-Raphson integer `वर्गमूलम्`), `<#>` Negative Inner Product.
  - Exact `O(N log K)` Binary Max-Heap Top-K KNN (`सदिशखोजः`) + `IVFFlat` ANN Index (`गुच्छनिर्माणम्` K-Means + CSR inverted posting lists + configurable `probes` via `गुच्छखोजः`).
  - CLI commands: `vset <id> <v0,v1,...>`, `vknn <k> <metric> <q0,q1,...>`, `vbench`.
- **Apache AGE-Compatible Property Graph Engine (`src/graph_store.t1` — `आलेखकोषः`):**
  - Up to `512` labeled vertices & `2,048` directed labeled weighted edges persisted to `कोषआलेखः` with Castagnoli CRC-32C.
  - `O(V + E)` CSR outgoing adjacency index (`संलग्नतानिर्माणम्`), bounded multi-hop `MATCH` (`आलेखखोजः`), BFS `shortestPath` (`लघुपथः`), Dijkstra Binary Min-Heap weighted shortest path (`भारलघुपथः`), and fixed-point PageRank (`पृष्ठक्रमगणना`).
  - CLI commands: `gnode`, `gedge`, `gmatch`, `gpath`, `gbench`.
- **Native Hybrid GraphRAG (`graphrag`) & Live `psql 17.12` Integration (`src/pgwire.t1` → `137.2 KB`):**
  - Live official `psql 17.12` execution of `INSERT INTO vecs`, `ORDER BY emb <-> / <=> / <#> '[...]' LIMIT K`, `cypher('g', $$ CREATE / MATCH / shortestPath / weightedShortestPath $$)`, and `graphrag('[...]', k, hops)` streaming UTF-8 Devanagari/ASCII text from `पाठकोषः` — with bit-exact offline deterministic replay (`--events`).

### Measured Head-to-Head Benchmarks vs. Local PostgreSQL `17.12` (Apple M5 Max, Darwin `arm64`)
- **Vector Bench (`500×16d`: `50×` L2 + `50×` Cosine + Index Build + `50×` Indexed KNN):** KoshaDB **`23.0 ms`** total (**`18.0 ms`** compute, verified exact L2² sum `20,799,129`) vs. PostgreSQL `17.12` **`76.70 ms`** compute (C `cube` + SQL Cosine + GiST) → **`4.26×` faster compute**.
- **Graph Bench (`500V/2,000E`: CSR + `100×` 2-hop + `50×` BFS + `50×` Dijkstra + 10-iter PageRank):** KoshaDB **`28.0 ms`** total (**`23.0 ms`** compute, verified exact `1,691` nodes & `249` hops) vs. PostgreSQL `17.12` **`3,132.19 ms`** (`WITH RECURSIVE` 2-hop + BFS alone) → **`136×` faster compute**.
- **Relational Workloads (Zero Regression):** Workload A **`10.5 ms`** (`2.38×` faster), Workload B **`16.0 ms`** (`2.81×` faster), Workload C 4K **`28.0 ms`** (`1.79×` faster), Peak RSS **`4.03 MB`** vs. PG17 **`43.80 MB`** (`10.9×` less RAM).

---

## [v0.7.2] — 4,096-Row Buffer Pool (`8 × 512`), 8 KB UTF-8 `TEXT` Store & Live `JOIN`, `GROUP BY HAVING`, UTF-8 `TEXT` & ACID `BEGIN`/`COMMIT`/`ROLLBACK` over `psql 17.12`

**Release Highlights:** KoshaDB `v0.7.2` scales the storage engine **4×** (`4,096` MVCC tuples + `8 KB` UTF-8 `TEXT` pool) and adds multi-table `JOIN`, `GROUP BY HAVING`, UTF-8 Devanagari/ASCII `TEXT` queries & writes, and real ACID `BEGIN`/`COMMIT`/`ROLLBACK` transactions directly over official **`psql 17.12`** TCP.

### Added & Scaled
- **4× Scaled 4,096-Tuple Buffer Pool (`src/kosha.t1`, `src/btree.t1`) & 8 KB UTF-8 `TEXT` Store (`src/text_store.t1`):** Scaled from `8 × 128 = 1,024` to `8 × 512 = 4,096` MVCC tuples (`20.6 KB` CRC-32C pages) and `256` UTF-8 `TEXT` entries / `8,192` byte pool.
- **Rich Relational SQL & ACID Transactions over Live `psql 17.12` (`src/pgwire.t1` → `63.2 KB`):**
  - Multi-table Hash `JOIN` (`t JOIN depts d ON t.val2 = d.id`) loading `कोषविभागः` with CRC-32C.
  - `GROUP BY val2 [HAVING AVG(val1) >= N | SUM >= N]` emitting 4-column `(val2, count, sum, max)` rows.
  - Live UTF-8 Devanagari & ASCII `TEXT` reads (`SELECT id, val1, name FROM t` with real PostgreSQL `NULL` framing) and writes (`UPDATE t SET name = 'पाणिनिः' WHERE id = 101`).
  - Live ACID `BEGIN;` / `COMMIT;` / `ROLLBACK;` with `ReadyForQuery` `'T'`/`'I'` status transitions — verified across **18 live `psql 17.12` queries + cold SSD reload + bit-exact deterministic replay**.

### Measured Benchmarks vs. Local PostgreSQL `17.12` (Apple M5 Max, Darwin `arm64`)
- **Workload A (20 runs):** **`11.5 ms`** vs. PostgreSQL `17.12` **`25.5 ms`** (**`2.22×` faster**).
- **Workload B (`1,000` inserts + `10,000` PK lookups + `CHECKPOINT`):** **`16.0 ms`** vs. PostgreSQL `17.12` **`46.0 ms`** (**`2.88×` faster**).
- **Workload C (`4,000` inserts + `20,000` PK lookups + `CHECKPOINT`, sum `800,150,000`):** **`28.0 ms`** vs. PostgreSQL `17.12` **`50.0 ms`** (**`1.79×` faster**).
- **Active Memory Footprint (RSS):** **`3.91 MB`** (`1.61 MB` footprint) vs. PostgreSQL `17.12` **`43.83 MB`** (**`11.2×` less RAM**).

---

## [v0.7.1] — Binary Min-Heap Top-K (`Q4`), Variable-Length UTF-8 `TEXT` Column Store & Dynamic Runtime SQL + Live DML over Official `psql 17.12`

**Release Highlights:** KoshaDB `v0.7.1` directly closes the three gaps surfaced in our head-to-head complex query comparison against local PostgreSQL `17.12` — **100% pure Sassembly `v1.2.1` (`.t1`), zero Python, zero C, zero Rust**.

### Added & Optimized
- **Binary Min-Heap `O(N log K)` Top-K Sort (`src/complex_bench.t1` & `src/pgwire.t1`):** Replaced `O(N × K)` sorted-array insertion with a true Binary Min-Heap (`O(N log K)`). `Q4` (`ORDER BY val1 DESC LIMIT 20`, 50×) pure compute dropped from `~7.0 ms → ~3.0 ms` (matching PostgreSQL `17.12`'s `3.03 ms` binary heap) and `Q1–Q5` combined (`400` complex queries) dropped from `20.0 ms → 15.0 ms` (`8.0 ms` pure compute vs. PG17's `18.17 ms` = **`2.27×` faster**).
- **Variable-Length UTF-8 `TEXT` Column Store (`src/text_store.t1` — `पाठकोषः`):** Packed UTF-8 byte pool + key directory persisted to `कोषपाठः` with Castagnoli CRC-32C checksums (`tset <id> <text>` / `tget <id>` CLI commands), verified end-to-end across cold OS processes for Devanagari (`पाणिनिः अष्टाध्यायी`) and ASCII (`Aryabhata`) strings.
- **Dynamic Runtime SQL Parser & Live Durable MVCC DML over Official `psql 17.12` (`src/pgwire.t1` → `build/kosha_pg.elf`, `38.8 KB`):**
  - Case-insensitive runtime SQL scanner executing `SELECT *`, `WHERE id = N`, `WHERE id BETWEEN lo AND hi`, `WHERE val1 >= N` (and `>`), `SELECT COUNT(*), SUM(val1) [WHERE ...]`, and Binary Min-Heap `ORDER BY val1 DESC LIMIT K`.
  - Live `INSERT INTO t VALUES (id, val1, val2)`, `UPDATE t SET val1 = new WHERE id = id`, and `DELETE FROM t WHERE id = id` over live TCP, flushing Castagnoli CRC-32C SSD pages (`कोषपृष्ठम्0..7` + `कोषसूची`) readable immediately by cold `kosha_t1.elf` AND Pravaha's zero-copy bridge.
  - Certified in `make test` with **11 live official `psql 17.12` queries + cold SSD reload + bit-exact deterministic offline replay (`1,453,838` retired instructions)**.

### Measured Benchmarks vs. Local PostgreSQL `17.12` (Apple M5 Max, Darwin `arm64`)
- **Q1–Q5 Combined (`400` complex queries / run):** **`15.0 ms`** end-to-end (**`8.0 ms`** pure compute) vs. PostgreSQL `17.12` **`37.0 ms`** end-to-end (**`18.17 ms`** in-engine) → **`2.47×` faster end-to-end / `2.27×` faster pure compute**.
- **Q4 (`50×` Top-20 `ORDER BY val1 DESC LIMIT 20`):** **`~3.0 ms`** pure compute vs. PostgreSQL `17.12` **`3.03 ms`** (closed the `v0.7.0` lag!).
- **Q6 (200 MVCC `UPDATE` + 100 `DELETE` + `VACUUM` + `JOIN`):** **`8.0 ms`** vs. PostgreSQL `17.12` **`25.0 ms`** (**`3.13×` faster**).
- **Workload B (1,000 MVCC Inserts + Index Build + 10,000 PK Lookups + `CHECKPOINT`):** **`17.0 ms`** vs. PostgreSQL `17.12` **`49.0 ms`** (**`2.88×` faster**).
- **Peak Memory Footprint (RSS):** **`2.94 MB`** (`1.64 MB` footprint) vs. PostgreSQL `17.12` **`43.28 MB`** active cluster RSS (**`14.7×` less RAM**).

---

## [v0.7.0] — Official `psql 17.12` Wire Certification, Table-Driven CRC-32C, `O(N log N)` B+Tree, 1,024-Row Pool & Real PostgreSQL 17.12 Benchmarks

**Release Highlights:** KoshaDB v0.7.0 certifies **live official PostgreSQL `psql 17.12`** directly against our pure-Sassembly `pgwire` v3.0 TCP server, removes SQLite completely in favor of **head-to-head local PostgreSQL 17.12 benchmarks**, and cuts cold latency by **23%** (`13.0 ms → 10.0 ms`) while scaling 4× to 1,024 tuples.

### Added & Optimized
- **Official `psql 17.12` Certification:** Verified `psql -h 127.0.0.1 -p 15432 -U paramtatv -d kosha -c "SELECT * FROM t;" -c "SELECT 102;"` live against `build/kosha_pg.elf` + bit-exact offline deterministic replay (`572,653` retired instructions).
- **Branchless 16-Entry Nibble Table Castagnoli CRC-32C (`src/crc32c.t1`):** Replaces 8-iteration bit loop with 2 branchless table lookups/byte (**4× faster** checksums, bit-exact `0xE3069283` on `"123456789"`).
- **Active-Page Bitmap in `कोषसूची`:** Skips empty-page disk syscalls & buffer zeroing on cold reload (100% backward-compatible with Pravaha's zero-copy bridge).
- **`O(N log N)` Shell-Sort Primary & Secondary B+Tree (`src/btree.t1`):** Replaces `O(N²)` per-row insertion sort (**~50× faster** on 1,000-row index builds) + silent `O(log N)` lookup (`वृक्षमौनअन्वेषणम्`).
- **4× Scaled Buffer Pool (`8 pages × 128 slots = 1,024` tuples) & `bench-ops` Sustained Workload:** 1,000 MVCC inserts + B+Tree build + 10,000 `O(log N)` point lookups + 8-page Castagnoli CRC-32C SSD flush in a single native arm64 process.
- **Head-to-Head Local PostgreSQL `17.12` Benchmark (`tests/bench.sh`):** Spins up an ephemeral local PostgreSQL `17.12` cluster on the same host (zero SQLite).

### Measured Head-to-Head Benchmarks vs. Local PostgreSQL `17.12` (Apple M5 Max, Darwin `arm64`)
- **Workload A (20 runs — 2-Table MVCC + Rollback + `VACUUM` + Range + `JOIN` + `GROUP BY` + `ORDER BY`):** KoshaDB **`10.0 ms`** avg vs. PostgreSQL `17.12` **`26.5 ms`** avg (**`2.65×` faster**).
- **Workload B (10 runs — 1,000 MVCC Inserts + Index Build + 10,000 PK Lookups + `CHECKPOINT`):** KoshaDB **`17.0 ms`** avg vs. PostgreSQL `17.12` **`48.0 ms`** avg (**`2.82×` faster**).
- **Active Memory Footprint (RSS):** KoshaDB **`2.89 MB`** peak RSS (`1.64 MB` footprint) vs. PostgreSQL `17.12` **`42.80 MB`** active cluster RSS (**`14.8×` less RAM**).

---

## [v0.6.0] — Enterprise Security (RBAC, RLS, RFC 8439 ChaCha20 Encryption), 3-Node Raft Failover, Replica WAL, PITR & `pg_stat`

**Release Highlights:** KoshaDB v0.6.0 completes the **Enterprise Security, High Availability & Observability (`उद्यम-सुरक्षा`)** milestone across 6 pure `.t1` engine modules (`src/security.t1`, `src/ha_raft.t1`, `src/locks.t1`, `src/btree.t1`, `src/crc32c.t1`, `src/kosha.t1`) plus the live binary `pgwire` v3.0 TCP server — **100% pure Sassembly `v1.2.1`, zero Python, zero C, zero Rust, zero OpenSSL**.

### Added
- **Role-Based Access Control (RBAC) & Row-Level Security (RLS) (`src/security.t1`):** Enforces `ADMIN(3)` / `WRITER(2)` / `READER(1)` privileges and per-department row isolation (`make cli ARGS="sec-test"`).
- **RFC 8439 ChaCha20 At-Rest Page Encryption (`src/security.t1`):** Pure-Sassembly 20-round ChaCha20 quarter-round stream cipher paired with Castagnoli CRC-32C (`0x82F63B78`) Encrypt-then-MAC verification.
- **3-Node Raft Consensus, Automatic Failover & Split-Brain Fencing (`src/ha_raft.t1`):** Elects a new Leader (`Term 1 → Term 2`) on primary crash with `2/3` quorum, fences stale Term 1 zombie leaders, and persists CRC-32C replica WAL checkpoints (`प्रतिकृतिलेखः`) to SSD (`make cli ARGS="ha-test"`).
- **Point-in-Time Recovery (`PITR` — `कालयात्रा`) & `pg_stat` Telemetry:** Historical snapshot queries (`make cli ARGS="pitr 2"`) and live `pg_stat` transaction/WAL/index counters (`make cli ARGS="pgstat"`).

### Measured Benchmarks (Apple M5 Max, Darwin `arm64`, Real SSD Writes)
- **Source / Binary:** `3,176` lines (6 engine modules) + `576` lines `pgwire` server → `98.3 KB` ELF64 (`0.89 s` compile) → `2.0 MB` native Mach-O arm64.
- **Cold OS Process + Full 2-Table MVCC + JOIN + GROUP BY + SSD Checkpoint:** **`13.0 ms`** avg (`0.26 s` / 20 runs) vs. **`12.5 ms`** avg for local disk-backed `sqlite3` WAL.
- **Peak RSS:** **`2.73 MB`** (`1.64 MB` footprint) vs. **`3.28 MB`** (`1.94 MB` footprint) for `sqlite3` WAL (**`17%`** less RAM).

---

## [v0.5.0] — Live PostgreSQL `pgwire` v3.0 TCP Server, Snapshot Isolation (`SI`), Row-Level Lock Manager & Wait-For-Graph Deadlock Detector

**Release Highlights:** KoshaDB v0.5.0 introduces a **live binary PostgreSQL `pgwire` v3.0 TCP server (`src/pgwire.t1`)** with deterministic offline session replay, plus **Snapshot Isolation (`SI`)** and a **Row-Level Lock Manager with Wait-For-Graph DFS Deadlock Detection (`src/locks.t1`)** — 100% pure **Sassembly `v1.2.1` (`.t1`)**, **zero Python, zero C, zero Rust**.

### Added
- **Live Binary PostgreSQL `pgwire` v3.0 TCP Server (`src/pgwire.t1` → `build/kosha_pg.elf`, `13.8 KB` ELF64):**
  - Handles `SSLRequest` (`'N'`), `StartupMessage` (`0x00030000`) → `AuthenticationOk ('R')`, `ParameterStatus ('S', server_version=16.0)`, `BackendKeyData ('K')`, `ReadyForQuery ('Z')`.
  - Executes Simple Queries (`'Q'`) against live Castagnoli CRC-32C SSD pages (`--files ./data`), streaming genuine `RowDescription ('T')`, `DataRow ('D')`, `CommandComplete ('C')`, and `ReadyForQuery ('Z')` frames, plus clean `Terminate ('X')`.
  - Bit-exact offline deterministic replay (`make serve-pg` → `make replay-pg`, verified identical retired instruction count and sent SHA-256).
- **Snapshot Isolation (`SI`) & First-Committer-Wins Conflict Detection (`src/locks.t1`):** Captures snapshot watermarks + active-tx bitmaps at `BEGIN`, verified via `make cli ARGS="iso-test"`.
- **Row-Level Lock Manager (`S`/`X`) & Wait-For-Graph DFS Deadlock Detector (`src/locks.t1`):** Detects lock cycles immediately, aborts the youngest victim in `O(1)`, and unblocks survivors (`make cli ARGS="deadlock-test"`).

### Measured Benchmarks (Apple M5 Max, Darwin `arm64`, Real SSD Writes)
- **Source / Binary:** `2,606` lines (4 engine modules) + `576` lines `pgwire` server → `80.5 KB` engine ELF64 (`0.76 s` compile) → `1.7 MB` native Mach-O arm64 (`13.8 KB` `pgwire` ELF64).
- **Cold OS Process + Full 2-Table MVCC + JOIN + GROUP BY + SSD Checkpoint:** **`11.0 ms`** avg (`0.22 s` / 20 runs) vs. **`11.5 ms`** avg for local disk-backed `sqlite3` WAL.
- **Peak RSS:** **`2.67 MB`** (`1.63 MB` footprint) vs. **`3.28 MB`** (`1.94 MB` footprint) for `sqlite3` WAL (**`19%`** less RAM).

---

## [v0.4.0] — 8-Page Buffer Pool, Persistent B+Tree Range Scans, Secondary Index, Hash `JOIN`, `GROUP BY`, `ORDER BY` & Native SQL Batch Runner

**Release Highlights:** KoshaDB v0.4.0 expands into a **3-module relational query & crash-recoverable storage engine** (`src/crc32c.t1`, `src/btree.t1`, `src/kosha.t1`) built 100% in **Sassembly `v1.2.1` (`.t1`)** and compiled natively to Apple Silicon `Mach-O arm64` (**zero Python, zero C, zero Rust, zero emulator**).

### Added
- **8-Page Slotted Buffer Pool (`पृष्ठसञ्चयः` — 256 MVCC tuples):** Scaled from 4 pages (64 tuples) to 8 separate CRC-32C protected SSD page files (`कोषपृष्ठम्०`..`कोषपृष्ठम्७`) with Free Space Map and Clock-Sweep selective checkpoints.
- **Persistent On-Disk B+Tree (`कोषवृक्षः`) & `O(log N + K)` Range Scans (`src/btree.t1`):** Lower-bound binary search + leaf scan via `make cli ARGS="range <lo> <hi>"`.
- **Secondary Index on `dept_id` (`द्वितीयसूची`):** `O(log N + K)` foreign-key lookups via `make cli ARGS="dept <dept_id>"`.
- **Second Relational Table (`विभागः` / Departments in `कोषविभागः`) + Open-Addressed Hash `JOIN` (`संयोगः`):** Joins employees against department budgets (`make cli ARGS="join"`).
- **`GROUP BY` (`समूहविभाजनम्`) & `ORDER BY DESC LIMIT` (`क्रमितअन्वेषणम्`):** Computes per-department `COUNT`, `SUM`, `AVG`, `MAX` (`groupby`) and top-K sorted scans (`order <limit>`).
- **Native `.t1` SQL Batch Script Engine (`exec`):** Reads and atomically executes multi-statement query scripts (`I`, `U`, `D`, `R`, `J`, `G`, `O`) from `YANTRA_FILES/पृच्छा`.

### Measured Benchmarks (Apple M5 Max, Darwin `arm64`, Real SSD Writes)
- **Source / Binary:** `2,078` lines (3 `.t1` modules) → `65.3 KB` Stage 1 ELF64 (`0.62 s` compile) → `1.3 MB` native Mach-O arm64.
- **Cold OS Process + Full 2-Table MVCC + JOIN + GROUP BY + ORDER BY + SSD Checkpoint:** **`11.0 ms`** avg (`0.22 s` / 20 runs) vs. **`12.5 ms`** avg for local disk-backed `sqlite3` in WAL mode (**`1.14×`** faster).
- **Peak RSS:** **`2.58 MB`** (`1.63 MB` footprint) vs. **`3.28 MB`** (`1.94 MB` footprint) for `sqlite3` WAL (**`21%`** less RAM).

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
