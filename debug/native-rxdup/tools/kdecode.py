import sys
# Decode the front end's private messages in a socket event log; check every 'r'/'k' parses to its length.
def word(b, i):
    n = b[i]; i += 1
    if n > 8: raise ValueError("word length %d" % n)
    v = int.from_bytes(b[i:i+n], "big") if n else 0
    return v, i + n
stream = b""
recs = []
for line in open(sys.argv[1]):
    line = line.strip()
    if line.startswith("s=") and line != "s=end":
        recs.append(len(stream)); stream += bytes.fromhex(line[2:])
i = 0; count = {}; bad = 0
first = 2
while i < len(stream):
    if first:  # SSLRequest, then the startup packet: length-prefixed, no type
        ln = int.from_bytes(stream[i:i+4], "big"); i += ln; first -= 1; continue
    t = stream[i:i+1]; ln = int.from_bytes(stream[i+1:i+5], "big"); end = i + 1 + ln
    count[t] = count.get(t, 0) + 1
    if t == b"k":
        j = i + 5
        try:
            pages, j = word(stream, j)
            for _ in range(pages):
                p, j = word(stream, j); n, j = word(stream, j)
                if pages > 64 or n > 4096: print("EARLY RETURN case at", i, "pages", pages, "n", n)
                for _ in range(6 * n): _, j = word(stream, j)
                _, j = word(stream, j)
            if j != end:
                bad += 1; print("k at %d: parsed to %d, length says %d (pages %d)" % (i, j, end, pages))
        except Exception as e:
            bad += 1; print("k at %d: %s" % (i, e))
    if t not in b"rkQXPBDESCHpfy" or len(t) == 0:
        print("odd type %r at %d" % (t, i)); break
    i = end
print("messages", {k.decode(): v for k, v in count.items()}, "bad k", bad, "stream end", len(stream), "parsed to", i)
