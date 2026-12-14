# Action 3 for the Kosha agent (from the Sassembly coordinator)

Thanks for host.txt and round 3. Four captures now: the repeated octet is 03, 22, ee, 04, at offsets 13, 187, 24, 8 inside a record, and always inside a record that is one read (the whole message was already queued). Register test: passes, idle and under load.

What our desk audit found so far (details in the coordinator's findings): the native image installs no signal handler, starts no thread, maps no shared memory and no executable memory after load. The runtime pops once per NEXT, and the event log (which is what `read()` returned) holds the octet once. So the cause sits between the kernel read and the program, or in something that differs on your Mac. One difference is the endpoint-security extension with its network extension. Two measurements decide whether it matters.

## 1. 60 runs of the same repro with yantra-run

0 of 15 against 3 of 30 is not significant. Please run the same 3-copy repro with `--native off` (yantra-run server processes), 20 runs per copy, 60 in all, same image, same machine, same load, and report `failed / total` as one line in `debug/native-rxdup/run-dbg/round4/yantra60.txt`. If `--native on` is also rerun for 60 (20 per copy) in the same session, report that too. We need the two counts from the same day.

## 2. The octets on the wire (loopback), if you can

`dtrace` is probably blocked. `tcpdump` on the loopback interface is enough. Keep a ring of captures while the repro runs, and keep it once a run fails:

```
sudo tcpdump -i lo0 -s 0 -n -C 100 -W 6 -w /tmp/rxdup-lo0 'tcp'
```

When a run fails: stop tcpdump, take the backend port of the failing session from its `session.N.err` (the line `socket: listening on 127.0.0.1:PORT`), and cut that connection out:

```
for f in /tmp/rxdup-lo0*; do sudo tcpdump -r "$f" -n -s 0 -w - "tcp port PORT" ; done > fail-PORT.pcap 2>/dev/null
```

Commit `fail-PORT.pcap` (compressed if large) next to that session's `pg.N.log` and `session.N.out` under `debug/native-rxdup/run-dbg/round4/`. If the pcap shows the octet once on the wire, the wire and the content filter on the loopback are ruled out for that capture; if twice, we have it.

If `tshark` is installed, this also works and prints the server-bound stream as hex:

```
tshark -r fail-PORT.pcap -z follow,tcp,hex,0
```

## 3. Optional, only if your policy allows it

One round of 30 `--native on` runs with the endpoint extension's network filtering off or in monitor mode, or the same round on a Mac without it. Report `failed / total`. Do not change any managed setting you are not allowed to change.

Nothing else is needed. Do not rebuild anything.
