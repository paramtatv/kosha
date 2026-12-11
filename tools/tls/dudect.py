#!/usr/bin/env python3
"""Timing test of the secret-handling TLS primitives on the real CPU (native build), after dudect
(Reparaz, Balasch, Verbauwhede, "Dude, is my code constant time?", 2017).

For each primitive a test image is built from src/ed25519.t1 + src/tls13.t1 (+ src/crypto.t1) and run by
sassembly-run, i.e. as the native aarch64 translation. Each sample draws its class at random: class 0 uses a
FIXED secret input, class 1 a fresh RANDOM one. Both classes go through the same code (the input is chosen with a
mask), so the harness itself does the same work for either class.

The native runtime has no clock the program can read and holds its output until it ends, so the time is taken
from the file system: before every sample the program writes a one-octet file (its content is the class) and the
kernel stamps its modification time in nanoseconds. The duration of sample i is mtime(i + 1) - mtime(i): the
operation plus the drawing of the next input and one file write. Those extras do not depend on the class; they
only add noise (about 0.1-0.3 ms here), which lowers the power of the test, so the smallest difference it can see
is reported beside each t.

Welch's t is computed over all samples and, as dudect does, over the samples below several percentiles of the
pooled distribution (cropping removes the long tail caused by interrupts and other processes). |t| > 4.5 is taken
as evidence of a timing difference.

    usage: dudect.py WORKDIR PRIMITIVE [SAMPLES] [CHUNK]
           PRIMITIVE: x25519 | ecmul | ecdsa | gcm | gcm256 | chacha | control (a planted leak)
           SAMPLES (default 100000) are taken in runs of CHUNK (default 10000) samples
    prints one line per crop and a summary line "RESULT <prim> n=<n> max|t|=<t> ..."
"""
import math
import os
import random
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)
from gen import NAMES  # noqa: E402
from t1dsl import compile_dsl  # noqa: E402
import ref  # noqa: E402

SRCS = [os.path.join(ROOT, "src", f) for f in ("crypto.t1", "ed25519.t1", "tls13.t1")]


def F(name):
    return f"`गुप्तवाहःॱ{NAMES[name]}`"


# primitive: (secret octets, call); ia = secret input, ib/ic = public inputs, res = output / buffer
PRIMS = {
    "x25519": (32, f"{F('x25519')}(res, 0, ia, 0, ib, 0)"),
    "ecmul": (32, f"{F('ecmul_test')}(ia, res)"),
    "ecdsa": (32, f"{F('ecdsa_test')}(ia, ib, res)"),
    "gcm": (16 + 1024, f"{F('gcm_test')}(ia, ib, ic, 5, res, 1024, 1)"),
    "gcm256": (32 + 1024, f"{F('gcm_test')}(ia, ib, ic, 5, res, 1024, 3)"),
    "chacha": (32 + 1024, f"{F('aead_test')}(ia, ib, ic, 5, res, 1024, 1)"),
    # positive control: ChaCha20-Poly1305 plus a loop of 10,000 iterations (about 10 microseconds) that runs only
    # when the first secret octet equals the fixed one (always for class 0, 1 time in 256 for class 1)
    "control": (32 + 1024, f"{F('aead_test')}(ia, ib, ic, 5, res, 1024, 1)\n        leak()"),
}


def program(prim, chunk):
    n, call = PRIMS[prim]
    klen = n - 1024 if n > 1024 else n
    fixed = random.Random(f"kosha dudect fixed {prim}").randbytes(n)
    if prim in ("ecmul", "ecdsa"):
        # a valid scalar 1 <= k < n (a random 32-octet value is above n with probability 2^-32)
        k = int.from_bytes(fixed[:32], "big") % (ref.N256 - 1) + 1
        fixed = k.to_bytes(32, "big")
    L = []
    E = L.append
    E("module dudect")
    E("import `अष्टक`")
    E("import `गुप्तवाहः`")
    for a, sz in (("ia", 1100), ("ib", 64), ("ic", 16), ("fx", 1100), ("rn", 1100), ("res", 1100), ("fname", 7), ("fbuf", 1), ("sbuf", 4), ("sname", 4)):
        E(f"garr {a} b {sz}")
    E("garr fst w 1")
    E("global rs = 1")
    E("fn fillfx()")
    for i, b in enumerate(fixed):
        E(f"    fx[{i}] = {b}")
    if prim == "x25519":
        for i, b in enumerate(bytes.fromhex(ref.RFC7748[0][1])):
            E(f"    ib[{i}] = {b}")
    if prim == "ecdsa":
        for i, b in enumerate(ref.H(b"sample")):
            E(f"    ib[{i}] = {b}")
    if prim in ("gcm", "gcm256", "chacha", "control"):
        for i, b in enumerate(bytes(12)):
            E(f"    ib[{i}] = {b}")
        for i, b in enumerate(bytes([23, 3, 3, 4, 17])):
            E(f"    ic[{i}] = {b}")
    E("    return 0")
    E("end")
    E("""
# xorshift32; values stay below 2^32
fn rnd()
    var x = rs
    x = x ^ ((x << 13) & 4294967295)
    x = x ^ (x >> 17)
    x = x ^ ((x << 5) & 4294967295)
    rs = x
    return x
end

fn leak()
    var j = 0
    if ia[0] == fx[0] {
        while j < 10000 {
            j = j + 1
        }
    }
    return j
end

fn mark(i, c)
    var j = 6
    var v = i
    fname[0] = 100
    while j > 0 {
        fname[j] = 48 + v % 10
        v = v / 10
        j = j - 1
    }
    fbuf[0] = 48 + c
    fst[0] = 1
    `अष्टकॱपत्रलेखनम्`(fname, fbuf, fst)
    return 0
end
""")
    E(f"""
fn main() pub
    sizes
    fillfx()
    fst[0] = 4
    sname[0] = 115
    sname[1] = 101
    sname[2] = 101
    sname[3] = 100
    `अष्टकॱपत्रम्`(sname, sbuf, fst)
    rs = (sbuf[0] << 24) + (sbuf[1] << 16) + (sbuf[2] << 8) + sbuf[3] + 1
    var i = 0
    var k = 0
    var c = 0
    var m = 0
    var v = 0
    while i < {chunk + 1} {{
        c = rnd() & 1
        m = 0 - c
        m = m & 255
        k = 0
        while k < {n} {{
            v = rnd() & 255
            rn[k] = v
            k = k + 1
        }}
        k = 0
        while k < {n} {{
            ia[k] = (fx[k] & (255 - m)) + (rn[k] & m)
            k = k + 1
        }}
""")
    if n > 1024:
        E(f"""
        k = 0
        while k < 1024 {{
            res[k] = ia[{klen} + k]
            k = k + 1
        }}
""")
    E(f"""
        mark(i, c)
        {call}
        i = i + 1
    }}
    return 0
end
""")
    return compile_dsl("\n".join(L) + "\n", {"dudect": "समयपरीक्षा", "main": "मुख्यम्"})


def welch(a, b):
    na, nb = len(a), len(b)
    if na < 2 or nb < 2:
        return 0.0, 0.0
    ma, mb = sum(a) / na, sum(b) / nb
    va = sum((x - ma) ** 2 for x in a) / (na - 1)
    vb = sum((x - mb) ** 2 for x in b) / (nb - 1)
    se = math.sqrt(va / na + vb / nb)
    return ((ma - mb) / se if se else 0.0), se


def main():
    W, prim = sys.argv[1], sys.argv[2]
    total = int(sys.argv[3]) if len(sys.argv) > 3 else 100000
    chunk = int(sys.argv[4]) if len(sys.argv) > 4 else 10000
    os.makedirs(W, exist_ok=True)
    t1 = os.path.join(W, f"dudect_{prim}.t1")
    elf = t1[:-3] + ".elf"
    open(t1, "w", encoding="utf-8").write(program(prim, chunk))
    r = subprocess.run(["sassembly-build", "--entry", "समयपरीक्षा", "मुख्यम्", "-o", elf] + SRCS + [t1], capture_output=True, text=True)
    if r.returncode or not os.path.exists(elf):
        raise SystemExit(f"build failed: {(r.stdout + r.stderr)[-400:]}")
    fd = os.path.join(W, f"files_{prim}")
    os.makedirs(fd, exist_ok=True)
    samples = {0: [], 1: []}
    run = 0
    while len(samples[0]) + len(samples[1]) < total:
        for f in os.listdir(fd):
            os.remove(os.path.join(fd, f))
        open(os.path.join(fd, "seed"), "wb").write(random.Random(f"{prim} {run}").randbytes(4))
        out = subprocess.run(["sassembly-run", elf], capture_output=True, text=True,
                             env=dict(os.environ, YANTRA_FILES=fd, YANTRA_STEPS="100000000000000"))
        if "status: Some(0)" not in out.stderr + out.stdout:
            raise SystemExit(f"run failed: {(out.stdout + out.stderr)[-400:]}")
        st = []
        for i in range(chunk + 1):
            p = os.path.join(fd, "d%06d" % i)
            st.append((os.stat(p).st_mtime_ns, int(open(p, "rb").read()[:1])))
        # the first 10 samples of a run are warm-up (tables built at the first use, caches)
        for i in range(10, chunk):
            samples[st[i][1]].append(st[i + 1][0] - st[i][0])
        run += 1
        print(f"run {run}: {len(samples[0])} fixed, {len(samples[1])} random", file=sys.stderr, flush=True)
    for f in os.listdir(fd):
        os.remove(os.path.join(fd, f))
    os.rmdir(fd)
    a, b = samples[0], samples[1]
    pooled = sorted(a + b)
    worst = 0.0
    rows = []
    for label, q in [("all", None), ("p99", 0.99), ("p90", 0.90), ("p75", 0.75), ("p50", 0.50)]:
        if q is None:
            ca, cb = a, b
        else:
            th = pooled[int(q * (len(pooled) - 1))]
            ca, cb = [x for x in a if x <= th], [x for x in b if x <= th]
        t, se = welch(ca, cb)
        worst = max(worst, abs(t))
        ma, mb = sum(ca) / len(ca), sum(cb) / len(cb)
        rows.append(f"{prim:7s} {label:4s} n={len(ca)}+{len(cb)} mean fixed {ma / 1e3:10.2f} us random {mb / 1e3:10.2f} us"
                    f"  diff {(ma - mb):9.0f} ns  t={t:+7.2f}  (4.5 sigma = {4.5 * se:7.0f} ns)")
    print("\n".join(rows))
    med = pooled[len(pooled) // 2]
    verdict = ("leak found, as planted" if worst >= 4.5 else "PLANTED LEAK MISSED") if prim == "control" else \
        ("no difference found" if worst < 4.5 else "DIFFERENCE FOUND")
    print(f"RESULT {prim} n={len(a)}+{len(b)} median {med / 1e3:.1f} us max|t|={worst:.2f} {verdict}")


if __name__ == "__main__":
    main()
