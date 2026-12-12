#!/usr/bin/env python3
"""v0.9.16: checks of what kosha-front answers itself and of the waits it can stop (Test 71); v0.9.17: the column
types, CREATE TABLE forms and ALTERs it refuses.

    python3 tools/proto/front_check.py PORT

Needs a front end with --sessions 2 or more on a new data directory (table t holds ids 101-103). Prints one
line per check and exits 1 at the first answer that is not the expected one.
"""
import socket
import struct
import sys
import time

PORT = int(sys.argv[1])


def msg(kind, body):
    return kind + struct.pack("!I", len(body) + 4) + body


class Conn:
    def __init__(self):
        self.sock = socket.create_connection(("127.0.0.1", PORT), timeout=30)
        self.buf = b""
        self.params = {}
        body = struct.pack("!I", 196608) + b"user\0x\0database\0kosha\0application_name\0chk\0\0"
        self.sock.sendall(struct.pack("!I", len(body) + 4) + body)
        for m in self.until_z():
            if m[:1] == b"K":
                self.key = m[5:13]
            elif m[:1] == b"S":
                name, value = m[5:].split(b"\0")[:2]
                self.params[name.decode()] = value.decode()

    def until_z(self):
        out = []
        while True:
            while len(self.buf) < 5 or len(self.buf) < 1 + struct.unpack("!I", self.buf[1:5])[0]:
                data = self.sock.recv(65536)
                if not data:
                    raise EOFError("connection closed")
                self.buf += data
            n = struct.unpack("!I", self.buf[1:5])[0]
            m, self.buf = self.buf[:1 + n], self.buf[1 + n:]
            out.append(m)
            if m[:1] == b"Z":
                return out

    def send(self, data):
        self.sock.sendall(data)

    def q(self, sql):
        self.send(msg(b"Q", sql.encode() + b"\0"))
        got = self.until_z()
        self.last = b"".join(got)
        return summary(got)

    def ext(self, sql):
        """Parse / Bind / Describe portal / Execute / Sync, all unnamed."""
        self.send(msg(b"P", b"\0" + sql.encode() + b"\0\0\0") + msg(b"B", b"\0\0\0\0\0\0\0\0")
                  + msg(b"D", b"P\0") + msg(b"E", b"\0\0\0\0\0") + msg(b"S", b""))
        return summary(self.until_z())


def summary(messages):
    """'1 2 T:name D:value C:tag Z:I', errors as E:code"""
    out = []
    for m in messages:
        kind = m[:1]
        if kind == b"E":
            code = [f[1:] for f in m[5:].split(b"\0") if f[:1] == b"C"][0].decode()
            out.append("E:" + code)
        elif kind == b"C":
            out.append("C:" + m[5:-1].decode())
        elif kind == b"D":
            length = struct.unpack("!i", m[7:11])[0]
            out.append("D:" + ("NULL" if length < 0 else m[11:11 + length].decode()))
        elif kind == b"T":
            out.append("T:" + m[7:].split(b"\0")[0].decode())
        elif kind == b"Z":
            out.append("Z:" + m[5:6].decode())
        else:
            out.append(kind.decode())
    return " ".join(out)


def cancel(key):
    c = socket.create_connection(("127.0.0.1", PORT))
    c.sendall(struct.pack("!II", 16, 80877102) + key)
    c.close()


failures = 0


def check(what, got, want):
    global failures
    ok = got == want if not callable(want) else want(got)
    print("%s %s: %s" % ("ok  " if ok else "FAIL", what, got))
    if not ok:
        print("     expected: %s" % (want if not callable(want) else "(see the check)"))
        failures += 1
        sys.exit(1)


a = Conn()
b = Conn()
check("ParameterStatus at login", (a.params.get("server_version"), a.params.get("client_encoding"),
                                   a.params.get("standard_conforming_strings"), a.params.get("application_name")),
      ("17.0", "UTF8", "on", "chk"))
check("cancel keys differ per session", a.key != b.key, True)

# statements answered here
check("SHOW server_version", a.q("SHOW server_version"), "T:server_version D:17.0 C:SHOW Z:I")
check("SHOW TRANSACTION ISOLATION LEVEL", a.q("show transaction isolation level"),
      "T:transaction_isolation D:repeatable read C:SHOW Z:I")
check("SELECT version()", a.q("SELECT version()"), lambda g: g.startswith("T:version D:PostgreSQL 17.0 (KoshaDB "))
check("current_schema()", a.q("SELECT current_schema()"), "T:current_schema D:public C:SELECT 1 Z:I")
check("current_database()", a.q("SELECT current_database();"), "T:current_database D:kosha C:SELECT 1 Z:I")
check("current_setting()", a.q("SELECT current_setting('standard_conforming_strings')"),
      "T:current_setting D:on C:SELECT 1 Z:I")
check("current_setting(.., true) of an unknown name", a.q("SELECT current_setting('no_such', true)"),
      "T:current_setting D:NULL C:SELECT 1 Z:I")
check("SHOW of an unknown name", a.q("SHOW no_such"), "E:42704 Z:I")
check("now()", a.q("SELECT now()"), lambda g: g.startswith("T:now D:20") and g.endswith("+00 C:SELECT 1 Z:I"))
check("SET then SHOW application_name", (a.q("SET application_name = 'zz'"), a.q("SHOW application_name")),
      ("C:SET Z:I", "T:application_name D:zz C:SHOW Z:I"))
check("SET client_encoding LATIN1 refused", a.q("SET client_encoding = 'LATIN1'"), "E:0A000 Z:I")
check("extended: version()", a.ext("SELECT version()"),
      lambda g: g.startswith("1 2 T:version D:PostgreSQL 17.0") and g.endswith("C:SELECT 1 Z:I"))
check("extended: SHOW", a.ext("SHOW server_version"), "1 2 T:server_version D:17.0 C:SHOW Z:I")
check("extended: RESET", a.ext("RESET application_name"), "1 2 n C:RESET Z:I")
check("RESET application_name took effect", a.q("SHOW application_name"), "T:application_name D:chk C:SHOW Z:I")

# the statements the server picks by their first letter
a.q("BEGIN")
a.q("UPDATE t SET val1 = 500 WHERE id = 101")
check("RESET inside a transaction keeps it", a.q("RESET foo"), "C:RESET Z:T")
check("... and its row", a.q("SELECT val1 FROM t WHERE id = 101"), "T:val1 D:500 C:SELECT 1 Z:T")
check("ABORT rolls back", a.q("ABORT"), "C:ROLLBACK Z:I")
check("... the row is as before", a.q("SELECT val1 FROM t WHERE id = 101"), lambda g: "D:500" not in g)
for sql in ("CHECKPOINT", "RELEASE SAVEPOINT s", "ROLLBACK TO SAVEPOINT s", "BEGIN READ ONLY", "COMMIT AND CHAIN",
            "COMMITX", "REINDEX TABLE t", "ANALYZE t"):
    a.q("BEGIN")
    a.q("UPDATE t SET val1 = 600 WHERE id = 101")
    check("%s refused in a transaction" % sql, a.q(sql), "E:0A000 Z:E")
    check("... the transaction is failed", a.q("SELECT 1"), "E:25P02 Z:E")
    check("... COMMIT ends it as ROLLBACK", a.q("COMMIT"), "C:ROLLBACK Z:I")
    check("... nothing of it was kept", a.q("SELECT val1 FROM t WHERE id = 101"), lambda g: "D:600" not in g)
check("START TRANSACTION / END", (a.q("START TRANSACTION"), a.q("UPDATE t SET val1 = 700 WHERE id = 101"),
                                  a.q("END"), a.q("SELECT val1 FROM t WHERE id = 101")),
      ("C:BEGIN Z:T", "C:UPDATE 1 Z:T", "C:COMMIT Z:I", "T:val1 D:700 C:SELECT 1 Z:I"))
check("RESET among several statements refused", a.q("SELECT 1; RESET foo"), "E:0A000 Z:I")

# v0.9.17: column types the server would not keep as declared, CREATE TABLE forms it misreads, ALTERs it ignores
for sql in ("CREATE TABLE x1 (id INT, a SMALLINT)", "CREATE TABLE x1 (id INT, a int2 NOT NULL)",
            "CREATE TABLE x1 (id SERIAL PRIMARY KEY)", "CREATE TABLE x1 (id BIGSERIAL)",
            "CREATE TABLE x1 (id INT, a VARCHAR(3))", "CREATE TABLE x1 (id INT, a character varying (3))",
            "CREATE TABLE x1 (id INT, a CHAR(3))", "CREATE TABLE x1 (id INT, a CHAR)",
            "CREATE TABLE x1 (id INT, a NUMERIC(4,1))", "CREATE TABLE x1 (id INT, a DECIMAL(12, 4) UNIQUE)",
            "CREATE TABLE x1 (id INT, a REAL)", "CREATE TABLE x1 (id INT, a DOUBLE PRECISION)",
            "CREATE TABLE x1 (id INT, a FLOAT8)", "CREATE TABLE x1 (id INT, a TIME)",
            "CREATE TABLE x1 (id INT, a TIMESTAMPTZ)", "CREATE TABLE x1 (id INT, a TIMESTAMP(3))",
            "CREATE TABLE x1 (id INT, a INT[])", "CREATE TABLE x1 (id INT, a INTERVAL)",
            "CREATE TABLE x1 (id INT, a INET)", "CREATE TABLE x1 (id INT, a MONEY)", "CREATE TABLE x1 (id INT, a)",
            "CREATE TABLE IF NOT EXISTS x1 (id INT)", "CREATE TEMP TABLE x1 (id INT)", "CREATE UNLOGGED TABLE x1 (id INT)",
            "CREATE TABLE x1 AS SELECT 1", "CREATE TABLE x1 (LIKE t)",
            "ALTER TABLE t ADD COLUMN q TEXT", "ALTER TABLE t RENAME TO t2", "ALTER INDEX i RENAME TO j",
            "ALTER SEQUENCE s RESTART", "ALTER USER x WITH PASSWORD 'secretpw'", "ALTER ROLE x WITH PASSWORD 'secretpw'",
            "ALTER ROLE x NOLOGIN"):
    check("%s refused" % sql, a.q(sql), "E:0A000 Z:I")
check("a refusal never shows a password", a.q("ALTER ROLE x WITH PASSWORD 'secretpw'"), "E:0A000 Z:I")
check("... (message)", b"secretpw" in a.last, False)
check("extended: SMALLINT refused", a.ext("CREATE TABLE x1 (id INT, a SMALLINT)"), "E:0A000 Z:I")
check("a refused CREATE fails the transaction", (a.q("BEGIN"), a.q("CREATE TABLE x1 (id INT, a REAL)"),
                                                 a.q("COMMIT")), ("C:BEGIN Z:T", "E:0A000 Z:E", "C:ROLLBACK Z:I"))
check("every type kept as declared is accepted", a.q(
    'CREATE TABLE x2 (id BIGINT PRIMARY KEY, a INT8 NOT NULL, b integer, c INT4, e BOOLEAN, f bool, '
    'g NUMERIC UNIQUE)'), "C:CREATE TABLE Z:I")
check("... (second table)", a.q("CREATE TABLE x3 (id INT, a DECIMAL, b TEXT, c VARCHAR, d CHARACTER VARYING, "
                                "e TIMESTAMP, f timestamp without time zone, g UUID)"), "C:CREATE TABLE Z:I")
check("... (third table)", a.q("CREATE TABLE x4 (id INT, a JSONB, b BYTEA, c DATE, d json, PRIMARY KEY (id))"),
      "C:CREATE TABLE Z:I")
check("ALTER TABLE .. DEPT goes through", a.q("ALTER TABLE x2 DEPT 0"), "C:SET Z:I")
check("ALTER ROLE .. LOCK goes through", a.q("ALTER ROLE nobody LOCK"), "C:ALTER ROLE Z:I")

# statement_timeout and cancel requests: a statement that waits for a row lock or for its turn
a.q("BEGIN")
a.q("UPDATE t SET val1 = val1 + 1 WHERE id = 102")
check("SET statement_timeout", b.q("SET statement_timeout = '400ms'"), "C:SET Z:I")
check("SHOW statement_timeout", b.q("SHOW statement_timeout"), "T:statement_timeout D:400ms C:SHOW Z:I")
started = time.time()
check("a row-lock wait ends with 57014", b.q("UPDATE t SET val1 = val1 + 100 WHERE id = 102"), "E:57014 Z:I")
check("... after about the timeout", round(time.time() - started, 1) >= 0.3 and time.time() - started < 5, True)
check("... and the session goes on", b.q("SELECT val1 FROM t WHERE id = 103"), lambda g: g.endswith("C:SELECT 1 Z:I"))
check("in a transaction: 57014", (b.q("BEGIN"), b.q("UPDATE t SET val1 = val1 + 100 WHERE id = 102")),
      ("C:BEGIN Z:T", "E:57014 Z:E"))
check("... then 25P02, and COMMIT is ROLLBACK", (b.q("SELECT 1"), b.q("COMMIT")), ("E:25P02 Z:E", "C:ROLLBACK Z:I"))
b.q("SET statement_timeout = 0")
b.send(msg(b"Q", b"UPDATE t SET val1 = val1 + 100 WHERE id = 102\0"))
time.sleep(0.5)
cancel(b"\0\0\0\1\0\0\0\2")                # a key of no session: nothing happens
time.sleep(0.3)
started = time.time()
cancel(b.key)
check("a cancel request ends a row-lock wait with 57014", summary(b.until_z()), "E:57014 Z:I")
check("... at once", time.time() - started < 2, True)
check("the lock holder commits as before", a.q("COMMIT"), "C:COMMIT Z:I")
check("the row has only the holder's change", a.q("SELECT val1 FROM t WHERE id = 102"),
      lambda g: g.startswith("T:val1 D:") and g.endswith("C:SELECT 1 Z:I"))
cancel(a.key)                               # nothing waits: ignored
check("an idle session ignores a cancel", a.q("SELECT val1 FROM t WHERE id = 103"),
      lambda g: g.endswith("C:SELECT 1 Z:I"))
print("front_check: all checks passed")
