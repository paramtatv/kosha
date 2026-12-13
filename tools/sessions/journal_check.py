#!/usr/bin/env python3
"""A journal left on disk must never undo a later write (kosha-front --sessions, --durable off).

v0.9.25: with --durable off a server process leaves the journal of its commit on disk instead of emptying
it (one file write fewer per commit). A journal is finished again whenever a process finds it whole: at the
login of a new session, and at a full reload. So a later write that does not go through a journal (a row
of a small dynamic table outside a transaction) must first empty a journal another process left, or the
next new session puts the older value back.

Each round: session A commits a transaction that changes a row of table t and the row of dynamic table
jk (its journal names both files and is left); session B sets that row of jk outside a transaction; then a
new session reads it and must see B's value, and so must A and B.

Usage: journal_check.py HOST PORT ROUNDS
Prints one line; exit status 1 when a check failed. Standard library only.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from stale_check import Conn  # noqa: E402


def main():
    host, port, rounds = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
    a = Conn(host, port)
    b = Conn(host, port)
    failures = []

    def one(conn, sql):
        rows, _tags, errors = conn.query(sql)
        if errors:
            failures.append("%s: %s" % (sql, errors[0][:120]))
        return rows

    def expect(conn, sql, want, what):
        rows = one(conn, sql)
        got = rows[0][0] if rows and rows[0] else None
        if got != want:
            failures.append("%s: wanted %s, read %s" % (what, want, got))

    one(a, "CREATE TABLE jk (k INT, v INT)")
    one(a, "INSERT INTO jk VALUES (1, 0)")
    one(a, "INSERT INTO t VALUES (515151, 0, 1)")
    for i in range(1, rounds + 1):
        one(a, "BEGIN")
        one(a, "UPDATE t SET val1 = %d WHERE id = 515151" % i)
        one(a, "UPDATE jk SET v = %d" % i)
        one(a, "COMMIT")
        one(b, "UPDATE jk SET v = %d" % (1000 + i))
        c = Conn(host, port)
        expect(c, "SELECT v FROM jk", str(1000 + i), "round %d, new session" % i)
        expect(c, "SELECT val1 FROM t WHERE id = 515151", str(i), "round %d, new session, table t" % i)
        c.close()
        expect(a, "SELECT v FROM jk", str(1000 + i), "round %d, A" % i)
        expect(b, "SELECT v FROM jk", str(1000 + i), "round %d, B" % i)
    a.close()
    b.close()
    print("journal_check | rounds %d | failures %d |%s" % (rounds, len(failures),
          (" " + "; ".join(failures[:3])) if failures else ""))
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
