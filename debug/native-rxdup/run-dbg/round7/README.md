# Round 7: 300 + 300 interleaved A/B, and the sockq probe (ACTION-KOSHA-7)

## STEP lines
```
STEP 0  translators: the round-6 audit builds, unchanged (round6/STEPS.*.txt: step 0b rc=0, BUILD-AUDIT PASS)
        fix (X18FIX=1) translator.native 101647f1e208a3a2 ; control translator.native 17031abc2752a071
        guest kosha_pg.elf 7912284f8f43c448 (the dbgpatch build used in rounds 5 and 6, not a6's 0073dbba: see round6/README.md)
STEP 1  front: a6dbg scripts/kosha-front plus two stderr lines (tools/kosha-front.r7dbg.diff): "r7dbg spawn session N pid P"
        and "r7dbg reap pid P rc R killed K". A session with a spawn line and no reap line was killed at front shutdown.
STEP 2  A/B: tools/run7.sh + tools/m7.sh (= manifest5 / round-6 m6.sh, --native on, 7 clients x 300 txns + 1500 inserts, 10 sessions per run).
        Each copy alternates arm every block of 10 runs; odd copies start fix, even copies start ctl, so both arms always run side by side.
        Phase A 3 copies x 10 blocks; phase A control failed 14 (> 1), so phase B also 3 copies x 10 blocks (4 copies not needed).
        rc=0, 600 runs, 6000 sessions.
STEP 3  sockq: Sassembly origin/main 2f8d46cb (shallow clone), mksock.sh -> p.echo.elf 10554bab00b0dde5;
        sockq.sh sock <pkgfix|pkgctl>/bin/sassembly-run yantra-run, alternating fix/ctl, 3 each, during phase B. All rc=0 PASS.
```

## Result
| arm | runs | failed | sessions | sessions with an anomaly | no audit line |
|---|---|---|---|---|---|
| fixed (x18 fix) | 300 | 0 | 3,000 | 0 | 3 |
| control | 300 | 24 (8.0%) | 3,000 | 25 | 0 |

Fisher exact two-sided p = 7.4e-08. The control rate is back at the round-4/5 level (8%), and the fix shows nothing.

- 23 of the 24 control failures have an anomaly (RX load with no NEXT since the previous RX), `anomalies=1`. In 22 the RX is at pcoff 0xac520 after the NEXT at 0xac508.
  In one run (fail.ctl.bA.1.2.copy1.run2) two sessions had one each: session 9 at 0xac520, and session 6 at **another reader site**, RX 0xdd2e8 after the NEXT at 0xdd2cc.
- **The round-5 hang came back, in the control only:** fail.ctl.bA.2.7.copy2.run8, session 3, no anomaly. The server halted `Wait` and the socket was IDLE for more than 30 s at wait index 594, store pc 0x800ac58c.
  The client lost 4 transactions as serialization failures. A dropped store that is not a NEXT, such as a TX or WAIT, would look like this: no repeated octet, and both sides wait. It has not appeared in 420 fixed runs (rounds 6 and 7).
- One control run passed with an anomaly (ctl bB.1.10 copy1 run3, session 10, the run's last session). Its audit line is in audit-lines/B.txt; the run's files were overwritten.
- Sessions without an audit line: 3, all in the fixed arm, none failing (noline-sessions/). In all 3 the session has a spawn line and no reap line, so the front killed it at shutdown.
  Two had already halted with `Finisher status 0` and were killed while printing their last lines (the stderr stops mid-line). One had not halted yet. None of them is a runtime fault.
- sockq: 6 of 6 PASS, both translators, with the Kosha load running beside it. The probe did not reproduce the drop in the control.
  sockq.sh deletes its work directory on exit, so sockq/ holds each run's stdout and rc.txt.

## Files
- summary.txt, blocks.txt: per-block arm, time and ok count, in order.
- audit-lines/{A,B}.txt: every session's `rxaudit:` line, tagged `arm bPHASE.COPY.BLOCK copyC runN session.S`. runs.{A,B}.txt: every run's pgbench count.
- failures/fail.ARM.bPHASE.COPY.BLOCK.copyC.runN/: front.err, upd.out, ins.out, logs/ (every session's .err and .out), and data/pg.N.log.gz for the failing session(s) only.
- noline-sessions/: the .err of each session with no audit line, plus its run's front.err.
- sockq/: fix.N.txt, ctl.N.txt, rc.txt.
- tools/: run7.sh, m7.sh, kosha-front.r7dbg.diff.
