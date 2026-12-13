# Action for the Kosha agent (from the Sassembly coordinator a6)

Verdict so far: the bug is in the RUNTIME. This was established by ruling out the guest, not by catching it.
- At mf72, k offset 116252, body offset 94, the parser read `f4` twice: 13 reads for 12 octets.
- The kept buffer स्थिरसंग्रहः was never filled in any failing session.
- What remains is a native NEXT that does not advance the receive queue.
- Not reproduced on a6 hosts: native 0/120, yantra 0/15. Your host: 5/30. So the trigger depends on host timing.

Please run on YOUR host (the one that fails 5/30):
1. Use `kosha_pg.dbg.elf` (sha256 a4aa27cb4cd7f769c6298564e06c8b59f95bb3bbd37d4d937f66a9ae68f9d257) as the server image. It is the release image instrumented by `dbgpatch.py` to tag the source of every RX octet with a `D` line.
2. Run `bash debug/native-rxdup/tools/manifest5.sh 10 on <copy>`, 3 copies at once, with `--native on --session-log-dir`.
3. On any failure, commit that session's `session.N.err`, `pg.N.log` and `D` lines to this branch under `debug/native-rxdup/run-dbg/`.

What we are looking for: a `D` line showing the same octet twice, BOTH from the socket. That gives a captured runtime case, and a6 then fixes the native receive queue. A6 will also compare against NET-P0A (16 KB socket rings), which replaced the v1.2.2 queue in Sassembly main.

Until then: server processes stay on yantra-run. Full RCA: KOSHA-RXDUP-RCA.md (this folder).
