#!/usr/bin/env python3
"""Independent check of KoshaDB's encrypted data files (formats of v0.9.6 .. v0.9.8, see src/security.t1).

usage: check_files.py DATA_DIR [KEY_FILE [SECOND_KEY_FILE]]

Every file that starts with "KOSHATDE" is decrypted here with a ChaCha20 written from RFC 8439 (and checked
against the RFC's own block test vector first) and its HMAC-SHA256 tag is recomputed with Python's hmac module.
Prints one line per file and exits 1 if any tag does not match. Nothing is written.

  file   = "KOSHATDE" | epoch u64 LE | sequence u64 LE | tag[32] | ciphertext
  Ke, Km = HMAC-SHA256(master, b"E" / b"M" + b"TDE2:" + name)
  tag    = HMAC-SHA256(Km, file[0:24] + 32 zero octets + plaintext)
  cipher = ChaCha20(key Ke, nonce tag[0:12], block counter from 0)
  name   = the file name; for overflow pages 8..63 the page prefix plus one octet holding the page number

v0.9.7: the role catalog, ringfence rules, audit log, start policy, counters, the trusted-proxy key and the
kept audit-chain key are encrypted files too, as are the segment / chunk files of a grown table store; all of
them are covered because every "KOSHATDE" file in the directory is checked. Also printed:
  marker | bound / decrypted / absent / unknown | epoch | whether its check value matches the key
  rekey  | a tde-rekey or tde-decrypt that has started and not finished (journal file)
  plain  | how many engine files (names starting with the engine's prefixes) are not encrypted
v0.9.8: images of format 3 (octet 15 of the header is 3; octets 8..14 are the epoch):
  K0     = HMAC-SHA256(master, b"K" + b"TDE2:" + name)
  Ke, Kp = the two halves of ChaCha20 block 0 under key K0 and a zero nonce; Km = first half of block 1
  tag    = HMAC-SHA256(Km, file[0:24] + Poly1305(Kp, plaintext))      (Poly1305 written from RFC 8439 here
           and checked against the RFC's vector first)
  marker format 3: check value HMAC-SHA256(master, b"D" + b"TDE2:" + marker name)
and the write-order table (file "गुप्तक्रमाः", itself an image): next u64 | count u64 | (name hash u64, seq u64)*.
  order  | how many writes are recorded, and how many files are OLDER than their recorded write (a rollback:
           exit 1). The table is not counted in "checked N".
           (The engine reports an older audit log as a damaged log and keeps serving the data, as it
           does for an audit log whose tag fails; every other older file stops it.)
SECOND_KEY_FILE: for a directory in the middle of a tde-rekey, where each file opens with the old or the new
key; the line of a file then says which key opened it.
"""
import base64, hashlib, hmac, os, struct, sys

DIGITS = "०१२३४५६७८९"
PAGE = "कोषपृष्ठम्"


def rotl(v, c):
    return ((v << c) & 0xFFFFFFFF) | (v >> (32 - c))


def quarter(s, a, b, c, d):
    s[a] = (s[a] + s[b]) & 0xFFFFFFFF; s[d] = rotl(s[d] ^ s[a], 16)
    s[c] = (s[c] + s[d]) & 0xFFFFFFFF; s[b] = rotl(s[b] ^ s[c], 12)
    s[a] = (s[a] + s[b]) & 0xFFFFFFFF; s[d] = rotl(s[d] ^ s[a], 8)
    s[c] = (s[c] + s[d]) & 0xFFFFFFFF; s[b] = rotl(s[b] ^ s[c], 7)


def block(key, counter, nonce):
    start = list(struct.unpack("<4I", b"expand 32-byte k")) + list(struct.unpack("<8I", key)) + [counter] + list(struct.unpack("<3I", nonce))
    w = start[:]
    for _ in range(10):
        quarter(w, 0, 4, 8, 12); quarter(w, 1, 5, 9, 13); quarter(w, 2, 6, 10, 14); quarter(w, 3, 7, 11, 15)
        quarter(w, 0, 5, 10, 15); quarter(w, 1, 6, 11, 12); quarter(w, 2, 7, 8, 13); quarter(w, 3, 4, 9, 14)
    return struct.pack("<16I", *[(a + b) & 0xFFFFFFFF for a, b in zip(w, start)])


def poly1305(key, msg):
    r = int.from_bytes(key[:16], "little") & 0x0FFFFFFC0FFFFFFC0FFFFFFC0FFFFFFF
    s = int.from_bytes(key[16:32], "little")
    h, p = 0, (1 << 130) - 5
    for i in range(0, len(msg), 16):
        chunk = msg[i:i + 16]
        h = (h + int.from_bytes(chunk + b"\x01", "little")) * r % p
    return ((h + s) & ((1 << 128) - 1)).to_bytes(16, "little")


def name_hash(kn):
    h = 1469598103934665603
    for b in kn:
        h = ((h + b + 1) * 1099511628211) & 0xFFFFFFFFFFFFFFFF
    return h


def key_name(file_name):
    if file_name.startswith(PAGE):
        rest = file_name[len(PAGE):]
        if rest and all(ch in DIGITS for ch in rest):
            n = int("".join(str(DIGITS.index(ch)) for ch in rest))
            if n >= 8:
                return PAGE.encode() + bytes([n])
    return file_name.encode()


def load_key(path):
    return base64.b64decode(open(path).read().split("\n")[1])


def open_image(master, name, image):
    """the plaintext when the tag matches under this key, else None"""
    kn = key_name(name)
    fmt = image[15]
    tag, ct = image[24:56], image[56:]
    if fmt == 0:
        ke = hmac.new(master, b"E" + b"TDE2:" + kn, hashlib.sha256).digest()
        km = hmac.new(master, b"M" + b"TDE2:" + kn, hashlib.sha256).digest()
    elif fmt == 3:
        k0 = hmac.new(master, b"K" + b"TDE2:" + kn, hashlib.sha256).digest()
        b0, b1 = block(k0, 0, bytes(12)), block(k0, 1, bytes(12))
        ke, kp, km = b0[:32], b0[32:], b1[:32]
    else:
        return None
    stream = b"".join(block(ke, i, tag[:12]) for i in range(len(ct) // 64 + 1))
    plain = bytes(x ^ y for x, y in zip(ct, stream))
    if fmt == 0:
        want = hmac.new(km, image[:24] + bytes(32) + plain, hashlib.sha256).digest()
    else:
        want = hmac.new(km, image[:24] + poly1305(kp, plain), hashlib.sha256).digest()
    return plain if hmac.compare_digest(want, tag) else None


def check_image(master, name, image):
    return open_image(master, name, image) is not None


ORDER = "गुप्तक्रमाः"
MARKER = "कोषगुप्तिः"
JOURNAL = "कोषगुप्तक्रिया"
ENGINE_PREFIXES = ("कोष", "प्रतिकृतिलेखः")


def marker_line(data, keys):
    path = os.path.join(data, MARKER)
    if not os.path.isfile(path):
        return "marker | absent"
    m = open(path, "rb").read()
    if len(m) == 16 and m[:8] == b"KOSHATDP":
        return f"marker | decrypted | epoch {struct.unpack('<Q', m[8:16])[0]}"
    if m[:8] == b"KOSHATDM" and (len(m) == 48 or (len(m) == 56 and m[48:56] in (struct.pack("<Q", 2), struct.pack("<Q", 3)))):
        which = "KEY MISMATCH"
        kind = b"D" if len(m) == 56 and m[48] == 3 else b"C"
        for i, k in enumerate(keys):
            if hmac.compare_digest(hmac.new(k, kind + b"TDE2:" + MARKER.encode(), hashlib.sha256).digest(), m[16:48]):
                which = "key ok" if i == 0 else f"key ok (key {i + 1})"
                break
        return f"marker | bound | epoch {struct.unpack('<Q', m[8:16])[0]} | {which}"
    return "marker | unknown"


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    data = sys.argv[1]
    key_file = sys.argv[2] if len(sys.argv) > 2 else os.path.join(data, "kosha_master.pem")
    # RFC 8439 section 2.3.2
    vector = block(bytes(range(32)), 1, bytes.fromhex("000000090000004a00000000"))
    assert vector.hex().startswith("10f1e7e4d13b5915500fdd1fa32071c4"), "reference ChaCha20 is wrong"
    # RFC 8439 section 2.5.2
    assert poly1305(bytes.fromhex("85d6be7857556d337f4452fe42d506a80103808afb0db2fd4abff6af4149f51b"),
                    b"Cryptographic Forum Research Group").hex() == "a8061dc1305136c6c22b8baf0c0127a9", "reference Poly1305 is wrong"
    keys = [load_key(key_file)]
    if len(sys.argv) > 3:
        keys.append(load_key(sys.argv[3]))
    print(marker_line(data, keys))
    jpath = os.path.join(data, JOURNAL)
    if os.path.isfile(jpath):
        j = open(jpath, "rb").read()
        if len(j) == 56 and j[:8] == b"KOSHATDR":
            kind = struct.unpack("<Q", j[8:16])[0]
            if kind:
                print(f"rekey | {'tde-rekey' if kind == 1 else 'tde-decrypt'} pending | epoch {struct.unpack('<Q', j[16:24])[0]}")
    bad = total = plain_files = 0
    # the write-order table: what was recorded for each key-derivation name
    recorded, order_state = {}, "absent"
    opath = os.path.join(data, ORDER)
    if os.path.isfile(opath):
        oimg = open(opath, "rb").read()
        order_state = "DOES NOT OPEN"
        for k in keys:
            body = open_image(k, ORDER, oimg) if oimg[:8] == b"KOSHATDE" and len(oimg) >= 72 else None
            if body is not None and len(body) == 16 + 16 * struct.unpack("<Q", body[8:16])[0]:
                nxt, cnt = struct.unpack("<QQ", body[:16])
                for i in range(cnt):
                    h, q = struct.unpack("<QQ", body[16 + 16 * i:32 + 16 * i])
                    recorded[h] = q
                order_state = f"{cnt} recorded | next {nxt}"
                break
    older = 0
    for name in sorted(os.listdir(data)):
        if name == ORDER:
            continue
        path = os.path.join(data, name)
        if not os.path.isfile(path):
            continue
        image = open(path, "rb").read()
        if image[:8] != b"KOSHATDE" or len(image) < 56:
            if name.startswith(ENGINE_PREFIXES) and name not in (MARKER, JOURNAL) and image:
                plain_files += 1
            continue
        total += 1
        verdict = "TAG MISMATCH"
        for i, k in enumerate(keys):
            if check_image(k, name, image):
                verdict = "ok" if i == 0 else f"ok (key {i + 1})"
                break
        bad += 0 if verdict.startswith("ok") else 1
        want = recorded.get(name_hash(key_name(name)))
        if want is not None and verdict.startswith("ok") and (image[15] != 3 or struct.unpack("<Q", image[16:24])[0] < want):
            older += 1
            verdict += " | OLDER THAN RECORDED"
        print(f"{name} | {len(image) - 56} | {verdict}")
    print(f"plain | {plain_files}")
    print(f"order | {order_state} | older than recorded {older}")
    print(f"checked {total} | mismatches {bad}")
    sys.exit(1 if bad or older or order_state == "DOES NOT OPEN" or total == 0 else 0)


if __name__ == "__main__":
    main()
