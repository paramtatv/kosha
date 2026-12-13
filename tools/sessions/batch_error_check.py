#!/usr/bin/env python3
"""A prepared statement the server did not prepare must never decide a request's turn (kosha-front --sessions).

v0.9.26: kosha-front classifies a Bind by the statement its name was last Parsed as. The server skips every
message after an error up to the Sync, a Parse too, so the name keeps what it named before. Before v0.9.26
the front end noted such a Parse anyway, so a Bind of an UPDATE could be taken for a SELECT and run in a
shared turn, and the other sessions were not brought up to date: they read the old value.

Session A prepares s as an UPDATE of a row, then runs a batch in which s is re-Parsed as a SELECT after an
error, then Binds and Executes s. Session B, which read the row before, must read the new value. Cases:
  1. the error batch in autocommit;
  2. the error batch inside a transaction that holds the turn alone (its messages go straight through);
  3. s prepared as a SELECT, then a batch with a Bind whose key is NULL (the server refuses it) and a Parse
     of s as the UPDATE, which the server skips: the Bind of s that follows reads, and the row keeps its
     value. (Every key the front end cannot read, the server refuses too: NULL, not an integer, binary.)

Usage: batch_error_check.py HOST PORT
Prints one line; exit status 1 when a check failed. Standard library only.
"""
import os
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from stale_check import Conn  # noqa: E402


def msg(kind, body):
    return kind + struct.pack("!I", len(body) + 4) + body


def parse(name, sql):
    return msg(b"P", name + b"\0" + sql.encode() + b"\0" + struct.pack("!H", 0))


def bind(name, params):
    body = b"\0" + name + b"\0" + struct.pack("!H", 0) + struct.pack("!H", len(params))
    for value in params:
        if value is None:
            body += struct.pack("!i", -1)
        else:
            text = str(value).encode()
            body += struct.pack("!i", len(text)) + text
    return msg(b"B", body + struct.pack("!H", 0))


EXECUTE = msg(b"E", b"\0" + struct.pack("!I", 0))
SYNC = msg(b"S", b"")


def send(conn, data):
    conn.sock.sendall(data)
    return conn.read_until_ready()


def main():
    host, port = sys.argv[1], int(sys.argv[2])
    failures = []
    b = Conn(host, port)

    def read(conn, key):
        rows, _tags, _errors = conn.query("SELECT val1 FROM t WHERE id = %d" % key)
        return rows[0][0] if rows and rows[0] else None

    def check(case, key, value, a):
        for who, conn in (("A", a), ("B", b)):
            got = read(conn, key)
            if got != str(value):
                failures.append("case %d: %s read %s, wanted %s" % (case, who, got, value))

    update = "UPDATE t SET val1 = $1 WHERE id = %d"
    select = "SELECT val1 FROM t WHERE id = $1"
    bad = [parse(b"bad", "SELECT * FROM nosuchtable"), bind(b"bad", []), EXECUTE]

    # 1. autocommit
    read(b, 101)
    a = Conn(host, port)
    send(a, parse(b"s", update % 101) + SYNC)
    _rows, _tags, errors = send(a, b"".join(bad) + parse(b"s", select) + SYNC)
    if not errors:
        failures.append("case 1: the batch drew no error")
    send(a, bind(b"s", [5551]) + EXECUTE + SYNC)
    check(1, 101, 5551, a)
    a.close()

    # 2. inside a transaction that holds the turn alone, then ROLLBACK
    read(b, 102)
    a = Conn(host, port)
    send(a, parse(b"s", update % 102) + SYNC)
    a.query("BEGIN")
    a.query("UPDATE t SET val2 = val2")         # not one row: the transaction runs alone
    send(a, b"".join(bad) + parse(b"s", select) + SYNC)
    a.query("ROLLBACK")
    send(a, bind(b"s", [5552]) + EXECUTE + SYNC)
    check(2, 102, 5552, a)
    a.close()

    # 3. a Bind with a NULL key before the Parse of the UPDATE
    before = read(b, 103)
    a = Conn(host, port)
    send(a, parse(b"s", select) + SYNC)
    _rows, _tags, errors = send(a, parse(b"g", select) + bind(b"g", [None]) + EXECUTE
                                + parse(b"s", update % 103) + SYNC)
    if not errors:
        failures.append("case 3: the batch drew no error")
    _rows, tags, _errors = send(a, bind(b"s", [5553]) + EXECUTE + SYNC)
    if tags[:1] != ["SELECT 0"]:               # s is still the SELECT, and row 5553 does not exist
        failures.append("case 3: the Bind of s answered %s, wanted SELECT 0" % tags)
    check(3, 103, before, a)
    a.close()

    b.close()
    print("batch_error_check | cases 3 | failures %d |%s" % (len(failures), "".join(" " + f + ";" for f in failures)))
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
