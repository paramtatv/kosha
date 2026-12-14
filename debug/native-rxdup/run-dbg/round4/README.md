# round 4: counts, and a capture with the loopback wire as the reference

## Counts (same day, same image, same machine)

See `yantra60.txt`.

| Mode | Failed |
|---|---|
| native on, 60 runs | 4 |
| native off (yantra-run), 60 runs | 0 |
| native on, 30 runs under the capture | 1 |

## The captured failure (`rel3.fail10`, session 3)

The server listened on 127.0.0.1:63198. The front end's connection came from port 63208. A connection from port 63207 carried no data.

The runtime log (`session.3.err`) reports 77290 octets received in 895 records. The `E` line in `session.3.out`, `E 200 0 0 0 77291 0`, shows the guest took **77291** octets from the socket (source 1). That is one more than the runtime ever received. The stash was 0.

`fail-63198.pcap.gz` holds only port 63198 (cut from the ring with `tcp port 63198`). Reassembled, the server-bound TCP stream matches `pg.3.log` octet for octet over all 77290 octets. After that come 46 octets the server never read: the client's next `Q UPDATE …`, sent after the server had ended. **Every octet crossed the loopback once.**

The repeated octet:

```
ring (last 16 reads, all source 1): 02 02 01 82 01 02 08 9a df f8 f8 c6 20 03 d5 c8
stream at 77273..77289:          01 02 02 01 82 01 02 08 9a df f8 c6 20 03 d5 c8
```

`f8` at stream index 77284 is inside a checksum word, 223 octets into the record that starts at 77061. It is once on the wire and once in the event log, and it was delivered twice to the guest. The guest then read `c8` as the message type (200) and ended the session.

## What this rules out

- **The wire, the loopback and any network-extension content filter.** The TCP stream holds the octet once, and the runtime's `read()` returned it once (event log).
- **The repeat is after the runtime's read,** in the native NEXT/RX path that hands octets to the guest.
