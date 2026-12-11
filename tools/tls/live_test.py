#!/usr/bin/env python3
"""Live tests of the TLS 1.3 module against real clients (Python's ssl module and openssl s_client).

    python3 tools/tls/live_test.py ECHO_ELF DATA_DIR [BASE_PORT] [OPENSSL]

ECHO_ELF is tools/tls/echo_server.t1 built together with src/ed25519.t1 and src/tls13.t1.
DATA_DIR is a directory made by tools/tls/mkcert.sh. Each case starts a fresh server under
yantra-run (one connection per process) on BASE_PORT + n (default 15810; at most 70 ports).
Directories for the other configurations (an ECDSA P-256 server certificate, client certificate
authorities, client certificates) are made below DATA_DIR with mkcert.sh and openssl.
Prints one line per case and exits 1 if any case fails.
"""
import hashlib
import os
import shutil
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
    def __init__(self, data=None):
        data = data or DATA
        self.port = BASE + (port_no[0] % 48)      # 48 ports, used in turn (a port is free again long before its next turn)
        port_no[0] += 1
        self.err = os.path.join(DATA, f".srv{self.port}.err")
        self.verdict = os.path.join(DATA, f".srv{self.port}.verdict")
        for f in (self.err, self.verdict):
            if os.path.exists(f):
                os.remove(f)
        env = dict(os.environ, YANTRA_STEPS="4000000000", YANTRA_VERDICT=self.verdict)
        self.proc = subprocess.Popen(["yantra-run", "--files", data, "--record-events", os.path.join(DATA, f".srv{self.port}.log"),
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


def client_ctx(alpn=None, cafile=None):
    ctx = ssl.create_default_context(cafile=cafile or CERT)      # CERT_REQUIRED and check_hostname are on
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
def s_client(port, extra, stdin=b"", wait=1.0, cafile=None):
    p = subprocess.Popen([OPENSSL, "s_client", "-connect", f"127.0.0.1:{port}", "-CAfile", cafile or CERT, "-verify_return_error",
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
def t_aes(extra, big, suite="TLS_AES_128_GCM_SHA256", key="aes", want="S3 A000"):
    def go():
        srv = Server()
        lines = [b"hello over aes-gcm\n"] + ([b"x" * 3000 + b"\n"] if big else []) + [b"k\n", b"after the key update\n", b"quit\n"]
        out = s_client(srv.port, ["-tls1_3", "-ciphersuites", suite] + extra, lines)
        st = srv.finish()
        steps_seen[key] = getattr(srv, "steps", None)
        need = ["Verification: OK", suite, "echo: hello over aes-gcm", "echo: after the key update", "echo: quit"] + (["x" * 3000] if big else [])
        missing = [n[:40] for n in need if n not in out]
        return not missing and st.startswith(want), f"server '{st}', {steps_seen[key]} instructions" + (f", missing in client output: {missing}" if missing else "")
    return go


def t_aes_python():
    """Python ssl restricted to AES-128-GCM cannot be done through set_ciphers (TLS 1.3 suites are fixed there), so the
    20,000-octet echo goes through s_client's -ciphersuites instead: one record of 16,384 and one of 3,616 each way."""
    srv = Server()
    body = bytes((i * 7) & 255 or 1 for i in range(20000)).replace(b"\n", b"\x01")
    p = subprocess.Popen([OPENSSL, "s_client", "-connect", f"127.0.0.1:{srv.port}", "-CAfile", CERT, "-verify_return_error", "-servername", "localhost",
                          "-tls1_3", "-ciphersuites", "TLS_AES_128_GCM_SHA256", "-quiet"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    p.stdin.write(body)
    p.stdin.flush()
    got = b""
    end = time.time() + 60
    while len(got.replace(b"echo: ", b"")) < len(body) and time.time() < end:
        chunk = os.read(p.stdout.fileno(), 65536)
        if not chunk:
            break
        got += chunk
    p.stdin.write(b"quit")
    p.stdin.flush()
    time.sleep(1.0)
    p.kill()
    st = srv.finish()
    # the server echoes record by record, each echo with its prefix; where s_client cuts its input is its business
    n_echo = got.count(b"echo: ")
    return got.replace(b"echo: ", b"") == body and n_echo >= 2, f"server '{st}', {len(got)} octets back in {n_echo} echoes"


case("AES-128-GCM: openssl s_client offering only TLS_AES_128_GCM_SHA256 (echo, KeyUpdate)", t_aes(["-alpn", "postgresql"], False))
case("AES-128-GCM: a 3,000-octet line each way", t_aes([], True))
case("AES-128-GCM: 20,000 octets each way, in several records", t_aes_python)


def t_prefers_chacha():
    srv = Server()
    out = s_client(srv.port, ["-tls1_3", "-ciphersuites", "TLS_AES_128_GCM_SHA256:TLS_CHACHA20_POLY1305_SHA256"], [b"quit\n"])
    st = srv.finish()
    return "TLS_CHACHA20_POLY1305_SHA256" in out and st.startswith("S3"), f"server '{st}'"


case("a client offering both suites (AES first) gets TLS_CHACHA20_POLY1305_SHA256", t_prefers_chacha)
# v0.9.10: TLS_AES_256_GCM_SHA384 (SHA-384 key schedule, AES-256)
case("AES-256-GCM: openssl s_client offering only TLS_AES_256_GCM_SHA384 (echo, KeyUpdate)",
     t_aes(["-alpn", "postgresql"], False, "TLS_AES_256_GCM_SHA384", "aes256"))
case("AES-256-GCM: a 3,000-octet line each way", t_aes([], True, "TLS_AES_256_GCM_SHA384", "aes256big"))
case("AES-256-GCM after a HelloRetryRequest (message_hash with SHA-384)",
     t_aes(["-groups", "P-256:X25519"], False, "TLS_AES_256_GCM_SHA384", "aes256hrr", "S3 A000 L0 H1"))


def t_prefers_aes128():
    srv = Server()
    out = s_client(srv.port, ["-tls1_3", "-ciphersuites", "TLS_AES_256_GCM_SHA384:TLS_AES_128_GCM_SHA256"], [b"quit\n"])
    st = srv.finish()
    return "TLS_AES_128_GCM_SHA256" in out and st.startswith("S3"), f"server '{st}'"


case("a client offering AES-256-GCM first and AES-128-GCM second gets TLS_AES_128_GCM_SHA256", t_prefers_aes128)
refused("client offering only TLS_AES_128_CCM_SHA256 gets handshake_failure", ["-tls1_3", "-ciphersuites", "TLS_AES_128_CCM_SHA256"], 40, "handshake failure")
refused("client that supports P-256 only (no x25519 at all) gets handshake_failure", ["-tls1_3", "-groups", "P-256"], 40, "handshake failure")
refused("client that only accepts RSA-PSS signatures gets handshake_failure", ["-tls1_3", "-sigalgs", "rsa_pss_rsae_sha256"], 40, "handshake failure")
refused("Ed25519 certificate, client that only accepts ECDSA signatures gets handshake_failure", ["-tls1_3", "-sigalgs", "ecdsa_secp256r1_sha256"], 40, "handshake failure")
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



# =====================================================================================================
# HelloRetryRequest, an ECDSA P-256 server certificate, client certificates
# =====================================================================================================
HERE = os.path.dirname(os.path.abspath(__file__))


def run(args, **kw):
    r = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, **kw)
    if r.returncode != 0:
        raise RuntimeError(f"{' '.join(args[:4])} ...: {r.stdout.decode(errors='replace')[-300:]}")
    return r.stdout


def sub(name):
    d = os.path.join(DATA, name)
    if os.path.isdir(d):
        shutil.rmtree(d)
    os.makedirs(d)
    return d


def server_dir(name, kind="ed25519"):
    """A data directory with its own server certificate of the given kind."""
    d = os.path.join(DATA, name)
    if os.path.isdir(d):
        shutil.rmtree(d)
    run(["sh", os.path.join(HERE, "mkcert.sh"), d, "localhost", OPENSSL, kind])
    return d


def t_retry():
    srv = Server()
    out = s_client(srv.port, ["-tls1_3", "-groups", "P-256:X25519", "-alpn", "postgresql"], [b"after a retry\n", b"quit\n"])
    st = srv.finish()
    need = ["Verification: OK", "echo: after a retry", "echo: quit"]
    missing = [n for n in need if n not in out]
    return not missing and st == "S3 A000 L1 H1", f"server '{st}'" + (f", missing in client output: {missing}" if missing else "")


def t_retry_tampered():
    srv = Server()
    px = Proxy(srv.port)
    out = s_client(px.port, ["-tls1_3", "-groups", "P-256:X25519"], [b"quit\n"])
    st = srv.finish()
    first = px.records["s2c"][0]
    hrr_random = bytes.fromhex("cf21ad74e59a6111be1d8c021e65b891c2a211167abb8c5e079e09e2c8a8339c")
    kinds = [r[0] for r in px.records["c2s"][:3]]
    ok = st == "S3 A000 L0 H1" and first[11:43] == hrr_random and "echo: quit" in out
    return ok, f"server '{st}', first server record carries the HelloRetryRequest random: {first[11:43] == hrr_random}, client record types {kinds}"


EC = server_dir("ec", "ecdsa")
EC_CERT = os.path.join(EC, "cert.pem")


def t_ecdsa_python():
    srv = Server(EC)
    with socket.create_connection(("127.0.0.1", srv.port)) as raw:
        with client_ctx(["postgresql"], cafile=EC_CERT).wrap_socket(raw, server_hostname="localhost") as s:
            info = (s.version(), s.cipher()[0], s.selected_alpn_protocol())
            s.sendall(b"hello")
            a = recv_exact(s, 11)
            s.sendall(b"quit")
            c = recv_exact(s, 10)
    st = srv.finish()
    steps_seen["ecdsa"] = getattr(srv, "steps", None)
    ok = info == ("TLSv1.3", "TLS_CHACHA20_POLY1305_SHA256", "postgresql") and a == b"echo: hello" and c == b"echo: quit" and st == "S3 A000 L1"
    return ok, f"{info}, server '{st}', {steps_seen['ecdsa']} instructions"


def t_ecdsa_openssl():
    srv = Server(EC)
    out = s_client(srv.port, ["-tls1_3"], [b"hello\n", b"quit\n"], cafile=EC_CERT)
    st = srv.finish()
    need = ["Verification: OK", "Peer signature type: ecdsa_secp256r1_sha256", "echo: hello", "echo: quit"]
    missing = [n for n in need if n not in out]
    return not missing and st == "S3 A000 L0", f"server '{st}'" + (f", missing in client output: {missing}" if missing else "")


def t_ecdsa_many():
    """Twelve handshakes: each signature has a fresh nonce and its own DER length; every one must verify."""
    bad = []
    for i in range(12):
        srv = Server(EC)
        try:
            with socket.create_connection(("127.0.0.1", srv.port)) as raw:
                with client_ctx(cafile=EC_CERT).wrap_socket(raw, server_hostname="localhost") as s:
                    s.sendall(b"quit")
                    recv_exact(s, 10)
        except (ssl.SSLError, OSError) as e:
            bad.append(f"{i}: {e}")
        st = srv.finish()
        if st != "S3 A000 L0":
            bad.append(f"{i}: server {st}")
    return not bad, "12 of 12 verified" if not bad else "; ".join(bad)


def t_ecdsa_wrong_key():
    """The same certificate with another private key: the client must refuse the CertificateVerify."""
    d = sub("ecbad")
    for f in ("tls_cert", "tls_entropy", "cert.pem"):
        shutil.copy(os.path.join(EC, f), d)
    other = bytearray(open(os.path.join(EC, "tls_seed"), "rb").read())
    other[31] ^= 1
    open(os.path.join(d, "tls_seed"), "wb").write(other)
    srv = Server(d)
    err = "accepted"
    try:
        with socket.create_connection(("127.0.0.1", srv.port)) as raw:
            with client_ctx(cafile=EC_CERT).wrap_socket(raw, server_hostname="localhost"):
                pass
    except (ssl.SSLError, OSError) as e:
        err = f"client error: {getattr(e, 'reason', None) or type(e).__name__}"
    st = srv.finish()
    return "client error" in err and st.startswith("S9"), f"server '{st}', {err}"


def refused_ec(name, extra, no, text):
    def go():
        srv = Server(EC)
        out = s_client(srv.port, extra, b"", wait=0.5, cafile=EC_CERT)
        st = srv.finish()
        return st == f"S9 A{no:03d} L0" and text in out, f"server '{st}', client saw '{text}': {text in out}"
    case(name, go)


# ---- client certificates
def make_ca(d, name, cn):
    """Self-signed Ed25519 certificate authority; returns (cert.pem, key.pem)."""
    crt, key = os.path.join(d, name + ".pem"), os.path.join(d, name + ".key")
    run([OPENSSL, "req", "-x509", "-newkey", "ed25519", "-nodes", "-days", "30", "-subj", f"/CN={cn}",
         "-addext", "basicConstraints=critical,CA:TRUE", "-keyout", key, "-out", crt])
    return crt, key


def make_leaf(d, name, cn, ca, kind="ed25519", dates=None):
    crt, key, csr = os.path.join(d, name + ".pem"), os.path.join(d, name + ".key"), os.path.join(d, name + ".csr")
    newkey = ["-newkey", "ed25519"] if kind == "ed25519" else ["-newkey", "rsa:2048"]
    run([OPENSSL, "req", "-new"] + newkey + ["-nodes", "-subj", f"/CN={cn}", "-keyout", key, "-out", csr])
    when = ["-days", "30"] if dates is None else ["-not_before", dates[0], "-not_after", dates[1]]
    run([OPENSSL, "x509", "-req", "-in", csr, "-CA", ca[0], "-CAkey", ca[1], "-CAcreateserial", "-out", crt] + when)
    return crt, key


def mtls_dir(name, ca_pem, now=None):
    d = sub(name)
    for f in ("tls_cert", "tls_seed", "tls_entropy", "cert.pem"):
        shutil.copy(os.path.join(DATA, f), d)
    run([OPENSSL, "x509", "-in", ca_pem, "-outform", "DER", "-out", os.path.join(d, "tls_client_ca")])
    if now is not None:
        # a minute ahead: certificates made in the seconds after this call must already be valid for the server
        open(os.path.join(d, "tls_now"), "w").write(str(int(now) + 60))
    return d


PKI = sub("pki")
CA = make_ca(PKI, "ca", "KoshaDB test client CA")
CA_OTHER = make_ca(PKI, "other", "Some other CA")
CA_TWIN = make_ca(PKI, "twin", "KoshaDB test client CA")          # same name as CA, different key
ALICE = make_leaf(PKI, "alice", "alice", CA)
MALLORY = make_leaf(PKI, "mallory", "alice", CA_OTHER)
TWIN = make_leaf(PKI, "twinleaf", "alice", CA_TWIN)
RSA = make_leaf(PKI, "rsa", "alice", CA, kind="rsa")
OLD = make_leaf(PKI, "old", "alice", CA, dates=("20200101000000Z", "20200201000000Z"))
FUTURE = make_leaf(PKI, "future", "alice", CA, dates=("20900101000000Z", "20900201000000Z"))
SELF = make_ca(PKI, "selfsigned", "bob")
MT = mtls_dir("mtls", CA[0], now=time.time())
MT_NOCLOCK = mtls_dir("mtls_noclock", CA[0])
MT_PIN = mtls_dir("mtls_pin", SELF[0], now=time.time())


def py_client_cert(data, pair, expect_error=False):
    srv = Server(data)
    ctx = client_ctx()
    if pair:
        ctx.load_cert_chain(pair[0], pair[1])
    err, got = "no error", b""
    try:
        with socket.create_connection(("127.0.0.1", srv.port), timeout=30) as raw:
            with ctx.wrap_socket(raw, server_hostname="localhost") as s:
                s.sendall(b"quit")
                got = recv_exact(s, 10)
    except (ssl.SSLError, OSError) as e:
        err = f"client error: {getattr(e, 'reason', None) or type(e).__name__}"
    st = srv.finish()
    steps_seen["mtls"] = getattr(srv, "steps", None)
    return st, got, err


def mtls_ok(name, data, pair, want):
    def go():
        st, got, err = py_client_cert(data, pair)
        return st == want and got == b"echo: quit", f"server '{st}', {err}, {steps_seen['mtls']} instructions"
    case(name, go)


def mtls_bad(name, data, pair, alert_no):
    def go():
        st, got, err = py_client_cert(data, pair)
        return st == f"S9 A{alert_no:03d} L0 C1" and got != b"echo: quit", f"server '{st}', {err}"
    case(name, go)


def t_mtls_openssl():
    srv = Server(MT)
    out = s_client(srv.port, ["-tls1_3", "-cert", ALICE[0], "-key", ALICE[1]], [b"with a certificate\n", b"quit\n"])
    st = srv.finish()
    need = ["Verification: OK", "echo: with a certificate", "echo: quit"]
    missing = [n for n in need if n not in out]
    return not missing and st == "S3 A000 L0 C2 Nalice", f"server '{st}'" + (f", missing in client output: {missing}" if missing else "")


def t_mtls_asks_ed25519():
    """What the server asks for, as openssl reports it."""
    srv = Server(MT)
    out = s_client(srv.port, ["-tls1_3", "-cert", ALICE[0], "-key", ALICE[1]], [b"quit\n"])
    srv.finish()
    line = [ln for ln in out.split("\n") if "Requested Signature Algorithms" in ln]
    return bool(line) and "ed25519" in line[0].lower(), (line[0].strip() if line else "no 'Requested Signature Algorithms' line")


# ---- client certificates: P-256 keys, chains, extensions, revocation
KEYARGS = {"ed25519": ["-newkey", "ed25519"], "ecdsa": ["-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1"],
           "rsa": ["-newkey", "rsa:2048"], "rsa3072": ["-newkey", "rsa:3072"]}


def make_cert(d, name, cn, issuer=None, kind="ed25519", exts=(), dates=None):
    """A certificate with the given extension lines, self-signed or signed by issuer = (cert.pem, key.pem).
    cn is the common name, or a whole subject when it starts with '/'."""
    crt, key, csr, ext = (os.path.join(d, name + x) for x in (".pem", ".key", ".csr", ".ext"))
    open(ext, "w").write("\n".join(exts) + "\n")
    subj = cn if cn.startswith("/") else f"/CN={cn}"
    run([OPENSSL, "req", "-new"] + KEYARGS[kind] + ["-nodes", "-subj", subj, "-keyout", key, "-out", csr])
    when = ["-days", "30"] if dates is None else ["-not_before", dates[0], "-not_after", dates[1]]
    sign = ["-signkey", key] if issuer is None else ["-CA", issuer[0], "-CAkey", issuer[1], "-CAcreateserial"]
    run([OPENSSL, "x509", "-req", "-sha256", "-in", csr] + sign + ["-out", crt, "-extfile", ext] + when)
    return crt, key


def bundle(d, name, leaf, *inters):
    """leaf certificate followed by the intermediates, as one PEM file for the client."""
    path = os.path.join(d, name + ".chain.pem")
    open(path, "w").write("".join(open(c[0]).read() for c in (leaf,) + inters))
    return path, leaf[1]


def revoke(data, *certs):
    out = b""
    for c in certs:
        der = subprocess.run([OPENSSL, "x509", "-in", c[0], "-outform", "DER"], capture_output=True, check=True).stdout
        out += hashlib.sha256(der).digest()
    open(os.path.join(data, "tls_revoked"), "wb").write(out)
    return data


CAX = ["basicConstraints=critical,CA:TRUE", "keyUsage=critical,keyCertSign,cRLSign"]
EC_CA = make_cert(PKI, "ecca", "EC root", kind="ecdsa", exts=CAX)
EC_ALICE = make_cert(PKI, "ecalice", "alice", EC_CA, kind="ecdsa", exts=["keyUsage=critical,digitalSignature", "extendedKeyUsage=clientAuth"])
ED_UNDER_EC = make_cert(PKI, "edunderec", "carol", EC_CA, kind="ed25519")
EC_UNDER_ED = make_cert(PKI, "ecundered", "dave", CA, kind="ecdsa")
EC_MALLORY = make_cert(PKI, "ecmallory", "alice", make_cert(PKI, "ecother", "EC root", kind="ecdsa", exts=CAX), kind="ecdsa")
MT_EC = mtls_dir("mtls_ec", EC_CA[0], now=time.time())
# root (Ed25519) -> I1 (P-256) -> I2 (Ed25519) -> leaf (P-256); and one level more
ROOT = make_cert(PKI, "root", "Chain root", exts=CAX)
I1 = make_cert(PKI, "i1", "Intermediate 1", ROOT, kind="ecdsa", exts=CAX)
I2 = make_cert(PKI, "i2", "Intermediate 2", I1, exts=CAX)
I3 = make_cert(PKI, "i3", "Intermediate 3", I2, kind="ecdsa", exts=CAX)
L1 = make_cert(PKI, "l1", "erin", I1, exts=["extendedKeyUsage=clientAuth"])
L2 = make_cert(PKI, "l2", "frank", I2, kind="ecdsa")
L3 = make_cert(PKI, "l3", "grace", I3)
I0 = make_cert(PKI, "i0", "Path length 0", ROOT, exts=["basicConstraints=critical,CA:TRUE,pathlen:0", "keyUsage=critical,keyCertSign"])
I0B = make_cert(PKI, "i0b", "Below path length 0", I0, exts=CAX)
L0 = make_cert(PKI, "l0", "heidi", I0)
L0B = make_cert(PKI, "l0b", "ivan", I0B)
NOTCA = make_cert(PKI, "notca", "Not a CA", ROOT, exts=["basicConstraints=critical,CA:FALSE"])
LNOTCA = make_cert(PKI, "lnotca", "judy", NOTCA)
NOSIGN = make_cert(PKI, "nosign", "CA without keyCertSign", ROOT, exts=["basicConstraints=critical,CA:TRUE", "keyUsage=critical,digitalSignature"])
LNOSIGN = make_cert(PKI, "lnosign", "kim", NOSIGN)
SRVONLY = make_cert(PKI, "srvonly", "alice", ROOT, exts=["extendedKeyUsage=serverAuth"])
ANYEKU = make_cert(PKI, "anyeku", "alice", ROOT, exts=["extendedKeyUsage=anyExtendedKeyUsage"])
NODS = make_cert(PKI, "nods", "alice", ROOT, exts=["keyUsage=critical,keyEncipherment"])
CRIT = make_cert(PKI, "crit", "alice", ROOT, exts=["1.2.3.4.5=critical,DER:0500"])
NONCRIT = make_cert(PKI, "noncrit", "alice", ROOT, exts=["1.2.3.4.5=DER:0500", "subjectAltName=email:alice@example.org"])
OLD_I = make_cert(PKI, "oldi", "Expired intermediate", ROOT, exts=CAX, dates=("20200101000000Z", "20200201000000Z"))
L_OLD_I = make_cert(PKI, "loldi", "lena", OLD_I)
MT_CHAIN = mtls_dir("mtls_chain", ROOT[0], now=time.time())
# RSA-2048 certificate authorities (their signatures are verified; RSA client keys are not taken)
RSA_CA = make_cert(PKI, "rsaca", "RSA root", kind="rsa", exts=CAX)
RSA_TWIN = make_cert(PKI, "rsatwin", "RSA root", kind="rsa", exts=CAX)
R_EC = make_cert(PKI, "r_ec", "mona", RSA_CA, kind="ecdsa", exts=["extendedKeyUsage=clientAuth"])
R_ED = make_cert(PKI, "r_ed", "nils", RSA_CA)
R_BAD = make_cert(PKI, "r_bad", "mona", RSA_TWIN, kind="ecdsa")
R_RSA = make_cert(PKI, "r_rsa", "mona", RSA_CA, kind="rsa")
RI = make_cert(PKI, "ri", "RSA intermediate", ROOT, kind="rsa", exts=CAX)
L_RI = make_cert(PKI, "l_ri", "olga", RI)
RSA3 = make_cert(PKI, "rsa3", "RSA 3072 root", kind="rsa3072", exts=CAX)
R3_ED = make_cert(PKI, "r3_ed", "pia", RSA3)
MT_RSA = mtls_dir("mtls_rsa", RSA_CA[0], now=time.time())
MT_RSA3 = mtls_dir("mtls_rsa3", RSA3[0], now=time.time())
MT_REV_LEAF = revoke(mtls_dir("mtls_rev_leaf", ROOT[0], now=time.time()), L0B, L1)
MT_REV_INTER = revoke(mtls_dir("mtls_rev_inter", ROOT[0], now=time.time()), I1)
# v0.9.10: name constraints (RFC 5280 4.2.1.10) on an intermediate CA and on the anchor
NCX = CAX + ["nameConstraints=critical,permitted;dirName:nc_dir,permitted;DNS:example.org,permitted;email:.example.org,"
             "excluded;DNS:bad.example.org,excluded;email:eve@mail.example.org,excluded;IP:0.0.0.0/0.0.0.0", "[nc_dir]", "O=Kosha Test"]
NC_I = make_cert(PKI, "nci", "/O=Kosha Test/CN=Constrained intermediate", ROOT, exts=NCX)
NC_OK = make_cert(PKI, "ncok", "/O=Kosha Test/CN=nora", NC_I, kind="ecdsa",
                  exts=["subjectAltName=DNS:db.example.org,DNS:EXAMPLE.ORG,email:nora@mail.example.org"])
NC_DIR = make_cert(PKI, "ncdir", "/O=Elsewhere/CN=nora", NC_I)
NC_NOO = make_cert(PKI, "ncnoo", "nora", NC_I)
NC_DNS = make_cert(PKI, "ncdns", "/O=Kosha Test/CN=nora", NC_I, exts=["subjectAltName=DNS:db.example.net"])
NC_LOOK = make_cert(PKI, "nclook", "/O=Kosha Test/CN=nora", NC_I, exts=["subjectAltName=DNS:badexample.org"])
NC_EXD = make_cert(PKI, "ncexd", "/O=Kosha Test/CN=nora", NC_I, exts=["subjectAltName=DNS:x.Bad.Example.org"])
NC_EXM = make_cert(PKI, "ncexm", "/O=Kosha Test/CN=nora", NC_I, exts=["subjectAltName=email:eve@MAIL.example.org"])
NC_MAIL = make_cert(PKI, "ncmail", "/O=Kosha Test/CN=nora", NC_I, exts=["subjectAltName=email:nora@example.org"])
NC_IP = make_cert(PKI, "ncip", "/O=Kosha Test/CN=nora", NC_I, exts=["subjectAltName=IP:127.0.0.1"])
NC_URI = make_cert(PKI, "ncuri", "/O=Kosha Test/CN=nora", NC_I, exts=["subjectAltName=URI:https://example.org/"])
NC_I2 = make_cert(PKI, "nci2", "/O=Kosha Test/OU=Ops/CN=Second level", NC_I, kind="ecdsa", exts=CAX)
NC_I2B = make_cert(PKI, "nci2b", "/O=Other/CN=Second level outside", NC_I, exts=CAX)
NC_L2 = make_cert(PKI, "ncl2", "/O=Kosha Test/OU=Ops/CN=olaf", NC_I2)
NC_L2B = make_cert(PKI, "ncl2b", "/O=Kosha Test/CN=olaf", NC_I2B)
NC_ROOT = make_cert(PKI, "ncroot", "/O=Kosha Anchor/CN=Constrained root",
                    exts=CAX + ["nameConstraints=critical,permitted;dirName:nc_dir", "[nc_dir]", "O=Kosha Anchor"])
NC_RIN = make_cert(PKI, "ncrin", "/O=Kosha Anchor/CN=pete", NC_ROOT)
NC_ROUT = make_cert(PKI, "ncrout", "/O=Kosha Outside/CN=pete", NC_ROOT)
NC_MIN = make_cert(PKI, "ncmin", "/O=Kosha Test/CN=Intermediate with a maximum", ROOT,
                   exts=CAX + ["nameConstraints=critical,DER:3014a0123010820b6578616d706c652e6f7267810105"])
NC_LMIN = make_cert(PKI, "nclmin", "/O=Kosha Test/CN=quinn", NC_MIN, exts=["subjectAltName=DNS:example.org"])
MT_NCROOT = mtls_dir("mtls_ncroot", NC_ROOT[0], now=time.time())


def t_mtls_asks_both():
    srv = Server(MT_EC)
    out = s_client(srv.port, ["-tls1_3", "-cert", EC_ALICE[0], "-key", EC_ALICE[1]], [b"quit\n"])
    st = srv.finish()
    line = [ln for ln in out.split("\n") if "Requested Signature Algorithms" in ln]
    ok = bool(line) and "ed25519" in line[0].lower() and "ecdsa" in line[0].lower() and st == "S3 A000 L0 C2 Nalice"
    return ok, f"server '{st}', " + (line[0].strip() if line else "no 'Requested Signature Algorithms' line")


case("HelloRetryRequest: client lists P-256 first and x25519 second (s_client -groups P-256:X25519)", t_retry)
case("HelloRetryRequest on the wire: the retry random, then a second ClientHello, then the session", t_retry_tampered)
case("ECDSA P-256 server certificate: python ssl verifies certificate, host name and signature", t_ecdsa_python)
case("ECDSA P-256 server certificate: openssl s_client reports ecdsa_secp256r1_sha256", t_ecdsa_openssl)
case("ECDSA P-256 server certificate: twelve handshakes, twelve different signatures, all verify", t_ecdsa_many)
case("ECDSA P-256 certificate with another private key: the client refuses the signature", t_ecdsa_wrong_key)
refused_ec("ECDSA certificate, client that only accepts Ed25519 signatures gets handshake_failure", ["-tls1_3", "-sigalgs", "ed25519"], 40, "handshake failure")
mtls_ok("client certificate signed by the configured CA: verified, common name read (python ssl)", MT, ALICE, "S3 A000 L0 C2 Nalice")
case("client certificate signed by the configured CA (openssl s_client -cert -key)", t_mtls_openssl)
mtls_ok("client certificate asked for, none sent: the handshake completes and reports 'none'", MT, None, "S3 A000 L0 C1")
mtls_ok("client that only has an RSA certificate sends none (the request names Ed25519)", MT, RSA, "S3 A000 L0 C1")
mtls_ok("a self-signed client certificate is accepted when it is the configured certificate", MT_PIN, SELF, "S3 A000 L0 C2 Nbob")
mtls_bad("client certificate from another CA gets unknown_ca", MT, MALLORY, 48)
mtls_bad("client certificate from a CA with the same name but another key gets unknown_ca", MT, TWIN, 48)
mtls_bad("another self-signed certificate against a pinned one gets unknown_ca", MT_PIN, CA_OTHER, 48)
mtls_bad("expired client certificate gets certificate_expired", MT, OLD, 45)
mtls_bad("client certificate that is not valid yet gets bad_certificate", MT, FUTURE, 42)
mtls_ok("without a clock the validity period is not checked (expired certificate accepted)", MT_NOCLOCK, OLD, "S3 A000 L0 C2 Nalice")
mtls_ok("P-256 client certificate under a P-256 CA (keyUsage digitalSignature, extendedKeyUsage clientAuth)", MT_EC, EC_ALICE, "S3 A000 L0 C2 Nalice")
steps_seen["mtls_ec"] = steps_seen.get("mtls")
case("P-256 client certificate with openssl s_client; the request names ed25519 and ecdsa_secp256r1_sha256", t_mtls_asks_both)
mtls_ok("Ed25519 client certificate signed by a P-256 CA", MT_EC, ED_UNDER_EC, "S3 A000 L0 C2 Ncarol")
mtls_ok("P-256 client certificate signed by an Ed25519 CA", MT, EC_UNDER_ED, "S3 A000 L0 C2 Ndave")
mtls_bad("P-256 client certificate from a CA with the same name but another key gets unknown_ca", MT_EC, EC_MALLORY, 48)
mtls_ok("chain: client certificate + one intermediate CA", MT_CHAIN, bundle(PKI, "c1", L1, I1), "S3 A000 L0 C2 Nerin")
mtls_ok("chain: client certificate + two intermediate CAs (Ed25519 and P-256 mixed)", MT_CHAIN, bundle(PKI, "c2", L2, I2, I1), "S3 A000 L0 C2 Nfrank")
steps_seen["mtls_chain"] = steps_seen.get("mtls")
mtls_ok("chain: the root sent as well is ignored", MT_CHAIN, bundle(PKI, "c2r", L1, I1, ROOT), "S3 A000 L0 C2 Nerin")
mtls_bad("chain: three intermediate CAs are one too many (unknown_ca)", MT_CHAIN, bundle(PKI, "c3", L3, I3, I2, I1), 48)
mtls_bad("chain: intermediate missing from what the client sends (unknown_ca)", MT_CHAIN, L2, 48)
mtls_bad("chain: intermediates in the wrong order (unknown_ca)", MT_CHAIN, bundle(PKI, "c2x", L2, I1, I2), 48)
mtls_ok("chain: intermediate with pathlen:0 directly above the client certificate", MT_CHAIN, bundle(PKI, "p0", L0, I0), "S3 A000 L0 C2 Nheidi")
mtls_bad("chain: a CA below an intermediate with pathlen:0 is refused (unknown_ca)", MT_CHAIN, bundle(PKI, "p0b", L0B, I0B, I0), 48)
mtls_bad("chain: issuer with basicConstraints CA:FALSE is refused (unknown_ca)", MT_CHAIN, bundle(PKI, "nc", LNOTCA, NOTCA), 48)
mtls_bad("chain: issuer whose keyUsage lacks keyCertSign is refused (unknown_ca)", MT_CHAIN, bundle(PKI, "ns", LNOSIGN, NOSIGN), 48)
mtls_bad("chain: expired intermediate gets certificate_expired", MT_CHAIN, bundle(PKI, "oi", L_OLD_I, OLD_I), 45)
mtls_bad("extendedKeyUsage serverAuth only: unsupported_certificate", MT_CHAIN, SRVONLY, 43)
mtls_ok("extendedKeyUsage anyExtendedKeyUsage is accepted", MT_CHAIN, ANYEKU, "S3 A000 L0 C2 Nalice")
mtls_bad("keyUsage without digitalSignature: unsupported_certificate", MT_CHAIN, NODS, 43)
mtls_bad("unknown critical extension: unsupported_certificate", MT_CHAIN, CRIT, 43)
mtls_ok("unknown extension that is not critical, and a subjectAltName, are accepted", MT_CHAIN, NONCRIT, "S3 A000 L0 C2 Nalice")
mtls_ok("RSA-2048 CA: P-256 client certificate signed with sha256WithRSAEncryption", MT_RSA, R_EC, "S3 A000 L0 C2 Nmona")
steps_seen["mtls_rsa"] = steps_seen.get("mtls")
mtls_ok("RSA-2048 CA: Ed25519 client certificate", MT_RSA, R_ED, "S3 A000 L0 C2 Nnils")
mtls_bad("RSA-2048 CA with the same name but another key gets unknown_ca", MT_RSA, R_BAD, 48)
mtls_ok("RSA client key under the RSA CA: the client sends none (no RSA signature is asked for)", MT_RSA, R_RSA, "S3 A000 L0 C1")
mtls_ok("chain: RSA-2048 intermediate under an Ed25519 root", MT_CHAIN, bundle(PKI, "cri", L_RI, RI), "S3 A000 L0 C2 Nolga")
def t_rsa3072():
    st, got, err = py_client_cert(MT_RSA3, R3_ED)
    return st == "" and got != b"echo: quit" and "client error" in err, f"server '{st}', {err}"


case("RSA-3072 anchor: not usable, the server does not start TLS at all", t_rsa3072)
mtls_bad("revoked client certificate gets certificate_revoked", MT_REV_LEAF, bundle(PKI, "rv1", L1, I1), 44)
mtls_ok("another certificate under the same CA is still accepted with that revocation list", MT_REV_LEAF, bundle(PKI, "rv2", L2, I2, I1), "S3 A000 L0 C2 Nfrank")
mtls_bad("revoked intermediate CA: the client certificate below it gets certificate_revoked", MT_REV_INTER, bundle(PKI, "rv3", L1, I1), 44)

mtls_ok("name constraints: subject, dNSName and rfc822Name inside the permitted subtrees (ASCII case ignored)", MT_CHAIN,
        bundle(PKI, "nc1", NC_OK, NC_I), "S3 A000 L0 C2 Nnora")
steps_seen["mtls_nc"] = steps_seen.get("mtls")
mtls_bad("name constraints: subject outside the permitted directoryName gets bad_certificate", MT_CHAIN, bundle(PKI, "nc2", NC_DIR, NC_I), 42)
mtls_bad("name constraints: subject without the permitted RDN (CN only) gets bad_certificate", MT_CHAIN, bundle(PKI, "nc3", NC_NOO, NC_I), 42)
mtls_bad("name constraints: dNSName outside the permitted subtree gets bad_certificate", MT_CHAIN, bundle(PKI, "nc4", NC_DNS, NC_I), 42)
mtls_bad("name constraints: badexample.org is not below example.org", MT_CHAIN, bundle(PKI, "nc5", NC_LOOK, NC_I), 42)
mtls_bad("name constraints: dNSName in an excluded subtree (other case) gets bad_certificate", MT_CHAIN, bundle(PKI, "nc6", NC_EXD, NC_I), 42)
mtls_bad("name constraints: excluded mailbox (other case in the host) gets bad_certificate", MT_CHAIN, bundle(PKI, "nc7", NC_EXM, NC_I), 42)
mtls_bad("name constraints: mailbox at example.org itself is not below .example.org", MT_CHAIN, bundle(PKI, "nc8", NC_MAIL, NC_I), 42)
mtls_bad("name constraints: iPAddress entry against an iPAddress constraint (not checked) is refused", MT_CHAIN, bundle(PKI, "nc9", NC_IP, NC_I), 42)
mtls_ok("name constraints: a URI entry, a form the constraints do not name, is accepted", MT_CHAIN, bundle(PKI, "nc10", NC_URI, NC_I), "S3 A000 L0 C2 Nnora")
mtls_ok("name constraints: second intermediate inside the subtree, client certificate below it", MT_CHAIN,
        bundle(PKI, "nc11", NC_L2, NC_I2, NC_I), "S3 A000 L0 C2 Nolaf")
mtls_bad("name constraints: second intermediate outside the subtree gets bad_certificate", MT_CHAIN, bundle(PKI, "nc12", NC_L2B, NC_I2B, NC_I), 42)
mtls_ok("name constraints of the anchor: client certificate inside", MT_NCROOT, NC_RIN, "S3 A000 L0 C2 Npete")
mtls_bad("name constraints of the anchor: client certificate outside gets bad_certificate", MT_NCROOT, NC_ROUT, 42)
mtls_bad("name constraints: a subtree with a maximum is refused", MT_CHAIN, bundle(PKI, "nc13", NC_LMIN, NC_MIN), 42)
# v0.9.10: client certificates over TLS_AES_256_GCM_SHA384 (CertificateVerify over a 48-octet transcript hash)


def t_mtls_aes256(data, pair, want):
    def go():
        srv = Server(data)
        out = s_client(srv.port, ["-tls1_3", "-ciphersuites", "TLS_AES_256_GCM_SHA384", "-cert", pair[0], "-key", pair[1]], [b"k\n", b"quit\n"])
        st = srv.finish()
        ok = "TLS_AES_256_GCM_SHA384" in out and "echo: quit" in out and st == want
        return ok, f"server '{st}'"
    return go


case("AES-256-GCM with an Ed25519 client certificate (openssl s_client)", t_mtls_aes256(MT, ALICE, "S3 A000 L0 C2 Nalice"))
case("AES-256-GCM with a P-256 client certificate (openssl s_client)", t_mtls_aes256(MT_EC, EC_ALICE, "S3 A000 L0 C2 Nalice"))


def t_ec_aes256():
    srv = Server(EC)
    out = s_client(srv.port, ["-tls1_3", "-ciphersuites", "TLS_AES_256_GCM_SHA384"], [b"quit\n"], cafile=EC_CERT)
    st = srv.finish()
    return "TLS_AES_256_GCM_SHA384" in out and "Verification: OK" in out and "echo: quit" in out and st.startswith("S3 A000"), f"server '{st}'"


case("AES-256-GCM with an ECDSA P-256 server certificate (signature over SHA-256 of the 146-octet text)", t_ec_aes256)

print(f"LIVE {sum(results)}/{len(results)}")
if steps_seen.get("handshake"):
    print(f"instructions for handshake + one 4-octet record each way + close: {steps_seen['handshake']}")
for key, what in [("ecdsa", "one session with an ECDSA P-256 certificate (2 records each way)"),
                  ("aes", "one session over AES-128-GCM (3,000-octet line each way, KeyUpdate)"),
                  ("aes256big", "one session over AES-256-GCM (3,000-octet line each way, KeyUpdate)"),
                  ("mtls_nc", "one session with a P-256 client certificate under a name-constrained intermediate"),
                  ("mtls_ec", "one session with a P-256 client certificate under a P-256 CA"),
                  ("mtls_chain", "one session with a client certificate and two intermediate CAs"),
                  ("mtls_rsa", "one session with a P-256 client certificate under an RSA-2048 CA")]:
    if steps_seen.get(key):
        print(f"instructions for {what}: {steps_seen[key]}")
if steps_seen.get("session"):
    print(f"instructions for one whole session (handshake, 3 records each way, close): {steps_seen['session']}")
sys.exit(0 if all(results) else 1)
