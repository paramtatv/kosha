#!/usr/bin/env python3
"""Test aid: rewrite the role catalog of an encrypted data directory in the form v0.9.6 wrote it.

usage: make_legacy_catalog.py DATA_DIR [KEY_FILE]

Since v0.9.7 the role catalog (कोषअधिकारः) of an encrypted directory has magic ...402 and no inner layer. Up to
v0.9.6 it had magic ...401 and its payload was encrypted once more, inside the file, with ChaCha20 under the
master key and ONE fixed nonce (block counter from 1) - the layer v0.9.7 removes. This script produces that
older form from a current catalog so that the test suite can check that such a catalog still loads and is
rewritten in the new form. It is not needed for running KoshaDB.
v0.9.8: the outer image is written in the older format too (format octet 0, tag = HMAC over the whole
plaintext), the write-order table is removed and the marker is put back to format 2.

  inner file = magic u64 | payload | CRC-32C(magic | payload) u64         (payload = inner file [8 : -8])
  v0.9.6     : payload XOR ChaCha20(master key, nonce words 91, 1241513984, 33554432, counter 1..)
"""
import hashlib, hmac, os, struct, sys

sys.dont_write_bytecode = True   # no __pycache__ next to the tools
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from check_files import block, load_key, open_image, MARKER, ORDER  # noqa: E402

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
    inner = open_image(master, NAME, image)   # format 3 (v0.9.8) or format 0
    assert inner is not None, "tag mismatch"
    magic = struct.unpack("<Q", inner[:8])[0]
    assert magic == NEW_MAGIC, f"expected a v0.9.7 catalog (magic {NEW_MAGIC}), found {magic}"
    assert struct.unpack("<Q", inner[-8:])[0] == crc32c(inner[:-8]), "CRC-32C of the catalog does not match"
    payload = inner[8:-8]
    nonce = struct.pack("<3I", 91, 1241513984, 33554432)
    legacy_stream = b"".join(block(master, i + 1, nonce) for i in range(len(payload) // 64 + 1))
    body = struct.pack("<Q", OLD_MAGIC) + bytes(x ^ y for x, y in zip(payload, legacy_stream))
    legacy = body + struct.pack("<Q", crc32c(body))
    # the outer image in the form of v0.9.6 / v0.9.7: format octet 0
    header = image[:15] + b"\x00" + image[16:24]
    new_tag = hmac.new(km, header + bytes(32) + legacy, hashlib.sha256).digest()
    out_stream = b"".join(block(ke, i, new_tag[:12]) for i in range(len(legacy) // 64 + 1))
    open(path, "wb").write(header + new_tag + bytes(x ^ y for x, y in zip(legacy, out_stream)))
    # v0.9.8: a directory of that age has no write-order table and a marker of format 2 (a recorded write of
    # the catalog would rightly make this older image a rollback)
    order = os.path.join(data, ORDER)
    if os.path.isfile(order):
        os.remove(order)
    mpath = os.path.join(data, MARKER)
    m = open(mpath, "rb").read()
    if len(m) == 56 and m[:8] == b"KOSHATDM":
        check = hmac.new(master, b"C" + b"TDE2:" + MARKER.encode(), hashlib.sha256).digest()
        open(mpath, "wb").write(m[:16] + check + struct.pack("<Q", 2))
    print(f"legacy catalog written | {len(legacy)} octets")


if __name__ == "__main__":
    main()
