#!/usr/bin/env python3
"""Checks that a client cannot use the private messages kosha-front and a server process exchange.

usage: private_messages.py front  HOST PORT    the address of kosha-front (--sessions or queueing)
       private_messages.py direct HOST PORT    the address of one server process (no front end)

front:  a client that sends message type 'r' or 'k' is disconnected with SQLSTATE 08P01.
direct: 'r' without the number from `.turn` changes nothing (no 'w' report reaches the client after a
        write), and a 'k' that claims another session inserted a row does not put that row in the table.
Works against a data directory without roles (no password). Prints one line; exit status 0 = as expected.
"""
import socket
import struct
import sys


def short_word(value):
    raw = value.to_bytes(8, "big").lstrip(b"\0")
    return bytes([len(raw)]) + raw


class Client:
    def __init__(self, host, port):
        self.sock = socket.create_connection((host, port), timeout=20)
        body = struct.pack("!I", 196608) + b"user\0x\0database\0kosha\0\0"
        self.sock.sendall(struct.pack("!I", 4 + len(body)) + body)
        self.buf = b""
        self.until_ready()

    def message(self):
        while True:
            if len(self.buf) >= 5:
                length = struct.unpack("!I", self.buf[1:5])[0]
                if len(self.buf) >= 1 + length:
                    out = self.buf[:1 + length]
                    self.buf = self.buf[1 + length:]
                    return out
            data = self.sock.recv(65536)
            if not data:
                return None
            self.buf += data

    def until_ready(self):
        """Messages up to and including ReadyForQuery (or up to the end of the connection)."""
        seen = []
        while True:
            message = self.message()
            if message is None:
                return seen
            seen.append(message)
            if message[:1] == b"Z":
                return seen

    def query(self, sql):
        body = sql.encode() + b"\0"
        self.sock.sendall(b"Q" + struct.pack("!I", 4 + len(body)) + body)
        return self.until_ready()


def first_value(messages):
    for message in messages:
        if message[:1] == b"D":
            length = struct.unpack("!i", message[7:11])[0]
            return message[11:11 + length].decode()
    return None


def main():
    mode, host, port = sys.argv[1], sys.argv[2], int(sys.argv[3])
    if mode == "front":
        for kind, body in ((b"r", struct.pack("!QQQ", 256 | 1024, 0, 0)), (b"k", short_word(0))):
            client = Client(host, port)
            client.sock.sendall(kind + struct.pack("!I", 4 + len(body)) + body)
            answer = client.until_ready()
            refused = any(m[:1] == b"E" and b"08P01" in m for m in answer)
            still_open = any(m[:1] == b"Z" for m in answer)
            if not refused or still_open:
                print("front: a client's '%s' message was not refused" % kind.decode())
                return 1
        print("front: client messages 'r' and 'k' refused (08P01)")
        return 0
    client = Client(host, port)
    body = struct.pack("!QQQ", 1024 | 2048, 0, 12345)
    client.sock.sendall(b"r" + struct.pack("!I", 4 + len(body)) + body)
    answer = client.query("INSERT INTO t VALUES (61001, 5, 1);")
    kinds = b"".join(m[:1] for m in answer)
    if b"w" in kinds or not kinds.endswith(b"Z"):
        print("direct: the server process took a client's 'r' for the front end's (messages %r)" % kinds)
        return 1
    forged = short_word(1) + short_word(0) + short_word(1)
    forged += b"".join(short_word(v) for v in (1, 61002, 0, 0, 9, 1)) + short_word(0)
    client.sock.sendall(b"k" + struct.pack("!I", 4 + len(forged)) + forged)
    count = first_value(client.query("SELECT COUNT(*) FROM t WHERE id = 61002;"))
    kept = first_value(client.query("SELECT COUNT(*) FROM t WHERE id = 61001;"))
    if count != "0" or kept != "1":
        print("direct: a client's 'k' changed the table (forged row count %s, own row count %s)" % (count, kept))
        return 1
    print("direct: client messages 'r' and 'k' ignored")
    return 0


if __name__ == "__main__":
    sys.exit(main())
