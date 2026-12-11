#!/usr/bin/env python3
"""Writes a vector-test program for src/tls13.t1.

    python3 tools/tls/mktest.py OUT.t1 [mode] [k/n]

mode "all" (default): every published vector below; prints "NN PASS|FAIL" per check, then
"TOTAL passed/total", and returns the number of failures from the entry routine.
Other modes are single operations used for measurements:
    base | x25519-a | x25519-b | x25519-1000 | seal1k | open1k | sha1k
The expected values are the RFC values in ref.py (which re-derives every one of them in Python
when imported) or, for inputs without a published answer, the output of that reference.
Entry point: module गुप्तवाहपरीक्षा, routine मुख्यम्.
"""
import hashlib
import hmac
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ref
from gen import NAMES
from t1dsl import compile_dsl

assert not ref.selfcheck(), "reference does not reproduce the published vectors"


def F(name):
    return f"`गुप्तवाहःॱ{NAMES[name]}`"


L = []
E = L.append
fills = []
tests = []
labels = []
E("module tlstest")
E("import `अष्टक`")
E("import `गुप्तवाहः`")
for a in ["ia", "ib", "ic", "exp", "res"]:
    E(f"garr {a} b 4200")
E("global fails = 0")
E("global total = 0")
E("""
fn prn(v)
    `अष्टकॱमुद्रणम्`(48 + (v / 10) % 10)
    `अष्टकॱमुद्रणम्`(48 + v % 10)
    return 0
end

fn report(ok)
    total = total + 1
    prn(total)
    `अष्टकॱमुद्रणम्`(32)
    if ok == 1 {
        `अष्टकॱमुद्रणम्`(80)
        `अष्टकॱमुद्रणम्`(65)
        `अष्टकॱमुद्रणम्`(83)
        `अष्टकॱमुद्रणम्`(83)
    } else {
        fails = fails + 1
        `अष्टकॱमुद्रणम्`(70)
        `अष्टकॱमुद्रणम्`(65)
        `अष्टकॱमुद्रणम्`(73)
        `अष्टकॱमुद्रणम्`(76)
    }
    `अष्टकॱमुद्रणम्`(10)
    return 0
end

fn same(n)
    var i = 0
    var ok = 1
    while i < n {
        if res[i] != exp[i] {
            ok = 0
        }
        i = i + 1
    }
    return ok
end
""")


def fill(arr, data):
    name = f"fill{len(fills)}"
    r = [f"fn {name}()"]
    for i, b in enumerate(data):
        r.append(f"    {arr}[{i}] = {b}")
    r += ["    return 0", "end", ""]
    fills.append("\n".join(r))
    return f"    {name}()"


def test(label, lines, check=None):
    name = f"t{len(tests)}"
    body = [f"fn {name}()"] + lines
    if check is not None:
        body.append(f"    report({check})")
    body += ["    return 0", "end", ""]
    tests.append((name, "\n".join(body)))
    if check is not None:
        labels.append(label)


def hx(s):
    return bytes.fromhex(s)


mode = sys.argv[2] if len(sys.argv) > 2 else "all"
nine = (9).to_bytes(32, "little")
if mode == "all":
    # SHA-256
    for msg in [b"abc", b"", b"a" * 55, b"a" * 56, b"a" * 64, bytes((7 * i + 3) & 255 for i in range(3000))]:
        test(f"sha256 len={len(msg)}", [fill("ia", msg), fill("exp", hashlib.sha256(msg).digest()),
             f"    {F('sha256')}(ia, 0, {len(msg)}, res, 0)"], "same(32)")
    # SHA-384 (v0.9.10: the SHA-512 compression of src/ed25519.t1 with the SHA-384 start values)
    for msg in [b"abc", b"", b"a" * 111, b"a" * 112, b"a" * 128, bytes((7 * i + 3) & 255 for i in range(3000))]:
        test(f"sha384 len={len(msg)}", [fill("ia", msg), fill("exp", hashlib.sha384(msg).digest()),
             f"    {F('sha384')}(ia, 0, {len(msg)}, res, 0)"], "same(48)")
    # HMAC-SHA384 (RFC 4231 cases 1 and 2)
    for key, msg, want in [(b"\x0b" * 20, b"Hi There", "afd03944d84895626b0825f4ab46907f15f9dadbe4101ec682aa034c7cebc59cfaea9ea9076ede7f4af152e8b2fa9cb6"),
                           (b"Jefe", b"what do ya want for nothing?", "af45d2e376484031617f78d2b58a6b1b9c7ef464f5a01b47e42ec3736322445e8e2240ca5e69e2c78b3239ecfab21649")]:
        assert hmac.new(key, msg, "sha384").digest() == hx(want)
        test(f"hmac-sha384 rfc4231 keylen={len(key)}", [fill("ia", key), fill("ib", msg), fill("exp", hx(want)),
             f"    {F('hmacx')}(48, ia, 0, {len(key)}, ib, 0, {len(msg)}, res, 0)"], "same(48)")
    # HKDF-Expand-Label with SHA-384 (TLS_AES_256_GCM_SHA384): 48-octet secret, transcript-hash context
    def xl384(lab, ctx, n):
        sec = hashlib.sha384(b"kosha 384 secret").digest()
        info = n.to_bytes(2, "big") + bytes([6 + len(lab)]) + b"tls13 " + lab + bytes([len(ctx)]) + ctx
        want = hmac.new(sec, info + b"\x01", "sha384").digest()[:n]
        test(f"expand-label sha384 {lab.decode()!r} {n} octets (reference)", [fill("ia", sec), fill("ib", lab), fill("ic", ctx), fill("exp", want),
             f"    {F('hash_test')}(48)", f"    {F('expand_label')}(ia, 0, ib, {len(lab)}, ic, 0, {len(ctx)}, {n}, res, 0)", f"    {F('hash_test')}(32)"], f"same({n})")
    xl384(b"derived", hashlib.sha384(b"").digest(), 48)
    xl384(b"key", b"", 32)
    xl384(b"iv", b"", 12)
    # HMAC (RFC 4231 cases 1 and 2)
    for key, msg, want in [(b"\x0b" * 20, b"Hi There", "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7"),
                           (b"Jefe", b"what do ya want for nothing?", "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843")]:
        assert ref.hmac256(key, msg) == hx(want)
        test(f"hmac rfc4231 keylen={len(key)}", [fill("ia", key), fill("ib", msg), fill("exp", hx(want)),
             f"    {F('hmac')}(ia, 0, {len(key)}, ib, 0, {len(msg)}, res, 0)"], "same(32)")
    # HKDF (RFC 5869 cases 1 and 3)
    for i, v in enumerate(ref.RFC5869):
        salt, ikm, info = hx(v["salt"]), hx(v["ikm"]), hx(v["info"])
        test(f"hkdf-extract rfc5869 case {1 if i == 0 else 3}", [fill("ia", salt), fill("ib", ikm), fill("exp", hx(v["prk"])),
             f"    {F('hmac')}(ia, 0, {len(salt)}, ib, 0, {len(ikm)}, res, 0)"], "same(32)")
        test(f"hkdf-expand rfc5869 case {1 if i == 0 else 3} L=42", [fill("ia", hx(v["prk"])), fill("ib", info), fill("exp", hx(v["okm"])),
             f"    {F('hkdf_expand')}(ia, 0, ib, {len(info)}, 42, res, 0)"], "same(42)")
    # ChaCha20 block, Poly1305, AEAD (RFC 8439)
    b = ref.RFC8439_BLOCK
    test("chacha20 block rfc8439 2.3.2", [fill("ia", hx(b["key"])), fill("ib", hx(b["nonce"])),
         fill("exp", ref.chacha_block(hx(b["key"]), 1, hx(b["nonce"]))), f"    {F('chacha_test')}(ia, ib, 1, res)"], "same(64)")
    p = ref.RFC8439_POLY
    test("poly1305 rfc8439 2.5.2", [fill("ia", hx(p["key"])), fill("ib", p["msg"]), fill("exp", hx(p["tag"])),
         f"    {F('poly_test')}(ia, ib, {len(p['msg'])}, res)"], "same(16)")
    for n in [0, 1, 15, 16, 17, 64, 65, 300]:
        key = hashlib.sha256(bytes([n & 255])).digest()
        msg = bytes((11 * i + n) & 255 for i in range(n))
        test(f"poly1305 len={n} (reference)", [fill("ia", key), fill("ib", msg), fill("exp", ref.poly1305(key, msg)),
             f"    {F('poly_test')}(ia, ib, {n}, res)"], "same(16)")
    # the accumulator's final-reduction edge: h just below and at 2^130 - 5
    for name, key, msg in [("poly1305 r=0 (tag = s)", bytes(16) + bytes(range(16)), b"any message at all"),
                           ("poly1305 all-ones blocks", hx("02" + "00" * 15 + "00" * 16), b"\xff" * 16),
                           ("poly1305 wrap 2^130-5", hx("01" + "00" * 15 + "00" * 16), hx("fb" + "ff" * 15) + hx("ff" * 16))]:
        test(name, [fill("ia", key), fill("ib", msg), fill("exp", ref.poly1305(key, msg)),
             f"    {F('poly_test')}(ia, ib, {len(msg)}, res)"], "same(16)")
    a = ref.RFC8439_AEAD
    key, nonce, aad, pt = hx(a["key"]), hx(a["nonce"]), hx(a["aad"]), a["pt"]
    sealed = ref.aead_seal(key, nonce, aad, pt)
    assert sealed[-16:] == hx(a["tag"])
    test("aead seal rfc8439 2.8.2 (ciphertext and tag)", [fill("ia", key), fill("ib", nonce), fill("ic", aad), fill("res", pt), fill("exp", sealed),
         f"    {F('aead_test')}(ia, ib, ic, {len(aad)}, res, {len(pt)}, 1)"], f"same({len(sealed)})")
    test("aead open rfc8439 2.8.2", [fill("ia", key), fill("ib", nonce), fill("ic", aad), fill("res", sealed), fill("exp", pt),
         f"    var ok = {F('aead_test')}(ia, ib, ic, {len(aad)}, res, {len(pt)}, 0)", "    if ok == 1 {", f"        ok = same({len(pt)})", "    }"], "ok")
    for what, mut in [("ciphertext bit flipped", lambda s: bytes([s[0] ^ 1]) + s[1:]), ("tag bit flipped", lambda s: s[:-1] + bytes([s[-1] ^ 128]))]:
        bad = mut(sealed)
        test(f"aead open refuses: {what}; data left undecrypted", [fill("ia", key), fill("ib", nonce), fill("ic", aad), fill("res", bad), fill("exp", bad),
             f"    var ok = {F('aead_test')}(ia, ib, ic, {len(aad)}, res, {len(pt)}, 0)", "    var r = 0", "    if ok == 0 {", f"        r = same({len(bad)})", "    }"], "r")
    test("aead open refuses: one octet of associated data changed", [fill("ia", key), fill("ib", nonce), fill("ic", bytes([aad[0] ^ 1]) + aad[1:]), fill("res", sealed),
         f"    var ok = {F('aead_test')}(ia, ib, ic, {len(aad)}, res, {len(pt)}, 0)", "    var r = 0", "    if ok == 0 {", "        r = 1", "    }"], "r")
    for n in [0, 1, 63, 64, 65, 1024]:
        key = hashlib.sha256(b"k" + bytes([n & 255])).digest()
        nonce = hashlib.sha256(b"n" + bytes([n & 255])).digest()[:12]
        aad = bytes([23, 3, 3, (n + 17) >> 8, (n + 17) & 255])
        pt = bytes((5 * i + 1) & 255 for i in range(n))
        test(f"aead seal len={n}, 5-octet record header as AAD (reference)", [fill("ia", key), fill("ib", nonce), fill("ic", aad), fill("res", pt),
             fill("exp", ref.aead_seal(key, nonce, aad, pt)), f"    {F('aead_test')}(ia, ib, ic, 5, res, {n}, 1)"], f"same({n + 16})")
    # X25519 (RFC 7748)
    for i, (k, u, r) in enumerate(ref.RFC7748):
        test(f"x25519 rfc7748 5.2 vector {i + 1}", [fill("ia", hx(k)), fill("ib", hx(u)), fill("exp", hx(r)),
             f"    {F('x25519')}(res, 0, ia, 0, ib, 0)"], "same(32)")
    test("x25519 rfc7748 5.2 one iteration", [fill("ia", nine), fill("ib", nine), fill("exp", hx(ref.RFC7748_ITER1)),
         f"    {F('x25519')}(res, 0, ia, 0, ib, 0)"], "same(32)")
    d = ref.RFC7748_DH
    test("x25519 rfc7748 6.1 Alice public key", [fill("ia", hx(d["a"])), fill("ib", nine), fill("exp", hx(d["A"])), f"    {F('x25519')}(res, 0, ia, 0, ib, 0)"], "same(32)")
    test("x25519 rfc7748 6.1 Bob public key", [fill("ia", hx(d["b"])), fill("ib", nine), fill("exp", hx(d["B"])), f"    {F('x25519')}(res, 0, ia, 0, ib, 0)"], "same(32)")
    test("x25519 rfc7748 6.1 shared secret (Alice side)", [fill("ia", hx(d["a"])), fill("ib", hx(d["B"])), fill("exp", hx(d["K"])), f"    {F('x25519')}(res, 0, ia, 0, ib, 0)"], "same(32)")
    test("x25519 rfc7748 6.1 shared secret (Bob side)", [fill("ia", hx(d["b"])), fill("ib", hx(d["A"])), fill("exp", hx(d["K"])), f"    {F('x25519')}(res, 0, ia, 0, ib, 0)"], "same(32)")
    for name, u in [("u = 0", bytes(32)), ("u = 1", (1).to_bytes(32, "little")),
                    ("low-order point", hx("e0eb7a7c3b41b8ae1656e3faf19fc46ada098deb9c32b1fd866205165f49b800"))]:
        assert ref.x25519(hx(d["a"]), u) == bytes(32)
        test(f"x25519 returns 0 and all-zero output for {name}", [fill("ia", hx(d["a"])), fill("ib", u), fill("exp", bytes(32)),
             f"    var ok = {F('x25519')}(res, 0, ia, 0, ib, 0)", "    var r = 0", "    if ok == 0 {", "        r = same(32)", "    }"], "r")
    for name, u in [("non-canonical u = p + 3", (ref.P + 3).to_bytes(32, "little")), ("u with top bit set", hx(ref.RFC7748[0][1][:-2] + "cc")),
                    ("u = 2^255 - 20 (p - 1)", (ref.P - 1).to_bytes(32, "little"))]:
        k = hashlib.sha256(name.encode()).digest()
        test(f"x25519 {name} (reference)", [fill("ia", k), fill("ib", u), fill("exp", ref.x25519(k, u)), f"    {F('x25519')}(res, 0, ia, 0, ib, 0)"], "same(32)")
    for j in range(4):
        k = hashlib.sha256(b"scalar" + bytes([j])).digest()
        u = ref.x25519(hashlib.sha256(b"point" + bytes([j])).digest(), nine)
        test(f"x25519 random pair {j} (reference)", [fill("ia", k), fill("ib", u), fill("exp", ref.x25519(k, u)), f"    {F('x25519')}(res, 0, ia, 0, ib, 0)"], "same(32)")
    # RFC 8448 section 3: key schedule values that do not depend on the record cipher
    t = ref.RFC8448
    z = bytes(32)
    test("rfc8448 client public key from private", [fill("ia", hx(t["client_priv"])), fill("ib", nine), fill("exp", hx(t["client_pub"])), f"    {F('x25519')}(res, 0, ia, 0, ib, 0)"], "same(32)")
    test("rfc8448 server public key from private", [fill("ia", hx(t["server_priv"])), fill("ib", nine), fill("exp", hx(t["server_pub"])), f"    {F('x25519')}(res, 0, ia, 0, ib, 0)"], "same(32)")
    test("rfc8448 shared secret (server side)", [fill("ia", hx(t["server_priv"])), fill("ib", hx(t["client_pub"])), fill("exp", hx(t["shared"])), f"    {F('x25519')}(res, 0, ia, 0, ib, 0)"], "same(32)")
    test("rfc8448 early secret", [fill("ia", z), fill("exp", hx(t["early"])), f"    {F('hmac')}(ia, 0, 32, ia, 0, 32, res, 0)"], "same(32)")

    def xl(label, secret, lab, ctx, want, n=32):
        test(label, [fill("ia", hx(secret)), fill("ib", lab), fill("ic", ctx), fill("exp", hx(want) if isinstance(want, str) else want),
             f"    {F('expand_label')}(ia, 0, ib, {len(lab)}, ic, 0, {len(ctx)}, {n}, res, 0)"], f"same({n})")
    xl("rfc8448 derived secret (early)", t["early"], b"derived", ref.H(b""), t["derived"])
    test("rfc8448 handshake secret", [fill("ia", hx(t["derived"])), fill("ib", hx(t["shared"])), fill("exp", hx(t["handshake"])), f"    {F('hmac')}(ia, 0, 32, ib, 0, 32, res, 0)"], "same(32)")
    xl("rfc8448 client handshake traffic secret", t["handshake"], b"c hs traffic", hx(t["hello_hash"]), t["c_hs"])
    xl("rfc8448 server handshake traffic secret", t["handshake"], b"s hs traffic", hx(t["hello_hash"]), t["s_hs"])
    xl("rfc8448 derived secret (handshake)", t["handshake"], b"derived", ref.H(b""), t["derived2"])
    test("rfc8448 master secret", [fill("ia", hx(t["derived2"])), fill("ib", z), fill("exp", hx(t["master"])), f"    {F('hmac')}(ia, 0, 32, ib, 0, 32, res, 0)"], "same(32)")
    xl("rfc8448 server finished key", t["s_hs"], b"finished", b"", t["s_finished_key"])
    xl("expand-label key, 32 octets (reference)", t["s_hs"], b"key", b"", ref.expand_label(hx(t["s_hs"]), b"key", b"", 32))
    xl("expand-label iv, 12 octets (reference)", t["s_hs"], b"iv", b"", ref.expand_label(hx(t["s_hs"]), b"iv", b"", 12), 12)
    xl("expand-label traffic upd (reference)", t["c_hs"], b"traffic upd", b"", ref.expand_label(hx(t["c_hs"]), b"traffic upd", b"", 32))
    # ECDSA on P-256 with the RFC 6979 nonce: the two published signatures, then inputs chosen for their shape
    def ecd(label, x, h1):
        sig = ref.ecdsa_der(*ref.ecdsa_sign(x, h1))
        test(label, [fill("ia", x.to_bytes(32, "big")), fill("ib", h1), fill("exp", sig), f"    var n = {F('ecdsa_test')}(ia, ib, res)",
             "    var r = 0", f"    if n == {len(sig)} {{", f"        r = same({len(sig)})", "    }"], "r")
        return sig
    for label, k in [("1", 1), ("2", 2), ("n - 1", ref.N256 - 1), ("2^64", 1 << 64), ("2^192 + 2^128 + 2^64 + 1", (1 << 192) + (1 << 128) + (1 << 64) + 1),
                     ("the rfc6979 private key", ref.RFC6979_X), ("a hashed value", int.from_bytes(ref.H(b"scalar"), "big") % ref.N256)]:
        pt = ref.p256_mul(k, ref.G256)
        test(f"p256 k G for k = {label} (reference)", [fill("ia", k.to_bytes(32, "big")), fill("exp", pt[0].to_bytes(32, "big") + pt[1].to_bytes(32, "big")),
             f"    {F('ecmul_test')}(ia, res)"], "same(64)")
    for msg, _, _, _ in ref.RFC6979:
        ecd(f"ecdsa p256 rfc6979 A.2.5 message {msg.decode()!r}", ref.RFC6979_X, ref.H(msg))
    ecd("ecdsa p256 hash above the group order (reference)", ref.RFC6979_X, b"\xff" * 32)
    ecd("ecdsa p256 private key 1, hash zero (reference)", 1, bytes(32))
    ecd("ecdsa p256 private key n - 1 (reference)", ref.N256 - 1, ref.H(b"edge"))
    short = None
    j = 0
    while short is None:
        hh = ref.H(b"short" + j.to_bytes(4, "big"))
        r_, s_ = ref.ecdsa_sign(ref.RFC6979_X, hh)
        if r_ >> 248 == 0 or s_ >> 248 == 0:
            short = hh
        j += 1
    sg = ecd("ecdsa p256 signature with a leading zero octet removed (reference)", ref.RFC6979_X, short)
    assert len(sg) < 72
    # AES-128-GCM: the specification's test cases, then lengths around the batch and block boundaries
    def gcm(label, key, nonce, aad, pt):
        sealed = ref.gcm_seal(key, nonce, aad, pt)
        test(label + ": seal", [fill("ia", key), fill("ib", nonce), fill("ic", aad), fill("res", pt), fill("exp", sealed),
             f"    {F('gcm_test')}(ia, ib, ic, {len(aad)}, res, {len(pt)}, 1)"], f"same({len(sealed)})")
        test(label + ": open", [fill("ia", key), fill("ib", nonce), fill("ic", aad), fill("res", sealed), fill("exp", pt),
             f"    var ok = {F('gcm_test')}(ia, ib, ic, {len(aad)}, res, {len(pt)}, 0)", "    if ok == 1 {", f"        ok = same({len(pt)})", "    }"], "ok")
        return sealed
    for no, (k_, n_, a_, p_, _) in enumerate(ref.GCM_CASES):
        gcm(f"aes-128-gcm specification test case {no + 1}", hx(k_), hx(n_), hx(a_), hx(p_))
    gkey = hashlib.sha256(b"gcm key").digest()[:16]
    gnon = hashlib.sha256(b"gcm nonce").digest()[:12]
    gaad = bytes([23, 3, 3, 1, 21])
    for n in (1, 15, 16, 17, 47, 48, 49, 63, 64, 65, 111, 112, 113, 255, 700):
        gcm(f"aes-128-gcm {n} octets, record header as associated data (reference)", gkey, gnon, gaad, bytes((7 * i + n) & 255 for i in range(n)))
    gcm("aes-128-gcm 200 octets of ff, key and nonce of ff (reference)", b"\xff" * 16, b"\xff" * 12, b"\xff" * 5, b"\xff" * 200)
    # AES-256-GCM (v0.9.10, TLS_AES_256_GCM_SHA384): gcm_test modes 2 (open) and 3 (seal)
    def gcm256(label, key, nonce, aad, pt):
        sealed = ref.gcm_seal(key, nonce, aad, pt)
        test(label + ": seal", [fill("ia", key), fill("ib", nonce), fill("ic", aad), fill("res", pt), fill("exp", sealed),
             f"    {F('gcm_test')}(ia, ib, ic, {len(aad)}, res, {len(pt)}, 3)"], f"same({len(sealed)})")
        test(label + ": open", [fill("ia", key), fill("ib", nonce), fill("ic", aad), fill("res", sealed), fill("exp", pt),
             f"    var ok = {F('gcm_test')}(ia, ib, ic, {len(aad)}, res, {len(pt)}, 2)", "    if ok == 1 {", f"        ok = same({len(pt)})", "    }"], "ok")
        return sealed
    for no, (k_, n_, a_, p_, _) in enumerate(ref.GCM256_CASES):
        gcm256(f"aes-256-gcm specification test case {no + 13}", hx(k_), hx(n_), hx(a_), hx(p_))
    gkey2 = hashlib.sha256(b"gcm256 key").digest()
    for n in (17, 64, 65, 113, 700):
        gcm256(f"aes-256-gcm {n} octets, record header as associated data (reference)", gkey2, gnon, gaad, bytes((7 * i + n) & 255 for i in range(n)))
    sealed2 = ref.gcm_seal(gkey2, gnon, gaad, b"forty-one octets that must stay sealed...")
    bad = bytearray(sealed2)
    bad[-1] ^= 1
    test("aes-256-gcm forged (last tag octet): refused, buffer left as it was", [fill("ia", gkey2), fill("ib", gnon), fill("ic", gaad), fill("res", bad), fill("exp", bad),
         f"    var ok = {F('gcm_test')}(ia, ib, ic, 5, res, {len(sealed2) - 16}, 2)", "    var r = 0", "    if ok == 0 {", f"        r = same({len(bad)})", "    }"], "r")
    sealed = ref.gcm_seal(gkey, gnon, gaad, b"sixty-one octets of text that must not come out when forged....")
    for where, what in ((0, "first ciphertext octet"), (len(sealed) - 17, "last ciphertext octet"), (len(sealed) - 16, "first tag octet"), (len(sealed) - 1, "last tag octet")):
        bad = bytearray(sealed)
        bad[where] ^= 1
        test(f"aes-128-gcm forged ({what}): refused, buffer left as it was", [fill("ia", gkey), fill("ib", gnon), fill("ic", gaad), fill("res", bad), fill("exp", bad),
             f"    var ok = {F('gcm_test')}(ia, ib, ic, 5, res, {len(sealed) - 16}, 0)", "    var r = 0", "    if ok == 0 {", f"        r = same({len(bad)})", "    }"], "r")
    test("aes-128-gcm: another associated-data octet is refused", [fill("ia", gkey), fill("ib", gnon), fill("ic", bytes([23, 3, 3, 1, 22])), fill("res", sealed),
         f"    var ok = {F('gcm_test')}(ia, ib, ic, 5, res, {len(sealed) - 16}, 0)", "    var r = 0", "    if ok == 0 {", "        r = 1", "    }"], "r")
    # ECDSA verification: published signatures, then signatures and keys that must be refused
    pubx = ref.p256_mul(ref.RFC6979_X, ref.G256)
    pkey = b"\x04" + pubx[0].to_bytes(32, "big") + pubx[1].to_bytes(32, "big")

    def ecv(label, h1, sig, want, key=pkey):
        test(label, [fill("ia", h1), fill("ib", sig), fill("ic", key), f"    var n = {F('ecver_test')}(ia, ib, {len(sig)}, ic)",
             "    var r = 0", f"    if n == {want} {{", "        r = 1", "    }"], "r")
    for msg, _, _, _ in ref.RFC6979:
        ecv(f"ecdsa verify rfc6979 A.2.5 message {msg.decode()!r}", ref.H(msg), ref.ecdsa_der(*ref.ecdsa_sign(ref.RFC6979_X, ref.H(msg))), 1)
    hs_ = ref.H(b"sample")
    r_, s_ = ref.ecdsa_sign(ref.RFC6979_X, hs_)
    good = ref.ecdsa_der(r_, s_)
    assert ref.ecdsa_verify(pubx, hs_, r_, s_)
    ecv("ecdsa verify: (r, n - s) is the other valid signature", hs_, ref.ecdsa_der(r_, ref.N256 - s_), 1)
    ecv("ecdsa verify: another hash is refused", ref.H(b"sample."), good, 0)
    ecv("ecdsa verify: r + 1 is refused", hs_, ref.ecdsa_der(r_ + 1, s_), 0)
    ecv("ecdsa verify: s + 1 is refused", hs_, ref.ecdsa_der(r_, s_ + 1), 0)
    ecv("ecdsa verify: r = 0 is refused", hs_, ref.ecdsa_der(0, s_), 0)
    ecv("ecdsa verify: s = 0 is refused", hs_, ref.ecdsa_der(r_, 0), 0)
    ecv("ecdsa verify: s = n is refused", hs_, ref.ecdsa_der(r_, ref.N256), 0)
    ecv("ecdsa verify: r + n (33 octets) is refused", hs_, ref.ecdsa_der(r_ + ref.N256, s_), 0)
    ecv("ecdsa verify: one octet after the signature is refused", hs_, good + b"\x00", 0)
    ecv("ecdsa verify: a truncated signature is refused", hs_, good[:-1], 0)
    ecv("ecdsa verify: key with the other y (the negated point) is refused", hs_, good, 0,
        b"\x04" + pubx[0].to_bytes(32, "big") + (ref.P256 - pubx[1]).to_bytes(32, "big"))
    ecv("ecdsa verify: key that is not on the curve is refused", hs_, good, 0,
        b"\x04" + pubx[0].to_bytes(32, "big") + (pubx[1] ^ 1).to_bytes(32, "big"))
    ecv("ecdsa verify: compressed key form is refused", hs_, good, 0, b"\x02" + pkey[1:])
    ecv("ecdsa verify: key coordinate x = p (not reduced) is refused", hs_, good, 0, b"\x04" + ref.P256.to_bytes(32, "big") + pkey[33:])
    hn = ref.N256.to_bytes(32, "big")
    ecv("ecdsa verify: hash equal to the group order (first multiplier is 0)", hn, ref.ecdsa_der(*ref.ecdsa_sign(ref.RFC6979_X, hn)), 1)
    hf = b"\xff" * 32
    ecv("ecdsa verify: hash above the group order", hf, ref.ecdsa_der(*ref.ecdsa_sign(ref.RFC6979_X, hf)), 1)
    g1 = b"\x04" + ref.G256[0].to_bytes(32, "big") + ref.G256[1].to_bytes(32, "big")
    ecv("ecdsa verify: private key 1 (the key is the base point)", hs_, ref.ecdsa_der(*ref.ecdsa_sign(1, hs_)), 1, g1)
    # v0.9.9 (Jacobian coordinates, width-5 NAF): key G and hash = r make both multipliers equal, so the second
    # addition of a step meets the point it adds to (a doubling inside the addition)
    kk = 0x1234567 * 0x89abcdef
    r_ = ref.p256_mul(kk, ref.G256)[0] % ref.N256
    hr = r_.to_bytes(32, "big")
    s_ = pow(kk, -1, ref.N256) * (r_ + r_ * 1) % ref.N256
    assert ref.ecdsa_verify(ref.G256, hr, r_, s_)
    ecv("ecdsa verify: key G and hash r (equal multipliers: doubling inside an addition)", hr, ref.ecdsa_der(r_, s_), 1, g1)
    for i in range(4):
        d_ = int.from_bytes(hashlib.sha256(b"kosha ecv key %d" % i).digest(), "big") % (ref.N256 - 1) + 1
        q_ = ref.p256_mul(d_, ref.G256)
        kq = b"\x04" + q_[0].to_bytes(32, "big") + q_[1].to_bytes(32, "big")
        h_ = hashlib.sha256(b"kosha ecv msg %d" % i).digest()
        r_, s_ = ref.ecdsa_sign(d_, h_)
        ecv(f"ecdsa verify: random key {i}, valid signature", h_, ref.ecdsa_der(r_, s_), 1, kq)
        ecv(f"ecdsa verify: random key {i}, s replaced by its inverse", h_, ref.ecdsa_der(r_, pow(s_, -1, ref.N256)), 0, kq)
elif mode == "ecver":
    pubx = ref.p256_mul(ref.RFC6979_X, ref.G256)
    hs_ = ref.H(b"sample")
    sig = ref.ecdsa_der(*ref.ecdsa_sign(ref.RFC6979_X, hs_))
    test("", [fill("ia", hs_), fill("ib", sig), fill("ic", b"\x04" + pubx[0].to_bytes(32, "big") + pubx[1].to_bytes(32, "big")),
              f"    {F('ecver_test')}(ia, ib, {len(sig)}, ic)"])
elif mode == "base":
    test("", [f"    {F('setup')}()"])
elif mode in ("ecmul-a", "ecmul-b"):
    k = 1 if mode.endswith("a") else ref.N256 - 1
    test("", [fill("ia", k.to_bytes(32, "big")), f"    {F('ecmul_test')}(ia, res)"])
elif mode == "ecdsa":
    test("", [fill("ia", ref.RFC6979_X.to_bytes(32, "big")), fill("ib", ref.H(b"sample")), f"    {F('ecdsa_test')}(ia, ib, res)"])
elif mode in ("x25519-a", "x25519-b"):
    k = bytes(32) if mode.endswith("a") else b"\xff" * 32
    test("", [fill("ia", k), fill("ib", hx(ref.RFC7748[0][1])), f"    {F('x25519')}(res, 0, ia, 0, ib, 0)"])
elif mode == "x25519-1000":
    lines = [fill("ia", nine), fill("ib", nine), fill("exp", hx(ref.RFC7748_ITER1000)), "    var n = 0", "    var i = 0", "    while n < 1000 {",
             f"        {F('x25519')}(res, 0, ia, 0, ib, 0)", "        i = 0", "        while i < 32 {", "            ib[i] = ia[i]", "            ia[i] = res[i]",
             "            i = i + 1", "        }", "        n = n + 1", "    }"]
    test("x25519 rfc7748 5.2 after 1,000 iterations", lines, "same(32)")
elif mode in ("seal1k", "open1k"):
    key = hashlib.sha256(b"k").digest()
    nonce = bytes(12)
    aad = bytes([23, 3, 3, 4, 17])
    pt = bytes(i & 255 for i in range(1024))
    data = pt if mode == "seal1k" else ref.aead_seal(key, nonce, aad, pt)
    test("", [fill("ia", key), fill("ib", nonce), fill("ic", aad), fill("res", data), f"    {F('aead_test')}(ia, ib, ic, 5, res, 1024, {1 if mode == 'seal1k' else 0})"])
elif mode in ("gseal1k", "gopen1k", "gseal1k-b"):
    key = hashlib.sha256(b"k").digest()[:16] if not mode.endswith("-b") else b"\xff" * 16
    nonce = bytes(12)
    aad = bytes([23, 3, 3, 4, 17])
    pt = bytes(i & 255 for i in range(1024)) if not mode.endswith("-b") else bytes(1024)
    data = pt if mode.startswith("gseal1k") else ref.gcm_seal(key, nonce, aad, pt)
    test("", [fill("ia", key), fill("ib", nonce), fill("ic", aad), fill("res", data), f"    {F('gcm_test')}(ia, ib, ic, 5, res, 1024, {1 if mode.startswith('gseal1k') else 0})"])
elif mode.startswith("ct-"):
    # one run of a secret-handling primitive on input number idx (0 and 1 are the all-zero / all-one extremes,
    # the rest are derived from a hash); tools/tls/ctcheck.py compares the instruction counts
    _, prim, idx = mode.split("-")
    idx = int(idx)

    def rnd(tag, n):
        if idx == 0:
            return bytes(n)
        if idx == 1:
            return b"\xff" * n
        out = b""
        c = 0
        while len(out) < n:
            out += hashlib.sha256(f"kosha tls ct {prim} {tag} {idx} {c}".encode()).digest()
            c += 1
        return out[:n]
    if prim == "x25519":
        test("", [fill("ia", rnd("k", 32)), fill("ib", hx(ref.RFC7748[0][1])), f"    {F('x25519')}(res, 0, ia, 0, ib, 0)"])
    elif prim == "ecmul":
        k = int.from_bytes(rnd("k", 32), "big") % (ref.N256 - 1) + 1
        test("", [fill("ia", k.to_bytes(32, "big")), f"    {F('ecmul_test')}(ia, res)"])
    elif prim == "ecdsa":
        d = int.from_bytes(rnd("d", 32), "big") % (ref.N256 - 1) + 1
        h1 = rnd("h", 32)
        test("", [fill("ia", d.to_bytes(32, "big")), fill("ib", h1), f"    {F('ecdsa_test')}(ia, ib, res)"])
        r_, s_ = ref.ecdsa_sign(d, h1)
        open(sys.argv[1] + ".shape", "w").write(f"{len(ref.der_int(r_))} {len(ref.der_int(s_))} {(32 - (r_.bit_length() + 7) // 8)} {(32 - (s_.bit_length() + 7) // 8)}\n")
    elif prim in ("gcm", "gcmopen", "gcm256", "chacha", "chachaopen"):
        g = prim.startswith("gcm")
        key = rnd("key", 16 if prim in ("gcm", "gcmopen") else 32)
        nonce = rnd("nonce", 12)
        aad = bytes([23, 3, 3, 4, 17])
        pt = rnd("pt", 1024)
        data = pt if not prim.endswith("open") else (ref.gcm_seal(key, nonce, aad, pt) if g else ref.aead_seal(key, nonce, aad, pt))
        test("", [fill("ia", key), fill("ib", nonce), fill("ic", aad), fill("res", data),
                  f"    {F('gcm_test' if g else 'aead_test')}(ia, ib, ic, 5, res, 1024, {3 if prim == 'gcm256' else 0 if prim.endswith('open') else 1})"])
    else:
        raise SystemExit(f"unknown primitive {prim}")
elif mode == "sha1k":
    test("", [fill("ia", bytes(1024)), f"    {F('sha256')}(ia, 0, 1024, res, 0)"])
else:
    raise SystemExit(f"unknown mode {mode}")

# optional "k/n": keep only the k-th of n slices of the checks (a single program with every vector is too
# large for the Stage 1 compiler, which stops with status 1024)
if len(sys.argv) > 3:
    part, parts = [int(x) for x in sys.argv[3].split("/")]
    lo, hi = (part - 1) * len(tests) // parts, part * len(tests) // parts
    tests = tests[lo:hi]
    labels = labels[lo:hi]
    used = set()
    for _, body in tests:
        used.update(w.strip()[:-2] for w in body.split("\n") if w.strip().startswith("fill"))
    fills = [f for f in fills if f.split("\n")[0][3:-2] in used]
E("\n".join(fills))
E("\n".join(b for _, b in tests))
E("fn main() pub")
E("    sizes")
for name, _ in tests:
    E(f"    {name}()")
if labels:
    E("""
    `अष्टकॱमुद्रणम्`(84)
    `अष्टकॱमुद्रणम्`(79)
    `अष्टकॱमुद्रणम्`(84)
    `अष्टकॱमुद्रणम्`(65)
    `अष्टकॱमुद्रणम्`(76)
    `अष्टकॱमुद्रणम्`(32)
    prn(total - fails)
    `अष्टकॱमुद्रणम्`(47)
    prn(total)
    `अष्टकॱमुद्रणम्`(10)
""")
E("    return fails")
E("end")
open(sys.argv[1], "w", encoding="utf-8").write(compile_dsl("\n".join(L) + "\n", {"tlstest": "गुप्तवाहपरीक्षा", "main": "मुख्यम्"}))
open(sys.argv[1] + ".labels", "w").write("\n".join(f"{i + 1:02d} {l}" for i, l in enumerate(labels)) + "\n")
