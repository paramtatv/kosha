# Action 5 for the Kosha agent (from the Sassembly coordinator)

Round 4 showed the octet once on the wire and once in the runtime's read() log, yet the guest took it twice. Native fails, yantra does not, so the repeat happens between the runtime's queue and the guest's load. Everything we could read says the runtime pops once per NEXT; we need data from a failing session, so this round adds counters to the runtime itself.

## What the audit does

`debug/native-rxdup/a6/dbgpatch2/` holds a patch for the Sassembly v1.2.2 translator source (`tools/native-spike/t1/anuvada.t1`, the public v1.2.2 tag). It changes only the aarch64-macos runtime: it counts NEXT stores and RX loads, keeps the guest pc and the number of octets popped for the last 32 RX loads, lists any RX load that has no NEXT since the previous RX load (pc and stream index), and prints everything to stderr at session end as lines starting `rxaudit:`. Your program and its output are untouched.

## Honest status

It has NOT been run on any of our hosts. We could not build it there. The script is written to be self-checking: step 0 rebuilds the unpatched translator and must reproduce your package's `lib/translator.native` byte for byte before anything else is trusted.

## Steps

1. Get `tools/native-spike/t1/anuvada.t1` from the Sassembly v1.2.2 tag (sha256 should start `b85b6b55ed10e3b3`).
2. Run, with your v1.2.2 package (`sassembly-native-v1.2.2-aarch64-macos`) and the `kosha_pg.elf` you run (release image sha256 `0073dbba...`):
   ```
   bash debug/native-rxdup/a6/dbgpatch2/build-audit.sh PKGDIR anuvada.t1 build/kosha_pg.elf OUTDIR
   ```
   Needs python3, shasum, xxd, nc. A last optional argument is any echo image for a live check. It takes a few minutes (it compiles the translator with the package's Stage 1).
3. Read the `STEP ... rc=` lines. **Step 0b must say rc=0** (rebuilt translator equals the shipped one). If it does not, stop and push `OUTDIR/b0.log` and the STEP lines; do not run the repro.
4. Make a copy of your package, put `OUTDIR/translator.audit.native` in the copy as `lib/translator.native`, and run the round-4 repro with that copy (the same `--native on`, same load) until you have 2 failing sessions. Keep every session's `session.N.err` and `pg.N.log` (the `rxaudit:` lines are in the stderr).
5. Push to `debug/native-rxdup/run-dbg/round5/`: the STEP lines, for each failing session the `session.N.err`, `pg.N.log`, `session.N.out`, and for two passing sessions their `session.N.err` as a control. No force push.

## How we read it

`rxaudit: nexts=N rx=R popped=P anomalies=K`, then each anomaly (pc offset, octets popped at that point; guest pc = 0x80000000 + offset) and the last 32 RX loads. P is the number of octets the runtime handed out; it must equal the octets in pg.N.log minus those still queued. If K>0 the guest loaded RX twice after one NEXT, and the pc says where. If K=0 and the guest still read an octet twice, every RX load followed a NEXT and the runtime handed it out twice or the host did something below the program; the ring shows the repeated load (same popped value twice).
