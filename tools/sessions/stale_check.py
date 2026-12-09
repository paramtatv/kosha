#!/usr/bin/env python3
"""Stale-read check for several KoshaDB sessions (kosha-front --sessions).

Each of N threads keeps its own connection and its own keys in table t. A thread writes an increasing
value to one of its keys (UPDATE, or one transaction with two UPDATEs, or INSERT for a new key) and
reads keys of the other threads in between. Two things must hold for every read:

  * it returns at least the value whose write had been ACKNOWLEDGED to its writer before the read was
    sent (a session must never answer from data another session has since replaced), and
  * it never returns a value above the newest one the writer has SENT (nothing is invented), and a row
    that was acknowledged as inserted is found.

Usage: stale_check.py HOST PORT THREADS SECONDS [KEYS_PER_THREAD] [BASE_KEY] [extended]
Prints one summary line; exit status 1 when a check failed. Standard library only.
"""
import socket
import struct
import sys
import threading
import time


class Conn:
    def __init__(self, host, port, user=b"x"):
        self.sock = socket.create_connection((host, port), timeout=60)
        body = struct.pack("!I", 196608) + b"user\0" + user + b"\0database\0kosha\0\0"
        self.sock.sendall(struct.pack("!I", len(body) + 4) + body)
        self.buf = b""
        self.read_until_ready()

    def message(self):
        while len(self.buf) < 5:
            part = self.sock.recv(65536)
            if not part:
                raise ConnectionError("server closed the connection")
            self.buf += part
        length = struct.unpack("!I", self.buf[1:5])[0]
        while len(self.buf) < 1 + length:
            part = self.sock.recv(65536)
            if not part:
                raise ConnectionError("server closed the connection")
            self.buf += part
        kind, body = self.buf[:1], self.buf[5:1 + length]
        self.buf = self.buf[1 + length:]
        return kind, body

    def read_until_ready(self):
        """-> (rows, tags, errors) up to ReadyForQuery"""
        rows, tags, errors = [], [], []
        while True:
            kind, body = self.message()
            if kind == b"D":
                count = struct.unpack("!H", body[:2])[0]
                at = 2
                row = []
                for _ in range(count):
                    size = struct.unpack("!i", body[at:at + 4])[0]
                    at += 4
                    if size < 0:
                        row.append(None)
                    else:
                        row.append(body[at:at + size].decode("utf-8", "replace"))
                        at += size
                rows.append(row)
            elif kind == b"C":
                tags.append(body.rstrip(b"\0").decode())
            elif kind == b"E":
                errors.append(body.replace(b"\0", b" ").decode("utf-8", "replace"))
            elif kind == b"Z":
                return rows, tags, errors

    def query(self, sql):
        data = sql.encode() + b"\0"
        self.sock.sendall(b"Q" + struct.pack("!I", len(data) + 4) + data)
        return self.read_until_ready()

    def extended(self, sql, params):
        """Parse/Bind/Describe/Execute/Sync with text parameters, unnamed statement and portal."""
        q = sql.encode() + b"\0"
        parse = b"\0" + q + struct.pack("!H", 0)
        bind = b"\0\0" + struct.pack("!H", 0) + struct.pack("!H", len(params))
        for value in params:
            text = str(value).encode()
            bind += struct.pack("!i", len(text)) + text
        bind += struct.pack("!H", 0)
        out = b"P" + struct.pack("!I", len(parse) + 4) + parse
        out += b"B" + struct.pack("!I", len(bind) + 4) + bind
        out += b"D" + struct.pack("!I", 6) + b"P\0"
        out += b"E" + struct.pack("!I", 9) + b"\0" + struct.pack("!I", 0)
        out += b"S" + struct.pack("!I", 4)
        self.sock.sendall(out)
        return self.read_until_ready()

    def close(self):
        try:
            self.sock.sendall(b"X" + struct.pack("!I", 4))
            self.sock.close()
        except OSError:
            pass


def main():
    host, port, threads, seconds = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), float(sys.argv[4])
    keys_each = int(sys.argv[5]) if len(sys.argv) > 5 else 4
    base = int(sys.argv[6]) if len(sys.argv) > 6 else 500000
    use_extended = len(sys.argv) > 7 and sys.argv[7] == "extended"
    lock = threading.Lock()
    acked = {}                 # key -> newest value whose write was acknowledged
    sent = {}                  # key -> newest value sent
    failures = []
    counts = {"reads": 0, "writes": 0, "txns": 0, "inserts": 0}
    stop_at = [time.time() + 600.0]
    began = [time.time()]

    def go():
        # every thread has connected and inserted its keys: the clock starts now
        began[0] = time.time()
        stop_at[0] = began[0] + seconds

    ready = threading.Barrier(threads, action=go)

    def key_of(thread, slot):
        return base + thread * 1000 + slot

    def worker(me):
        try:
            conn = Conn(host, port)
        except Exception as exc:                      # noqa: BLE001
            with lock:
                failures.append("thread %d could not connect: %s" % (me, exc))
            ready.abort()
            return
        try:
            for slot in range(keys_each):
                key = key_of(me, slot)
                with lock:
                    sent[key] = 1
                _, tags, errors = conn.query("INSERT INTO t VALUES (%d, 1, %d);" % (key, me))
                if errors or tags != ["INSERT 0 1"]:
                    raise RuntimeError("insert of %d: %s %s" % (key, tags, errors))
                with lock:
                    acked[key] = 1
                    counts["inserts"] += 1
            ready.wait(timeout=120)
            step = 0
            value = 1
            extra = keys_each
            while time.time() < stop_at[0]:
                step += 1
                slot = step % keys_each
                key = key_of(me, slot)
                if step % 3 == 0:
                    # read a key of another thread
                    other = (me + 1 + step // 3) % threads
                    okey = key_of(other, (step // 3) % keys_each)
                    with lock:
                        low = acked.get(okey, 0)
                    if use_extended:
                        rows, _, errors = conn.extended("SELECT * FROM t WHERE id = $1", [okey])
                    else:
                        rows, _, errors = conn.query("SELECT * FROM t WHERE id = %d;" % okey)
                    with lock:
                        high = sent.get(okey, 0)
                        counts["reads"] += 1
                        if errors:
                            failures.append("read of %d: %s" % (okey, errors))
                        elif low and len(rows) != 1:
                            failures.append("key %d: %d rows, expected 1" % (okey, len(rows)))
                        elif rows:
                            got = int(rows[0][1])
                            if got < low:
                                failures.append("STALE key %d: read %d after %d was acknowledged" % (okey, got, low))
                            if got > high:
                                failures.append("key %d: read %d, newest sent is %d" % (okey, got, high))
                elif step % 7 == 0:
                    # a transaction over two of this thread's keys
                    value += 1
                    key2 = key_of(me, (slot + 1) % keys_each)
                    with lock:
                        sent[key] = value
                        sent[key2] = value
                    errors = []
                    for sql in ("BEGIN;", "UPDATE t SET val1 = %d WHERE id = %d;" % (value, key),
                                "UPDATE t SET val1 = %d WHERE id = %d;" % (value, key2), "COMMIT;"):
                        errors += conn.query(sql)[2]
                    with lock:
                        if errors:
                            failures.append("transaction on %d: %s" % (key, errors))
                        else:
                            acked[key] = value
                            acked[key2] = value
                            counts["txns"] += 1
                elif step % 41 == 0:
                    # a new row: it must be found by the others once acknowledged
                    nkey = key_of(me, extra)
                    extra += 1
                    with lock:
                        sent[nkey] = 5
                    _, tags, errors = conn.query("INSERT INTO t VALUES (%d, 5, %d);" % (nkey, me))
                    with lock:
                        if errors or tags != ["INSERT 0 1"]:
                            failures.append("insert of %d: %s %s" % (nkey, tags, errors))
                        else:
                            acked[nkey] = 5
                            counts["inserts"] += 1
                else:
                    value += 1
                    with lock:
                        sent[key] = value
                    if use_extended:
                        _, tags, errors = conn.extended("UPDATE t SET val1 = $1 WHERE id = $2", [value, key])
                    else:
                        _, tags, errors = conn.query("UPDATE t SET val1 = %d WHERE id = %d;" % (value, key))
                    with lock:
                        if errors or tags != ["UPDATE 1"]:
                            failures.append("update of %d: %s %s" % (key, tags, errors))
                        else:
                            acked[key] = value
                            counts["writes"] += 1
        except threading.BrokenBarrierError:
            pass
        except Exception as exc:                      # noqa: BLE001
            with lock:
                failures.append("thread %d: %s" % (me, exc))
        finally:
            conn.close()

    pool = [threading.Thread(target=worker, args=(i,)) for i in range(threads)]
    for thread in pool:
        thread.start()
    for thread in pool:
        thread.join()
    elapsed = max(time.time() - began[0], 0.001)
    # final state: every key holds its last acknowledged value
    final_bad = 0
    try:
        conn = Conn(host, port)
        for key, value in sorted(acked.items()):
            rows, _, errors = conn.query("SELECT * FROM t WHERE id = %d;" % key)
            if errors or len(rows) != 1 or int(rows[0][1]) != value:
                final_bad += 1
        conn.close()
    except Exception as exc:                          # noqa: BLE001
        failures.append("final check: %s" % exc)
    if final_bad:
        failures.append("%d keys do not hold their last acknowledged value" % final_bad)
    total = counts["reads"] + counts["writes"] + counts["txns"]
    print("threads %d | reads %d | updates %d | transactions %d | inserts %d | keys %d | failures %d | %.1f requests/s" % (
        threads, counts["reads"], counts["writes"], counts["txns"], counts["inserts"], len(acked), len(failures),
        total / elapsed))
    for line in failures[:10]:
        print("  " + line)
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
