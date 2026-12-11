#!/usr/bin/env python3
"""Generates src/tls13.t1 (module गुप्तवाहः): a TLS 1.3 server in pure Sassembly.

    python3 tools/tls/gen.py src/tls13.t1          # writes the module
    python3 tools/tls/gen.py --check src/tls13.t1  # exits 1 unless the file is byte-identical

The module is written below in the small notation of t1dsl.py; the unrolled parts
(field arithmetic, ChaCha20 rounds, SHA-256 constants, label strings) come from loops here.
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from t1dsl import compile_dsl

NAMES = {
    "tls": "गुप्तवाहः",
    # public API
    "setup": "वाहाधारः", "tls_init": "वाहसज्जा", "tls_need": "खण्डापेक्षा", "tls_record": "खण्डग्रहणम्",
    "tls_seal": "खण्डमुद्रणम्", "tls_close": "वाहसमापनम्", "tls_outlen": "निर्गमदैर्घ्यम्",
    "tls_state": "वाहावस्था", "tls_alpn": "वाहसन्धिः", "tls_alert": "वाहदोषः",
    # public primitives (also used by the vector tests)
    "sha256": "सारः२५६", "hmac": "सारमुद्रा", "sha384": "सारः३८४", "hmacx": "सारमुद्राविस्तृता", "hash_test": "सारपरीक्षा", "hkdf_expand": "कुञ्जीविस्तारः", "expand_label": "नामविस्तारः",
    "x25519": "वक्रविनिमयः", "poly_test": "बहुपदमुद्रा", "aead_test": "गुप्तमुद्रा", "chacha_test": "धारापरीक्षा",
    "hello_test": "अभिवादनपरीक्षा", "ecdsa_test": "वक्रहस्ताक्षरपरीक्षा", "ecmul_test": "वक्रगुणनपरीक्षा", "cert_test": "पत्रपरीक्षा",
    # client certificates and what the server certificate is
    "tls_client_ca": "ग्राहकमूलम्", "tls_peer": "ग्राहकपत्रावस्था", "tls_peer_cn": "ग्राहकनाम",
    "tls_cert_sig": "पत्रमुद्राप्रकारः", "tls_cert_key": "पत्रकुञ्जीप्रकारः", "tls_retried": "पुनरभिवादनम्",
    "tls_cert_hash": "पत्रसारः", "tls_revoked": "निरस्तपत्राणि", "ecver_test": "वक्रमुद्रापरीक्षा",
    "gcm_test": "गणकमुद्रा", "tls_suite": "वाहकूटः",
    # v0.9.9: clear records of type 251 between a server process and kosha-front --sessions
    "tls_front": "अग्रवाहः", "tls_rcvd": "प्राप्तदैर्घ्यम्", "tls_plainrec": "स्पष्टखण्डः", "tls_fromfront": "अग्रखण्डः",
}
MODULE_NAMES = dict(NAMES)

M32 = 0xffffffff
M26 = (1 << 26) - 1
M21 = (1 << 21) - 1
P = (1 << 255) - 19

L = []


def E(s=""):
    L.append(s)


def block(text):
    for ln in text.strip("\n").split("\n"):
        L.append(ln)


# --------------------------------------------------------------------------- header
E("module tls")
E("import `वक्रमुद्रा`")
E("import `गूढलेखः`")
E()
block("""
# ============================================================================
# गुप्तवाहः (tls13.t1) - KoshaDB pure Sassembly TLS 1.3 server (RFC 8446)
#   TLS 1.3 only. Cipher suites TLS_CHACHA20_POLY1305_SHA256 (0x1303, taken whenever the client offers it),
#   TLS_AES_128_GCM_SHA256 (0x1301, bit-sliced AES and a table-free GHASH, see tools/tls/gen_aes.py) and
#   (v0.9.10) TLS_AES_256_GCM_SHA384 (0x1302, taken only when the client offers neither of the others);
#   key exchange x25519 (0x001d, with HelloRetryRequest); server certificate key Ed25519 (0x0807) or
#   ECDSA P-256 (0x0403). Client certificates: Ed25519 or P-256 keys, up to two intermediate CAs, the
#   extensions basicConstraints / keyUsage / extendedKeyUsage / subjectAltName / nameConstraints, a
#   revocation list of fingerprints; CA certificates may have RSA-2048 keys (sha256WithRSAEncryption is
#   verified, see tools/tls/gen_rsa.py). No PSK / session tickets / 0-RTT, no RSA server key and no RSA
#   client key.
#   - FIPS 180-4 SHA-256 and SHA-384 (incremental, any length; the compression functions are those of
#     src/crypto.t1 and src/ed25519.t1), RFC 2104 HMAC, RFC 5869 HKDF
#   - RFC 7748 X25519: Montgomery ladder, arithmetic conditional swap, no branch or
#     index depends on the scalar (same instruction count for every scalar); the field
#     arithmetic is the Ed25519 module's (one copy of it in the image)
#   - RFC 8439 ChaCha20, Poly1305 and the AEAD construction
#   - RFC 8446 key schedule, server handshake and record protection
# The module does no device input or output: bytes in, bytes out.
#
# CALL ORDER FOR A SERVER (all byte arrays must already have the stated size):
#   वाहसज्जा(seed[32], cert[n], n, entropy[32])        once per connection; 1 = ok, 0 = certificate too long (> 8192)
#   repeat: read socket octets into rec[] until खण्डापेक्षा(rec, have) = 0
#           (it returns how many more octets one complete record needs; 99999 = not a TLS record)
#           p = खण्डग्रहणम्(rec, have, out, plain)
#             out[]   >= certificate length + 1024 octets; send out[0 .. निर्गमदैर्घ्यम्()) if that is > 0
#             plain[] >= have octets; plain[0 .. p) is application data when p > 0
#           वाहावस्था(): 0 waiting for ClientHello, 1 waiting for client Finished, 2 open,
#                        3 closed by close_notify, 9 failed (an alert was put in out[]; वाहदोषः() is its number)
#   send:   n = खण्डमुद्रणम्(data, start, length, out)   out[] >= length + 22 * (length / 16384 + 1); send out[0 .. n)
#   close:  n = वाहसमापनम्(out)                          out[] >= 24; send out[0 .. n)
#   वाहसन्धिः() = 1 when the client offered ALPN "postgresql" and it was accepted.
#
# The entropy input must be secret and should differ per connection. The module derives the
# ephemeral X25519 key and the server random as HMAC(entropy, tag || SHA-256(ClientHello)), so the
# same entropy with a different ClientHello never gives the same key.
#
# GENERATED by tools/tls/gen.py from a compact notation - edit the generator, not this file.
# Right shifts are only applied to values below 2^63 (the target shifts a compound
# sub-expression arithmetically). Nothing but .t1 runs: ZERO OpenSSL, ZERO C, ZERO Rust.
# ============================================================================
""")
E()

from gen_p256 import EC_WORDS

GARR = [
    # SHA-256 / HMAC / HKDF
    ("sb", "b", 128),
    ("hk", "b", 128), ("hp", "b", 128), ("hd", "b", 48), ("inf", "b", 160), ("xo", "b", 64), ("lab", "b", 16),
    # ChaCha20 / Poly1305 / AEAD
    ("cs", "w", 16), ("cwa", "w", 16), ("ks", "b", 64), ("nn", "b", 12), ("ad", "b", 16), ("pw", "w", 16), ("pys", "b", 16),
    ("pyb", "b", 16), ("tg", "b", 16),
    # X25519
    ("sk", "b", 32), ("nine", "b", 32),
    # TLS connection state
    ("seed", "b", 32), ("cert", "b", 8192), ("ent", "b", 32),
    ("tr", "b", 32768), ("hs", "b", 16640), ("sid", "b", 32), ("cpub", "b", 32), ("spriv", "b", 32),
    ("spub", "b", 32), ("shs", "b", 32), ("srnd", "b", 32), ("th", "b", 48), ("z32", "b", 48), ("eh", "b", 48),
    ("der", "b", 48), ("hss", "b", 48), ("chs", "b", 48), ("shx", "b", 48), ("ms", "b", 48), ("cap", "b", 48),
    ("sap", "b", 48), ("rk", "b", 32), ("riv", "b", 12), ("wk", "b", 32), ("wiv", "b", 12), ("fk", "b", 48),
    ("cvd", "b", 48), ("fl", "b", 12288), ("sg", "b", 64), ("cvm", "b", 146), ("mb", "b", 33), ("al", "b", 8),
    ("cfk", "b", 48), ("spk", "b", 32),
    # P-256 / ECDSA
    ("ec", "w", EC_WORDS), ("wg", "b", 262), ("wq", "b", 262), ("exb", "b", 32), ("kb", "b", 32), ("ech", "b", 32), ("rv", "b", 32),
    ("rkk", "b", 32), ("rm", "b", 97), ("nbb", "b", 32), ("sgr", "b", 33), ("sgs", "b", 33), ("cvh", "b", 32),
    # client certificates
    ("cca", "b", 4096), ("capk", "b", 300), ("rw", "w", 490), ("rem", "b", 256), ("casub", "b", 512), ("cpk", "b", 65), ("ccn", "b", 64),
    ("vm", "b", 1024), ("vs", "b", 64), ("vk", "b", 32), ("rvk", "b", 2048),
    ("nso", "w", 4), ("nsl", "w", 4), ("nao", "w", 4), ("nae", "w", 4),
    # AES-128-GCM
    ("aw", "w", 24), ("rkp", "w", 240), ("gh", "w", 12), ("akb", "b", 64), ("ark", "b", 240), ("gk", "b", 64),
    ("gkv", "b", 2), ("gtm", "b", 16),
]
for n, t, sz in GARR:
    E(f"garr {n} {t} {sz}")
for g in ["ready", "sbn", "stot", "adn", "certn", "trn", "hsn", "sidn", "st", "enc", "alpn", "outn", "rseq", "wseq",
          "flen", "alno", "vok", "kok", "cok", "sokone", "soktwo", "gok", "hrr", "creq", "cst", "ccs", "ccnl", "casl",
          "tnow", "skind", "ssig", "ecrdy", "sgerr", "dtag", "dlen", "dval", "xtbs", "xtbl", "xsig", "xsgo", "xsgl",
          "xiso", "xisl", "xsuo", "xsul", "xnbf", "xnaf", "xkind", "xpko", "xpkl", "xcno", "xcnl",
          "xca", "xpl", "xku", "xeku", "xcrit", "cakind", "capl", "ckind", "rvn", "suite", "gyh", "gyl", "capkl", "rn0", "fend", "rcvn", "lfr", "gtrdy", "cbrdy", "jinf", "hcur", "hl", "csb", "akl", "xsao", "xsae", "xnco", "xnce", "canco", "cance"]:
    E(f"global {g} = 0")
E()

# --------------------------------------------------------------------------- SHA-256 / SHA-384
# v0.9.10: the compression functions are the other modules' (SHA-256: गूढलेखः, src/crypto.t1, also used for
# SCRAM and the data-file tags; SHA-512: वक्रमुद्रा, src/ed25519.t1, used for Ed25519), so the image holds one
# copy of each. This module keeps the incremental buffer, the padding and HMAC / HKDF over both hashes.
SHA384_IV = [0xcbbb9d5dc1059ed8, 0x629a292a367cd507, 0x9159015a3070dd17, 0x152fecd8f70e5939,
             0x67332667ffc00b31, 0x8eb44a8768581511, 0xdb0c2e0d64f98fa7, 0x47b5481dbefa4fa4]
CST = "`गूढलेखःॱशास्थितिः`"


def rotl(x, n):
    return f"((({x} << {n}) & {M32}) + ({x} >> {32 - n}))"


XST = "`वक्रमुद्राॱशास्थ`"

E("# Little-endian octets of v, n of them (at most 7), into a[p ..].")
block("""
fn pk(a[], p, v, n)
    var i = 0
    var w = v
    while i < n {
        a[p + i] = w & 255
        w = w >> 8
        i = i + 1
    }
    return p + n
end
""")
E()
E("# Sizes every module array. Idempotent; every public routine calls it.")
E("fn setup() pub")
E("    if ready == 1 {")
E("        return 0")
E("    }")
E("    sizes")
E("    `वक्रमुद्राॱवक्रसज्जा`()")
E("    hl = 32")
E("    nine[0] = 9")
E("    ready = 1")
E("    return 1")
E("end")
E()
E("# One compression of the block a[p ..] (64 octets for SHA-256, 128 for SHA-384) into the state of hash hcur.")
block(f"""
fn sha_block(a[], p)
    if hcur == 32 {{
        `गूढलेखःॱखण्डभारः`(a, p)
        return 0
    }}
    var i = 0
    while i < 128 {{
        `वक्रमुद्राॱशापात्र`[i] = a[p + i]
        i = i + 1
    }}
    `वक्रमुद्राॱशासंपीडनम्`(0)
    return 0
end

# Start a hash: h = 32 SHA-256, 48 SHA-384.
fn sha_init(h)
    hcur = h
    sbn = 0
    stot = 0
    if h == 32 {{
        `गूढलेखःॱशाआरम्भः`()
        return 0
    }}
""")
for i, v in enumerate(SHA384_IV):
    E(f"    {XST}[{i}] = {v}")
block(f"""
    return 0
end

# Absorb a[p .. p+n). Whole blocks are compressed straight from a[] when the buffer is empty.
fn sha_upd(a[], p, n)
    var i = 0
    var left = 0
    var bs = 64 + ((hcur - 32) << 2)
    stot = stot + n
    while i < n {{
        left = n - i
        if sbn == 0 {{
            while left > (bs - 1) {{
                sha_block(a, p + i)
                i = i + bs
                left = left - bs
            }}
        }}
        if left > 0 {{
            sb[sbn] = a[p + i]
            sbn = sbn + 1
            i = i + 1
            if sbn == bs {{
                sha_block(sb, 0)
                sbn = 0
            }}
        }}
    }}
    return 0
end

# Pad, finish and write the digest (hcur octets) to o[op ..]. The length field is 8 octets for SHA-256 and 16
# for SHA-384 (its upper half is zero here).
fn sha_fin(o[], op)
    var bits = stot << 3
    var bs = 64 + ((hcur - 32) << 2)
    var lf = bs - (bs >> 3)
    sb[sbn] = 128
    sbn = sbn + 1
    if sbn > lf {{
        while sbn < bs {{
            sb[sbn] = 0
            sbn = sbn + 1
        }}
        sha_block(sb, 0)
        sbn = 0
    }}
    while sbn < (bs - 8) {{
        sb[sbn] = 0
        sbn = sbn + 1
    }}
    var j = 0
    var sf = 0
    while j < 8 {{
        sf = (7 - j) << 3
        sb[sbn + j] = (bits >> sf) & 255
        j = j + 1
    }}
    sha_block(sb, 0)
    sbn = 0
    j = 0
    var v = 0
    while j < hcur {{
        if hcur == 32 {{
            v = {CST}[j >> 2]
            sf = (3 - (j & 3)) << 3
        }} else {{
            v = {XST}[j >> 3]
            sf = (7 - (j & 7)) << 3
        }}
        o[op + j] = (v >> sf) & 255
        j = j + 1
    }}
    return hcur
end

# SHA-256 of m[mp .. mp+n) into o[op .. op+32)
fn sha256(m[], mp, n, o[], op) pub
    setup()
    sha_init(32)
    sha_upd(m, mp, n)
    sha_fin(o, op)
    return 32
end

# HMAC with hash h (32 SHA-256, 48 SHA-384) and key k[kp .. kp+kn) (kn <= 64) over m[mp .. mp+mn) into
# o[op .. op+h)
fn hmacx(h, k[], kp, kn, m[], mp, mn, o[], op) pub
    var bs = 64 + ((h - 32) << 2)
    var i = 0
    while i < bs {{
        hk[i] = 0
        i = i + 1
    }}
    i = 0
    while i < kn {{
        hk[i] = k[kp + i]
        i = i + 1
    }}
    i = 0
    while i < bs {{
        hp[i] = hk[i] ^ 54
        i = i + 1
    }}
    sha_init(h)
    sha_upd(hp, 0, bs)
    sha_upd(m, mp, mn)
    sha_fin(hd, 0)
    i = 0
    while i < bs {{
        hp[i] = hk[i] ^ 92
        i = i + 1
    }}
    sha_init(h)
    sha_upd(hp, 0, bs)
    sha_upd(hd, 0, h)
    sha_fin(o, op)
    return h
end

# SHA-384 of m[mp .. mp+n) into o[op .. op+48) (vector tests)
fn sha384(m[], mp, n, o[], op) pub
    setup()
    sha_init(48)
    sha_upd(m, mp, n)
    sha_fin(o, op)
    return 48
end

# The hash of expand_label (32 SHA-256, 48 SHA-384) for the vector tests; a connection sets it from its suite.
fn hash_test(h) pub
    setup()
    hl = h
    return h
end

# HMAC-SHA256 with key k[kp .. kp+kn) (kn <= 64) over m[mp .. mp+mn) into o[op .. op+32)
fn hmac(k[], kp, kn, m[], mp, mn, o[], op) pub
    setup()
    return hmacx(32, k, kp, kn, m, mp, mn, o, op)
end

# HKDF-Extract with the hash of this connection (hl octets): HMAC(salt s[0 .. hl), ikm m[0 .. hl)) into o[0 ..]
fn hext(s[], m[], o[])
    return hmacx(hl, s, 0, hl, m, 0, hl, o, 0)
end

# RFC 5869 HKDF-Expand with SHA-256: prk[pp .. pp+32), info[0 .. n) (n <= 90), ln <= 64 octets into o[op ..]
fn hkdf_expand(prk[], pp, info[], n, ln, o[], op) pub
    setup()
    var i = 0
    while i < n {{
        inf[32 + i] = info[i]
        i = i + 1
    }}
    inf[32 + n] = 1
    hmac(prk, pp, 32, inf, 32, n + 1, xo, 0)
    if ln > 32 {{
        i = 0
        while i < 32 {{
            inf[i] = xo[i]
            i = i + 1
        }}
        inf[32 + n] = 2
        hmac(prk, pp, 32, inf, 0, n + 33, xo, 32)
    }}
    i = 0
    while i < ln {{
        o[op + i] = xo[i]
        i = i + 1
    }}
    return ln
end

# RFC 8446 HKDF-Expand-Label(secret, label, context, length <= hl) with the hash of this connection (hl = 32
# SHA-256, 48 SHA-384; the secret is hl octets). The label (without "tls13 ") is lb[0 .. ln); the context is
# cx[cp .. cp+cn).
fn expand_label(sec[], sp, lb[], ln, cx[], cp, cn, olen, o[], op) pub
    setup()
    var i = 0
    inf[32] = 0
    inf[33] = olen
    inf[34] = 6 + ln
    inf[35] = 116
    inf[36] = 108
    inf[37] = 115
    inf[38] = 49
    inf[39] = 51
    inf[40] = 32
    while i < ln {{
        inf[41 + i] = lb[i]
        i = i + 1
    }}
    var q = 41 + ln
    inf[q] = cn
    i = 0
    while i < cn {{
        inf[q + 1 + i] = cx[cp + i]
        i = i + 1
    }}
    var n = q + 1 + cn
    inf[n] = 1
    hmacx(hl, sec, sp, hl, inf, 32, n - 31, xo, 0)
    i = 0
    while i < olen {{
        o[op + i] = xo[i]
        i = i + 1
    }}
    return olen
end
""")
E()

LABELS = {"derived": "derived", "chs": "c hs traffic", "shs": "s hs traffic", "cap": "c ap traffic",
          "sap": "s ap traffic", "key": "key", "iv": "iv", "fin": "finished", "upd": "traffic upd"}
for nm, text in LABELS.items():
    E(f"# label \"{text}\"")
    E(f"fn lab_{nm}()")
    for i, ch in enumerate(text.encode()):
        E(f"    lab[{i}] = {ch}")
    E(f"    return {len(text)}")
    E("end")
E()

# --------------------------------------------------------------------------- ChaCha20
E("# ChaCha20 key setup: the 32-octet key at k[kp ..] becomes state words 4..11.")
E("fn cha_key(k[], kp)")
for i, c in enumerate([0x61707865, 0x3320646e, 0x79622d32, 0x6b206574]):
    E(f"    cs[{i}] = {c}")
E("    var i = 0")
E("    var q = 0")
E("    while i < 8 {")
E("        q = kp + (i << 2)")
E("        cs[4 + i] = k[q] + (k[q + 1] << 8) + (k[q + 2] << 16) + (k[q + 3] << 24)")
E("        i = i + 1")
E("    }")
E("    return 0")
E("end")
E()
E("# One ChaCha20 block for the given counter and the nonce in nn[0..11]; keystream into ks[0..63].")
E("# Twenty rounds, each the four column quarter rounds. After an even round the rows 1, 2, 3 are rotated left by")
E("# 1, 2, 3 words, which puts the diagonals into the columns for the odd round; after it they are rotated back.")
E("fn cha_block(ctr)")
E("    cs[12] = ctr")
for i in range(3):
    E(f"    cs[{13 + i}] = nn[{4 * i}] + (nn[{4 * i + 1}] << 8) + (nn[{4 * i + 2}] << 16) + (nn[{4 * i + 3}] << 24)")
for i in range(16):
    E(f"    var x{i} = cs[{i}]")
E("    var r = 0")
E("    var t = 0")
E("    var i = 0")
E("    while r < 20 {")
for (a, b, c, d) in [(0, 4, 8, 12), (1, 5, 9, 13), (2, 6, 10, 14), (3, 7, 11, 15)]:
    for (p_, q_, r_, n_) in [(a, b, d, 16), (c, d, b, 12), (a, b, d, 8), (c, d, b, 7)]:
        E(f"        x{p_} = (x{p_} + x{q_}) & {M32}")
        E(f"        x{r_} = x{r_} ^ x{p_}")
        E(f"        x{r_} = {rotl(f'x{r_}', n_)}")
E("        t = x8")
E("        x8 = x10")
E("        x10 = t")
E("        t = x9")
E("        x9 = x11")
E("        x11 = t")
E("        t = r & 1")
E("        if t == 0 {")
for ln in ["t = x4", "x4 = x5", "x5 = x6", "x6 = x7", "x7 = t", "t = x15", "x15 = x14", "x14 = x13", "x13 = x12", "x12 = t"]:
    E("            " + ln)
E("        } else {")
for ln in ["t = x7", "x7 = x6", "x6 = x5", "x5 = x4", "x4 = t", "t = x12", "x12 = x13", "x13 = x14", "x14 = x15", "x15 = t"]:
    E("            " + ln)
E("        }")
E("        r = r + 1")
E("    }")
for i in range(16):
    E(f"    cwa[{i}] = x{i}")
block(f"""
    while i < 16 {{
        r = (cwa[i] + cs[i]) & {M32}
        ks[i << 2] = r & 255
        ks[(i << 2) + 1] = (r >> 8) & 255
        ks[(i << 2) + 2] = (r >> 16) & 255
        ks[(i << 2) + 3] = r >> 24
        i = i + 1
    }}
    return 0
end
""")
E()
block("""
# XOR a[p .. p+n) with the keystream that starts at block counter c0 (key and nonce already set).
fn cha_xor(a[], p, n, c0)
    var i = 0
    var j = 0
    var q = 0
    while i < n {
        j = i & 63
        if j == 0 {
            cha_block(c0 + (i >> 6))
        }
        q = p + i
        a[q] = a[q] ^ ks[j]
        i = i + 1
    }
    return 0
end
""")
E()

# --------------------------------------------------------------------------- Poly1305
def le32(arr, p):
    return f"({arr}[{p}] + ({arr}[{p + 1}] << 8) + ({arr}[{p + 2}] << 16) + ({arr}[{p + 3}] << 24))"


E("# Poly1305: r (clamped) in pw[0..4], 5*r in pw[5..9], the accumulator in pw[10..14], 26-bit limbs.")
E("# The one-time key is ks[0..31] (ChaCha20 block 0 in the AEAD).")
E("fn poly_init()")
E("    var t = 0")
for i, (off, sh_, mask) in enumerate([(0, 0, 0x3ffffff), (3, 2, 0x3ffff03), (6, 4, 0x3ffc0ff), (9, 6, 0x3f03fff), (12, 8, 0x00fffff)]):
    E(f"    t = {le32('ks', off)}")
    E(f"    pw[{i}] = (t >> {sh_}) & {mask}")
for i in range(5):
    E(f"    pw[{5 + i}] = pw[{i}] * 5")
    E(f"    pw[{10 + i}] = 0")
E("    t = 0")
E("    while t < 16 {")
E("        pys[t] = ks[16 + t]")
E("        t = t + 1")
E("    }")
E("    return 0")
E("end")
E()
E("# Absorb the 16 octets in pyb[]; hi is 1 for a full block (2^128 is added) and 0 for the padded last block.")
E("fn poly_blk(hi)")
E("    var t = 0")
for i, (off, sh_) in enumerate([(0, 0), (3, 2), (6, 4), (9, 6), (12, 8)]):
    E(f"    t = {le32('pyb', off)}")
    if i < 4:
        E(f"    var h{i} = pw[{10 + i}] + ((t >> {sh_}) & {M26})")
    else:
        E(f"    var h4 = pw[14] + (t >> 8) + (hi << 24)")
for i in range(5):
    E(f"    var r{i} = pw[{i}]")
for i in range(1, 5):
    E(f"    var s{i} = pw[{5 + i}]")
E("    var d0 = (h0 * r0) + (h1 * s4) + (h2 * s3) + (h3 * s2) + (h4 * s1)")
E("    var d1 = (h0 * r1) + (h1 * r0) + (h2 * s4) + (h3 * s3) + (h4 * s2)")
E("    var d2 = (h0 * r2) + (h1 * r1) + (h2 * r0) + (h3 * s4) + (h4 * s3)")
E("    var d3 = (h0 * r3) + (h1 * r2) + (h2 * r1) + (h3 * r0) + (h4 * s4)")
E("    var d4 = (h0 * r4) + (h1 * r3) + (h2 * r2) + (h3 * r1) + (h4 * r0)")
E("    var c = 0")
for i in range(4):
    E(f"    c = d{i} >> 26")
    E(f"    d{i} = d{i} & {M26}")
    E(f"    d{i + 1} = d{i + 1} + c")
E("    c = d4 >> 26")
E(f"    d4 = d4 & {M26}")
E("    d0 = d0 + (c * 5)")
E("    c = d0 >> 26")
E(f"    d0 = d0 & {M26}")
E("    d1 = d1 + c")
for i in range(5):
    E(f"    pw[{10 + i}] = d{i}")
E("    return 0")
E("end")
E()
E("# Final reduction, add s, write the 16-octet tag to tg[]. No branch depends on the accumulator.")
E("fn poly_fin()")
for i in range(5):
    E(f"    var h{i} = pw[{10 + i}]")
E("    var c = 0")
for i in [1, 2, 3]:
    E(f"    c = h{i} >> 26")
    E(f"    h{i} = h{i} & {M26}")
    E(f"    h{i + 1} = h{i + 1} + c")
E("    c = h4 >> 26")
E(f"    h4 = h4 & {M26}")
E("    h0 = h0 + (c * 5)")
E("    c = h0 >> 26")
E(f"    h0 = h0 & {M26}")
E("    h1 = h1 + c")
E("    var g0 = h0 + 5")
E("    c = g0 >> 26")
E(f"    g0 = g0 & {M26}")
for i in range(1, 5):
    E(f"    var g{i} = h{i} + c")
    E(f"    c = g{i} >> 26")
    if i < 4:
        E(f"    g{i} = g{i} & {M26}")
E(f"    g4 = g4 & {M26}")
E("    # c is 1 exactly when h >= 2^130 - 5: take g, else keep h (wrapping arithmetic select)")
for i in range(5):
    E(f"    h{i} = h{i} + (c * (g{i} - h{i}))")
E(f"    var w0 = (h0 + (h1 << 26)) & {M32}")
E(f"    var w1 = ((h1 >> 6) + (h2 << 20)) & {M32}")
E(f"    var w2 = ((h2 >> 12) + (h3 << 14)) & {M32}")
E(f"    var w3 = ((h3 >> 18) + (h4 << 8)) & {M32}")
E("    var f = 0")
E("    c = 0")
for i in range(4):
    E(f"    f = w{i} + {le32('pys', 4 * i)} + c")
    E("    c = f >> 32")
    for j in range(4):
        E(f"    tg[{4 * i + j}] = " + (f"(f >> {8 * j}) & 255" if j else "f & 255"))
E("    return 0")
E("end")
E()
block("""
# Absorb a[p .. p+n) in 16-octet blocks; a short last block is zero-padded (the AEAD's pad16).
fn poly_feed(a[], p, n)
    var i = 0
    var j = 0
    while i < n {
        j = 0
        while j < 16 {
            pyb[j] = 0
            if (i + j) < n {
                pyb[j] = a[p + i + j]
            }
            j = j + 1
        }
        poly_blk(1)
        i = i + 16
    }
    return 0
end

# Plain Poly1305 (RFC 8439 2.5) of m[0 .. n) under key[0..31]; tag into o[0..15]. Used by the vector test.
fn poly_test(key[], m[], n, o[]) pub
    setup()
    var i = 0
    while i < 32 {
        ks[i] = key[i]
        i = i + 1
    }
    poly_init()
    var full = n & 0xfffffff0
    poly_feed(m, 0, full)
    var rest = n - full
    if rest > 0 {
        i = 0
        while i < 16 {
            pyb[i] = 0
            if i < rest {
                pyb[i] = m[full + i]
            }
            i = i + 1
        }
        pyb[rest] = 1
        poly_blk(0)
    }
    poly_fin()
    i = 0
    while i < 16 {
        o[i] = tg[i]
        i = i + 1
    }
    return 16
end

# RFC 8439 AEAD over b[p .. p+n) in place, key k[kp ..], nonce nn[0..11], associated data ad[0 .. adn).
# mode 1: encrypt, then write the tag to b[p+n .. p+n+16); returns 1.
# mode 0: check the tag at b[p+n ..] in constant time; decrypt and return 1 only when it is right, else 0.
fn aead(k[], kp, b[], p, n, mode)
    if suite > 0 {
        akl = 16 << (suite >> 1)
        return gcm(k, kp, b, p, n, mode)
    }
    cha_key(k, kp)
    cha_block(0)
    poly_init()
    poly_feed(ad, 0, adn)
    if mode == 1 {
        cha_xor(b, p, n, 1)
    }
    poly_feed(b, p, n)
    var i = 0
    while i < 16 {
        pyb[i] = 0
        i = i + 1
    }
    pyb[0] = adn
    pyb[8] = n & 255
    pyb[9] = (n >> 8) & 255
    pyb[10] = (n >> 16) & 255
    poly_blk(1)
    poly_fin()
    var q = p + n
    if mode == 1 {
        i = 0
        while i < 16 {
            b[q + i] = tg[i]
            i = i + 1
        }
        return 1
    }
    var diff = 0
    i = 0
    while i < 16 {
        diff = diff + (tg[i] ^ b[q + i])
        i = i + 1
    }
    if diff == 0 {
        cha_xor(b, p, n, 1)
        return 1
    }
    return 0
end

# AEAD with caller-supplied key, nonce and associated data (an <= 16); see aead. Used by the vector test.
fn aead_test(key[], nonce[], aad[], an, b[], n, mode) pub
    setup()
    var i = 0
    while i < 12 {
        nn[i] = nonce[i]
        i = i + 1
    }
    i = 0
    while i < an {
        ad[i] = aad[i]
        i = i + 1
    }
    adn = an
    return aead(key, 0, b, 0, n, mode)
end

# ChaCha20 keystream block (RFC 8439 2.3.2): key[0..31], nonce[0..11], counter; 64 octets into o[].
fn chacha_test(key[], nonce[], ctr, o[]) pub
    setup()
    var i = 0
    while i < 12 {
        nn[i] = nonce[i]
        i = i + 1
    }
    cha_key(key, 0)
    cha_block(ctr)
    i = 0
    while i < 64 {
        o[i] = ks[i]
        i = i + 1
    }
    return 64
end
""")
E()

# --------------------------------------------------------------------------- X25519
# The field GF(2^255 - 19) is the Ed25519 module's: elements are ten 26-bit limbs in that module's pool, named
# by their position; positions 1140 .. 1299 are set aside for this ladder.
block(f"""
# RFC 7748 X25519: o[op .. op+32) = scalar k[kp .. kp+32) times the point with u-coordinate u[up .. up+32).
# Returns 1, or 0 when the result is all zero (a low-order input point).
# Montgomery ladder; the scalar only enters through the multiplier of the conditional swap, so the path taken,
# the array indices used and the number of instructions executed are the same for every scalar.
fn x25519(o[], op, k[], kp, u[], up) pub
    setup()
    `वक्रमुद्राॱवक्रसज्जा`()
    var i = 0
    while i < 32 {{
        sk[i] = k[kp + i]
        i = i + 1
    }}
    i = sk[0]
    sk[0] = i & 248
    i = sk[31]
    sk[31] = (i & 63) + 64
    `वक्रमुद्राॱक्षेपठनम्`(1140, u, up)
    `वक्रमुद्राॱक्षेलघु`(1150, 1)
    `वक्रमुद्राॱक्षेलघु`(1160, 0)
    `वक्रमुद्राॱक्षेलघु`(1180, 1)
    `वक्रमुद्राॱक्षेलघु`(1290, 121665)
    `वक्रमुद्राॱक्षेप्रति`(1170, 1140)
    var n = 255
    var prev = 0
    var kt = 0
    var swp = 0
    var by = 0
    while n > 0 {{
        n = n - 1
        by = sk[n >> 3]
        kt = (by >> (n & 7)) & 1
        swp = (prev + kt) & 1
        prev = kt
        `वक्रमुद्राॱक्षेविनिमयः`(1150, 1170, swp)
        `वक्रमुद्राॱक्षेविनिमयः`(1160, 1180, swp)
        `वक्रमुद्राॱक्षेयोगः`(1190, 1150, 1160)
        `वक्रमुद्राॱक्षेगुणः`(1200, 1190, 1190)
        `वक्रमुद्राॱक्षेवियोगः`(1210, 1150, 1160)
        `वक्रमुद्राॱक्षेगुणः`(1220, 1210, 1210)
        `वक्रमुद्राॱक्षेवियोगः`(1230, 1200, 1220)
        `वक्रमुद्राॱक्षेयोगः`(1240, 1170, 1180)
        `वक्रमुद्राॱक्षेवियोगः`(1250, 1170, 1180)
        `वक्रमुद्राॱक्षेगुणः`(1260, 1250, 1190)
        `वक्रमुद्राॱक्षेगुणः`(1270, 1240, 1210)
        `वक्रमुद्राॱक्षेयोगः`(1170, 1260, 1270)
        `वक्रमुद्राॱक्षेगुणः`(1170, 1170, 1170)
        `वक्रमुद्राॱक्षेवियोगः`(1180, 1260, 1270)
        `वक्रमुद्राॱक्षेगुणः`(1180, 1180, 1180)
        `वक्रमुद्राॱक्षेगुणः`(1180, 1140, 1180)
        `वक्रमुद्राॱक्षेगुणः`(1150, 1200, 1220)
        `वक्रमुद्राॱक्षेगुणः`(1160, 1230, 1290)
        `वक्रमुद्राॱक्षेयोगः`(1160, 1200, 1160)
        `वक्रमुद्राॱक्षेगुणः`(1160, 1230, 1160)
    }}
    `वक्रमुद्राॱक्षेविनिमयः`(1150, 1170, prev)
    `वक्रमुद्राॱक्षेविनिमयः`(1160, 1180, prev)
    `वक्रमुद्राॱक्षेव्युत्क्रमः`(1280, 1160)
    `वक्रमुद्राॱक्षेगुणः`(1280, 1150, 1280)
    `वक्रमुद्राॱक्षेलेखः`(1280, o, op)
    i = 0
    while i < 150 {{
        `वक्रमुद्राॱक्षेलघु`(1140 + i, 0)
        i = i + 10
    }}
    var acc = 0
    i = 0
    while i < 32 {{
        acc = acc + o[op + i]
        sk[i] = 0
        i = i + 1
    }}
    if acc == 0 {{
        return 0
    }}
    return 1
end
""")
E()

import gen_p256
import gen_x509
import gen_aes
import gen_rsa
gen_aes.emit(E, block)
gen_rsa.emit(E, block)
gen_x509.emit(E, block)
gen_p256.emit(E, block)

# --------------------------------------------------------------------------- TLS record layer and handshake
block("""
# ---- TLS 1.3 ----
fn tls_outlen() pub
    return outn
end

fn tls_state() pub
    return st
end

fn tls_alpn() pub
    return alpn
end

# Number of the alert this side sent (0 = none).
fn tls_alert() pub
    return alno
end

# Start a connection: the 32-octet private key of the certificate (an Ed25519 seed, or a P-256 scalar,
# big-endian, when the certificate holds an EC key on P-256), the DER certificate ct[0 .. cn), and 32 secret
# octets of entropy. Returns 1, or 0 when the certificate is longer than 8192 octets, cannot be read, or
# holds another kind of key.
fn tls_init(sd[], ct[], cn, en[]) pub
    setup()
    st = 9
    if cn > 8192 {
        return 0
    }
    if cn < 64 {
        return 0
    }
    var i = 0
    while i < 32 {
        seed[i] = sd[i]
        ent[i] = en[i]
        z32[i] = 0
        i = i + 1
    }
    i = 0
    while i < cn {
        cert[i] = ct[i]
        i = i + 1
    }
    certn = cn
    trn = 0
    hsn = 0
    sidn = 0
    enc = 0
    alpn = 0
    outn = 0
    rseq = 0
    wseq = 0
    alno = 0
    hrr = 0
    creq = 0
    cst = 0
    ccs = 0
    ccnl = 0
    tnow = 0
    sgerr = 0
    rvn = 0
    suite = 0
    hl = 32
    gkv[0] = 0
    gkv[1] = 0
    if cert_scan(cert, 0, certn) == 0 {
        return 0
    }
    skind = xkind
    ssig = xsig
    if skind == 0 {
        return 0
    }
    if skind > 2 {
        return 0
    }
    if skind == 1 {
        if xpkl != 32 {
            return 0
        }
        i = 0
        while i < 32 {
            spk[i] = cert[xpko + i]
            i = i + 1
        }
    }
    if skind == 2 {
        if xpkl != 65 {
            return 0
        }
    }
    st = 0
    return 1
end

# Ask the client for a certificate. ca[0 .. n) is one DER certificate, the trust anchor, with an Ed25519, a
# P-256 or an RSA-2048 key (RSA keys sign certificates only: the client's own key is Ed25519 or P-256). The client sends its certificate and up to two intermediate CA certificates; the chain is
# accepted when the last of them is signed by the anchor's key (a self-signed client certificate is accepted
# when it is the anchor itself). tm is the time in seconds since 1970 used for the validity periods, or 0 to
# skip them. Call after वाहसज्जा and before the first record. Returns 1, or 0 when ca[] cannot be used; the
# handshake then proceeds without asking.
fn tls_client_ca(ca[], n, tm) pub
    var i = 0
    if st != 0 {
        return 0
    }
    if n > 4096 {
        return 0
    }
    if n < 64 {
        return 0
    }
    while i < n {
        cca[i] = ca[i]
        i = i + 1
    }
    if cert_scan(cca, 0, n) == 0 {
        return 0
    }
    if xkind == 0 {
        return 0
    }
    if xkind < 3 {
        if xpkl != (32 + ((xkind - 1) * 33)) {
            return 0
        }
    }
    if xpkl > 300 {
        return 0
    }
    if xsul > 512 {
        return 0
    }
    if tm > 0 {
        if tm > xnaf {
            return 0
        }
    }
    i = 0
    while i < xpkl {
        capk[i] = cca[xpko + i]
        i = i + 1
    }
    i = 0
    while i < xsul {
        casub[i] = cca[xsuo + i]
        i = i + 1
    }
    casl = xsul
    capkl = xpkl
    cakind = xkind
    capl = xpl
    canco = xnco
    cance = xnce
    tnow = tm
    creq = 1
    return 1
end

# Revoked certificates: l[0 .. n) is a list of SHA-256 fingerprints (32 octets each, at most 64 of them) of
# client or intermediate certificates that must be refused. Call after वाहसज्जा. Returns how many were taken.
fn tls_revoked(l[], n) pub
    var i = 0
    rvn = n / 32
    if rvn > 64 {
        rvn = 64
    }
    while i < (rvn * 32) {
        rvk[i] = l[i]
        i = i + 1
    }
    return rvn
end

# 0 = no client certificate was asked for, 1 = asked and the client sent none,
# 2 = the client proved possession of a certificate signed by the configured key.
fn tls_peer() pub
    return ccs
end

# Common name of the verified client certificate into o[0 ..] (at most 63 octets); returns its length.
fn tls_peer_cn(o[]) pub
    var i = 0
    if ccs != 2 {
        return 0
    }
    while i < ccnl {
        o[i] = ccn[i]
        i = i + 1
    }
    return ccnl
end

# How the server certificate is signed: 1 Ed25519, 2 ecdsa-with-SHA256, 3 sha256WithRSAEncryption, 0 other.
# (A tls-server-end-point channel binding is the SHA-256 of the certificate for 2 and 3.)
fn tls_cert_sig() pub
    return ssig
end

# SHA-256 of the server certificate into o[0 .. 32): the tls-server-end-point channel binding (RFC 5929)
# of a certificate whose signature algorithm uses SHA-256. Returns 32, or 0 when no certificate is loaded.
fn tls_cert_hash(o[]) pub
    if certn == 0 {
        return 0
    }
    sha256(cert, 0, certn, o, 0)
    return 32
end

# Key of the server certificate: 1 Ed25519, 2 P-256.
fn tls_cert_key() pub
    return skind
end

# The cipher suite of this connection: 0 = TLS_CHACHA20_POLY1305_SHA256, 1 = TLS_AES_128_GCM_SHA256 (taken only
# when the client does not offer the first), 2 = TLS_AES_256_GCM_SHA384 (only when it offers neither).
fn tls_suite() pub
    return suite
end

# v0.9.9, kosha-front --sessions with TLS passed through: tls_front(1) lets records of type 251 in (see tls_record);
# tls_rcvd() = octets of records taken so far; tls_fromfront() = 1 when the last one had type 251; tls_plainrec
# writes s[sp .. sp+n) as one record of type 251 (in clear, for the front end only, which keeps it from the
# client) into o[0 ..] and returns its length.
fn tls_front(v) pub
    fend = v
    return 0
end

fn tls_rcvd() pub
    return rcvn
end

# 1 when the last record taken was of type 251 (the front end's own).
fn tls_fromfront() pub
    return lfr
end

fn tls_plainrec(s[], sp, n, o[]) pub
    var i = 0
    o[0] = 251
    o[1] = 3
    o[2] = 3
    o[3] = n >> 8
    o[4] = n & 255
    while i < n {
        o[5 + i] = s[sp + i]
        i = i + 1
    }
    return n + 5
end

# 1 when this handshake needed a HelloRetryRequest.
fn tls_retried() pub
    return hrr
end

# How many more octets are needed before b[0 .. n) holds one complete record.
# 0 = complete; 99999 = the header cannot be a TLS record (stop reading).
fn tls_need(b[], n) pub
    if n < 5 {
        return 5 - n
    }
    var t = b[0]
    if t < 20 {
        return 99999
    }
    if t > 23 {
        # 250 = keep-alive of a pass-through front end, 251 = its clear private record (see tls_record)
        if t < 250 {
            return 99999
        }
        if t > 251 {
            return 99999
        }
    }
    var ln = (b[3] << 8) + b[4]
    if ln > 16640 {
        return 99999
    }
    var tot = ln + 5
    if n < tot {
        return tot - n
    }
    return 0
end

# Per-record nonce: the 12-octet IV with the 64-bit sequence number XORed into its last 8 octets.
fn mk_nonce(iv[], seq)
    var i = 0
    var sf = 0
    while i < 4 {
        nn[i] = iv[i]
        i = i + 1
    }
    i = 0
    while i < 8 {
        sf = (7 - i) << 3
        nn[4 + i] = iv[4 + i] ^ ((seq >> sf) & 255)
        i = i + 1
    }
    return 0
end

# Append one protected record of inner type typ with payload s[sp .. sp+n) (n <= 16384) to o[outn ..].
fn seal_rec(o[], typ, s[], sp, n)
    var q = outn
    var ln = n + 17
    o[q] = 23
    o[q + 1] = 3
    o[q + 2] = 3
    o[q + 3] = ln >> 8
    o[q + 4] = ln & 255
    var i = 0
    while i < 5 {
        ad[i] = o[q + i]
        i = i + 1
    }
    adn = 5
    i = 0
    while i < n {
        o[q + 5 + i] = s[sp + i]
        i = i + 1
    }
    o[q + 5 + n] = typ
    mk_nonce(wiv, wseq)
    aead(wk, 0, o, q + 5, n + 1, 1)
    wseq = wseq + 1
    outn = q + 5 + ln
    return 0
end

# Put an alert into o[outn ..] (protected once keys exist). desc 0 is close_notify (warning, state 3);
# anything else is fatal (state 9).
fn send_alert(o[], desc)
    al[0] = 2
    al[1] = desc
    if desc == 0 {
        al[0] = 1
    }
    if enc == 1 {
        seal_rec(o, 21, al, 0, 2)
    } else {
        o[outn] = 21
        o[outn + 1] = 3
        o[outn + 2] = 3
        o[outn + 3] = 0
        o[outn + 4] = 2
        o[outn + 5] = al[0]
        o[outn + 6] = al[1]
        outn = outn + 7
    }
    alno = desc
    st = 9
    if desc == 0 {
        st = 3
    }
    return 0
end

# key and IV from a traffic secret
fn traffic_keys(sec[], k[], iv[])
    var n = lab_key()
    expand_label(sec, 0, lab, n, z32, 0, 0, 32 - ((suite & 1) << 4), k, 0)
    n = lab_iv()
    expand_label(sec, 0, lab, n, z32, 0, 0, 12, iv, 0)
    return 0
end

fn tr_hash()
    sha_init(hl)
    sha_upd(tr, 0, trn)
    sha_fin(th, 0)
    return 0
end

fn tr_add(a[], p, n)
    var i = 0
    while i < n {
        tr[trn + i] = a[p + i]
        i = i + 1
    }
    trn = trn + n
    return 0
end

# ---- ClientHello extensions; each scans hs[p .. p+n) and never reads past it ----
fn ext_versions(p, n)
    var e = p + n
    var q = p + 1
    while (q + 1) < e {
        if hs[q] == 3 {
            if hs[q + 1] == 4 {
                vok = 1
            }
        }
        q = q + 2
    }
    return 0
end

fn ext_sigalgs(p, n)
    var e = p + n
    var q = p + 2
    while (q + 1) < e {
        if hs[q] == 8 {
            if hs[q + 1] == 7 {
                sokone = 1
            }
        }
        if hs[q] == 4 {
            if hs[q + 1] == 3 {
                soktwo = 1
            }
        }
        q = q + 2
    }
    return 0
end

# supported_groups: does the client list x25519?
fn ext_groups(p, n)
    var e = p + n
    var q = p + 2
    while (q + 1) < e {
        if hs[q] == 0 {
            if hs[q + 1] == 29 {
                gok = 1
            }
        }
        q = q + 2
    }
    return 0
end

fn ext_keyshare(p, n)
    var e = p + n
    var q = p + 2
    var g = 0
    var kl = 0
    var i = 0
    while (q + 3) < e {
        g = (hs[q] << 8) + hs[q + 1]
        kl = (hs[q + 2] << 8) + hs[q + 3]
        q = q + 4
        if (q + kl) > e {
            return 0
        }
        if g == 29 {
            if kl == 32 {
                i = 0
                while i < 32 {
                    cpub[i] = hs[q + i]
                    i = i + 1
                }
                kok = 1
            }
        }
        q = q + kl
    }
    return 0
end
""")
ALPN = b"postgresql"
E("fn ext_alpn(p, n)")
E("    var e = p + n")
E("    var q = p + 2")
E("    var l = 0")
E("    var m = 0")
E("    while q < e {")
E("        l = hs[q]")
E("        q = q + 1")
E("        if (q + l) > e {")
E("            return 0")
E("        }")
E(f"        if l == {len(ALPN)} {{")
E("            m = 0")
for i, ch in enumerate(ALPN):
    E(f"            if hs[q + {i}] != {ch} {{")
    E("                m = 1")
    E("            }")
E("            if m == 0 {")
E("                alpn = 1")
E("            }")
E("        }")
E("        q = q + l")
E("    }")
E("    return 0")
E("end")
E()
block("""
# Parse the ClientHello in hs[0 .. hsn). Returns 0 when it is acceptable, 1000 when it is acceptable except
# that it has no x25519 key share although it lists the group (answer: HelloRetryRequest), else the alert number.
fn hello_parse()
    vok = 0
    kok = 0
    sokone = 0
    soktwo = 0
    gok = 0
    cok = 0
    alpn = 0
    var p = 38
    if hsn < 43 {
        return 50
    }
    sidn = hs[p]
    if sidn > 32 {
        return 47
    }
    p = p + 1
    if (p + sidn + 2) > hsn {
        return 50
    }
    var i = 0
    while i < sidn {
        sid[i] = hs[p + i]
        i = i + 1
    }
    p = p + sidn
    var cl = (hs[p] << 8) + hs[p + 1]
    p = p + 2
    if (p + cl + 1) > hsn {
        return 50
    }
    i = 0
    var cv = 0
    var ca = 0
    var cb = 0
    var cc = 0
    while (i + 1) < cl {
        if hs[p + i] == 19 {
            cv = hs[p + i + 1]
            if cv == 3 {
                cc = 1
            }
            if cv == 1 {
                ca = 1
            }
            if cv == 2 {
                cb = 1
            }
        }
        i = i + 2
    }
    # v0.9.10: TLS_CHACHA20_POLY1305_SHA256 before TLS_AES_128_GCM_SHA256 before TLS_AES_256_GCM_SHA384
    # (suite 0, 1, 2; csb is the second octet of the suite's number, hl the length of its hash)
    suite = 2
    csb = 2
    hl = 48
    if ca == 1 {
        suite = 1
        csb = 1
        hl = 32
    }
    if cc == 1 {
        suite = 0
        csb = 3
        hl = 32
    }
    cok = (ca + cb) + cc
    p = p + cl
    var ml = hs[p]
    p = p + 1 + ml
    if (p + 2) > hsn {
        return 70
    }
    var xl = (hs[p] << 8) + hs[p + 1]
    p = p + 2
    if (p + xl) != hsn {
        return 50
    }
    var et = 0
    var el = 0
    while (p + 3) < hsn {
        et = (hs[p] << 8) + hs[p + 1]
        el = (hs[p + 2] << 8) + hs[p + 3]
        p = p + 4
        if (p + el) > hsn {
            return 50
        }
        if et == 43 {
            ext_versions(p, el)
        }
        if et == 51 {
            ext_keyshare(p, el)
        }
        if et == 13 {
            ext_sigalgs(p, el)
        }
        if et == 16 {
            ext_alpn(p, el)
        }
        if et == 10 {
            ext_groups(p, el)
        }
        p = p + el
    }
    if vok == 0 {
        return 70
    }
    if cok == 0 {
        return 40
    }
    if skind == 2 {
        if soktwo == 0 {
            return 40
        }
    } else {
        if sokone == 0 {
            return 40
        }
    }
    if kok == 0 {
        if gok == 0 {
            return 40
        }
        if hrr == 1 {
            return 47
        }
        return 1000
    }
    return 0
end

# Parse-only entry for tests: ch[0 .. n) is a ClientHello handshake message. Returns the alert number or 0.
fn hello_test(ch[], n) pub
    setup()
    var i = 0
    while i < n {
        hs[i] = ch[i]
        i = i + 1
    }
    hsn = n
    return hello_parse()
end

# Ephemeral key and server random from the entropy and the ClientHello, then both X25519 operations.
# Returns 1, or 0 when the shared secret is all zero.
fn hello_keys()
    sha_init(32)
    sha_upd(hs, 0, hsn)
    sha_fin(mb, 1)
    mb[0] = 1
    hmac(ent, 0, 32, mb, 0, 33, spriv, 0)
    mb[0] = 2
    hmac(ent, 0, 32, mb, 0, 33, srnd, 0)
    x25519(spub, 0, spriv, 0, nine, 0)
    return x25519(shs, 0, spriv, 0, cpub, 0)
end

# ServerHello into fl[0 ..]; returns its length.
fn build_server_hello()
    var n = 86 + sidn
    fl[0] = 2
    fl[1] = 0
    fl[2] = 0
    fl[3] = n
    fl[4] = 3
    fl[5] = 3
    var i = 0
    while i < 32 {
        fl[6 + i] = srnd[i]
        i = i + 1
    }
    fl[38] = sidn
    i = 0
    while i < sidn {
        fl[39 + i] = sid[i]
        i = i + 1
    }
    var q = 39 + sidn
    fl[q] = 19
    fl[q + 1] = csb
    fl[q + 2] = 0
    fl[q + 3] = 0
    fl[q + 4] = 46
    fl[q + 5] = 0
    fl[q + 6] = 43
    fl[q + 7] = 0
    fl[q + 8] = 2
    fl[q + 9] = 3
    fl[q + 10] = 4
    fl[q + 11] = 0
    fl[q + 12] = 51
    fl[q + 13] = 0
    fl[q + 14] = 36
    fl[q + 15] = 0
    fl[q + 16] = 29
    fl[q + 17] = 0
    fl[q + 18] = 32
    i = 0
    while i < 32 {
        fl[q + 19 + i] = spub[i]
        i = i + 1
    }
    return n + 4
end

# Early secret, handshake secret, handshake traffic secrets and keys, master secret.
fn schedule_handshake()
    var n = 0
    hext(z32, z32, der)
    sha_init(hl)
    sha_fin(eh, 0)
    n = lab_derived()
    expand_label(der, 0, lab, n, eh, 0, hl, hl, der, 0)
    hmacx(hl, der, 0, hl, shs, 0, 32, hss, 0)
    tr_hash()
    n = lab_chs()
    expand_label(hss, 0, lab, n, th, 0, hl, hl, chs, 0)
    n = lab_shs()
    expand_label(hss, 0, lab, n, th, 0, hl, hl, shx, 0)
    n = lab_derived()
    expand_label(hss, 0, lab, n, eh, 0, hl, hl, der, 0)
    hext(der, z32, ms)
    traffic_keys(shx, wk, wiv)
    traffic_keys(chs, rk, riv)
    wseq = 0
    rseq = 0
    enc = 1
    return 0
end
""")
CV = b" " * 64 + b"TLS 1.3, server CertificateVerify" + b"\x00"
assert len(CV) == 98
E("# EncryptedExtensions, Certificate, CertificateVerify and Finished into fl[0 .. flen); the transcript and")
E("# the application traffic secrets follow.")
CVS = b"TLS 1.3, server CertificateVerify"
CVC = b"TLS 1.3, client CertificateVerify"
def lit(arr, pos, data, ind="    "):
    """Statements that put the octets data at arr[pos ..] (pos is an expression or a number)."""
    out = []
    k = 0
    while k < len(data):
        ch = data[k:k + 7]
        at = f"{pos} + {k}" if (k and not isinstance(pos, int)) else (str(pos + k) if isinstance(pos, int) else str(pos))
        out.append(f"{ind}pk({arr}, {at}, {int.from_bytes(ch, 'little')}, {len(ch)})")
        k += 7
    return out


E("# The octets a CertificateVerify signature covers into cvm[0 .. 98 + hl): 64 spaces, the context string of the")
E("# server (c = 115) or the client (c = 99), a zero octet and the transcript hash th[] (hl octets).")
E("fn cv_text(c)")
E("    var i = 0")
E("    while i < 64 {")
E("        cvm[i] = 32")
E("        i = i + 1")
E("    }")
for ln in lit("cvm", 64, CVS + b"\x00"):
    E(ln)
E("    if c == 99 {")
for ln in lit("cvm", 73, b"client", "        "):
    E(ln)
E("    }")
E("    i = 0")
E("    while i < hl {")
E("        cvm[98 + i] = th[i]")
E("        i = i + 1")
E("    }")
E("    return 0")
E("end")
E()
E("fn build_flight()")
block("""
    var q = 0
    var i = 0
    var n = 0
    fl[0] = 8
    fl[1] = 0
    fl[2] = 0
    if alpn == 1 {
        fl[3] = 19
        fl[4] = 0
        fl[5] = 17
        fl[6] = 0
        fl[7] = 16
        fl[8] = 0
        fl[9] = 13
        fl[10] = 0
        fl[11] = 11
        fl[12] = 10
""")
for i, ch in enumerate(ALPN):
    E(f"        fl[{13 + i}] = {ch}")
block("""
        q = 23
    } else {
        fl[3] = 2
        fl[4] = 0
        fl[5] = 0
        q = 6
    }
    if creq == 1 {
        fl[q] = 13
        fl[q + 1] = 0
        fl[q + 2] = 0
        fl[q + 3] = 25
        fl[q + 4] = 0
        fl[q + 5] = 0
        fl[q + 6] = 22
        fl[q + 7] = 0
        fl[q + 8] = 13
        fl[q + 9] = 0
        fl[q + 10] = 6
        fl[q + 11] = 0
        fl[q + 12] = 4
        fl[q + 13] = 8
        fl[q + 14] = 7
        fl[q + 15] = 4
        fl[q + 16] = 3
        fl[q + 17] = 0
        fl[q + 18] = 50
        fl[q + 19] = 0
        fl[q + 20] = 8
        fl[q + 21] = 0
        fl[q + 22] = 6
        fl[q + 23] = 8
        fl[q + 24] = 7
        fl[q + 25] = 4
        fl[q + 26] = 3
        fl[q + 27] = 4
        fl[q + 28] = 1
        q = q + 29
    }
    n = certn + 9
    fl[q] = 11
    fl[q + 1] = 0
    fl[q + 2] = n >> 8
    fl[q + 3] = n & 255
    fl[q + 4] = 0
    n = certn + 5
    fl[q + 5] = 0
    fl[q + 6] = n >> 8
    fl[q + 7] = n & 255
    fl[q + 8] = 0
    fl[q + 9] = certn >> 8
    fl[q + 10] = certn & 255
    i = 0
    while i < certn {
        fl[q + 11 + i] = cert[i]
        i = i + 1
    }
    q = q + 11 + certn
    fl[q] = 0
    fl[q + 1] = 0
    q = q + 2
    tr_add(fl, 0, q)
    tr_hash()
""")
block("""
    cv_text(115)
    fl[q] = 15
    fl[q + 1] = 0
    fl[q + 2] = 0
    fl[q + 6] = 0
    if skind == 2 {
        sha256(cvm, 0, 98 + hl, cvh, 0)
        n = ec_sign(cvh, 0, fl, q + 8)
        if n == 0 {
            sgerr = 1
        }
        fl[q + 3] = n + 4
        fl[q + 4] = 4
        fl[q + 5] = 3
        fl[q + 7] = n
    } else {
        `वक्रमुद्राॱज्ञातमुद्रा`(seed, spk, cvm, 98 + hl, sg)
        n = 64
        fl[q + 3] = 68
        fl[q + 4] = 8
        fl[q + 5] = 7
        fl[q + 7] = 64
        i = 0
        while i < 64 {
            fl[q + 8 + i] = sg[i]
            i = i + 1
        }
    }
    tr_add(fl, q, n + 8)
    q = q + n + 8
    tr_hash()
    n = lab_fin()
    expand_label(shx, 0, lab, n, z32, 0, 0, hl, fk, 0)
    fl[q] = 20
    fl[q + 1] = 0
    fl[q + 2] = 0
    fl[q + 3] = hl
    hmacx(hl, fk, 0, hl, th, 0, hl, fl, q + 4)
    tr_add(fl, q, hl + 4)
    q = q + hl + 4
    flen = q
    tr_hash()
    n = lab_cap()
    expand_label(ms, 0, lab, n, th, 0, hl, hl, cap, 0)
    n = lab_sap()
    expand_label(ms, 0, lab, n, th, 0, hl, hl, sap, 0)
    n = lab_fin()
    expand_label(chs, 0, lab, n, z32, 0, 0, hl, cfk, 0)
    return 0
end

# The client has no usable key share: HelloRetryRequest naming x25519, then ChangeCipherSpec. The transcript
# starts again with a message_hash of the first ClientHello (RFC 8446 4.4.1).
fn hello_retry(o[])
    var n = 52 + sidn
    var i = 0
    var q = 0
    sha_init(hl)
    sha_upd(hs, 0, hsn)
    sha_fin(tr, 4)
    tr[0] = 254
    tr[1] = 0
    tr[2] = 0
    tr[3] = hl
    trn = 4 + hl
    fl[0] = 2
    fl[1] = 0
    fl[2] = 0
    fl[3] = n
    fl[4] = 3
    fl[5] = 3
""")
import hashlib as _hl
HRR_RANDOM = _hl.sha256(b"HelloRetryRequest").digest()
assert HRR_RANDOM.hex() == "cf21ad74e59a6111be1d8c021e65b891c2a211167abb8c5e079e09e2c8a8339c"
for i, ch in enumerate(HRR_RANDOM):
    E(f"    fl[{6 + i}] = {ch}")
block("""
    fl[38] = sidn
    while i < sidn {
        fl[39 + i] = sid[i]
        i = i + 1
    }
    q = 39 + sidn
    fl[q] = 19
    fl[q + 1] = csb
    fl[q + 2] = 0
    fl[q + 3] = 0
    fl[q + 4] = 12
    fl[q + 5] = 0
    fl[q + 6] = 43
    fl[q + 7] = 0
    fl[q + 8] = 2
    fl[q + 9] = 3
    fl[q + 10] = 4
    fl[q + 11] = 0
    fl[q + 12] = 51
    fl[q + 13] = 0
    fl[q + 14] = 2
    fl[q + 15] = 0
    fl[q + 16] = 29
    n = n + 4
    tr_add(fl, 0, n)
    o[0] = 22
    o[1] = 3
    o[2] = 3
    o[3] = 0
    o[4] = n
    i = 0
    while i < n {
        o[5 + i] = fl[i]
        i = i + 1
    }
    q = 5 + n
    o[q] = 20
    o[q + 1] = 3
    o[q + 2] = 3
    o[q + 3] = 0
    o[q + 4] = 1
    o[q + 5] = 1
    outn = q + 6
    hrr = 1
    hsn = 0
    return 0
end

# A complete ClientHello is in hs[0 .. hsn): answer with ServerHello, ChangeCipherSpec and the protected flight.
fn client_hello(o[])
    var a = hello_parse()
    if a == 1000 {
        hello_retry(o)
        return 0
    }
    if a != 0 {
        send_alert(o, a)
        return 0
    }
    tr_add(hs, 0, hsn)
    var ok = hello_keys()
    if ok == 0 {
        send_alert(o, 47)
        return 0
    }
    var n = build_server_hello()
    tr_add(fl, 0, n)
    o[0] = 22
    o[1] = 3
    o[2] = 3
    o[3] = 0
    o[4] = n
    var i = 0
    while i < n {
        o[5 + i] = fl[i]
        i = i + 1
    }
    var q = 5 + n
    outn = q
    if hrr == 0 {
        o[q] = 20
        o[q + 1] = 3
        o[q + 2] = 3
        o[q + 3] = 0
        o[q + 4] = 1
        o[q + 5] = 1
        outn = q + 6
    }
    schedule_handshake()
    build_flight()
    if sgerr == 1 {
        enc = 0
        outn = 0
        send_alert(o, 80)
        return 0
    }
    seal_rec(o, 22, fl, 0, flen)
    traffic_keys(sap, wk, wiv)
    wseq = 0
    hsn = 0
    i = 0
    while i < 32 {
        spriv[i] = 0
        shs[i] = 0
        i = i + 1
    }
    cst = creq
    ccs = creq
    st = 1
    return 0
end

# Handshake octets that arrived unprotected (state 0): collect until the ClientHello is complete.
fn hs_plain(r[], n, o[])
    var i = 5
    if (hsn + n) > 16640 {
        send_alert(o, 50)
        return 0
    }
    while i < n {
        hs[hsn] = r[i]
        hsn = hsn + 1
        i = i + 1
    }
    if hsn < 4 {
        return 0
    }
    if hs[0] != 1 {
        send_alert(o, 10)
        return 0
    }
    var need = (hs[1] << 16) + (hs[2] << 8) + hs[3] + 4
    if need > 16000 {
        send_alert(o, 50)
        return 0
    }
    if hsn < need {
        return 0
    }
    if hsn > need {
        send_alert(o, 10)
        return 0
    }
    client_hello(o)
    return 0
end

# 1 when hs[sp .. sp+sl) is a signature of kind sa (1 Ed25519, 2 ecdsa-with-SHA256, 3 sha256WithRSAEncryption)
# over hs[tp .. tp+tl) by the key of kind kq (1 Ed25519, 2 P-256, 3 RSA) at k[ko .. ko+kl).
fn sig_ok(sa, tp, tl, sp, sl, kq, k[], ko, kl)
    var i = 0
    if sa != kq {
        return 0
    }
    if sa == 3 {
        sha256(hs, tp, tl, cvh, 0)
        return rs_verify(cvh, hs, sp, sl, k, ko, kl)
    }
    if sa == 2 {
        sha256(hs, tp, tl, cvh, 0)
        return ec_verify(cvh, 0, hs, sp, sl, k, ko)
    }
    if sa != 1 {
        return 0
    }
    if sl != 64 {
        return 0
    }
    if tl > 1024 {
        return 0
    }
    while i < tl {
        vm[i] = hs[tp + i]
        i = i + 1
    }
    i = 0
    while i < 64 {
        vs[i] = hs[sp + i]
        i = i + 1
    }
    i = 0
    while i < 32 {
        vk[i] = k[ko + i]
        i = i + 1
    }
    return `वक्रमुद्राॱहस्ताक्षरपरीक्षा`(vk, vm, tl, vs)
end

# 1 when hs[p .. p+n) is hs[q .. q+m) or (wh = 1) the anchor's subject.
fn name_eq(p, n, q, m, wh)
    var i = 0
    var d = 0
    if wh == 1 {
        if n != casl {
            return 0
        }
        while i < n {
            d = d + (hs[p + i] ^ casub[i])
            i = i + 1
        }
    } else {
        if n != m {
            return 0
        }
        while i < n {
            d = d + (hs[p + i] ^ hs[q + i])
            i = i + 1
        }
    }
    if d == 0 {
        return 1
    }
    return 0
end

# Check the client's certificate list hs[p0 .. e): the client certificate, then up to two intermediate CA
# certificates, each signing the one before it; the last one sent must be signed by the anchor. Every
# certificate must be inside its validity period (when the time is known), must not be on the revocation list,
# must not carry an unknown critical extension, and must allow client authentication when it restricts its
# use. v0.9.10: the names of every certificate below an intermediate CA or the anchor that carries
# nameConstraints must satisfy them (nc_all; alert 42 otherwise). Returns 0 when the chain is accepted (the client's key is then in cpk[], its kind in ckind, its common
# name in ccn[]), else the alert number.
fn chain_check(p0, e)
    var p = p0
    var idx = 0
    var cl = 0
    var i = 0
    var q = 0
    var ptp = 0
    var ptl = 0
    var psp = 0
    var psl = 0
    var psa = 0
    var pio = 0
    var pil = 0
    var d = 0
    while idx < 4 {
        if idx > 0 {
            if name_eq(pio, pil, 0, 0, 1) == 1 {
                if (capl + 1) < idx {
                    return 48
                }
                if sig_ok(psa, ptp, ptl, psp, psl, cakind, capk, 0, capkl) != 1 {
                    return 48
                }
                if nc_all(cca, canco, cance, idx) == 0 {
                    return 42
                }
                return 0
            }
        }
        if idx == 3 {
            return 48
        }
        if (p + 3) > e {
            return 48
        }
        cl = (hs[p] << 16) + (hs[p + 1] << 8) + hs[p + 2]
        p = p + 3
        if (p + cl + 2) > e {
            return 50
        }
        if cl > 4096 {
            return 42
        }
        if cert_scan(hs, p, cl) == 0 {
            return 42
        }
        if xcrit == 1 {
            return 43
        }
        if xeku == 2 {
            return 43
        }
        if xkind == 0 {
            return 43
        }
        if xkind < 3 {
            if xpkl != (32 + ((xkind - 1) * 33)) {
                return 42
            }
        } else {
            if idx == 0 {
                return 43
            }
            if xpkl > 300 {
                return 42
            }
        }
        q = der_hdr(hs, xsuo, xsuo + xsul)
        nso[idx] = dval
        nsl[idx] = dlen
        nao[idx] = xsao
        nae[idx] = xsae
        if idx > 0 {
            if nc_all(hs, xnco, xnce, idx) == 0 {
                return 42
            }
        }
        sha256(hs, p, cl, cvh, 0)
        q = 0
        while q < rvn {
            i = 0
            d = 0
            while i < 32 {
                d = d + (cvh[i] ^ rvk[(q * 32) + i])
                i = i + 1
            }
            if d == 0 {
                return 44
            }
            q = q + 1
        }
        if tnow > 0 {
            if tnow < xnbf {
                return 42
            }
            if tnow > xnaf {
                return 45
            }
        }
        if idx == 0 {
            if (xku & 65664) == 0 {
                return 43
            }
            if xcnl > 63 {
                return 42
            }
            ckind = xkind
            i = 0
            while i < xpkl {
                cpk[i] = hs[xpko + i]
                i = i + 1
            }
            i = 0
            while i < xcnl {
                ccn[i] = hs[xcno + i]
                i = i + 1
            }
            ccnl = xcnl
        } else {
            if xca != 1 {
                return 48
            }
            if (xku & 65540) == 0 {
                return 48
            }
            if (xpl + 1) < idx {
                return 48
            }
            if name_eq(pio, pil, xsuo, xsul, 0) == 0 {
                return 48
            }
            if sig_ok(psa, ptp, ptl, psp, psl, xkind, hs, xpko, xpkl) != 1 {
                return 48
            }
        }
        ptp = xtbs
        ptl = xtbl
        psp = xsgo
        psl = xsgl
        psa = xsig
        pio = xiso
        pil = xisl
        p = p + cl
        p = p + 2 + ((hs[p] << 8) + hs[p + 1])
        if p > e {
            return 50
        }
        idx = idx + 1
    }
    return 48
end

# The client's Certificate message hs[0 .. n). An empty list is "no certificate" (tls_peer stays 1).
fn client_cert(n, o[])
    if n < 8 {
        send_alert(o, 50)
        return 0
    }
    if hs[4] != 0 {
        send_alert(o, 47)
        return 0
    }
    var ll = (hs[5] << 16) + (hs[6] << 8) + hs[7]
    if (ll + 8) != n {
        send_alert(o, 50)
        return 0
    }
    if ll == 0 {
        tr_add(hs, 0, n)
        cst = 0
        return 0
    }
    var a = chain_check(8, n)
    if a != 0 {
        send_alert(o, a)
        return 0
    }
    tr_add(hs, 0, n)
    cst = 2
    return 0
end

# The client's CertificateVerify hs[0 .. n): a signature by the certificate's key over the transcript, Ed25519
# (0x0807) or ecdsa_secp256r1_sha256 (0x0403) according to the key.
fn client_cv(n, o[])
    var i = 0
    var sl = 0
    if n < 9 {
        send_alert(o, 50)
        return 0
    }
    sl = (hs[6] << 8) + hs[7]
    if (sl + 8) != n {
        send_alert(o, 50)
        return 0
    }
    if ((hs[4] << 8) + hs[5]) != (2055 - ((ckind - 1) * 1028)) {
        send_alert(o, 47)
        return 0
    }
    tr_hash()
    cv_text(99)
    if ckind == 2 {
        sha256(cvm, 0, 98 + hl, cvh, 0)
        i = ec_verify(cvh, 0, hs, 8, sl, cpk, 0)
    } else {
        if sl != 64 {
            send_alert(o, 50)
            return 0
        }
        while i < 64 {
            vs[i] = hs[8 + i]
            i = i + 1
        }
        i = `वक्रमुद्राॱहस्ताक्षरपरीक्षा`(cpk, cvm, 98 + hl, vs)
    }
    if i != 1 {
        send_alert(o, 51)
        return 0
    }
    tr_add(hs, 0, n)
    cst = 0
    ccs = 2
    return 0
end

# One complete handshake message of the client's flight, hs[0 .. n): Certificate and CertificateVerify when a
# certificate was asked for, then Finished.
fn client_msg(n, o[])
    var i = 0
    var diff = 0
    var t = hs[0]
    if cst == 1 {
        if t != 11 {
            send_alert(o, 10)
            return 0
        }
        client_cert(n, o)
        return 0
    }
    if cst == 2 {
        if t != 15 {
            send_alert(o, 10)
            return 0
        }
        client_cv(n, o)
        return 0
    }
    if t != 20 {
        send_alert(o, 10)
        return 0
    }
    if n != (hl + 4) {
        send_alert(o, 50)
        return 0
    }
    tr_hash()
    hmacx(hl, cfk, 0, hl, th, 0, hl, cvd, 0)
    while i < hl {
        diff = diff + (hs[4 + i] ^ cvd[i])
        i = i + 1
    }
    if diff != 0 {
        send_alert(o, 51)
        return 0
    }
    traffic_keys(cap, rk, riv)
    rseq = 0
    st = 2
    return 0
end

# Protected handshake octets pl[0 .. m) while the client's flight is expected: collect them and handle each
# complete message. Messages may share a record or be split over several.
fn hs_flight(pl[], m, o[])
    var i = 0
    var j = 0
    var need = 0
    var run = 1
    if (hsn + m) > 16640 {
        send_alert(o, 50)
        return 0
    }
    while i < m {
        hs[hsn] = pl[i]
        hsn = hsn + 1
        i = i + 1
    }
    while run == 1 {
        run = 0
        if hsn > 3 {
            need = (hs[1] << 16) + (hs[2] << 8) + hs[3] + 4
            if need > 5000 {
                send_alert(o, 50)
                return 0
            }
            if (hsn + 1) > need {
                client_msg(need, o)
                if st == 9 {
                    return 0
                }
                j = need
                while j < hsn {
                    hs[j - need] = hs[j]
                    j = j + 1
                }
                hsn = hsn - need
                if st == 1 {
                    run = 1
                } else {
                    if hsn > 0 {
                        send_alert(o, 10)
                        return 0
                    }
                }
            }
        }
    }
    return 0
end

# A protected handshake message pl[0 .. m): part of the client's flight (state 1) or a KeyUpdate (state 2).
fn hs_enc(pl[], m, o[])
    var n = 0
    if st == 1 {
        hs_flight(pl, m, o)
        return 0
    }
    if m != 5 {
        send_alert(o, 10)
        return 0
    }
    if pl[0] != 24 {
        send_alert(o, 10)
        return 0
    }
    if pl[3] != 1 {
        send_alert(o, 50)
        return 0
    }
    if pl[4] > 1 {
        send_alert(o, 47)
        return 0
    }
    n = lab_upd()
    expand_label(cap, 0, lab, n, z32, 0, 0, hl, cap, 0)
    traffic_keys(cap, rk, riv)
    rseq = 0
    if pl[4] == 1 {
        al[0] = 24
        al[1] = 0
        al[2] = 0
        al[3] = 1
        al[4] = 0
        seal_rec(o, 22, al, 0, 5)
        n = lab_upd()
        expand_label(sap, 0, lab, n, z32, 0, 0, hl, sap, 0)
        traffic_keys(sap, wk, wiv)
        wseq = 0
    }
    return 0
end

# A protected record r[0 .. n): open it into pl[]; returns the number of application octets.
fn rec_enc(r[], n, o[], pl[])
    var ln = n - 5
    if ln < 17 {
        send_alert(o, 50)
        return 0
    }
    var i = 0
    while i < 5 {
        ad[i] = r[i]
        i = i + 1
    }
    adn = 5
    i = 0
    while i < ln {
        pl[i] = r[5 + i]
        i = i + 1
    }
    mk_nonce(riv, rseq)
    var ok = aead(rk, 0, pl, 0, ln - 16, 0)
    if ok == 0 {
        send_alert(o, 20)
        return 0
    }
    rseq = rseq + 1
    var m = ln - 16
    var z = 1
    while z == 1 {
        z = 0
        if m > 0 {
            if pl[m - 1] == 0 {
                m = m - 1
                z = 1
            }
        }
    }
    if m == 0 {
        send_alert(o, 10)
        return 0
    }
    m = m - 1
    var ct = pl[m]
    if ct == 23 {
        if st != 2 {
            send_alert(o, 10)
            return 0
        }
        return m
    }
    if ct == 21 {
        if m != 2 {
            send_alert(o, 50)
            return 0
        }
        if pl[1] == 0 {
            send_alert(o, 0)
            return 0
        }
        st = 9
        return 0
    }
    if ct == 22 {
        hs_enc(pl, m, o)
        return 0
    }
    send_alert(o, 10)
    return 0
end

# Process one complete record r[0 .. n) (see खण्डापेक्षा). Octets to send go to o[0 .. निर्गमदैर्घ्यम्());
# the return value is the number of application octets placed in pl[].
fn tls_record(r[], n, o[], pl[]) pub
    outn = 0
    if st > 2 {
        return 0
    }
    if n < 5 {
        send_alert(o, 50)
        return 0
    }
    var t = r[0]
    var ln = (r[3] << 8) + r[4]
    if (ln + 5) != n {
        send_alert(o, 50)
        return 0
    }
    if ln > 16640 {
        send_alert(o, 22)
        return 0
    }
    rcvn = rcvn + n
    lfr = 0
    # v0.9.8: an EMPTY record of type 250 is dropped. kosha-front --tls-passthrough puts one between the
    # client's records while the client is silent, so that the machine's 30 s limit on a silent socket does
    # not end an idle session. It carries nothing and changes nothing here (no key, no sequence number).
    if t == 250 {
        if ln == 0 {
            return 0
        }
    }
    # v0.9.9: a record of type 251 comes from kosha-front --sessions --tls-passthrough (which refuses such records
    # from clients) once the server process has seen the front end's number (tls_front): its content is the front
    # end's private messages in clear, handed on like application data. Refused otherwise and before the handshake.
    if t == 251 {
        if fend == 1 {
            if st == 2 {
                lfr = 1
                var i = 0
                while i < ln {
                    pl[i] = r[5 + i]
                    i = i + 1
                }
                return ln
            }
        }
        send_alert(o, 10)
        return 0
    }
    if t == 20 {
        if st == 2 {
            send_alert(o, 10)
            return 0
        }
        if ln != 1 {
            send_alert(o, 10)
        }
        return 0
    }
    if t == 21 {
        st = 9
        if ln == 2 {
            if r[6] == 0 {
                st = 3
            }
        }
        return 0
    }
    if t == 22 {
        if st != 0 {
            send_alert(o, 10)
            return 0
        }
        if ln == 0 {
            send_alert(o, 10)
            return 0
        }
        hs_plain(r, n, o)
        return 0
    }
    if t == 23 {
        if st == 0 {
            send_alert(o, 10)
            return 0
        }
        return rec_enc(r, n, o, pl)
    }
    send_alert(o, 10)
    return 0
end

# Protect s[sp .. sp+n) as application data, split into records of at most 16384 octets, into o[0 ..].
# Returns the number of octets to send (0 when the connection is not open).
fn tls_seal(s[], sp, n, o[]) pub
    outn = 0
    if st != 2 {
        return 0
    }
    var done = 0
    var c = 0
    while done < n {
        c = n - done
        if c > 16384 {
            c = 16384
        }
        seal_rec(o, 23, s, sp + done, c)
        done = done + c
    }
    return outn
end

# close_notify into o[0 ..]; returns the number of octets to send. The connection is closed afterwards.
fn tls_close(o[]) pub
    outn = 0
    if st == 2 {
        send_alert(o, 0)
        return outn
    }
    if st == 1 {
        send_alert(o, 0)
        return outn
    }
    st = 3
    return 0
end
""")



def peephole(lines):
    """Runs of constant stores into consecutive elements of one byte array become pk() calls: a store costs
    about 93 octets of image, a call about 64 whatever the number of octets (up to 7) it writes."""
    import re
    barr = {n for n, t, _ in GARR if t == "b"}
    pat = re.compile(r"^(\s*)(\w+)\[(.*)\] = (\d+|0x[0-9a-fA-F]+)$")
    out = []
    params = set()
    run = []   # (indent, arr, base, off, val)

    def flush():
        k = 0
        while k < len(run):
            ch = run[k:k + 7]
            ind, arr, base, off, _ = ch[0]
            if len(run) == 1:
                at = base if off == 0 and base else (f"{base} + {off}" if base else str(off))
                out.append(f"{ind}{arr}[{at}] = {ch[0][4]}")
            else:
                at = (f"{base} + {off}" if off else base) if base else str(off)
                v = sum(c[4] << (8 * j) for j, c in enumerate(ch))
                out.append(f"{ind}pk({arr}, {at}, {v}, {len(ch)})")
            k += 7
        run.clear()

    for ln in lines:
        m = re.match(r"^fn \w+\((.*?)\)", ln)
        if m:
            flush()
            params = {q.strip()[:-2] for q in m.group(1).split(",") if q.strip().endswith("[]")}
            out.append(ln)
            continue
        m = pat.match(ln)
        if m and (m.group(2) in barr or m.group(2) in params) and int(m.group(4), 0) < 256:
            ind, arr, idx, val = m.group(1), m.group(2), m.group(3).strip(), int(m.group(4), 0)
            mm = re.match(r"^(.*\S)\s*\+\s*(\d+)$", idx)
            if re.fullmatch(r"\d+", idx):
                base, off = "", int(idx)
            elif mm and "(" not in mm.group(1) and "[" not in mm.group(1):
                base, off = mm.group(1), int(mm.group(2))
            elif re.fullmatch(r"\w+", idx):
                base, off = idx, 0
            else:
                flush()
                out.append(ln)
                continue
            if run and (run[-1][0], run[-1][1], run[-1][2]) == (ind, arr, base) and run[-1][3] + 1 == off:
                run.append((ind, arr, base, off, val))
            else:
                flush()
                run.append((ind, arr, base, off, val))
            continue
        flush()
        out.append(ln)
    flush()
    return out


L[:] = peephole(L)
SRC = "\n".join(L) + "\n"

# a local or parameter must never share a name with a module array or scalar
import re as _re
_glob = {n for n, _, _ in GARR} | set(_re.findall(r"^global (\w+)", SRC, _re.M))
_fns = set(_re.findall(r"^fn (\w+)", SRC, _re.M))
for _m in _re.finditer(r"^fn (\w+)\((.*?)\)", SRC, _re.M):
    for _p in _m.group(2).split(","):
        _p = _p.strip().rstrip("w").rstrip("[]")
        assert _p not in _glob and _p not in _fns, f"parameter {_p} of {_m.group(1)} shadows a module name"
for _v in set(_re.findall(r"^\s*var (\w+)", SRC, _re.M)):
    assert _v not in _glob and _v not in _fns, f"local {_v} shadows a module name"


def generate():
    return compile_dsl(SRC, NAMES)


if __name__ == "__main__":
    text = generate()
    if sys.argv[1] == "--check":
        cur = open(sys.argv[2], encoding="utf-8").read()
        sys.exit(0 if cur == text else 1)
    open(sys.argv[1], "w", encoding="utf-8").write(text)
