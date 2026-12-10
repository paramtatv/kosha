#!/usr/bin/env python3
"""Test aid: rewrite an encrypted data directory of v0.9.8 in the form v0.9.7 wrote it.

usage: make_v097_files.py DATA_DIR [KEY_FILE]

  every image of format 3  ->  format 0 (Ke, Km = HMAC-SHA256(master, "E" / "M" + "TDE2:" + name),
                               tag = HMAC-SHA256(Km, header | 32 zero octets | plaintext), octet 15 of the header 0)
  write-order table         ->  removed (v0.9.7 had none)
  marker                    ->  format 2 (check value of kind "C")

The test suite uses it to check that this release still reads such a directory and moves it to the present
format as files are written. It is not needed for running KoshaDB: the supported way down to v0.9.7 is
`kosha tde-decrypt` (or `kosha-serve --decrypt`) with this release and `kosha tde-encrypt` with the older one.
"""
import hashlib, hmac, os, struct, sys

sys.dont_write_bytecode = True   # no __pycache__ next to the tools
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from check_files import block, key_name, load_key, open_image, MARKER, ORDER  # noqa: E402


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    data = sys.argv[1]
    master = load_key(sys.argv[2] if len(sys.argv) > 2 else os.path.join(data, "kosha_master.pem"))
    done = 0
    for name in sorted(os.listdir(data)):
        path = os.path.join(data, name)
        if name == ORDER or not os.path.isfile(path):
            continue
        image = open(path, "rb").read()
        if image[:8] != b"KOSHATDE" or len(image) < 56 or image[15] != 3:
            continue
        plain = open_image(master, name, image)
        assert plain is not None, f"{name}: tag mismatch"
        kn = key_name(name)
        ke = hmac.new(master, b"E" + b"TDE2:" + kn, hashlib.sha256).digest()
        km = hmac.new(master, b"M" + b"TDE2:" + kn, hashlib.sha256).digest()
        header = image[:15] + b"\x00" + image[16:24]
        tag = hmac.new(km, header + bytes(32) + plain, hashlib.sha256).digest()
        stream = b"".join(block(ke, i, tag[:12]) for i in range(len(plain) // 64 + 1))
        open(path, "wb").write(header + tag + bytes(x ^ y for x, y in zip(plain, stream)))
        done += 1
    order = os.path.join(data, ORDER)
    if os.path.isfile(order):
        os.remove(order)
    mpath = os.path.join(data, MARKER)
    m = open(mpath, "rb").read()
    assert len(m) == 56 and m[:8] == b"KOSHATDM", "no bound marker"
    check = hmac.new(master, b"C" + b"TDE2:" + MARKER.encode(), hashlib.sha256).digest()
    open(mpath, "wb").write(m[:16] + check + struct.pack("<Q", 2))
    print(f"v0.9.7 form written | {done} files")


if __name__ == "__main__":
    main()
