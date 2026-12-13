# KOSHA-RXDUP-RCA: Kosha's native RX stream is "one octet out of step"

a6 subagent, 2026-12-13. Status: **NR.** The native receive path is not the cause. With the same input, native and yantra behave octet for octet the same at every chunking tested. The symptom was not reproduced. There is no fix branch, because there is no red case to turn green.

Host: a6-host (arm64, macOS 27). Runtime: the `sassembly-native-v1.2.2-aarch64-macos` package (`<a6-dir>/kdrop/pkg`). Reference: `~/.sansos-bin/yantra-run` 3c14785d. Kosha: `aaa3379` (v0.9.27), `build/kosha_pg.elf`.

## 1. Reading the code (native RX path, anuvada `runtime_sock_a64`)

I read the retired oracle (`git show 6b2d77fd7^:tools/native-spike/anuvada.py`, lines 16977-17620) and yantra's `socket.rs` (from history).

- **NEXT** pops `Q[head]` into the latch and advances head. An empty queue latches EMPTY, or END (which is sticky). This is the same as `Socket::pop`.
- **RX** returns `&latch - delta`. The guest's own load at its B label reads the latch. Nothing is consumed, and there is no lookahead or pushback.
- **WAIT** makes one `read(cfd, Q+tail, 4096)` per wait, with an EINTR retry that recomputes `Q+tail`. Tail advances only after the log line is written, and the log line is written from the same queue memory. The queue is one mmap per process. It only grows and is never shared.
- **Save and restore**: `sk_sv` holds x0..x13 and x30. Darwin's svc clobbers only x0/x1 and x16. x18 is never mapped. The fds are blocking.
- I found no peek octet, no offset that fails to advance, no shared static buffer and no off-by-one at the 4096 cap.

## 2. Measurements (all on a6-host)

| # | Test | Result |
|---|---|---|
| A | Live echo (`img/p.echo.elf`) with a Python client: random data, random chunks and pauses, compared byte for byte. Runs: n=20000 / 7 recs; 5000 / 258 recs; 5000 / **4930 recs** (1-octet sends); 30000 / 11 recs | 4/4 PASS |
| B | Kosha, 1 thread, `txn_check ... increment extended` through kosha-front with native backends. The session logs were replayed in serial order on one data chain (pre-front snapshot + `.turn`), natively and under yantra. Splits: **orig, 1-octet records (286 917 waits), random 1..8, random 1..64** | 16/16 identical: `pg.2` sent sha `da6c26df…` (236 189 octets) and `pg.1` `3b5be55d…` (443), native = yantra at every split |
| C | The live digests (`sess/session.*.err`) for the same sessions | live = replay (`da6c26df…`, `3b5be55d…`). So the live read/poll path delivered exactly what replay delivers |
| D | 3 concurrent kosha-fronts, each `--sessions 8`, 8-thread increment+insert plus 2-thread extended, 20 s, durable fsync | 42/42 sessions `Finisher 0`. 0 refusals, 0 IDLE, 0 unknown-type ends. (The `b`-checker sum FAILs come from two checkers sharing table t. They are test design, not a defect) |

Run dirs: `<a6-host>/kdrop/rx-1797193705`, `rx2-1797193812`, `rx3-1797193901`. Scripts (scratch, piped over ssh): echoclient.py, rxjob2.sh, rxjob3.sh.

**What follows.** Test B is the decisive one. Given the same octets and the same files, the native lowering, the EMPTY→WAIT path, the kept-message path and the latch are equal to yantra at every record boundary down to 1 octet per wait. A difference that depends on chunking ("data queued under load") would have shown in the 1-octet split.

## 3. Hypotheses that remain (ranked)

1. **A Kosha guest path that depends on state, reached only under contention.** Examples: row-lock waits or deadlock flags (4096/8192), `'k'` look messages, and the durable `'f'/'y'` kept buffer `स्थिरसंग्रहः` (security.t1:2049, a slice declared `भवति ०` and filled while `'y'` is awaited). The parse is a function of the input plus concurrent file state, not of the runtime. Yantra's lower speed changes how often the pipelined data is kept. The claim "never under yantra" is statistical. Test D did not hit it without pgbench.
2. **A native live-only path not covered by A/C**: `sendto` blocking for a long time against a busy front while RX accumulates. I read the code and found no defect, and the live digests matched replay.

## 4. The next measurement (to close this)

The Kosha agent should send one failing session's `data/pg.N.log`, the data dir snapshot from that session's start (with `.turn`), and its `session.N.err`. Then:
- `sassembly-run --events LOG` with `YANTRA_FILES=snap`
- `yantra-run --files snap --events LOG`

The two runs settle the question:
- **Both misparse**: Kosha guest bug (hypothesis 1).
- **Native only**: a native bug, with a red replay case already in hand.
- **Neither**: a live-only path (hypothesis 2). rxjob2.sh does this mechanically.

## WHY / LEARNT / PREVENT
- **WHY** no root cause: the failing logs and snapshots stay in kosha_work, which is not on the a6 Mac, and pgbench is not installed on the hosts. So the exact trigger could not be replayed. The symptom report also named the runtime before any differential replay had been run.
- **LEARNT**: "the octet matched the recorded stream" proves the runtime delivered the octet correctly. A misparse of a correctly delivered stream is decided by a same-input replay (native against yantra). Reading the runtime does not decide it.
- **PREVENT**: a Kosha "native RX" report must carry the failing `pg.N.log`, the session-start data snapshot and the `.turn` file. Before any runtime RCA is dispatched, run rxjob2.sh-style replays natively and under yantra at orig and 1-octet splits. Equal results route the report to the Kosha lane, not to native.

## 5. Round 2 (2026-12-13/14, a6 subagent): evidence branch debug/native-rxdup @1934668
Status: **DONE — owner RUNTIME by elimination; not reproduced on a6-host** (section 6).
Fetch: git only (run-best worktrees `a6-host:<a6-dir>/wt-kosha-*`, `kdrop/rxdup-wt`). pgbench 17.2 built user-local at `<a6-host>/kdrop/pg/inst` (PostgreSQL licence, no root).

### 5.1 The failing offset (mf72.fail1, pg.5.log)
k message at stream offset 116252 (len 197, pages 7,12,25,31,42,45,50), one record (rec 1447), no 'f'/'y' wait nearby (last 'y' 115666).
Page 31 change words: kind `01 02`, key `01 df`, pu1 `02 05 f4` (1524), pu2 `01 04`, n1 `02 01 7a`, n2 `01 04`.
Debug out: `दीर्घदोषः 244` then `परिवर्तनचिह्नम् 101 2 223 378`: the parser did 13 reads for 12 stream octets (88..100), `f4` delivered twice.
Between the two reads of `f4` the guest runs only अष्टग्रहणम्'s return and the next एकग्रहणम्: stash test (`सुरक्षाॱस्थिरदै`), NEXT store, RX load. No file I/O, no other call. So the extra octet came either from the RX latch (runtime) or from स्थिरग्रहणम् (stash). NOTE: "stash empty" in the Kosha debug print does not exclude the stash: स्थिरग्रहणम् resets स्थिरदै to 0 when it hands out its last octet.

### 5.2 Replay (fixture snapshot + .turn key from the 'r' message), job kosha-rxrep, `kdrop/rxrep-1797194569`
| log | native orig | native 1-octet | yantra orig |
|---|---|---|---|
| release pg.2 | 772 oct/11 rec, 303 sent, e605c16b | 768 rec, e605c16b | 772/11, e605c16b |
| mf72 pg.5 | 510/8, e605c16b | same | same |
| mf73 pg.3 | 765/10, e605c16b | same | same |
| mf62 pg.5 | 957/12, 317 sent, 99f6c640 | same | same |
native = yantra at every split. But every replay diverges from the live run after ~100 sent octets (live .sent differs at char 98/219): the session's first transaction gets 40001 because the page files at session start are not the fixture (7 other sessions wrote them). The failing k is never reached. **The live failures cannot be replayed**: the file state is an unrecorded input (the runtime records the socket only).

### 5.3 Live repro on a6-host (release parts, manifest5.sh 3 copies), job kosha-repro, `kdrop/repro-1797194804`
native (`--native on`): **0/30** failed (all 2100/2100). yantra-run (`--native off`): **0/15**. The symptom does not reproduce on a6-host (M2 Pro, 10 cores); the Kosha agent's host gave 5/30.

### 5.4 The guest is excluded (code + logs)
- Every socket reader in the image (pgwire.t1 484/554/9129/11508/11574/11647, security.t1 2076) is NEXT-store then RX-load; no reader loads RX without a NEXT, none peeks or pushes back.
- The only other octet source is the kept buffer स्थिरसंग्रहः (security.t1:2049), filled only by दैनिकीस्थिरम् while a commit waits for 'y'. In all four failing logs **no message ever arrived between a COMMIT and its second 'y'** (release 110 commits/218 y, mf62 194/388, mf72 141/282, mf73 257/514; 0 kept) → the buffer was never filled in any failing session (scratch ywait.py). Hypotheses 'k'/row-lock/kept-buffer: refuted for these sessions.
- At the mf72 dup, no guest code runs between the two reads but the reader itself (5.1). With the kept buffer empty, the repeated `f4` can only be the RX latch value after a NEXT that did not pop.

### 5.5 Instrumented image (scratch only, never committed)
`<a6-host>/kdrop/dbg-1797195568/repo/build/kosha_pg.elf` sha256 a4aa27cb…; patch = scratch dbgpatch.py (counts every octet by source: 1 = socket NEXT/RX, 2 = kept buffer; 16-entry ring value+1000*source; `K pops stash स्थिरदै` at each 'k', `D …: ring` at a word length > 8; front keeps session.N.out).
Calibration: guest pops at each 'k' = that k's stream offset + 1 (e.g. rel2: 645/650, 659/662, 641/644, 658/658, 663/664, 651/654; the rest are unflushed tail k's).
| round | runs | failed | stash reads | D lines |
|---|---|---|---|---|
| dbg2, native, 3 copies × 20 | 60 | 0 | 0 | 0 |
| dbg3, native under `taskpolicy -c background`, 3 × 10 | 30 | 0 | 0 | 0 |

## 6. Verdict
- **Owner: RUNTIME (native socket RX latch: a NEXT that does not pop, RX returns the previous octet).** By elimination: the guest has no path that yields the previous octet (5.4), and native = yantra on every replayable input (5.2, round 1 test B).
- **Not reproduced on a6-host:** native 0/30 release + 0/90 debug, yantra 0/15. The Kosha agent's host: 5/30. Host-dependent timing; the in-runtime trigger is still unknown (the oracle anuvada.py A64 socket code is single-threaded and shows no defect; the shipped translator.native d578a2b9… was not read).
- **Close it:** run the instrumented image on the Kosha host (same manifest5.sh, 3 copies). A `D` line whose ring ends `1xxx 1xxx` with the same octet twice, both source 1, and pops = stream offset + 1 more than the k parse needs, proves the runtime with a captured case. Then bisect in the runtime against b2862b9ce (NET-P0A 16 KB rings, 2026-12-13), which replaced the v1.2.2 queue.

WHY (this round): the replay could not reach the failing k, because the server's file state is an unrecorded input (7 sibling sessions write the page files); and the repro rate is host-dependent (0/120 on a6-host).
LEARNT: "replay native = yantra" closes a runtime suspicion only when the replay reaches the failing octet; with shared files it does not. Instrumenting the guest (source-tagged ring + pop count calibrated to stream offsets) decides the owner without a replay.
PREVENT: (1) a socket-device bug report carries a source-tagged read ring from the failing session, not only parsed words; (2) the native runtime gets an opt-in YANTRA_SOCK_AUDIT that logs head at each NEXT (pop count vs guest count settles any future "dup/lost octet" in one run); (3) repro hosts are named in the report (host, cores, runtime translator sha16).
Evidence: <a6-host>/kdrop/{rxrep-1797194569,repro-1797194804,dbg-1797195568}, jobs kosha-rxrep/kosha-repro/kosha-dbg2/kosha-dbg3 (<a6-dir>/jobs/), branch debug/native-rxdup @1934668 (worktree kdrop/rxdup-wt).
