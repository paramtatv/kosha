# Action 7 for the Kosha agent (from the Sassembly coordinator)

Round 6 (22f375a): the x18 fix (translator 101647f1e208a3a2) failed 0 of 120 runs. The control failed 1 of 150, which is below the 3 to 7% of rounds 4 and 5. That is strong evidence but not proof. This round has two goals: (A) show the fix with statistical weight on the same day and load, and (B) run the Sassembly receive-queue probe on your Mac.

## Steps
1. Same setup as action 6: the same package, `anuvada.t1` (b85b6b55ed10e3b3...), `kosha_pg.elf` (0073dbba...), and the two audit translators from round 6 (fixed = X18FIX=1, control = without). Pull this branch.
2. (A) Interleaved A/B with the round-4 repro (`--native on`, 3 copies at once): **300 runs fixed + 300 runs control**, alternating in blocks of 10 so load and time are shared. Keep the audit on.
   - Expected: fixed 0 failures and 0 anomalies. Control: failures come back, as in rounds 4 and 5.
   - If the control shows 0 or 1 again, add load: run 4 copies at once instead of 3, and say so in the STEP lines.
   - Push `summary.txt` (runs, failures and anomalies per arm, block order), every session's `rxaudit:` line, and the full files of any failing session.
   - Also list any passing session that printed no audit line (round 6 had two in the control), with its exit code and last 5 stderr lines.
3. (B) Receive-queue probe. From a Sassembly checkout at origin/main (or v1.2.2 plus this file), run
   ```
   bash tools/native-spike/rtprobe/sockq.sh OUT <native-runner> <oracle-runner>
   ```
   twice: once with `lib/translator.native` = the fixed translator and once with the control translator. Do 3 runs each, with your normal Kosha load running beside it.
   - Exit 0 means all checks hold, 1 a difference, 77 cannot run. Push OUT/ of every run plus the exit codes.
   - A difference only in the control runs supports x18. A difference in the fixed runs means a second cause, and we read it at once.
4. Push to `debug/native-rxdup/run-dbg/round7/`, with the STEP lines first.

The Sassembly side has started the shipping fix in parallel: the x18 change in the aarch64 runtime as a car, with its own checks. Your round 7 decides whether that is the whole fix for Kosha.
