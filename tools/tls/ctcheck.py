#!/usr/bin/env python3
"""Instruction-count check for the secret-handling parts of the TLS module.

For each primitive, N inputs (all-zero, all-one, then hashed values) are compiled into a test image each and
run under yantra-run; the number of executed instructions must be the same for every input:

    x25519       scalar multiplication, secret scalar
    ecmul        P-256 fixed-base multiplication, secret scalar (the nonce of a signature)
    gcm          AES-128-GCM sealing 1,024 octets: key, nonce and plaintext vary
    gcmopen      AES-128-GCM opening 1,024 octets
    gcm256       AES-256-GCM sealing 1,024 octets (v0.9.10)
    chacha       ChaCha20-Poly1305 sealing 1,024 octets
    chachaopen   ChaCha20-Poly1305 opening 1,024 octets
    ecdsa        a whole ECDSA signature (private key and hash vary). The count may differ only with the shape
                 of the DER encoding of r and s, which is public: runs are grouped by the number of leading
                 zero octets of r and s and by the lengths of the two DER integers, and every group must have
                 one count.

Equal counts show that no branch and no loop bound depends on the secret. They say nothing about the time a
real processor takes for one instruction (multiplication, memory access): that is not measured here.

usage: ctcheck.py WORKDIR [N]      (N inputs per primitive, default 16)
"""
import os
import subprocess
import sys
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
W = sys.argv[1]
N = int(sys.argv[2]) if len(sys.argv) > 2 else 16
os.makedirs(os.path.join(W, "files"), exist_ok=True)
SRCS = [os.path.join(ROOT, "src", f) for f in ("crypto.t1", "ed25519.t1", "tls13.t1")]


def steps(prim, i):
    t1 = os.path.join(W, f"ct_{prim}_{i}.t1")
    elf = t1[:-3] + ".elf"
    subprocess.run([sys.executable, os.path.join(HERE, "mktest.py"), t1, f"ct-{prim}-{i}"], check=True)
    r = subprocess.run(["sassembly-build", "--entry", "गुप्तवाहपरीक्षा", "मुख्यम्", "-o", elf] + SRCS + [t1], capture_output=True, text=True)
    if not os.path.exists(elf):
        raise SystemExit(f"build failed for {prim} {i}: {(r.stdout + r.stderr)[-300:]}")
    out = subprocess.run(["yantra-run", "--files", os.path.join(W, "files"), elf], capture_output=True, text=True,
                         env=dict(os.environ, YANTRA_STEPS="4000000000"))
    n = [int(l.split()[1]) for l in (out.stdout + out.stderr).split("\n") if l.startswith("steps:")]
    shape = open(t1 + ".shape").read().strip() if os.path.exists(t1 + ".shape") else ""
    for f in (t1, elf, t1 + ".labels", t1 + ".shape"):
        if os.path.exists(f):
            os.remove(f)
    return n[0], shape


fail = 0
for prim in ("x25519", "ecmul", "gcm", "gcmopen", "gcm256", "chacha", "chachaopen"):
    counts = sorted({steps(prim, i)[0] for i in range(N)})
    ok = len(counts) == 1
    fail |= not ok
    print(f"{'PASS' if ok else 'FAIL'}  {prim}: {N} inputs, instruction counts {counts}")
groups = {}
for i in range(N):
    n, shape = steps("ecdsa", i)
    groups.setdefault(shape, set()).add(n)
ok = all(len(v) == 1 for v in groups.values())
fail |= not ok
print(f"{'PASS' if ok else 'FAIL'}  ecdsa: {N} inputs, {len(groups)} shapes of (DER length r, DER length s, zero octets r, zero octets s): "
      + "; ".join(f"({k}) -> {sorted(v)}" for k, v in sorted(groups.items())))
sys.exit(1 if fail else 0)
