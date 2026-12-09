#!/usr/bin/env python3
"""Independent check of KoshaDB's encrypted data files (format of v0.9.6, see src/security.t1).

usage: check_files.py DATA_DIR [KEY_FILE]

Every file that starts with "KOSHATDE" is decrypted here with a ChaCha20 written from RFC 8439 (and checked
against the RFC's own block test vector first) and its HMAC-SHA256 tag is recomputed with Python's hmac module.
Prints one line per file and exits 1 if any tag does not match. Nothing is written.

  file   = "KOSHATDE" | epoch u64 LE | sequence u64 LE | tag[32] | ciphertext
  Ke, Km = HMAC-SHA256(master, b"E" / b"M" + b"TDE2:" + name)
  tag    = HMAC-SHA256(Km, file[0:24] + 32 zero octets + plaintext)
  cipher = ChaCha20(key Ke, nonce tag[0:12], block counter from 0)
  name   = the file name; for overflow pages 8..63 the page prefix plus one octet holding the page number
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


def key_name(file_name):
    if file_name.startswith(PAGE):
        rest = file_name[len(PAGE):]
        if rest and all(ch in DIGITS for ch in rest):
            n = int("".join(str(DIGITS.index(ch)) for ch in rest))
            if n >= 8:
                return PAGE.encode() + bytes([n])
    return file_name.encode()


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    data = sys.argv[1]
    key_file = sys.argv[2] if len(sys.argv) > 2 else os.path.join(data, "kosha_master.pem")
    # RFC 8439 section 2.3.2
    vector = block(bytes(range(32)), 1, bytes.fromhex("000000090000004a00000000"))
    assert vector.hex().startswith("10f1e7e4d13b5915500fdd1fa32071c4"), "reference ChaCha20 is wrong"
    master = base64.b64decode(open(key_file).read().split("\n")[1])
    bad = total = 0
    for name in sorted(os.listdir(data)):
        path = os.path.join(data, name)
        if not os.path.isfile(path):
            continue
        image = open(path, "rb").read()
        if image[:8] != b"KOSHATDE" or len(image) < 56:
            continue
        total += 1
        kn = key_name(name)
        ke = hmac.new(master, b"E" + b"TDE2:" + kn, hashlib.sha256).digest()
        km = hmac.new(master, b"M" + b"TDE2:" + kn, hashlib.sha256).digest()
        tag, ct = image[24:56], image[56:]
        stream = b"".join(block(ke, i, tag[:12]) for i in range(len(ct) // 64 + 1))
        plain = bytes(x ^ y for x, y in zip(ct, stream))
        good = hmac.compare_digest(hmac.new(km, image[:24] + bytes(32) + plain, hashlib.sha256).digest(), tag)
        bad += 0 if good else 1
        print(f"{name} | {len(ct)} | {'ok' if good else 'TAG MISMATCH'}")
    print(f"checked {total} | mismatches {bad}")
    sys.exit(1 if bad or total == 0 else 0)


if __name__ == "__main__":
    main()
