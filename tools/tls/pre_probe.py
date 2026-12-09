"""usage: pre_probe.py PORT USER ADDRESS SEQ SIG  -> prints the first reply octet of the server after a
signed-address message (80877199) followed by a plain StartupMessage: R = login goes on, E = refused."""
import socket, struct, sys
port, user, address, seq, sig = sys.argv[1:6]
text = ("-c client_ip=%s -c proxy_seq=%s -c proxy_sig=%s" % (address, seq, sig)).encode() + b"\0"
pre = struct.pack("!II", len(text) + 8, 80877199) + text
body = struct.pack("!I", 196608) + b"user\0" + user.encode() + b"\0database\0kosha\0\0"
s = socket.create_connection(("127.0.0.1", int(port)), timeout=20)
s.sendall(pre + struct.pack("!I", len(body) + 4) + body)
s.settimeout(20)
try:
    d = s.recv(1)
except OSError:
    d = b""
print(d.decode("latin-1") if d else "closed")
