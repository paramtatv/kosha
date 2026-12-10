#!/usr/bin/env python3
"""Two sessions on a table of 6,000 rows (ids 1..6000) behind kosha-front --sessions, for lazy page loading.

Session A reads one row, so most pages of table t stay on disk in its server process. Session B then
changes rows on other pages, in one transaction of several pages and in single statements, and inserts
and deletes rows. Every read of A must return what B committed, a row B inserted must be refused as a
duplicate when A inserts it, and both sessions must count the same rows.

Usage: lazy_pair.py HOST PORT          Prints "ok", or the first difference (exit status 1).
Leaves one row more than it found (id 95001). Standard library only.
"""
import os
import sys

sys.dont_write_bytecode = True           # no __pycache__ in the repository
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from stale_check import Conn  # noqa: E402


def main():
    host, port = sys.argv[1], int(sys.argv[2])
    a = Conn(host, port)
    b = Conn(host, port)

    def expect(conn, sql, rows=None, tags=None, error=None):
        got_rows, got_tags, got_errors = conn.query(sql)
        name = "A" if conn is a else "B"
        if error is not None:
            if not got_errors or error not in got_errors[0]:
                raise SystemExit("%s: %s -> %r %r, expected an error with %r" % (name, sql, got_tags, got_errors, error))
            return
        if got_errors:
            raise SystemExit("%s: %s -> error %r" % (name, sql, got_errors))
        if rows is not None and got_rows != rows:
            raise SystemExit("%s: %s -> rows %r, expected %r" % (name, sql, got_rows, rows))
        if tags is not None and got_tags != tags:
            raise SystemExit("%s: %s -> tags %r, expected %r" % (name, sql, got_tags, tags))

    count0 = int(b.query("SELECT COUNT(*) FROM t;")[0][0][0])
    expect(a, "SELECT val2 FROM t WHERE id = 5990;", rows=[["1"]])
    # several pages in one commit
    expect(b, "BEGIN; UPDATE t SET val1 = 111 WHERE id = 10; UPDATE t SET val1 = 222 WHERE id = 2500; "
              "UPDATE t SET val1 = 333 WHERE id = 5900; INSERT INTO t VALUES (95001, 444, 2); COMMIT;")
    expect(a, "SELECT val1 FROM t WHERE id = 2500;", rows=[["222"]])
    expect(a, "SELECT val1 FROM t WHERE id = 10;", rows=[["111"]])
    expect(a, "SELECT val1 FROM t WHERE id = 95001;", rows=[["444"]])
    expect(a, "INSERT INTO t VALUES (95001, 1, 1);", error="duplicate key")
    expect(a, "SELECT val1 FROM t WHERE id = 5900;", rows=[["333"]])
    # single statements: one page each
    for step in range(12):
        key = 2600 + 37 * step
        expect(b, "UPDATE t SET val1 = %d WHERE id = %d;" % (9000 + step, key), tags=["UPDATE 1"])
        if step % 3 == 0:
            expect(a, "SELECT val1 FROM t WHERE id = %d;" % key, rows=[[str(9000 + step)]])
    expect(a, "SELECT val1 FROM t WHERE id = %d;" % (2600 + 37 * 11), rows=[["9011"]])
    expect(a, "SELECT val1 FROM t WHERE id = %d;" % (2600 + 37 * 10), rows=[["9010"]])
    # delete by B, then the same key again by A, read by B
    expect(b, "DELETE FROM t WHERE id = 4321;", tags=["DELETE 1"])
    expect(a, "SELECT COUNT(*) FROM t WHERE id = 4321;", rows=[["0"]])
    expect(a, "INSERT INTO t VALUES (4321, 55, 1);", tags=["INSERT 0 1"])
    expect(b, "SELECT val1 FROM t WHERE id = 4321;", rows=[["55"]])
    expect(b, "INSERT INTO t VALUES (4321, 56, 1);", error="duplicate key")
    # inserts by B of keys A has never looked for, found by A; then removed again
    for key in (96001, 96002, 96003):
        expect(b, "INSERT INTO t VALUES (%d, 7, 1);" % key, tags=["INSERT 0 1"])
    expect(a, "SELECT val1 FROM t WHERE id = 96002;", rows=[["7"]])
    expect(a, "SELECT COUNT(*) FROM t;", rows=[[str(count0 + 4)]])
    for key in (96001, 96002, 96003):
        expect(a, "DELETE FROM t WHERE id = %d;" % key, tags=["DELETE 1"])
    expect(b, "SELECT COUNT(*) FROM t;", rows=[[str(count0 + 1)]])
    expect(a, "SELECT COUNT(*) FROM t;", rows=[[str(count0 + 1)]])
    sum_a = a.query("SELECT SUM(val1) FROM t;")[0]
    sum_b = b.query("SELECT SUM(val1) FROM t;")[0]
    if sum_a != sum_b:
        raise SystemExit("sums differ: A %r, B %r" % (sum_a, sum_b))
    a.close()
    b.close()
    print("ok")


if __name__ == "__main__":
    main()
