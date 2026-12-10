#!/usr/bin/env python3
"""Writes tools/tls/echo_server.t1: a minimal TLS 1.3 test server for src/tls13.t1.

    python3 tools/tls/mkecho.py tools/tls/echo_server.t1

Run it under `yantra-run --files DIR --listen 127.0.0.1:PORT ELF`. DIR must hold
    tls_seed     32 octets, the private key of the certificate: an Ed25519 seed, or a P-256 scalar (big-endian)
    tls_cert     the certificate, DER
    tls_entropy  32 secret octets
(tools/tls/mkcert.sh makes all three) and may hold
    tls_client_ca  one DER certificate (Ed25519 or P-256 key), the trust anchor: the client is then asked for a certificate
    tls_revoked    SHA-256 fingerprints (32 octets each) of client or intermediate certificates to refuse
    tls_now        the time for validity periods, decimal seconds since 1970 (absent: periods are not checked)
The server completes one handshake, answers every application record with "echo: " + the data,
closes when the data starts with "quit", and prints "S<state> A<alert> L<alpn>" on standard output
when the connection ends, followed by " C<1|2>" when a client certificate was asked for (2 = verified,
then also " N<common name>") and by " H1" when a HelloRetryRequest was sent.
Entry point: module गुप्तवाहसेवकः, routine मुख्यम्.
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from gen import NAMES
from t1dsl import compile_dsl


def F(name):
    return f"`गुप्तवाहःॱ{NAMES[name]}`"


FILES = {"nseed": b"tls_seed", "ncert": b"tls_cert", "nent": b"tls_entropy", "nca": b"tls_client_ca", "nnow": b"tls_now", "nrv": b"tls_revoked"}
L = []
E = L.append
E("module echo")
E("import `अष्टक`")
E("import `गुप्तवाहः`")
E("# event interface tag of the runtime (same words as the pgwire server declares)")
E("global evtag = 6074869184201965907")
E("global evval = 0")
for name, size in [("rec", 16700), ("out", 26000), ("pl", 16700), ("msg", 16700), ("seedb", 32), ("certb", 8192), ("entb", 32),
                   ("cab", 4096), ("nowb", 32), ("cnb", 64), ("rvb", 2048)]:
    E(f"garr {name} b {size}")
E("garr stt w 1")
for name, text in FILES.items():
    E(f"garr {name} b {len(text)}")
E(f"""
# one octet from the socket: 0..255, or 257 when the peer has closed
fn getb()
    var v = 0
    var run = 1
    while run == 1 {{
        `अष्टकॱउपकरणचतुरष्टकनिधानम्`(268435728, 0)
        v = `अष्टकॱउपकरणचतुरष्टकाहारः`(268435732)
        if v < 256 {{
            return v
        }}
        if v == 256 {{
            `अष्टकॱघटनाप्रतीक्षा`(0)
        }} else {{
            return 257
        }}
    }}
    return 257
end

fn putn(a[], n)
    var i = 0
    while i < n {{
        `अष्टकॱउपकरणचतुरष्टकनिधानम्`(268435736, a[i])
        i = i + 1
    }}
    return 0
end

fn names()
""")
for name, text in FILES.items():
    for i, ch in enumerate(text):
        E(f"    {name}[{i}] = {ch}")
E(f"""
    return 0
end

fn status()
    `अष्टकॱमुद्रणम्`(83)
    `अष्टकॱमुद्रणम्`(48 + {F('tls_state')}())
    `अष्टकॱमुद्रणम्`(32)
    `अष्टकॱमुद्रणम्`(65)
    var a = {F('tls_alert')}()
    `अष्टकॱमुद्रणम्`(48 + (a / 100) % 10)
    `अष्टकॱमुद्रणम्`(48 + (a / 10) % 10)
    `अष्टकॱमुद्रणम्`(48 + a % 10)
    `अष्टकॱमुद्रणम्`(32)
    `अष्टकॱमुद्रणम्`(76)
    `अष्टकॱमुद्रणम्`(48 + {F('tls_alpn')}())
    var c = {F('tls_peer')}()
    var n = 0
    var i = 0
    if c > 0 {{
        `अष्टकॱमुद्रणम्`(32)
        `अष्टकॱमुद्रणम्`(67)
        `अष्टकॱमुद्रणम्`(48 + c)
        if c == 2 {{
            `अष्टकॱमुद्रणम्`(32)
            `अष्टकॱमुद्रणम्`(78)
            n = {F('tls_peer_cn')}(cnb)
            while i < n {{
                `अष्टकॱमुद्रणम्`(cnb[i])
                i = i + 1
            }}
        }}
    }}
    if {F('tls_retried')}() == 1 {{
        `अष्टकॱमुद्रणम्`(32)
        `अष्टकॱमुद्रणम्`(72)
        `अष्टकॱमुद्रणम्`(49)
    }}
    `अष्टकॱमुद्रणम्`(10)
    return 0
end

fn main() pub
    sizes
    names()
    stt[0] = 999
    `अष्टकॱपत्रम्`(nseed, seedb, stt)
    if stt[0] != 32 {{
        return 2
    }}
    stt[0] = 999
    `अष्टकॱपत्रम्`(nent, entb, stt)
    if stt[0] != 32 {{
        return 3
    }}
    stt[0] = 999
    `अष्टकॱपत्रम्`(ncert, certb, stt)
    var cn = stt[0]
    if cn > 8192 {{
        return 4
    }}
    if cn < 64 {{
        return 4
    }}
    if {F('tls_init')}(seedb, certb, cn, entb) == 0 {{
        return 5
    }}
    var tm = 0
    var k = 0
    stt[0] = 999
    `अष्टकॱपत्रम्`(nnow, nowb, stt)
    if stt[0] > 0 {{
        if stt[0] < 20 {{
            while k < stt[0] {{
                if nowb[k] > 47 {{
                    if nowb[k] < 58 {{
                        tm = (tm * 10) + (nowb[k] - 48)
                    }}
                }}
                k = k + 1
            }}
        }}
    }}
    stt[0] = 99999
    `अष्टकॱपत्रम्`(nca, cab, stt)
    if stt[0] > 63 {{
        if stt[0] < 4097 {{
            if {F('tls_client_ca')}(cab, stt[0], tm) == 0 {{
                return 6
            }}
        }}
    }}
    stt[0] = 99999
    `अष्टकॱपत्रम्`(nrv, rvb, stt)
    if stt[0] > 31 {{
        if stt[0] < 2049 {{
            {F('tls_revoked')}(rvb, stt[0])
        }}
    }}
    var have = 0
    var need = 0
    var b = 0
    var run = 1
    var p = 0
    var n = 0
    var i = 0
    while run == 1 {{
        need = {F('tls_need')}(rec, have)
        if need == 0 {{
            p = {F('tls_record')}(rec, have, out, pl)
            n = {F('tls_outlen')}()
            putn(out, n)
            have = 0
            if {F('tls_state')}() > 2 {{
                run = 0
            }}
            if p > 0 {{
                msg[0] = 101
                msg[1] = 99
                msg[2] = 104
                msg[3] = 111
                msg[4] = 58
                msg[5] = 32
                i = 0
                while i < p {{
                    msg[6 + i] = pl[i]
                    i = i + 1
                }}
                n = {F('tls_seal')}(msg, 0, p + 6, out)
                putn(out, n)
                if p > 3 {{
                    if (pl[0] + pl[1] + pl[2] + pl[3]) == 451 {{
                        n = {F('tls_close')}(out)
                        putn(out, n)
                        run = 0
                    }}
                }}
            }}
        }} else {{
            if need == 99999 {{
                run = 0
            }} else {{
                b = getb()
                if b > 255 {{
                    run = 0
                }} else {{
                    rec[have] = b
                    have = have + 1
                }}
            }}
        }}
    }}
    status()
    return 0
end
""")
open(sys.argv[1], "w", encoding="utf-8").write(compile_dsl("\n".join(L) + "\n",
     {"echo": "गुप्तवाहसेवकः", "main": "मुख्यम्", "evtag": "घटनासङ्केतक", "evval": "घटनामूल्यक"}))
