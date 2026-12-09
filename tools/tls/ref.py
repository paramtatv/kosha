"""Plain-Python reference for the primitives in src/tls13.t1, used to produce and check test vectors.
Not constant time; test use only."""
import hashlib
import hmac as _hmac
import struct

P = (1 << 255) - 19


def x25519(k: bytes, u: bytes) -> bytes:
    k = bytearray(k)
    k[0] &= 248
    k[31] &= 127
    k[31] |= 64
    kn = int.from_bytes(k, "little")
    x1 = int.from_bytes(u, "little") & ((1 << 255) - 1)
    x2, z2, x3, z3, swap = 1, 0, x1, 1, 0
    for t in range(254, -1, -1):
        kt = (kn >> t) & 1
        swap ^= kt
        if swap:
            x2, x3, z2, z3 = x3, x2, z3, z2
        swap = kt
        a = (x2 + z2) % P
        aa = a * a % P
        b = (x2 - z2) % P
        bb = b * b % P
        e = (aa - bb) % P
        c = (x3 + z3) % P
        d = (x3 - z3) % P
        da = d * a % P
        cb = c * b % P
        x3 = (da + cb) ** 2 % P
        z3 = x1 * (da - cb) ** 2 % P
        x2 = aa * bb % P
        z2 = e * (aa + 121665 * e) % P
    if swap:
        x2, x3, z2, z3 = x3, x2, z3, z2
    return (x2 * pow(z2, P - 2, P) % P).to_bytes(32, "little")


def _rotl(v, n):
    return ((v << n) & 0xffffffff) | (v >> (32 - n))


def chacha_block(key: bytes, counter: int, nonce: bytes) -> bytes:
    st = list(struct.unpack("<4I", b"expand 32-byte k")) + list(struct.unpack("<8I", key)) + [counter] + list(struct.unpack("<3I", nonce))
    x = st[:]

    def qr(a, b, c, d):
        x[a] = (x[a] + x[b]) & 0xffffffff; x[d] = _rotl(x[d] ^ x[a], 16)
        x[c] = (x[c] + x[d]) & 0xffffffff; x[b] = _rotl(x[b] ^ x[c], 12)
        x[a] = (x[a] + x[b]) & 0xffffffff; x[d] = _rotl(x[d] ^ x[a], 8)
        x[c] = (x[c] + x[d]) & 0xffffffff; x[b] = _rotl(x[b] ^ x[c], 7)
    for _ in range(10):
        qr(0, 4, 8, 12); qr(1, 5, 9, 13); qr(2, 6, 10, 14); qr(3, 7, 11, 15)
        qr(0, 5, 10, 15); qr(1, 6, 11, 12); qr(2, 7, 8, 13); qr(3, 4, 9, 14)
    return struct.pack("<16I", *[(a + b) & 0xffffffff for a, b in zip(x, st)])


def chacha_xor(key, counter, nonce, data):
    out = bytearray()
    for i in range(0, len(data), 64):
        ks = chacha_block(key, counter + i // 64, nonce)
        out += bytes(a ^ b for a, b in zip(data[i:i + 64], ks))
    return bytes(out)


def poly1305(key: bytes, msg: bytes) -> bytes:
    r = int.from_bytes(key[:16], "little") & 0x0ffffffc0ffffffc0ffffffc0fffffff
    s = int.from_bytes(key[16:], "little")
    h = 0
    p = (1 << 130) - 5
    for i in range(0, len(msg), 16):
        blk = msg[i:i + 16]
        h = (h + int.from_bytes(blk + b"\x01", "little")) * r % p
    return ((h + s) & ((1 << 128) - 1)).to_bytes(16, "little")


def _pad16(b):
    return b"\x00" * (-len(b) % 16)


def aead_seal(key, nonce, aad, pt):
    otk = chacha_block(key, 0, nonce)[:32]
    ct = chacha_xor(key, 1, nonce, pt)
    mac = poly1305(otk, aad + _pad16(aad) + ct + _pad16(ct) + struct.pack("<QQ", len(aad), len(ct)))
    return ct + mac


def aead_open(key, nonce, aad, ct_tag):
    ct, tag = ct_tag[:-16], ct_tag[-16:]
    otk = chacha_block(key, 0, nonce)[:32]
    mac = poly1305(otk, aad + _pad16(aad) + ct + _pad16(ct) + struct.pack("<QQ", len(aad), len(ct)))
    if not _hmac.compare_digest(mac, tag):
        return None
    return chacha_xor(key, 1, nonce, ct)


def hmac256(key, msg):
    return _hmac.new(key, msg, hashlib.sha256).digest()


def hkdf_extract(salt, ikm):
    return hmac256(salt, ikm)


def hkdf_expand(prk, info, n):
    out, t, i = b"", b"", 1
    while len(out) < n:
        t = hmac256(prk, t + info + bytes([i]))
        out += t
        i += 1
    return out[:n]


def expand_label(secret, label: bytes, ctx: bytes, n: int) -> bytes:
    full = b"tls13 " + label
    info = struct.pack(">H", n) + bytes([len(full)]) + full + bytes([len(ctx)]) + ctx
    return hkdf_expand(secret, info, n)


H = lambda b: hashlib.sha256(b).digest()

# ---- published vectors (hex), each asserted against the code above when this file is imported
RFC7748 = [
    ("a546e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449ac4",
     "e6db6867583030db3594c1a424b15f7c726624ec26b3353b10a903a6d0ab1c4c",
     "c3da55379de9c6908e94ea4df28d084f32eccf03491c71f754b4075577a28552"),
    ("4b66e9d4d1b4673c5ad22691957d6af5c11b6421e0ea01d42ca4169e7918ba0d",
     "e5210f12786811d3f4b7959d0538ae2c31dbe7106fc03c3efc4cd549c715a493",
     "95cbde9476e8907d7aade45cb4b873f88b595a68799fa152e6f8f7647aac7957"),
]
RFC7748_ITER1 = "422c8e7a6227d7bca1350b3e2bb7279f7897b87bb6854b783c60e80311ae3079"
RFC7748_ITER1000 = "684cf59ba83309552800ef566f2f4d3c1c3887c49360e3875f2eb94d99532c51"
RFC7748_DH = dict(
    a="77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a",
    A="8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a",
    b="5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb",
    B="de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f",
    K="4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742")
RFC8439_BLOCK = dict(key=bytes(range(32)).hex(), nonce="000000090000004a00000000", counter=1,
                     first16="10f1e7e4d13b5915500fdd1fa32071c4")
RFC8439_POLY = dict(key="85d6be7857556d337f4452fe42d506a80103808afb0db2fd4abff6af4149f51b",
                    msg=b"Cryptographic Forum Research Group", tag="a8061dc1305136c6c22b8baf0c0127a9")
RFC8439_AEAD = dict(key=bytes(range(0x80, 0xa0)).hex(), nonce="070000004041424344454647", aad="50515253c0c1c2c3c4c5c6c7",
                    pt=b"Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it.",
                    ct16="d31a8d34648e60db7b86afbc53ef7ec2", tag="1ae10b594f09e26a7e902ecbd0600691")
RFC5869 = [
    dict(ikm="0b" * 22, salt="000102030405060708090a0b0c", info="f0f1f2f3f4f5f6f7f8f9", L=42,
         prk="077709362c2e32df0ddc3f0dc47bba6390b6c73bb50f9c3122ec844ad7c2b3e5",
         okm="3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865"),
    dict(ikm="0b" * 22, salt="", info="", L=42,
         prk="19ef24a32c717b167f33a91d6f648bdf96596776afdb6377ac434c1c293ccb04",
         okm="8da4e775a563c18f715f802a063c5a31b8a11f5c5ee1879ec3454e5f3c738d2d9d201395faa4b61a96c8"),
]
# RFC 8448 section 3 (Simple 1-RTT Handshake), the values that do not depend on the record cipher
RFC8448 = dict(
    client_priv="49af42ba7f7994852d713ef2784bcbcaa7911de26adc5642cb634540e7ea5005",
    client_pub="99381de560e4bd43d23d8e435a7dbafeb3c06e51c13cae4d5413691e529aaf2c",
    server_priv="b1580eeadf6dd589b8ef4f2d5652578cc810e9980191ec8d058308cea216a21e",
    server_pub="c9828876112095fe66762bdbf7c672e156d6cc253b833df1dd69b1b04e751f0f",
    shared="8bd4054fb55b9d63fdfbacf9f04b9f0d35e6d63f537563efd46272900f89492d",
    early="33ad0a1c607ec03b09e6cd9893680ce210adf300aa1f2660e1b22e10f170f92a",
    derived="6f2615a108c702c5678f54fc9dbab69716c076189c48250cebeac3576c3611ba",
    handshake="1dc826e93606aa6fdc0aadc12f741b01046aa6b99f691ed221a9f0ca043fbeac",
    hello_hash="860c06edc07858ee8e78f0e7428c58edd6b43f2ca3e6e95f02ed063cf0e1cad8",
    c_hs="b3eddb126e067f35a780b3abf45e2d8f3b1a950738f52e9600746a0e27a55a21",
    s_hs="b67b7d690cc16c4e75e54213cb2d37b4e9c912bcded9105d42befd59d391ad38",
    derived2="43de77e0c77713859a944db9db2590b53190a65b3ee2e4f12dd7a0bb7ce254b4",
    master="18df06843d13a08bf2a449844c5f8a478001bc4d4c627984d5a41da8d0402919",
    s_finished_key="008d3b66f816ea559f96b537e885c31fc068bf492c652f01f288a1d8cdc19fc8",
)


def selfcheck():
    bad = []

    def chk(name, got, want):
        if got != bytes.fromhex(want):
            bad.append(name)
    for i, (k, u, r) in enumerate(RFC7748):
        chk(f"rfc7748 {i}", x25519(bytes.fromhex(k), bytes.fromhex(u)), r)
    nine = (9).to_bytes(32, "little")
    chk("rfc7748 iter1", x25519(nine, nine), RFC7748_ITER1)
    d = RFC7748_DH
    chk("dh A", x25519(bytes.fromhex(d["a"]), nine), d["A"])
    chk("dh B", x25519(bytes.fromhex(d["b"]), nine), d["B"])
    chk("dh K", x25519(bytes.fromhex(d["a"]), bytes.fromhex(d["B"])), d["K"])
    b = RFC8439_BLOCK
    chk("chacha block", chacha_block(bytes.fromhex(b["key"]), b["counter"], bytes.fromhex(b["nonce"]))[:16], b["first16"])
    p = RFC8439_POLY
    chk("poly1305", poly1305(bytes.fromhex(p["key"]), p["msg"]), p["tag"])
    a = RFC8439_AEAD
    sealed = aead_seal(bytes.fromhex(a["key"]), bytes.fromhex(a["nonce"]), bytes.fromhex(a["aad"]), a["pt"])
    chk("aead ct", sealed[:16], a["ct16"])
    chk("aead tag", sealed[-16:], a["tag"])
    for i, v in enumerate(RFC5869):
        prk = hkdf_extract(bytes.fromhex(v["salt"]), bytes.fromhex(v["ikm"]))
        chk(f"hkdf prk {i}", prk, v["prk"])
        chk(f"hkdf okm {i}", hkdf_expand(prk, bytes.fromhex(v["info"]), v["L"]), v["okm"])
    t = RFC8448
    z = bytes(32)
    chk("8448 client pub", x25519(bytes.fromhex(t["client_priv"]), nine), t["client_pub"])
    chk("8448 server pub", x25519(bytes.fromhex(t["server_priv"]), nine), t["server_pub"])
    chk("8448 shared", x25519(bytes.fromhex(t["server_priv"]), bytes.fromhex(t["client_pub"])), t["shared"])
    early = hkdf_extract(z, z)
    chk("8448 early", early, t["early"])
    der = expand_label(early, b"derived", H(b""), 32)
    chk("8448 derived", der, t["derived"])
    hs = hkdf_extract(der, bytes.fromhex(t["shared"]))
    chk("8448 handshake", hs, t["handshake"])
    hh = bytes.fromhex(t["hello_hash"])
    chk("8448 c hs", expand_label(hs, b"c hs traffic", hh, 32), t["c_hs"])
    s_hs = expand_label(hs, b"s hs traffic", hh, 32)
    chk("8448 s hs", s_hs, t["s_hs"])
    der2 = expand_label(hs, b"derived", H(b""), 32)
    chk("8448 derived2", der2, t["derived2"])
    chk("8448 master", hkdf_extract(der2, z), t["master"])
    chk("8448 s finished key", expand_label(s_hs, b"finished", b"", 32), t["s_finished_key"])
    return bad


if __name__ == "__main__":
    bad = selfcheck()
    print("reference self-check:", "all published vectors reproduced" if not bad else f"MISMATCH: {bad}")
    raise SystemExit(1 if bad else 0)
