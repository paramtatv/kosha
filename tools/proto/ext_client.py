#!/usr/bin/env python3
"""Raw PostgreSQL wire client for the extended-protocol tests (tests/groups/proto.sh).

usage: ext_client.py HOST PORT SCRIPT [USER]

SCRIPT is a text file, one step per line (blank lines and lines starting with # are skipped):
  Q <sql>            Simple Query, read to ReadyForQuery
  X <json>           Parse + Bind + Execute of the unnamed statement, NO Sync.  <json> is
                     ["sql", p1, p2, ...]; a parameter is a string, null, or {"bin": "<hex>"}
                     (sent in binary format)
  S                  Sync, read to ReadyForQuery
  W <seconds>        send nothing for that long
  SHOWDESC           from here on print every RowDescription as  desc col|col
  XS <json>          X followed by S
  XD, XDS <json>     as X and XS, with a Describe (portal) between Bind and Execute, as psql \\bind sends it
  XT, XTS <json>     as X and XS, with a Describe (statement) between Parse and Bind, as drivers send it
                     In all of these the first element may also be a list ["sql", oid1, oid2, ...]: the
                     parameter type OIDs sent in Parse (default: none, i.e. all unspecified)
  PARSE <json>       Parse only: ["name", "sql", oid1, ...]
  BIND <json>        Bind only: ["portal", "statement", p1, p2, ...] (parameters as for X)
  DESC S|P <name>    Describe of a statement or portal (name may be empty)
  EXEC <name>        Execute of a portal (name may be empty)
  SHOWALL            as SHOWDESC, and also print NoData as  nodata  and ParameterDescription as  params n
                     (then the type OIDs: params 2 25,23)
The answers are printed one per line:  row a|b   tag INSERT 0 1   err 23505 text   ready I   empty
`closed` = the server closed the connection (the answers of the start-up are printed only then).
ParseComplete, BindComplete, NoData, ParameterStatus and the like are not printed.
"""
import json
import time
import socket
import struct
import sys


def msg(kind, body):
    return kind + struct.pack("!I", len(body) + 4) + body


def cstr(s):
    return (s if isinstance(s, bytes) else s.encode()) + b"\0"


class Conn:
    def __init__(self, host, port, user):
        self.s = socket.create_connection((host, port), timeout=120)
        body = struct.pack("!I", 196608) + cstr("user") + cstr(user) + cstr("database") + cstr("kosha") + b"\0"
        self.s.sendall(struct.pack("!I", len(body) + 4) + body)
        self.buf = b""
        self.closed = False
        self.show_desc = False
        self.show_all = False
        self.first = self.read_ready()

    def recv_msg(self):
        while len(self.buf) < 5 or len(self.buf) < 1 + struct.unpack("!I", self.buf[1:5])[0]:
            d = self.s.recv(65536)
            if not d:
                raise EOFError("server closed the connection")
            self.buf += d
        n = struct.unpack("!I", self.buf[1:5])[0]
        kind, body = self.buf[:1], self.buf[5:1 + n]
        self.buf = self.buf[1 + n:]
        return kind, body

    def read_ready(self):
        out = []
        while True:
            try:
                kind, body = self.recv_msg()
            except EOFError:
                out.append("closed")
                self.closed = True
                return out
            if kind == b"D":
                n = struct.unpack("!H", body[:2])[0]
                at, cols = 2, []
                for _ in range(n):
                    ln = struct.unpack("!i", body[at:at + 4])[0]
                    at += 4
                    if ln < 0:
                        cols.append("NULL")
                    else:
                        cols.append(body[at:at + ln].decode("utf-8", "backslashreplace"))
                        at += ln
                out.append("row " + "|".join(cols))
            elif kind == b"T" and self.show_desc:
                n = struct.unpack("!H", body[:2])[0]
                at, names = 2, []
                for _ in range(n):
                    end = body.index(b"\0", at)
                    names.append(body[at:end].decode())
                    at = end + 19
                out.append("desc " + "|".join(names))
            elif kind == b"n" and self.show_all:
                out.append("nodata")
            elif kind == b"t" and self.show_all:
                n = struct.unpack("!H", body[:2])[0]
                oids = struct.unpack("!%dI" % n, body[2:2 + 4 * n])
                out.append("params %d" % n + ("" if n == 0 else " " + ",".join(str(o) for o in oids)))
            elif kind == b"C":
                out.append("tag " + body[:-1].decode())
            elif kind == b"I":
                out.append("empty")
            elif kind == b"E":
                f = {}
                for part in body.split(b"\0"):
                    if part:
                        f[chr(part[0])] = part[1:].decode("utf-8", "backslashreplace")
                out.append("err %s %s" % (f.get("C", "?"), f.get("M", "")))
            elif kind == b"Z":
                out.append("ready " + body.decode())
                return out


def bind_values(params):
    fmts, vals = [], b""
    for p in params:
        if p is None:
            fmts.append(0)
            vals += struct.pack("!i", -1)
        elif isinstance(p, dict):
            raw = bytes.fromhex(p["bin"])
            fmts.append(1)
            vals += struct.pack("!i", len(raw)) + raw
        else:
            raw = p.encode("utf-8", "surrogateescape")
            fmts.append(0)
            vals += struct.pack("!i", len(raw)) + raw
    return fmts, vals


def parse_msg(name, sql, oids):
    return msg(b"P", cstr(name) + cstr(sql) + struct.pack("!H", len(oids)) + b"".join(struct.pack("!I", o) for o in oids))


def bind_msg(portal, stmt, params):
    fmts, vals = bind_values(params)
    bind = cstr(portal) + cstr(stmt) + struct.pack("!H", len(fmts))
    for f in fmts:
        bind += struct.pack("!H", f)
    bind += struct.pack("!H", len(params)) + vals + struct.pack("!H", 0)
    return msg(b"B", bind)


def extended(conn, spec, describe=False, describe_stmt=False):
    sql, params = spec[0], spec[1:]
    oids = []
    if isinstance(sql, list):
        sql, oids = sql[0], sql[1:]
    out = parse_msg("", sql, oids)
    if describe_stmt:
        out += msg(b"D", b"S" + cstr(""))
    out += bind_msg("", "", params)
    if describe:
        out += msg(b"D", b"P" + cstr(""))
    out += msg(b"E", cstr("") + struct.pack("!I", 0))
    conn.s.sendall(out)


def main():
    host, port, script = sys.argv[1], int(sys.argv[2]), sys.argv[3]
    user = sys.argv[4] if len(sys.argv) > 4 else "x"
    conn = Conn(host, port, user)
    if conn.closed:
        print("\n".join(conn.first))
        return
    for line in open(script, encoding="utf-8"):
        line = line.rstrip("\n")
        if not line.strip() or line.startswith("#"):
            continue
        op, _, rest = line.partition(" ")
        if op == "Q":
            conn.s.sendall(msg(b"Q", cstr(rest)))
            print("\n".join(conn.read_ready()))
        elif op in ("X", "XS", "XD", "XDS", "XT", "XTS"):
            extended(conn, json.loads(rest), "D" in op, "T" in op)
            if op.endswith("S"):
                conn.s.sendall(msg(b"S", b""))
                print("\n".join(conn.read_ready()))
        elif op == "SHOWDESC":
            conn.show_desc = True
        elif op == "SHOWALL":
            conn.show_desc = conn.show_all = True
        elif op == "PARSE":
            spec = json.loads(rest)
            conn.s.sendall(parse_msg(spec[0], spec[1], spec[2:]))
        elif op == "BIND":
            spec = json.loads(rest)
            conn.s.sendall(bind_msg(spec[0], spec[1], spec[2:]))
        elif op == "DESC":
            kind, _, name = rest.partition(" ")
            conn.s.sendall(msg(b"D", kind.encode() + cstr(name)))
        elif op == "EXEC":
            conn.s.sendall(msg(b"E", cstr(rest) + struct.pack("!I", 0)))
        elif op == "W":
            time.sleep(float(rest))
        elif op == "S":
            conn.s.sendall(msg(b"S", b""))
            print("\n".join(conn.read_ready()))
        else:
            raise SystemExit("unknown step: " + line)
        sys.stdout.flush()
        if conn.closed:
            return
    conn.s.sendall(msg(b"X", b""))
    conn.s.close()


if __name__ == "__main__":
    main()
