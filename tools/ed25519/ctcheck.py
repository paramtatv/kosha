#!/usr/bin/env python3
"""Constant-path check for Ed25519 key generation and signing.

Builds one test image per (seed, message), runs each under yantra-run with YANTRA_VERDICT and compares the
retired-instruction counts. Key generation must cost the same for every seed; signing must cost the same for
every seed and every message of one length. Each run also checks the output against the Python reference.

usage: ctcheck.py <ed25519.t1> <work-dir>
"""
import sys, os, subprocess, hashlib
here = os.path.dirname(os.path.abspath(__file__))
src, work = sys.argv[1], sys.argv[2]
os.makedirs(os.path.join(work, "files"), exist_ok=True)

def seeds():
    out = [("all-zero", bytes(32)), ("all-0xFF", b"\xff" * 32), ("bit 0 only", b"\x01" + bytes(31)),
           ("bit 255 only", bytes(31) + b"\x80"), ("bit 128 only", bytes(16) + b"\x01" + bytes(15)),
           ("0x55 pattern", b"\x55" * 32), ("0xAA pattern", b"\xaa" * 32), ("bytes 0..31", bytes(range(32)))]
    for j in range(4):
        out.append((f"random {j}", hashlib.sha256(b"kosha ct seed %d" % j).digest()))
    return out

def run(tag, mode, *args):
    t1 = os.path.join(work, f"ct_{tag}.t1"); elf = os.path.join(work, f"ct_{tag}.elf"); ver = os.path.join(work, f"ct_{tag}.v")
    subprocess.run([sys.executable, os.path.join(here, "mktest.py"), t1, mode, *args], check=True, stdout=subprocess.DEVNULL)
    subprocess.run(["sassembly-build", "--entry", "वक्रपरीक्षा", "मुख्यम्", "-o", elf, src, t1], check=True,
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    env = dict(os.environ, YANTRA_VERDICT=ver, YANTRA_STEPS="2000000000")
    r = subprocess.run(["yantra-run", "--files", os.path.join(work, "files"), elf], env=env, capture_output=True)
    text = r.stdout.decode("utf-8", "replace") + r.stderr.decode("utf-8", "replace")
    steps = [int(l.split()[1]) for l in open(ver) if l.startswith("steps")][0]
    return steps, ("PASS" in text and "FAIL" not in text)

bad = 0
def group(title, cases):
    global bad
    print(title)
    counts = set()
    for label, tag, mode, args in cases:
        steps, ok = run(tag, mode, *args)
        counts.add(steps)
        print(f"  {label:<34} steps={steps}  output={'correct' if ok else 'WRONG'}")
        if not ok: bad += 1
    if len(counts) != 1:
        bad += 1
        print(f"  NOT CONSTANT: {len(counts)} different counts, spread {max(counts) - min(counts)}")
    else:
        print(f"  constant: {len(cases)} runs, {counts.pop()} instructions each")

S = seeds()
group("key generation, 12 seeds", [(n, f"pub{i}", "ctpub", [sd.hex()]) for i, (n, sd) in enumerate(S)])
for ln in (0, 100):
    msg = bytes((37 * i + 11) & 255 for i in range(ln))
    group(f"signing, 12 seeds, one {ln}-byte message", [(n, f"s{ln}_{i}", "ctsign", [sd.hex(), msg.hex()]) for i, (n, sd) in enumerate(S)])
ln = 100
group("signing, one seed, 6 different 100-byte messages",
      [(f"message {j}", f"m{j}", "ctsign", [S[8][1].hex(), hashlib.shake_256(b"msg%d" % j).digest(ln).hex()]) for j in range(4)]
      + [("all-zero message", "mz", "ctsign", [S[8][1].hex(), bytes(ln).hex()]), ("all-0xFF message", "mf", "ctsign", [S[8][1].hex(), (b"\xff" * ln).hex()])])
print("RESULT:", "constant instruction count, all outputs correct" if bad == 0 else f"{bad} problem(s)")
sys.exit(1 if bad else 0)
