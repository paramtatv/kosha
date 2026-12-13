# run-dbg: a captured repeated octet from the socket (Kosha host, 2026-12-14)

Per ACTION-KOSHA.md. Host: the Kosha Mac (macOS arm64), Sassembly v1.2.2 native runtime, `--native on`.

## The image

The image is a6's `dbgpatch.py`, applied to this branch and built here with the sassembly-build that reproduces the release image byte for byte (0073dbba…).

a6's `kosha_pg.dbg.elf` (a4aa27cb…) has the same size as a local build of the same patch, but differs in 1,322 octets. That looks like a different toolchain build, so the local build was used.

Round 2 adds one print where the main loop ends a session (`e-print.patch`). An `E` line gives: the type read, manifest-damaged, role-dropped, killed, socket count, stash count, then the ring. The image is sha256 7912284f8f43c448….

## Runs

Each round ran `manifest5.sh 10 on <copy>`, 3 copies at once.

| Round | Image | Failed | What the failure showed |
|---|---|---|---|
| 1 | dbgpatch only | 1 of 30 | The session ended right after its last k. Every K count equalled offset + 1 and the stash was 0. Without an end-of-session print the cause was open. |
| 2 | dbgpatch + E print | 1 of 30 | **The capture below** |

## The capture (round 2, session 6)

Files:

- `session.6.out`: the K, D and E lines;
- `session.6.err`: the runtime's log;
- `pg.6.log`: the event log, 1,605 records, 122,783 octets;
- `upd.out`: pgbench, client 2 aborted, "perhaps the backend died".

The last k message starts at stream offset 122749. It is the whole final record (records start at 122703 and 122749). Its body:

```
pages 01 01 | page 01 14 | n 01 01 | kind 01 01 | key 03 01 88 14 | pu1 01 01 | pu2 01 01 | n1 01 01 | n2 01 01 | sum 08 c9 46 fb 29 04 63 0f 1d
```

The `D` line, at socket count 122767 (length octet 20 > 8), has this ring (value + 1000 × source; 1 = socket, 2 = stash):

```
ring:   1000 1000 1033 1001 1001 1001 1020 1001 1001 1001 1001 1003 1003 1001 1136 1020
stream:   00   00   21   01   01   01   14   01   01   01   01   03   01   88   14   01    (indices 122751..122766)
```

The octet `03` at stream index 122762, the length octet of the key word, was delivered **twice, both times from the socket (source 1)**. The stash count was 0 for the whole session.

The rest follows from that one extra octet:

1. The key read 3 octets `03 01 88` instead of `01 88 14`.
2. The next length octet was `14` = 20, which gave the D line.
3. The parse ran on, one octet late.
4. The next message type read was `08`, the first octet of the checksum word.
5. `E 8 0 0 0 122776 0` followed: an unknown type, with the manifest-damaged, role-dropped and killed flags all 0. The session ended (status 0), and pgbench lost the backend.

Count check: at the D line the reader had taken 122767 octets from the socket. The stream position was 122766, so the count was one over.

## What this establishes

- With no stash involvement, a NEXT followed by RX returned the octet already delivered. The guest read 122767 socket octets for 122766 stream octets.
- The repeat happened in the middle of a record, with data queued.
