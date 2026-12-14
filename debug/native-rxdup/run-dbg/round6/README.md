# round 6 (ACTION-KOSHA-6): the x18 fix on the Kosha Mac

## Build

`STEPS.x18fix.txt` and `STEPS.control.txt` cover two builds from the same v1.2.2 source and package, with the round-5 guest image and load.

- **Both builds:** step 0b rc=0, BUILD-AUDIT PASS.
- **`X18FIX=1`:** translator 101647f1e208a3a2.
- **Control (dbgpatch2 at 7597d36, no X18FIX):** translator 17031abc2752a071.

Every run used `manifest5.sh N on <copy>`, 3 copies at once. After each run, every session's `rxaudit:` counters line was appended to `audit-lines/<round>.txt`, so passing sessions are kept too.

## Results (same day, same machine, rounds in this order)

| Round | Runtime | Runs failed | Sessions with anomalies > 0 |
|---|---|---|---|
| fix | x18 fix | 0 / 60 | 0 / 600 |
| ctl | no fix | 0 / 30 | 0 / 300 |
| ctl2 | no fix | 0 / 60 | 0 / 600 |
| fix2 | x18 fix | 0 / 60 | 0 / 600 |
| ctl3 | no fix | **1 / 60** | **1** (plus 2 sessions with no rxaudit line, below) |

- **Totals with the fix:** 0 of 120 runs, and 0 anomalies in 1,200 sessions.
- **Totals without the fix:** 1 of 150 runs, and 1 anomaly.

In every session whose line was printed, `nexts` equals `rx`, except the anomaly session, where `rx = nexts + 1`.

## The control failure (`control-fail-ctl3-rel3.fail14-session10`)

```
rxaudit: nexts=57586 rx=57587 popped=56948 anomalies=1 lastnextpcoff=0x000ac508 lastnext_popped=56948
rxaudit: ANOMALY (RX load with no NEXT since the previous RX) pcoff=0x000ac520 popped=56452 lastnextpcoff=0x000ac508 nexts=57088
```

This is the same signature as round 5. The anomalous RX load is at the guest reader's RX site (0xac520). The last NEXT store the runtime counted is the same reader's NEXT site (0xac508), so the reader's NEXT store before that load never reached the pop code.

The guest's first D line is at its count 56455 (popped 56452 at the anomaly). The session then hung until the IDLE refusal.

## Caveats

- **The control's failure rate was much lower than in rounds 4 and 5:** 1/150, against 3/30 and 4/60. Perhaps the larger audit (the NEXT-pc recording) or the time of day changed the timing.
- **So 0/120 with the fix is not statistically decisive on its own.** It is consistent with the fix. The one control failure has exactly the signature the fix addresses, and none of the 1,200 fixed sessions shows it.
- **Two passing sessions in ctl3 printed no `rxaudit:` line** (copy2 run6 session 10 and copy3 run7 session 10). Their runs passed. They probably ended in a way that skips the report (killed at the front end's shutdown); not investigated.
