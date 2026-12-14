# round 5 (ACTION-KOSHA-5): the runtime audit on the Kosha Mac

## Build (`STEPS.txt`)

anuvada.t1 was taken from sansos e2c5903a (sha256 b85b6b55ed10e3b3).

| Step | Result |
|---|---|
| **0b** | rc=0: the rebuilt translator equals the shipped `translator.native` (d578a2b98518827e) |
| 1 | the audit translator, 95fcf8d2e17eb7be |
| 2 | Kosha image translated by both. Same size; they first differ at octet 217 |

No echo image was given, so step 3 was not run. Result: BUILD-AUDIT PASS.

## Run

The run used a copy of the v1.2.2 package with `lib/translator.native` = the audit translator, selected with `KOSHA_NATIVE_LIB`. Everything else was the round-4 setup: the guest image instrumented with a6 dbgpatch plus e-print (sha256 7912284f…), and a front end that keeps each server's stdout. `manifest5.sh 10 on <copy>`, 3 copies at once.

Result: round 1 alone had **3 failed of 30**.

## The three failures

| Folder | How it ended | rxaudit | Guest lines |
|---|---|---|---|
| `rel2.fail1-session10` | IDLE refused at wait index 250 | `nexts=24078 rx=24079 popped=23827 anomalies=1`; **ANOMALY pcoff=0x000ac520 popped=23723** | First D at guest socket count 23725, length 192, then a run of D lines: the parse slipped and is reading a following message as words |
| `rel3.fail10-session4` | Finisher status 0 (the guest ended on type 1) | **none printed** (see below) | `D 190904 … 11` then `E 1 0 0 0 190911 0` |
| `rel2.fail5-session5` | IDLE refused at wait index 726 | `nexts=63802 rx=63802 popped=63075 anomalies=0` | No D or E. All 213 K counts = k offset + 1. **No slip**: a different failure (below) |

### rel2.fail1 session 10: an RX load with no NEXT before it

The anomaly is at pcoff 0xac520. That is the same RX load site as every entry in the ring, the guest's single-octet reader (एकग्रहणम्), which always stores NEXT and then loads RX.

So one store to NEXT from that reader did not reach the runtime's pop code (the HN hook, which counts every NEXT outcome), while the RX load after it did reach the HR hook.

When it happened, 23723 octets had been popped. The guest's first D line is at its own count of 23725 and is the first visible effect. The ring holds only the last 32 loads, all after the event.

### rel3.fail10 session 4: no audit lines

This session ended through the normal exit (`halt: Finisher`), and printed no `rxaudit:` lines. The same holds for every session that ended normally, including the controls in `control/`.

The report call seems to run only on the IDLE/REFUSED path. The guest lines still show a slip, but there is no runtime count for this session.

### rel2.fail5 session 5: a hang, not a repeat

The runtime popped the whole stream (63075 octets), with anomalies 0 and every K count in step. The stream ends `Q COMMIT;` then `y`, `y` (the front's durable-flush acknowledgements). Then the session waited until the IDLE refusal. The client never got the COMMIT's reply.

It is not yet known whether the server never sent the reply (a KoshaDB question) or sent it and the front never received it (the native send path). It is noted here because it is native-only too: native-off gave 0 of 60 in round 4.

## For a6

- Please make the `rxaudit:` report run on the normal exit (Finisher) too. Half the failures end that way.
- For the next round it would help to also count NEXT stores before any value check, and to record the pc of the last NEXT store. Then a store that never arrives can be told apart from one that arrived and was dropped.
