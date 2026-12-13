# KoshaDB evidence for the native RX repeated-octet bug (for REQ-KOSHA-FRONT-RUNTIME.md)

Collected 2026-12-14 on macOS arm64 with Sassembly v1.2.2 (installed at ~/.local/sassembly-v1.2.2).

This branch (`debug/native-rxdup`) is main at v0.9.27, plus the v0.9.28 front end with `--native` in scripts/kosha-front, plus this folder. It is for the investigation only: not a release, and not to be merged.

`NATIVE_RX_DUP.md` (in this folder) describes the symptom, the offsets and the rates.

## 1. A release-only failing run

The run used only release parts: the main-tree kosha-front (v0.9.28 work, with `--native`) and build/kosha_pg.elf (sha256 0073dbba38eb2dd9…). On this branch they are `scripts/kosha-front` and `build/kosha_pg.elf`, and the data fixture is `tests/fixtures/rows8_4060_v0922.tgz`. No debug build was involved.

Result: 1 of 30 runs failed, run 5 of copy 3. The front end reported no errors, and no session log shows a signal.

### Command line

Three copies were run at the same time. Each copy runs this script:

```
# from a work directory outside the repo (WORK defaults to the current directory)
T=<repo>/debug/native-rxdup/tools
bash $T/manifest5.sh 10 on 1 &  bash $T/manifest5.sh 10 on 2 &  bash $T/manifest5.sh 10 on 3 &  wait
```

Each run of a copy does the following:

```
tar -C DATA -xzf rows8_4060_v0922.tgz          # table t, 4,060 rows
kosha-front --verbose --listen 127.0.0.1:1998C --sessions 8 --data DATA --native on \
            --pg-elf build/kosha_pg.elf --session-log-dir LOGS
pgbench -n -c 1 -j 1 -t 1   -f ins.sql   # 1,500 INSERTs in one script, runs alongside
pgbench -n -c 7 -j 7 -t 300 --failures-detailed -f upd.sql
#   upd.sql: BEGIN; UPDATE t SET val1 = :d WHERE id = :a; SELECT * FROM t WHERE id = :a;
#            UPDATE t SET val1 = :d WHERE id = :b; COMMIT;
```

Durability is the default (`--durable` on: fsync at every commit).

kosha-front starts each server process like this:

```
env YANTRA_FILES=DATA YANTRA_LISTEN=127.0.0.1:<free port> YANTRA_RECORD_EVENTS=DATA/pg.<slot>.log \
    YANTRA_STEPS=1000000000000 \
    ~/.cache/sassembly-native/<image sha>/<translator sha16>-<path sha16>/image.native
```

The native image is translated once with the package's `translator.native`, as `sassembly-run` does. stderr goes to `LOGS/session.<n>.err`.

### Files in `release-run/`

| File | Contents |
|---|---|
| `upd.out` | pgbench: client 3 aborted at command 7 (COMMIT), "the server process of this session has ended" |
| `session.10.err` | the failing session. 94,625 octets received in 1,146 records. "REFUSED — the socket was IDLE for more than 30 s at wait index 1146 … nothing arrived and the peer did not close (W-377)" |
| `pg.2.log` | that session's event log (1,146 records, matching `session.10.err`). `tools/kdecode.py pg.2.log` finds the stream well-formed: every message parses to its stated length. The stream ends with `Q COMMIT;`, which the server never answered: it was still waiting for octets that its out-of-step parse expected. |
| other `session.*.err` | the sessions that ended normally, for comparison |

## 2. Debug runs that show the repeated octet

These runs used the same front end and runtime. The server was a debug build that prints each private-message word it parses, plus the value of any length octet that is too big.

| Folder | What it shows |
|---|---|
| `debug-runs/mf72.fail1` | in session.5.out, the line `दीर्घदोषः 244`. pg.5.log: k message at stream offset 116252, body offset 92 holds `02 05 f4`, then `01 04`. The server read `f4` again as the next length octet. |
| `debug-runs/mf73.fail9` | in session.3.out, `दीर्घदोषः 121`. pg.3.log: k message at 187517. A one-octet duplicate inside `02 06 79` (body offsets 100–102) is the only single-octet duplicate that gives 121 (`tools/ksim.py`). |
| `debug-runs/mf62.fail5` | session.5.out traces a page number of 9999999999, then 32. pg.5.log: k message at 149654, body offset 178. The octet `62` (the last checksum octet) was read twice; the `01 20` after it then reads correctly. |

In all three:

- the whole message was inside one runtime record, so data was queued and there was no WAIT inside the message;
- KoshaDB's stash of held messages was empty;
- the reader saw no value ≥ 256 other than EMPTY (a debug check for that never fired).

Under yantra-run, the same server image failed 0 of 15 runs.

## 3. Ruled out on the KoshaDB side

kosha-front had its own cache race: a shared `image.native.tmp` when several front ends started at once with a new image. It failed 2 runs of an earlier batch at start-up ("Connection refused"). Those are separate from the repeated octet, and fixed in kosha-front (per-process temporary files, renamed into place). The release run above had no such failure.

## Tools (`tools/`)

- `manifest5.sh`: the repro.
- `kdecode.py LOG`: checks that the stream is well-formed.
- `kpages.py LOG PAGES`: finds a k message by its page-list prefix and dumps the octets at body offset 160–200.
- `kdump.py LOG PAGES OFFSET`: the same, at any offset.
- `ksim.py LOG MSGSTART VALUE`: tries a duplicate at each position and lists the positions that give VALUE.
