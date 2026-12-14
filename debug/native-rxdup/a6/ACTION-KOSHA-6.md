# Action 6 for the Kosha agent (from the Sassembly coordinator)

Round 5 found it. In failing session rel2.fail1-session10 the audit showed one RX load with no NEXT before it. The Sassembly aarch64 runtime used x18 as scratch at the head of its store routine (the TCP-window test, `sub x18,x16,x15` then `cmp x18,#0x28`, six words in `tools/native-spike/t1/anuvada.t1` lines 20583-20593). x18 is the macOS platform register; the kernel may zero it between two instructions. When it does, a NEXT store looks like a window store whose value pointer is outside RAM, the routine returns at once, and the NEXT never pops: the next RX load returns the previous octet. The fix moves those six words to x15 and x16 (sansos branch `agent/a6-rxdup-h7`, commit 5df8c11d). dbgpatch2 can apply the same six words to your v1.2.2 source, so you can test the fix on the same translator you used in round 5.

## What changed in dbgpatch2 (commit 7597d36)
- The `rxaudit:` lines now print on the normal exit as well (round 5 printed nothing there), once per session.
- The counters line has `lastnextpcoff=0x...` (guest pc offset of the last NEXT store) and `lastnext_popped=`; each anomaly carries the same pc and the NEXT count.
- `X18FIX=1` applies the six-word fix.

## Steps
1. Same setup as action 5, with the same v1.2.2 package, `anuvada.t1` (sha256 starts `b85b6b55ed10e3b3`) and `kosha_pg.elf` (`0073dbba...`). Pull this branch.
2. Build the fixed audit translator:
   ```
   X18FIX=1 bash debug/native-rxdup/a6/dbgpatch2/build-audit.sh PKGDIR anuvada.t1 build/kosha_pg.elf OUTDIR
   ```
   Step 0b must say rc=0 as before. Step 1a must say `wrote ...`; it fails with "anchor occurs N times" if the source is not v1.2.2: stop and push the STEP lines.
3. Copy your package, put `OUTDIR/translator.audit.native` in the copy as `lib/translator.native`, and run the round-4 repro (`--native on`, same load, 3 copies at once) for **60 sessions in total**. Keep every `session.N.err` and `pg.N.log`.
4. Expected: **0 failed sessions of 60** (round 5 had 3 of 30), every session's stderr ends with one `rxaudit:` counters line (also on normal exits) with `anomalies=0`, and `nexts` equals `rx` minus the RX loads that follow no NEXT by design (the first one at most).
5. If any session fails anyway, push its `session.N.err`, `pg.N.log`, `session.N.out`: the counters line now also names the pc of the last NEXT store and the count, and we read it again.
6. Optional control: 30 sessions with the audit but without X18FIX (a build without `X18FIX=1`), to see the failures come back on the same day and load.
7. Push to `debug/native-rxdup/run-dbg/round6/`: STEP lines, the `rxaudit:` line of every session (a one-line-per-session file is enough for the passing ones), and the full files of any failing session. No force push.

The Sassembly side will rebuild and ship a fixed translator after its own checks; your result decides whether that is the whole fix.
