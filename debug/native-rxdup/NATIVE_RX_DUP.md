# Native runtime (Sassembly v1.2.2): the socket RX latch sometimes gives the same octet twice

## Summary

Under load, the native runtime's socket device sometimes returns the previous octet again after a NEXT store. The next NEXT then returns the octet that was queued. The program therefore reads one octet twice. No octet is lost, and RX does not return EMPTY, END or UNREAD in place of data.

The same server image under yantra-run shows no failures.

## The reader that sees it

KoshaDB reads one octet like this (src/pgwire.t1, एकग्रहणम्):

```
store 0 to 0x10000110        (NEXT)
v = load 0x10000114          (RX)
v < 256   -> octet
v == 256  -> WAIT (0x10000100), then loop
otherwise -> closed
```

Each octet is read with exactly one NEXT and one RX load. In every failure, the value returned was a normal octet (v < 256): a debug print for any other value never fired.

## Evidence

The event log (`YANTRA_RECORD_EVENTS`, one `s=hex` line per record) holds what the runtime received. A debug server prints each word it parses. Comparing the two finds where the parse goes wrong.

| Run | Body offset of the bad read | Stream octets | Server read | Explanation |
|---|---|---|---|---|
| mf72.fail1, session 5 | 95 | `02 05 f4` then `01 04 …` | length octet 244 (`0xf4`) | `f4` delivered twice |
| mf73.fail9, session 3 | ~100–102 | `… 02 06 79 …` | first bad length 121 (`0x79`) | one octet in `02 06 79` delivered twice (a simulation of every one-octet duplicate shows only these positions give 121) |
| mf62.fail5, session 5 | 178 | `… 08 ec d6 e6 aa eb fb ec 62` then `01 20` | length > 8, then 32 | `62` delivered twice; the next word `01 20` = 32 reads correctly |

In each case:

- the whole message was in **one** runtime record, so the data was already queued and no WAIT happened inside the message;
- KoshaDB's stash of held messages was empty;
- the event-log stream itself parses cleanly (`kdecode.py`: every 'r'/'k' message parses to its stated length).

## Rate

The repro runs 8 sessions with fsync durability: 7 pgbench updaters and 1 inserter (1,500 INSERTs). It runs as 3 copies at once.

| Runtime | Failed runs |
|---|---|
| native | 4–6 of 30 per batch (latest: 5 of 30) |
| yantra-run, same server image | 0 of 15 |

How a failure shows depends on what the duplicated octet does to the parse:

- "backend died" (the server sees an unknown message type and ends the session);
- a misparsed row change;
- the native IDLE 30 s kill (the server waits for octets that its shifted parse still expects).

## How to reproduce

The scripts are in `tools/` here:

- `manifest5.sh RUNS on COPY` (port 19980+COPY; failures are copied to relCOPY.failN; see README.md). The debug runs used the same script with a debug server image and a front end that also kept each server's stdout;
- `kdecode.py LOG` checks that the stream is well-formed;
- `kdump.py LOG PAGES OFFSET` and `ksim.py LOG MSGSTART BADVALUE` locate a duplicate.

The debug server was a local build (KoshaDB at v0.9.27 plus print statements). It is not on this branch.

## Suspected area

The NEXT-store / RX-load latch in the native socket device (SOCKET.md §1, the latch-address mechanism). It looks like a race between the thread that receives octets and the RX latch update: RX can be read before the NEXT takes effect, so it returns the previous latch value. A later NEXT still pops the queued octet.
