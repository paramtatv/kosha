#!/usr/bin/env python3
"""Test aid: rewrite the role catalog of an encrypted data directory in the form v0.9.6 wrote it.

usage: make_legacy_catalog.py DATA_DIR [KEY_FILE]

Since v0.9.7 the role catalog (कोषअधिकारः) of an encrypted directory has magic ...402 and no inner layer. Up to
v0.9.6 it had magic ...401 and its payload was encrypted once more, inside the file, with ChaCha20 under the
master key and ONE fixed nonce (block counter from 1) - the layer v0.9.7 removes. This script produces that
older form from a current catalog so that the test suite can check that such a catalog still loads and is
rewritten in the new form. It is not needed for running KoshaDB.

  inner file = magic u64 | payload | CRC-32C(magic | payload) u64         (payload = inner file [8 : -8])
  v0.9.6     : payload XOR ChaCha20(master key, nonce words 91, 1241513984, 33554432, counter 1..)
"""
import hashlib, hmac, os, struct, sys

sys.dont_write_bytecode = True   # no __pycache__ next to the tools
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from check_files import block, load_key  # noqa: E402

NAME = "कोषअधिकारः"
OLD_MAGIC, NEW_MAGIC = 1213486401, 1213486402


def crc32c(data):
    crc = 0xFFFFFFFF
    for b in data:
        crc ^= b
        for _ in range(8):
            crc = (crc >> 1) ^ (0x82F63B78 if crc & 1 else 0)
    return crc ^ 0xFFFFFFFF


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    data = sys.argv[1]
    master = load_key(sys.argv[2] if len(sys.argv) > 2 else os.path.join(data, "kosha_master.pem"))
    path = os.path.join(data, NAME)
    image = open(path, "rb").read()
    assert image[:8] == b"KOSHATDE", "the role catalog is not an encrypted file"
    ke = hmac.new(master, b"E" + b"TDE2:" + NAME.encode(), hashlib.sha256).digest()
    km = hmac.new(master, b"M" + b"TDE2:" + NAME.encode(), hashlib.sha256).digest()
    tag, ct = image[24:56], image[56:]
    stream = b"".join(block(ke, i, tag[:12]) for i in range(len(ct) // 64 + 1))
    inner = bytes(x ^ y for x, y in zip(ct, stream))
    assert hmac.compare_digest(hmac.new(km, image[:24] + bytes(32) + inner, hashlib.sha256).digest(), tag), "tag mismatch"
    magic = struct.unpack("<Q", inner[:8])[0]
    assert magic == NEW_MAGIC, f"expected a v0.9.7 catalog (magic {NEW_MAGIC}), found {magic}"
    assert struct.unpack("<Q", inner[-8:])[0] == crc32c(inner[:-8]), "CRC-32C of the catalog does not match"
    payload = inner[8:-8]
    nonce = struct.pack("<3I", 91, 1241513984, 33554432)
    legacy_stream = b"".join(block(master, i + 1, nonce) for i in range(len(payload) // 64 + 1))
    body = struct.pack("<Q", OLD_MAGIC) + bytes(x ^ y for x, y in zip(payload, legacy_stream))
    legacy = body + struct.pack("<Q", crc32c(body))
    header = image[:24]
    new_tag = hmac.new(km, header + bytes(32) + legacy, hashlib.sha256).digest()
    out_stream = b"".join(block(ke, i, new_tag[:12]) for i in range(len(legacy) // 64 + 1))
    open(path, "wb").write(header + new_tag + bytes(x ^ y for x, y in zip(legacy, out_stream)))
    print(f"legacy catalog written | {len(legacy)} octets")


if __name__ == "__main__":
    main()
