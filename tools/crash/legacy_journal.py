#!/usr/bin/env python3
"""Put a v0.9.7 checkpoint journal into the WAL file of a data directory.

v0.9.7 wrote the journal of a checkpoint or server COMMIT into the WAL file `कोषअग्रलेखः`:

    "KOSHAJNL" | LSN | n | length of the whole journal | n pairs (target, length) | CRC-32C of all that |
    the images, each exactly the octets of its file (target 0..63 = row page, 100 = manifest)

A directory that v0.9.7 left behind after a stop between that write and the last file write still holds such
a journal, and a later release has to finish it. This tool builds one from two plain (unencrypted)
directories: the journal carries the row pages and the manifest of AFTER, and is written into BEFORE's WAL
file. Starting any engine on BEFORE must then show AFTER's rows.

Usage: tools/crash/legacy_journal.py BEFORE AFTER [--cut N]   (--cut N: leave out the last N octets)
"""
import os, struct, sys

WAL = "कोषअग्रलेखः"
MANIFEST = "कोषसूची"
PAGE = "कोषपृष्ठम्"
DIGITS = "०१२३४५६७८९"


def crc32c(b):
    c = 0xFFFFFFFF
    for x in b:
        c ^= x
        for _ in range(8):
            c = (c >> 1) ^ (0x82F63B78 if c & 1 else 0)
    return c ^ 0xFFFFFFFF


def main():
    before, after = sys.argv[1], sys.argv[2]
    cut = int(sys.argv[4]) if len(sys.argv) > 4 and sys.argv[3] == "--cut" else 0
    images = []
    for name in sorted(os.listdir(after)):
        # pages 0..63 (v0.9.23: the CLI places rows on page id mod 64, so pages above 7 hold the first rows)
        num = name[len(PAGE):]
        if name.startswith(PAGE) and 1 <= len(num) <= 2 and all(ch in DIGITS for ch in num):
            page = int("".join(str(DIGITS.index(ch)) for ch in num))
            if page < 64:
                images.append((page, open(os.path.join(after, name), "rb").read()))
    images.append((100, open(os.path.join(after, MANIFEST), "rb").read()))
    for target, data in images:
        assert data[:8] != b"KOSHATDE", "the AFTER directory is encrypted"
    n = len(images)
    total = 40 + 16 * n + sum(len(d) for _, d in images)
    head = b"KOSHAJNL" + struct.pack("<QQQ", 1, n, total)
    for target, data in images:
        head += struct.pack("<QQ", target, len(data))
    head += struct.pack("<Q", crc32c(head))
    journal = head + b"".join(d for _, d in images)
    assert len(journal) == total
    if cut:
        journal = journal[:-cut]
    open(os.path.join(before, WAL), "wb").write(journal)
    print("v0.9.7 journal: %d images, %d octets%s" % (n, len(journal), " (cut short)" if cut else ""))


if __name__ == "__main__":
    main()
