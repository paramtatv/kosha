#!/usr/bin/env python3
"""Transaction check for several KoshaDB sessions whose transactions overlap (kosha-front --sessions).

N threads, each with its own connection, move amounts between a few ACCOUNT rows of table t:

    BEGIN; SELECT a; SELECT b; UPDATE a = a - x; UPDATE b = b + x; COMMIT        (values computed here)

The accounts are few, so the transactions meet on the same rows all the time. Some transactions are
rolled back on purpose after their UPDATEs, some read the whole table inside BEGIN.. (which makes them
run alone), and reader threads sum the table outside any transaction. A transaction that is refused
(40P01 deadlock, 40001, 55P03) is rolled back and counted, not repeated. Checked:

  * no lost update: at the end every account holds its start value plus the amounts of exactly the
    transactions whose COMMIT was acknowledged;
  * no dirty read, no half transaction: every sum a reader sees, inside or outside a transaction, is the
    sum the table started with (a transfer changes two rows and keeps the sum);
  * a row read twice inside one transaction has not changed in between;
  * nothing but the three errors above is ever answered.

Usage: txn_check.py HOST PORT THREADS SECONDS [ACCOUNTS] [BASE_KEY] [extended] [forupdate] [ordered] [increment]
  forupdate  the SELECTs say FOR UPDATE (no lock upgrades, so fewer deadlocks)
  ordered    rows are always taken in key order (with forupdate or increment: no deadlock at all)
  increment  v0.9.9: no SELECT first; the transfer is
                 BEGIN; UPDATE t SET val1 = val1 - x WHERE id = a; UPDATE t SET val1 = val1 + x WHERE id = b;
                 SELECT a; SELECT a; COMMIT
             (each UPDATE takes its row's lock at once, so nothing is upgraded; the two SELECTs of a must agree)
  insert     v0.9.10 (with increment): each transfer also inserts two new rows (val1 0, so the sum stays),
             one after each of its UPDATEs; keys come from one counter, so they never collide.
             Inserts of open transactions meet in the same page once the pages fill up. Checked as well:
             every row of an acknowledged COMMIT is there, no row of a rollback or a refused transaction
             is, and the row count is the start count plus two per commit
Prints one summary line; exit status 1 when a check failed. Standard library only.
"""
import os
import random
import sys
import threading
import time

sys.dont_write_bytecode = True           # no __pycache__ in the repository
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from stale_check import Conn  # noqa: E402

REFUSALS = ("40P01", "40001", "55P03")


def main():
    host, port, threads, seconds = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), float(sys.argv[4])
    accounts = int(sys.argv[5]) if len(sys.argv) > 5 else 4
    base = int(sys.argv[6]) if len(sys.argv) > 6 else 800000
    flags = sys.argv[7:]
    use_extended = "extended" in flags
    for_update = " FOR UPDATE" if "forupdate" in flags else ""
    ordered = "ordered" in flags
    increment = "increment" in flags or "insert" in flags
    inserting = "insert" in flags
    start_value = 100000
    keys = [base + i for i in range(accounts)]

    setup = Conn(host, port)
    for key in keys:
        rows, tags, errors = setup.query("INSERT INTO t VALUES (%d, %d, 1);" % (key, start_value))
        if errors:
            print("setup failed: %s" % errors)
            return 1
    first_count, total = [int(v) for v in setup.query("SELECT COUNT(*), SUM(val1) FROM t;")[0][0][:2]]
    setup.close()
    inserted = []                                  # keys of committed inserts
    dropped = []                                   # keys of inserts that were rolled back or refused

    lock = threading.Lock()
    applied = dict((key, 0) for key in keys)       # sum of acknowledged amounts per account
    counts = {"commits": 0, "rollbacks": 0, "deadlocks": 0, "serialization": 0, "lock_timeouts": 0,
              "sums": 0, "scans": 0, "retried": 0, "next_key": base + 100000}
    failures = []
    stop_at = time.time() + seconds

    def fail(text):
        with lock:
            if len(failures) < 20:
                failures.append(text)

    def run(conn, sql, params=()):
        if use_extended and params:
            return conn.extended(sql, params)
        text = sql
        for index, value in enumerate(params):
            text = text.replace("$%d" % (index + 1), str(value))
        return conn.query(text + ";")

    def refused(errors):
        """Counts a refusal; False when the error is none of the three a transaction may get."""
        for code, name in (("40P01", "deadlocks"), ("40001", "serialization"), ("55P03", "lock_timeouts")):
            if any(("C" + code) in error for error in errors):
                with lock:
                    counts[name] += 1
                return True
        return False

    def transfer_increment(conn, a, b, amount, undo, new_keys=()):
        steps = [("BEGIN", ()), ("UPDATE t SET val1 = val1 - $1 WHERE id = $2", (amount, a)),
                 ("UPDATE t SET val1 = val1 + $1 WHERE id = $2", (amount, b)),
                 ("SELECT id, val1 FROM t WHERE id = $1", (a,)), ("SELECT id, val1 FROM t WHERE id = $1", (a,)),
                 ("ROLLBACK" if undo else "COMMIT", ())]
        if new_keys:
            steps.insert(1, ("INSERT INTO t VALUES ($1, 0, 1)", (new_keys[0],)))
            steps.insert(4, ("INSERT INTO t VALUES ($1, 0, 1)", (new_keys[1],)))
            steps.insert(1, steps.pop(2))            # BEGIN, UPDATE a, INSERT, UPDATE b, INSERT, SELECT ..
        first = None
        for index, (sql, params) in enumerate(steps):
            # a negative amount gives `val1 - -5` (simple protocol) or a bound -5: both are taken
            rows, tags, errors = run(conn, sql, params)
            if errors:
                if not refused(errors):
                    fail("unexpected error in a transfer at %r %r: %s" % (sql, params, errors))
                conn.query("ROLLBACK;")
                with lock:
                    dropped.extend(new_keys)
                return
            if sql.startswith("INSERT"):
                if tags != ["INSERT 0 1"]:
                    fail("INSERT answered %s" % tags)
                continue
            if new_keys and index > 1:
                index -= 1 if index < 4 else 2         # the checks below count the steps without the INSERTs
            if index in (1, 2) and tags != ["UPDATE 1"]:
                fail("UPDATE answered %s" % tags)
            if index == 3:
                if len(rows) != 1:
                    fail("account %d: %d rows" % (a, len(rows)))
                else:
                    first = rows[0]
            if index == 4 and rows[:1] != [first]:
                fail("account %d read twice inside its transaction: %s, then %s" % (a, first, rows))
        with lock:
            if undo:
                counts["rollbacks"] += 1
                dropped.extend(new_keys)
            else:
                counts["commits"] += 1
                applied[a] -= amount
                applied[b] += amount
                inserted.extend(new_keys)

    def transfer(conn, rng):
        a, b = rng.sample(keys, 2)
        if ordered and a > b:
            a, b = b, a
        amount = rng.randint(1, 50) * rng.choice((1, -1))   # either way, so that no account runs dry
        undo = rng.random() < 0.1
        if increment:
            new_keys = ()
            if inserting:
                with lock:
                    counts["next_key"] += 2
                    new_keys = (counts["next_key"] - 1, counts["next_key"])
            return transfer_increment(conn, a, b, amount, undo, new_keys)
        seen = {}
        steps = [("BEGIN", ()), ("SELECT id, val1 FROM t WHERE id = $1" + for_update, (a,)),
                 ("SELECT id, val1 FROM t WHERE id = $1" + for_update, (b,)),
                 ("UPDATE t SET val1 = $1 WHERE id = $2", None), ("SELECT id, val1 FROM t WHERE id = $1", (a,)),
                 ("UPDATE t SET val1 = $1 WHERE id = $2", None), ("ROLLBACK" if undo else "COMMIT", ())]
        for index, (sql, params) in enumerate(steps):
            if index == 3:
                if min(seen[a] - amount, seen[b] + amount) < 0:
                    conn.query("ROLLBACK;")         # the engine takes no negative literal: no overdraft
                    return
                params = (seen[a] - amount, a)
            if index == 5:
                params = (seen[b] + amount, b)
            rows, tags, errors = run(conn, sql, params)
            if errors:
                if not refused(errors):
                    fail("unexpected error in a transfer at %r: %s" % (sql, errors))
                conn.query("ROLLBACK;")
                return
            if index in (1, 2):
                if len(rows) != 1:
                    fail("account %d: %d rows" % (params[0], len(rows)))
                    conn.query("ROLLBACK;")
                    return
                seen[int(rows[0][0])] = int(rows[0][1])
            if index == 4 and (len(rows) != 1 or int(rows[0][1]) != seen[a] - amount):
                fail("account %d read back inside its transaction: %s, written %d" % (a, rows, seen[a] - amount))
            if index in (3, 5) and tags != ["UPDATE 1"]:
                fail("UPDATE answered %s" % tags)
        with lock:
            if undo:
                counts["rollbacks"] += 1
            else:
                counts["commits"] += 1
                applied[a] -= amount
                applied[b] += amount

    def scan(conn):
        rows, tags, errors = conn.query("BEGIN;")
        first = conn.query("SELECT COUNT(*), SUM(val1) FROM t;")
        second = conn.query("SELECT COUNT(*), SUM(val1) FROM t;")
        conn.query("COMMIT;")
        if first[2] or second[2]:
            if not refused(first[2] + second[2]):
                fail("unexpected error in a scan: %s" % (first[2] + second[2]))
            return
        if int(first[0][0][1]) != total or int(second[0][0][1]) != total:
            fail("sum inside a transaction %s / %s, expected %d" % (first[0], second[0], total))
        with lock:
            counts["scans"] += 1

    def worker(number):
        rng = random.Random(1000 + number)
        try:
            conn = Conn(host, port)
            while time.time() < stop_at:
                if number % 4 == 3:
                    rows, tags, errors = conn.query("SELECT COUNT(*), SUM(val1) FROM t;")
                    if errors or int(rows[0][1]) != total:
                        fail("reader saw sum %s (errors %s), expected %d" % (rows, errors, total))
                    with lock:
                        counts["sums"] += 1
                elif rng.random() < 0.03:
                    scan(conn)
                else:
                    transfer(conn, rng)
            conn.close()
        except Exception as exc:  # a lost connection is a failure of the check
            fail("thread %d: %r" % (number, exc))

    pool = [threading.Thread(target=worker, args=(n,)) for n in range(threads)]
    began = time.time()
    for thread in pool:
        thread.start()
    for thread in pool:
        thread.join()
    took = time.time() - began

    final = Conn(host, port)
    for key in keys:
        rows, tags, errors = final.query("SELECT id, val1 FROM t WHERE id = %d;" % key)
        want = start_value + applied[key]
        if errors or len(rows) != 1 or int(rows[0][1]) != want:
            fail("account %d ends at %s, the acknowledged transfers give %d" % (key, rows, want))
    rows, tags, errors = final.query("SELECT COUNT(*), SUM(val1) FROM t;")
    if errors or int(rows[0][1]) != total:
        fail("final sum %s, expected %d" % (rows, total))
    if inserting:
        if not errors and int(rows[0][0]) != first_count + len(inserted):
            fail("final count %s, expected %d + %d inserted" % (rows[0][0], first_count, len(inserted)))
        for key in inserted:
            got = final.query("SELECT id, val1 FROM t WHERE id = %d;" % key)[0]
            if len(got) != 1:
                fail("committed insert of %d: %d rows" % (key, len(got)))
        for key in dropped:
            got = final.query("SELECT id FROM t WHERE id = %d;" % key)[0]
            if got:
                fail("insert of %d was rolled back or refused, but the row is there" % key)
    final.close()
    print("transfers committed %d | rolled back %d | deadlocks %d | serialization failures %d | lock timeouts %d | "
          "sums read %d | scans in a transaction %d | %.1f commits/s | failures %d | %.1f s" % (
              counts["commits"], counts["rollbacks"], counts["deadlocks"], counts["serialization"],
              counts["lock_timeouts"], counts["sums"], counts["scans"], counts["commits"] / max(took, 0.001),
              len(failures), took))
    if inserting:
        print("rows inserted %d | not kept (rolled back or refused) %d" % (len(inserted), len(dropped)))
    for text in failures:
        print("FAILED: " + text)
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
