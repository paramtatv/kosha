# Changelog — कोषDB (KoshaDB)

All notable changes to **KoshaDB** are documented in this file.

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
