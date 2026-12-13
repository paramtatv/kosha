#!/usr/bin/env python3
"""Two sessions under kosha-front --sessions: what one writes, the other reads at its next statement.

v0.9.24: after a write turn the front end takes the table-t pages from the server's report and looks only
at the directory, the journal and the other stores' files. This checks the cases that path must still see:

  1. the same row of table t updated over and over (the page file keeps its size; many writes fall in
     one tick of the file clock): the other session reads every new value;
  2. a new page file of table t (an id on a page not in use yet);
  3. a dynamic table made by one session, then rows added to it (its files rewritten in place);
  4. a row of table t deleted, and a dynamic table dropped.

Usage: look_check.py HOST PORT ROUNDS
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

    # 1. one row, many writes of the same size
    one(a, "INSERT INTO t VALUES (424242, 100, 1)")
    expect(b, "SELECT val1 FROM t WHERE id = 424242", "100", "new row")
    for i in range(rounds):
        one(a, "UPDATE t SET val1 = val1 + 1 WHERE id = 424242")
        expect(b, "SELECT val1 FROM t WHERE id = 424242", str(101 + i), "update %d" % (i + 1))
    # and the other way round
    for i in range(rounds):
        one(b, "UPDATE t SET val1 = val1 - 1 WHERE id = 424242")
        expect(a, "SELECT val1 FROM t WHERE id = 424242", str(100 + rounds - 1 - i), "update back %d" % (i + 1))

    # 2. new page files: ids on every page of table t (pages not yet in use get their file now)
    for page in range(64):
        one(a, "INSERT INTO t VALUES (%d, %d, 2)" % (640000 + page, page))
    expect(b, "SELECT count(*) FROM t WHERE id BETWEEN 640000 AND 640063", "64", "rows on new pages")
    expect(b, "SELECT sum(val1) FROM t WHERE id BETWEEN 640000 AND 640063", str(sum(range(64))), "values on new pages")

    # 3. a dynamic table, then rows added to it one by one
    one(a, "CREATE TABLE look24 (k INT, v INT)")
    for i in range(rounds):
        one(a, "INSERT INTO look24 VALUES (%d, %d)" % (i, i * 10))
        expect(b, "SELECT count(*) FROM look24", str(i + 1), "dynamic rows %d" % (i + 1))
    one(b, "UPDATE look24 SET v = 7 WHERE k = 0")
    expect(a, "SELECT v FROM look24 WHERE k = 0", "7", "dynamic update")

    # 4. deletes
    one(a, "DELETE FROM t WHERE id = 424242")
    expect(b, "SELECT count(*) FROM t WHERE id = 424242", "0", "deleted row")
    one(b, "DROP TABLE look24")
    rows, _tags, errors = a.query("SELECT count(*) FROM look24")
    if not errors:
        failures.append("dropped table still read by the other session: %s" % rows)

    a.close()
    b.close()
    if failures:
        print("look_check: FAILED %d: %s" % (len(failures), "; ".join(failures[:5])))
        sys.exit(1)
    print("look_check: ok (%d rounds)" % rounds)


if __name__ == "__main__":
    main()
