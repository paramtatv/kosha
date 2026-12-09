#!/usr/bin/env python3
"""Live tests of the TLS 1.3 module against real clients (Python's ssl module and openssl s_client).

    python3 tools/tls/live_test.py ECHO_ELF DATA_DIR [BASE_PORT] [OPENSSL]

ECHO_ELF is tools/tls/echo_server.t1 built together with src/ed25519.t1 and src/tls13.t1.
DATA_DIR is a directory made by tools/tls/mkcert.sh. Each case starts a fresh server under
yantra-run (one connection per process) on BASE_PORT + n (default 15810; at most 30 ports).
Prints one line per case and exits 1 if any case fails.
"""
import os
import socket
import ssl
import subprocess
import sys
import threading
import time

ELF, DATA = sys.argv[1], sys.argv[2]
BASE = int(sys.argv[3]) if len(sys.argv) > 3 else 15810
OPENSSL = sys.argv[4] if len(sys.argv) > 4 else "openssl"
CERT = os.path.join(DATA, "cert.pem")
results = []
port_no = [0]
steps_seen = {}


class Server:
    def __init__(self):
        self.port = BASE + port_no[0]
        port_no[0] += 1
        self.err = os.path.join(DATA, f".srv{self.port}.err")
        self.verdict = os.path.join(DATA, f".srv{self.port}.verdict")
        for f in (self.err, self.verdict):
            if os.path.exists(f):
                os.remove(f)
        env = dict(os.environ, YANTRA_STEPS="4000000000", YANTRA_VERDICT=self.verdict)
        self.proc = subprocess.Popen(["yantra-run", "--files", DATA, "--record-events", os.path.join(DATA, f".srv{self.port}.log"),
                                      "--listen", f"127.0.0.1:{self.port}", ELF], stdout=subprocess.PIPE, stderr=open(self.err, "w"), env=env)
        for _ in range(200):
            if "listening" in open(self.err).read():
                return
            time.sleep(0.05)
        raise RuntimeError("server did not start: " + open(self.err).read())

    def finish(self, timeout=60):
        """Wait for the server to end; returns its status line, e.g. 'S3 A000 L0'."""
        try:
            out, _ = self.proc.communicate(timeout=timeout)
        except subprocess.TimeoutExpired:
            self.proc.kill()
            out, _ = self.proc.communicate()
            return "TIMEOUT " + out.decode(errors="replace").strip()
        try:
            for ln in open(self.verdict):
                if ln.startswith("steps"):
                    self.steps = int(ln.split()[1])
        except OSError:
            pass
        return out.decode(errors="replace").strip()


def case(name, fn):
    try:
        ok, detail = fn()
    except Exception as e:  # a failed case must not hide the others
        ok, detail = False, f"exception {type(e).__name__}: {e}"
    results.append(ok)
    print(f"{'PASS' if ok else 'FAIL'}  {name}  [{detail}]", flush=True)


def client_ctx(alpn=None):
    ctx = ssl.create_default_context(cafile=CERT)      # CERT_REQUIRED and check_hostname are on
    ctx.minimum_version = ssl.TLSVersion.TLSv1_3
    if alpn:
        ctx.set_alpn_protocols(alpn)
    return ctx


def recv_exact(s, n):
    buf = b""
    while len(buf) < n:
        part = s.recv(n - len(buf))
        if not part:
            break
        buf += part
    return buf


# ---- 1. Python ssl client, certificate and host name verified, ALPN, data both ways, clean close
def t_python():
    srv = Server()
    with socket.create_connection(("127.0.0.1", srv.port)) as raw:
        with client_ctx(["postgresql"]).wrap_socket(raw, server_hostname="localhost") as s:
            info = (s.version(), s.cipher()[0], s.selected_alpn_protocol())
            s.sendall(b"hello")
            a = recv_exact(s, 11)
            s.sendall(bytes(range(256)) * 4)
            b = recv_exact(s, 1030)
            s.sendall(b"quit")
            c = recv_exact(s, 10)
            tail = s.recv(10)          # b"" once the server's close_notify has arrived
    st = srv.finish()
    steps_seen["session"] = getattr(srv, "steps", None)
    ok = (info == ("TLSv1.3", "TLS_CHACHA20_POLY1305_SHA256", "postgresql") and a == b"echo: hello"
          and b == b"echo: " + bytes(range(256)) * 4 and c == b"echo: quit" and tail == b"" and st == "S3 A000 L1")
    return ok, f"{info}, server '{st}', {steps_seen['session']} instructions"


# ---- 2. records larger than one fragment in both directions (20,000 octets -> 16,384 + 3,616)
def t_large():
    srv = Server()
    data = bytes((i * 7 + 1) & 255 for i in range(20000))
    with socket.create_connection(("127.0.0.1", srv.port)) as raw:
        with client_ctx().wrap_socket(raw, server_hostname="localhost") as s:
            s.sendall(data)
            got = recv_exact(s, 20012)
            s.sendall(b"quit")
            recv_exact(s, 10)
    st = srv.finish()
    want = b"echo: " + data[:16384] + b"echo: " + data[16384:]
    return got == want and st == "S3 A000 L0", f"{len(got)} octets echoed, server '{st}'"


# ---- 3. the client closes first: the server answers close_notify and ends in state 3
def t_client_close():
    srv = Server()
    with socket.create_connection(("127.0.0.1", srv.port)) as raw:
        s = client_ctx().wrap_socket(raw, server_hostname="localhost")
        s.sendall(b"abc")
        a = recv_exact(s, 9)
        s.unwrap()                     # sends close_notify and waits for the peer's
    st = srv.finish()
    return a == b"echo: abc" and st == "S3 A000 L0", f"server '{st}'"


# ---- 4. certificate checks on the client side really run: wrong host name and unknown CA are refused
def t_verify():
    out = []
    for kind in ("hostname", "ca"):
        srv = Server()
        ctx = client_ctx() if kind == "hostname" else ssl.create_default_context()
        ctx.minimum_version = ssl.TLSVersion.TLSv1_3
        try:
            with socket.create_connection(("127.0.0.1", srv.port)) as raw:
                with ctx.wrap_socket(raw, server_hostname="other.example" if kind == "hostname" else "localhost"):
                    out.append("accepted")
        except ssl.SSLCertVerificationError as e:
            out.append("refused")
        srv.finish()
    return out == ["refused", "refused"], f"wrong host name: {out[0]}, unknown CA: {out[1]}"


# ---- openssl s_client helpers
def s_client(port, extra, stdin=b"", wait=1.0):
    p = subprocess.Popen([OPENSSL, "s_client", "-connect", f"127.0.0.1:{port}", "-CAfile", CERT, "-verify_return_error",
                          "-servername", "localhost"] + extra, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    try:
        for chunk in (stdin if isinstance(stdin, list) else [stdin]):
            time.sleep(wait)
            if chunk:
                p.stdin.write(chunk)
                p.stdin.flush()
        time.sleep(wait)
        p.stdin.close()
        out = p.stdout.read().decode(errors="replace")
        p.wait(timeout=30)
    except Exception:
        p.kill()
        raise
    return out


def t_openssl():
    srv = Server()
    out = s_client(srv.port, ["-tls1_3", "-alpn", "postgresql"], [b"hello from openssl\n", b"quit\n"])
    st = srv.finish()
    need = ["Verification: OK", "TLS_CHACHA20_POLY1305_SHA256", "Peer signature type: ed25519", "echo: hello from openssl", "echo: quit", "ALPN protocol: postgresql"]
    missing = [n for n in need if n not in out]
    return not missing and st == "S3 A000 L1", f"server '{st}'" + (f", missing in client output: {missing}" if missing else "")


def refused(name, extra, alert_no, alert_text):
    def run():
        srv = Server()
        out = s_client(srv.port, extra, b"", wait=0.5)
        st = srv.finish()
        ok = st == f"S9 A{alert_no:03d} L0" and alert_text in out
        return ok, f"server '{st}', client saw '{alert_text}': {alert_text in out}"
    case(name, run)


def t_keyupdate():
    srv = Server()
    # 'k' / 'K' at the start of a line make s_client send KeyUpdate (not requested / requested)
    out = s_client(srv.port, ["-tls1_3"], [b"one\n", b"k\n", b"two\n", b"K\n", b"three\n", b"quit\n"])
    st = srv.finish()
    need = ["echo: one", "echo: two", "echo: three", "echo: quit"]
    missing = [n for n in need if n not in out]
    return not missing and st == "S3 A000 L0" and "KEYUPDATE" in out, f"server '{st}', KEYUPDATE lines in client output: {out.count('KEYUPDATE')}" + (f", missing {missing}" if missing else "")


# ---- a forwarding proxy that can flip one bit in a chosen record, and that records what passes
class Proxy:
    def __init__(self, backend_port, flip=None):
        """flip = (direction 'c2s'|'s2c', n): flip a bit in the n-th application_data record (1-based) of that direction."""
        self.flip = flip
        self.records = {"c2s": [], "s2c": []}
        self.lsock = socket.socket()
        self.lsock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.lsock.bind(("127.0.0.1", 0))
        self.lsock.listen(1)
        self.port = self.lsock.getsockname()[1]
        self.backend_port = backend_port
        threading.Thread(target=self.run, daemon=True).start()

    def pump(self, src, dst, direction):
        buf = b""
        seen = 0
        try:
            while True:
                data = src.recv(65536)
                if not data:
                    break
                buf += data
                while len(buf) >= 5 and len(buf) >= 5 + int.from_bytes(buf[3:5], "big"):
                    n = 5 + int.from_bytes(buf[3:5], "big")
                    rec, buf = bytearray(buf[:n]), buf[n:]
                    if rec[0] == 23:
                        seen += 1
                        if self.flip == (direction, seen):
                            rec[7] ^= 0x10
                    self.records[direction].append(bytes(rec))
                    dst.sendall(rec)
        except OSError:
            pass
        try:
            dst.shutdown(socket.SHUT_WR)
        except OSError:
            pass

    def run(self):
        c, _ = self.lsock.accept()
        b = socket.create_connection(("127.0.0.1", self.backend_port))
        t = threading.Thread(target=self.pump, args=(b, c, "s2c"), daemon=True)
        t.start()
        self.pump(c, b, "c2s")
        t.join(5)


def tampered(name, flip, want_state):
    def run():
        srv = Server()
        px = Proxy(srv.port, flip)
        err = "no error"
        try:
            with socket.create_connection(("127.0.0.1", px.port), timeout=20) as raw:
                with client_ctx().wrap_socket(raw, server_hostname="localhost") as s:
                    s.sendall(b"data that will be damaged")
                    got = s.recv(100)
                    err = f"client received {got!r}"
        except (ssl.SSLError, OSError) as e:
            err = f"client error: {getattr(e, 'reason', None) or type(e).__name__}"
        st = srv.finish()
        return st == want_state and "client error" in err, f"server '{st}', {err}"
    case(name, run)


def t_fresh_keys():
    shares = []
    for _ in range(2):
        srv = Server()
        px = Proxy(srv.port)
        with socket.create_connection(("127.0.0.1", px.port)) as raw:
            with client_ctx().wrap_socket(raw, server_hostname="localhost") as s:
                s.sendall(b"quit")
                recv_exact(s, 10)
        srv.finish()
        sh = px.records["s2c"][0]
        shares.append((sh[11:43], sh[-32:]))          # server random, x25519 key share
    ok = shares[0][0] != shares[1][0] and shares[0][1] != shares[1][1]
    return ok, "server random and key share differ between two connections made with the same entropy file"


# ---- a real TLS client driven through memory BIOs, so its first flight can be rewritten on the way out
def bio_session(port, mangle):
    inc, outg = ssl.MemoryBIO(), ssl.MemoryBIO()
    obj = client_ctx().wrap_bio(inc, outg, server_hostname="localhost")
    sock = socket.create_connection(("127.0.0.1", port), timeout=20)
    first = True

    def flush():
        nonlocal first
        data = outg.read()
        if data:
            if first:
                data = mangle(data)
                first = False
            sock.sendall(data)

    def pull():
        r = sock.recv(65536)
        if r:
            inc.write(r)
        else:
            inc.write_eof()

    def drive(fn):
        while True:
            try:
                return fn()
            except ssl.SSLWantReadError:
                flush()
                pull()
    try:
        drive(obj.do_handshake)
        flush()
        obj.write(b"quit")
        flush()
        got = b""
        while len(got) < 10:
            got += drive(lambda: obj.read(100))
        return got
    finally:
        sock.close()


def t_split_hello():
    def split(data):
        assert data[0] == 22 and len(data) == 5 + int.from_bytes(data[3:5], "big")
        body = data[5:]
        h = len(body) // 2
        return data[:3] + h.to_bytes(2, "big") + body[:h] + data[:3] + (len(body) - h).to_bytes(2, "big") + body[h:]
    srv = Server()
    got = bio_session(srv.port, split)
    st = srv.finish()
    steps_seen["handshake"] = getattr(srv, "steps", None)
    return got == b"echo: quit" and st == "S3 A000 L0", f"server '{st}'"


def t_bad_hello():
    def corrupt(data):
        d = bytearray(data)
        # the extensions length field: after header(5+4), version(2), random(32), session id, cipher suites, compression
        p = 5 + 4 + 2 + 32
        p += 1 + d[p]
        p += 2 + int.from_bytes(d[p:p + 2], "big")
        p += 1 + d[p]
        d[p + 1] ^= 1
        return bytes(d)
    srv = Server()
    err = "no error"
    try:
        bio_session(srv.port, corrupt)
    except (ssl.SSLError, OSError) as e:
        err = f"client error: {getattr(e, 'reason', None) or type(e).__name__}"
    st = srv.finish()
    return st == "S9 A050 L0" and "client error" in err, f"server '{st}', {err}"


def raw_case(name, payload, want_state, want_reply):
    def run():
        srv = Server()
        with socket.create_connection(("127.0.0.1", srv.port), timeout=20) as s:
            s.sendall(payload)
            s.settimeout(10)
            reply = b""
            try:
                while True:              # the server writes octet by octet; read until it closes
                    part = s.recv(100)
                    if not part:
                        break
                    reply += part
            except OSError:
                reply += b"<timeout>"
        st = srv.finish()
        return st == want_state and reply == want_reply, f"server '{st}', reply {reply.hex() or 'none'}"
    case(name, run)


def t_padding():
    srv = Server()
    out = s_client(srv.port, ["-tls1_3", "-record_padding", "512"], [b"padded record\n", b"quit\n"])
    st = srv.finish()
    return "echo: padded record" in out and "echo: quit" in out and st == "S3 A000 L0", f"server '{st}'"


case("python ssl client: TLS 1.3, certificate + host name verified, ALPN postgresql, echo, server closes", t_python)
case("20,000-octet message: fragmented into 16,384 + 3,616 in both directions", t_large)
case("client sends close_notify first", t_client_close)
case("client-side verification is real (wrong host name / unknown CA refused)", t_verify)
case("openssl s_client -tls1_3 with -verify_return_error and -alpn postgresql", t_openssl)
case("KeyUpdate from the client, not requested and requested (s_client k / K)", t_keyupdate)
refused("client offering only TLS_AES_128_GCM_SHA256 gets handshake_failure", ["-tls1_3", "-ciphersuites", "TLS_AES_128_GCM_SHA256"], 40, "handshake failure")
refused("client offering only AES-256-GCM gets handshake_failure", ["-tls1_3", "-ciphersuites", "TLS_AES_256_GCM_SHA384"], 40, "handshake failure")
refused("client without an x25519 key share (P-256 only) gets handshake_failure", ["-tls1_3", "-groups", "P-256"], 40, "handshake failure")
refused("client that only accepts RSA-PSS signatures gets handshake_failure", ["-tls1_3", "-sigalgs", "rsa_pss_rsae_sha256"], 40, "handshake failure")
refused("TLS 1.2-only client gets protocol_version", ["-tls1_2"], 70, "protocol version")
tampered("bit flipped in the client's first application record: server sends bad_record_mac", ("c2s", 2), "S9 A020 L0")
tampered("bit flipped in the client's Finished record: server sends bad_record_mac", ("c2s", 1), "S9 A020 L0")
tampered("bit flipped in the server's handshake flight: client aborts, server ends failed", ("s2c", 1), "S9 A000 L0")
case("ephemeral key and server random are fresh per ClientHello", t_fresh_keys)
case("ClientHello split across two records is reassembled", t_split_hello)
case("ClientHello with a wrong extensions length gets decode_error", t_bad_hello)
case("records padded by the client (s_client -record_padding 512) are accepted", t_padding)
raw_case("application data before any handshake gets unexpected_message (unprotected alert)", bytes.fromhex("1703030005") + b"hello", "S9 A010 L0", bytes.fromhex("15030300020" + "20a"))
raw_case("a handshake record that is not a ClientHello gets unexpected_message", bytes.fromhex("16030300050200000100"), "S9 A010 L0", bytes.fromhex("150303000202" + "0a"))
raw_case("bytes that are not a TLS record are not processed at all", b"GET / HTTP/1.1\r\n\r\n", "S0 A000 L0", b"")
raw_case("a record header announcing more than 2^14 + 256 octets is not read", bytes.fromhex("1603034200") + bytes(64), "S0 A000 L0", b"")

print(f"LIVE {sum(results)}/{len(results)}")
if steps_seen.get("handshake"):
    print(f"instructions for handshake + one 4-octet record each way + close: {steps_seen['handshake']}")
if steps_seen.get("session"):
    print(f"instructions for one whole session (handshake, 3 records each way, close): {steps_seen['session']}")
sys.exit(0 if all(results) else 1)
