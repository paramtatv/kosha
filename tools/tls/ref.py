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

# ---- P-256 (affine arithmetic, nothing shared with the generator's projective formulas) and ECDSA
P256 = 0xffffffff00000001000000000000000000000000ffffffffffffffffffffffff
N256 = 0xffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551
B256 = 0x5ac635d8aa3a93e7b3ebbd55769886bc651d06b0cc53b0f63bce3c3e27d2604b
G256 = (0x6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296,
        0x4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5)


def p256_add(a, c):
    if a is None:
        return c
    if c is None:
        return a
    if a[0] == c[0]:
        if (a[1] + c[1]) % P256 == 0:
            return None
        lam = 3 * (a[0] * a[0] - 1) * pow(2 * a[1], -1, P256) % P256
    else:
        lam = (c[1] - a[1]) * pow(c[0] - a[0], -1, P256) % P256
    x = (lam * lam - a[0] - c[0]) % P256
    return (x, (lam * (a[0] - x) - a[1]) % P256)


def p256_mul(k, a):
    r = None
    while k:
        if k & 1:
            r = p256_add(r, a)
        a = p256_add(a, a)
        k >>= 1
    return r


def rfc6979_k(x: int, h1: bytes) -> int:
    """Deterministic nonce for P-256 with HMAC-SHA256 (RFC 6979 section 3.2)."""
    v, k = b"\x01" * 32, b"\x00" * 32
    xo = x.to_bytes(32, "big")
    ho = (int.from_bytes(h1, "big") % N256).to_bytes(32, "big")
    for tag in (b"\x00", b"\x01"):
        k = hmac256(k, v + tag + xo + ho)
        v = hmac256(k, v)
    while True:
        v = hmac256(k, v)
        t = int.from_bytes(v, "big")
        if 1 <= t < N256:
            return t
        k = hmac256(k, v + b"\x00")
        v = hmac256(k, v)


def ecdsa_sign(x: int, h1: bytes):
    """(r, s) for private key x over the 32-octet hash h1, nonce from RFC 6979."""
    k = rfc6979_k(x, h1)
    r = p256_mul(k, G256)[0] % N256
    s = pow(k, -1, N256) * (int.from_bytes(h1, "big") + r * x) % N256
    return r, s


def ecdsa_verify(pub, h1: bytes, r: int, s: int) -> bool:
    if not (0 < r < N256 and 0 < s < N256):
        return False
    w = pow(s, -1, N256)
    pt = p256_add(p256_mul(int.from_bytes(h1, "big") * w % N256, G256), p256_mul(r * w % N256, pub))
    return pt is not None and pt[0] % N256 == r


def der_int(v: int) -> bytes:
    b = v.to_bytes((v.bit_length() + 8) // 8 or 1, "big")
    return b"\x02" + bytes([len(b)]) + b


def ecdsa_der(r: int, s: int) -> bytes:
    body = der_int(r) + der_int(s)
    return b"\x30" + bytes([len(body)]) + body


# RFC 6979 A.2.5: P-256, SHA-256
RFC6979_X = 0xC9AFA9D845BA75166B5C215767B1D6934E50C3DB36E89B127B8A622B120F6721
RFC6979 = [
    (b"sample", 0xA6E3C57DD01ABE90086538398355DD4C3B17AA873382B0F24D6129493D8AAD60,
     0xEFD48B2AACB6A8FD1140DD9CD45E81D69D2C877B56AAF991C34D0EA84EAF3716,
     0xF7CB1C942D657C41D436C7A1B6E29F65F3E900DBB9AFF4064DC4AB2F843ACDA8),
    (b"test", 0xD16B6AE827F17175E040871A1C7EC3500192C4C92677336EC2537ACAEE0008E0,
     0xF1ABB023518351CD71D881567B1EA663ED3EFCF6C5132B354F28D3B0B7D38367,
     0x019F4113742A2B14BD25926B49C649155F267E60D3814B4C0CC84250E46F0083),
]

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



# ---- AES-128-GCM (FIPS 197, NIST SP 800-38D), written from the definitions ----
def _g8(a, b):
    r = 0
    while b:
        if b & 1:
            r ^= a
        a <<= 1
        if a & 0x100:
            a ^= 0x11B
        b >>= 1
    return r


def _sbox():
    out = []
    for x in range(256):
        inv = 0 if x == 0 else next(y for y in range(1, 256) if _g8(x, y) == 1)
        v = 0
        for i in range(8):
            v |= (((inv >> i) ^ (inv >> ((i + 4) % 8)) ^ (inv >> ((i + 5) % 8)) ^ (inv >> ((i + 6) % 8)) ^ (inv >> ((i + 7) % 8)) ^ (0x63 >> i)) & 1) << i
        out.append(v)
    return out


AES_SBOX = _sbox()


def aes128_block(key: bytes, blk: bytes) -> bytes:
    """AES-128 or (32-octet key) AES-256 of one block."""
    nk = len(key) // 4
    nr = nk + 6
    w = [list(key[4 * i:4 * i + 4]) for i in range(nk)]
    rc = 1
    for i in range(nk, 4 * (nr + 1)):
        t = list(w[i - 1])
        if i % nk == 0:
            t = [AES_SBOX[t[1]] ^ rc, AES_SBOX[t[2]], AES_SBOX[t[3]], AES_SBOX[t[0]]]
            rc = _g8(rc, 2)
        elif nk == 8 and i % nk == 4:
            t = [AES_SBOX[x] for x in t]
        w.append([a ^ b for a, b in zip(w[i - nk], t)])
    rk = [sum(w[4 * r:4 * r + 4], []) for r in range(nr + 1)]
    s = [a ^ b for a, b in zip(blk, rk[0])]
    for r in range(1, nr + 1):
        s = [AES_SBOX[x] for x in s]
        s = [s[(i + 4 * (i % 4)) % 16] for i in range(16)]
        if r < nr:
            m = []
            for c in range(4):
                a = s[4 * c:4 * c + 4]
                m += [_g8(a[j], 2) ^ _g8(a[(j + 1) % 4], 3) ^ a[(j + 2) % 4] ^ a[(j + 3) % 4] for j in range(4)]
            s = m
        s = [a ^ b for a, b in zip(s, rk[r])]
    return bytes(s)


def _ghash_mul(x: int, h: int) -> int:
    z, v = 0, h
    for i in range(128):
        if (x >> (127 - i)) & 1:
            z ^= v
        v = (v >> 1) ^ (0xE1 << 120 if v & 1 else 0)
    return z


def gcm_seal(key: bytes, nonce: bytes, aad: bytes, pt: bytes) -> bytes:
    h = int.from_bytes(aes128_block(key, bytes(16)), "big")
    ct = bytes(p ^ aes128_block(key, nonce + (2 + i // 16).to_bytes(4, "big"))[i % 16] for i, p in enumerate(pt))
    y = 0
    for data in (aad, ct):
        for i in range(0, len(data), 16):
            y = _ghash_mul(y ^ int.from_bytes(data[i:i + 16].ljust(16, b"\0"), "big"), h)
    y = _ghash_mul(y ^ ((len(aad) * 8) << 64 | (len(ct) * 8)), h)
    tag = y ^ int.from_bytes(aes128_block(key, nonce + b"\0\0\0\1"), "big")
    return ct + tag.to_bytes(16, "big")


# FIPS 197 appendix C.1 and the GCM specification's test cases 1 - 4 (McGrew, Viega)
AES_C1 = ("000102030405060708090a0b0c0d0e0f", "00112233445566778899aabbccddeeff", "69c4e0d86a7b0430d8cdb78070b4c55a")
GCM_CASES = [
    ("00000000000000000000000000000000", "000000000000000000000000", "", "", "58e2fccefa7e3061367f1d57a4e7455a"),
    ("00000000000000000000000000000000", "000000000000000000000000", "", "00000000000000000000000000000000",
     "0388dace60b6a392f328c2b971b2fe78ab6e47d42cec13bdf53a67b21257bddf"),
    ("feffe9928665731c6d6a8f9467308308", "cafebabefacedbaddecaf888", "",
     "d9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a721c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b391aafd255",
     "42831ec2217774244b7221b784d0d49ce3aa212f2c02a4e035c17e2329aca12e21d514b25466931c7d8f6a5aac84aa051ba30b396a0aac973d58e091473f5985"
     "4d5c2af327cd64a62cf35abd2ba6fab4"),
    ("feffe9928665731c6d6a8f9467308308", "cafebabefacedbaddecaf888", "feedfacedeadbeeffeedfacedeadbeefabaddad2",
     "d9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a721c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b39",
     "42831ec2217774244b7221b784d0d49ce3aa212f2c02a4e035c17e2329aca12e21d514b25466931c7d8f6a5aac84aa051ba30b396a0aac973d58e091"
     "5bc94fbc3221a5db94fae95ae7121a47"),
]
# FIPS 197 appendix C.3 (AES-256) and the GCM specification's test cases 13 - 16 (AES-256)
AES_C3 = ("000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f", "00112233445566778899aabbccddeeff", "8ea2b7ca516745bfeafc49904b496089")
GCM256_CASES = [
    ("00" * 32, "00" * 12, "", "", "530f8afbc74536b9a963b4f1c4cb738b"),
    ("00" * 32, "00" * 12, "", "00" * 16, "cea7403d4d606b6e074ec5d3baf39d18d0d1c8a799996bf0265b98b5d48ab919"),
    ("feffe9928665731c6d6a8f9467308308" * 2, "cafebabefacedbaddecaf888", "",
     "d9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a721c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b391aafd255",
     "522dc1f099567d07f47f37a32a84427d643a8cdcbfe5c0c97598a2bd2555d1aa8cb08e48590dbb3da7b08b1056828838c5f61e6393ba7a0abcc9f662898015ad"
     "b094dac5d93471bdec1a502270e3cc6c"),
    ("feffe9928665731c6d6a8f9467308308" * 2, "cafebabefacedbaddecaf888", "feedfacedeadbeeffeedfacedeadbeefabaddad2",
     "d9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a721c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b39",
     "522dc1f099567d07f47f37a32a84427d643a8cdcbfe5c0c97598a2bd2555d1aa8cb08e48590dbb3da7b08b1056828838c5f61e6393ba7a0abcc9f662"
     "76fc6ece0f4e1768cddf8853bb2d551b"),
]
assert aes128_block(bytes.fromhex(AES_C1[0]), bytes.fromhex(AES_C1[1])).hex() == AES_C1[2]
assert aes128_block(bytes.fromhex(AES_C3[0]), bytes.fromhex(AES_C3[1])).hex() == AES_C3[2]
for _k, _n, _a, _p, _c in GCM_CASES + GCM256_CASES:
    assert gcm_seal(bytes.fromhex(_k), bytes.fromhex(_n), bytes.fromhex(_a), bytes.fromhex(_p)).hex() == _c, "GCM reference disagrees with a published case"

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
    if (G256[1] ** 2 - G256[0] ** 3 + 3 * G256[0] - B256) % P256 or p256_mul(N256, G256) is not None:
        bad.append("p256 parameters")
    pub = p256_mul(RFC6979_X, G256)
    if "%064X" % pub[0] != "60FED4BA255A9D31C961EB74C6356D68C049B8923B61FA6CE669622E60F29FB6":
        bad.append("rfc6979 public key")
    for msg, k, r, s in RFC6979:
        if rfc6979_k(RFC6979_X, H(msg)) != k or ecdsa_sign(RFC6979_X, H(msg)) != (r, s):
            bad.append(f"rfc6979 {msg!r}")
        if not ecdsa_verify(pub, H(msg), r, s) or ecdsa_verify(pub, H(msg + b"x"), r, s):
            bad.append(f"ecdsa verify {msg!r}")
    return bad


if __name__ == "__main__":
    bad = selfcheck()
    print("reference self-check:", "all published vectors reproduced" if not bad else f"MISMATCH: {bad}")
    raise SystemExit(1 if bad else 0)
