#!/usr/bin/env python3
"""The statement an Execute runs must decide its request's turn (kosha-front --sessions).

v0.9.27: the server keeps one current statement, the one the next Execute runs, with the values of the
last Bind, whatever the portal names. A Parse makes its text the current statement; a Bind or a Describe of
a named statement makes that one current; names are cut to 31 octets. kosha-front classified a request by
the statements its Binds named, so each case below ran an UPDATE in a turn shared with readers (or in no
turn at all), and session B, which read the row before, kept reading the old value. Each case writes a row
and B must read the new value:
  1. P s UPDATE, B "p" s, Sync; then E "p", Sync (a request that only runs a portal);
  2. the same inside BEGIN .. COMMIT;
  3. P s SELECT, Sync; P s UPDATE, Flush, Sync; then B s, E, Sync (a Parse in a batch that ends in a Flush);
  4. P g SELECT, B g, P s UPDATE, E, Sync (a Parse after the Bind);
  5. P s UPDATE, Sync; then P g SELECT, B g, D S s, E, Sync (a Describe after the Bind);
  6. P g SELECT, B g, P s UPDATE, Sync; then E, Sync;
  7. two names that share their first 31 octets: P <x> SELECT, P <y> UPDATE, Sync; then B <x>, E, Sync.

Usage: current_check.py HOST PORT
Prints one line; exit status 1 when a check failed. Standard library only.
"""
import os
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from stale_check import Conn  # noqa: E402
from batch_error_check import EXECUTE, SYNC, bind, msg, parse, send  # noqa: E402

FLUSH = msg(b"H", b"")
SELECT = "SELECT val1 FROM t WHERE id = $1"


def bind_portal(portal, name, params):
    return msg(b"B", portal + bind(name, params)[5:])


def execute_portal(portal):
    return msg(b"E", portal + b"\0" + struct.pack("!I", 0))


def describe_statement(name):
    return msg(b"D", b"S" + name + b"\0")


def case_requests(case, key, value):
    """The requests of a case (the last one writes the row): a list of message strings sent one at a time."""
    update = "UPDATE t SET val1 = %d WHERE id = $1" % value
    long_x, long_y = b"n" * 31 + b"x", b"n" * 31 + b"y"
    if case in (1, 2):
        return [parse(b"s", update) + bind_portal(b"p", b"s", [key]) + SYNC, execute_portal(b"p") + SYNC]
    if case == 3:
        return [parse(b"s", SELECT) + SYNC, parse(b"s", update) + FLUSH, SYNC, bind(b"s", [key]) + EXECUTE + SYNC]
    if case == 4:
        return [parse(b"g", SELECT) + bind(b"g", [key]) + parse(b"s", update) + EXECUTE + SYNC]
    if case == 5:
        return [parse(b"s", update) + SYNC,
                parse(b"g", SELECT) + bind(b"g", [key]) + describe_statement(b"s") + EXECUTE + SYNC]
    if case == 6:
        return [parse(b"g", SELECT) + bind(b"g", [key]) + parse(b"s", update) + SYNC, EXECUTE + SYNC]
    return [parse(long_x, SELECT) + parse(long_y, update) + SYNC, bind(long_x, [key]) + EXECUTE + SYNC]


def main():
    host, port = sys.argv[1], int(sys.argv[2])
    failures = []
    b = Conn(host, port)

    def read(conn, key):
        rows, _tags, _errors = conn.query("SELECT val1 FROM t WHERE id = %d" % key)
        return rows[0][0] if rows and rows[0] else None

    for case in range(1, 8):
        key = 101 + (case - 1) % 3
        value = 8800 + case
        read(b, key)
        a = Conn(host, port)
        if case == 2:
            a.query("BEGIN")
        requests = case_requests(case, key, value)
        for data in requests[:-1]:
            if data.endswith(FLUSH):
                a.sock.sendall(data)                 # answered at the Sync that follows
            else:
                send(a, data)
        _rows, tags, _errors = send(a, requests[-1])
        if case == 2:
            a.query("COMMIT")
        if tags[:1] != ["UPDATE 1"]:
            failures.append("case %d: the write answered %s" % (case, tags))
        for who, conn in (("A", a), ("B", b)):
            got = read(conn, key)
            if got != str(value):
                failures.append("case %d: %s read %s, wanted %s" % (case, who, got, value))
        a.close()
    b.close()
    print("current_check | cases 7 | failures %d |%s" % (len(failures), "".join(" " + f + ";" for f in failures)))
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
