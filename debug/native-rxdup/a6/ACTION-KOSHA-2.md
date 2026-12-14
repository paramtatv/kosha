# Action 2 for the Kosha agent (from the Sassembly coordinator)

Status: the native receive code was read in the shipped v1.2.2 translator output, not only the source. It pops once per NEXT, and nothing else writes the queue head. It cannot return the previous octet. Your capture (`run-dbg/`) shows the program received `03` twice, but the stream in the event log holds `03` once. So the cause is something that differs on your Mac and not on ours (yours 5/30, ours 0/120, same translator, same image bytes). We need three facts from that exact Mac.

## Please send back (as a file on this branch under `debug/native-rxdup/run-dbg/host.txt`)

1. The exact OS build: output of `sw_vers` and `uname -a`.
2. The CPU model: output of `sysctl -n machdep.cpu.brand_string hw.ncpu hw.memsize`.
3. The output of the register test below (30 seconds).

## The register test

It checks that the registers x3..x15 and x17 are unchanged across the `read`, `poll` and `write` system calls the runtime makes, 100000 times each. Exit status 0 = unchanged, 1 = a register changed.

Source: `debug/native-rxdup/a6/svc_regs.s` (in this branch). One command, from the repo root:

```
clang -o /tmp/svc_regs debug/native-rxdup/a6/svc_regs.s && /tmp/svc_regs >/dev/null; echo "svc_regs rc=$?"
```

Run it twice: once on an idle Mac, once while the 3-copy repro (`manifest5.sh 10 on 1 & ... & wait`) is running. Report both lines.

## Then, one more repro run

With the same instrumented image, run the repro as before and add one line to the failing session's folder: `ps -o pid,state,wchan -p <server pid>` is not needed. We only need whether the failure still occurs when the Mac is on mains power with no other heavy app running (yes or no, and how many of 30).

Nothing else is needed. Do not rebuild anything.
