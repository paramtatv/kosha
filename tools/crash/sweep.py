#!/usr/bin/env python3
"""Crash sweep for the KoshaDB CLI engine (build/kosha_t1.elf).

A run is ended by the machine's step budget (YANTRA_STEPS), which is a real stop of the process: no code of
the engine runs afterwards. The sweep finds every instruction count at which the files in the data directory
change (each is one file write), and for the state left behind by a stop after each of those writes it
checks that

  * the next start shows either the rows from before the command or the rows after it, nothing else, and
  * a fixed list of further commands then gives the same rows as it gives on the untouched "before" copy
    or on the finished "after" copy (so no id is reused in a way that brings back a row of the stopped
    command, and no committed row disappears later).

Usage:  tools/crash/sweep.py [--elf build/kosha_t1.elf] [--work DIR] [--scenario NAME ...] [--random N]
        [--coarse N]       (quick: N evenly spaced stops instead of finding every file write)
        [--runner yantra]  (run everything in the interpreter; the default runs the native image, which is faster)
        [--check-runner]   (compare interpreter and native runner at every file write found)
        [--journal-checks] (also: the untouched files plus the journal of the stopped checkpoint must start
                            as the state after it; the same with a damaged journal as the state before it)
        [--key-file PEM]   (data files encrypted at rest: the key is handed over through YANTRA_INPUT)
        [--list]
Exit status 0 when every state passes; 1 otherwise. Prints one line per scenario.
"""
import argparse, hashlib, os, random, shutil, subprocess, sys, tempfile

BIG = 4_000_000_000
ENV_KEY = {}
WAL = "कोषअग्रलेखः"
MAGIC = b"KOSHAJNL"
JOURNAL_CHECKS = False
RUNNER = "native"
CHECK_RUNNER = False


def run(elf, d, args, steps=BIG, verdict=None, interp=False):
    """One engine command. sassembly-run executes the image natively and stops at the same instruction as the
    interpreter (yantra-run) does for a given budget; --check-runner compares the two at every stop found."""
    env = dict(os.environ, YANTRA_STEPS=str(steps), YANTRA_FILES=d, **ENV_KEY)
    if verdict:
        env["YANTRA_VERDICT"] = verdict
    if verdict or interp or RUNNER == "yantra":
        cmd = ["yantra-run", "--files", d, elf]
    else:
        cmd = ["sassembly-run", elf]
    p = subprocess.run(cmd + args, env=env, capture_output=True)
    return p.returncode, p.stdout.decode("utf-8", "replace") + p.stderr.decode("utf-8", "replace")


def state(d):
    h = hashlib.sha256()
    for n in sorted(os.listdir(d)):
        f = os.path.join(d, n)
        if os.path.isfile(f):
            h.update(n.encode() + b"\0" + hashlib.sha256(open(f, "rb").read()).digest())
    return h.hexdigest()


def rows(elf, d):
    """Visible rows of a directory as the engine itself reports them (the start may repair the files)."""
    rc, out = run(elf, d, ["select", "0"])
    keep = []
    for line in out.splitlines():
        if line.startswith("पङ्क्तिः "):
            keep.append(line.split(" | पृष्ठम्")[0])
        elif line.startswith("पङ्क्तिगणः"):
            keep.append(line)
    if not any(l.startswith("पङ्क्तिगणः") for l in keep):
        keep.append("NO-RESULT rc=%d %s" % (rc, out[-200:]))
    return "\n".join(sorted(keep))


def crc32c(b):
    c = 0xFFFFFFFF
    for x in b:
        c ^= x
        for _ in range(8):
            c = (c >> 1) ^ (0x82F63B78 if c & 1 else 0)
    return c ^ 0xFFFFFFFF


def set_state(manifest, txid, value):
    import struct
    d = bytearray(open(manifest, "rb").read())
    assert struct.unpack_from("<Q", d, len(d) - 8)[0] == crc32c(bytes(d[:-8])), "manifest is encrypted or damaged"
    struct.pack_into("<Q", d, 40 + 8 * txid, value)
    struct.pack_into("<Q", d, len(d) - 8, crc32c(bytes(d[:-8])))
    open(manifest, "wb").write(d)


def copy(src, dst):
    shutil.rmtree(dst, ignore_errors=True)
    shutil.copytree(src, dst)
    return dst


class Sweep:
    def __init__(self, elf, work, base, cmd, follow):
        self.elf, self.work, self.base, self.cmd, self.follow = elf, work, base, cmd, follow
        self.cache = {}
        self.n = 0

    def fresh(self, tag):
        return copy(self.base, os.path.join(self.work, tag))

    def at(self, steps):
        """State hash of a copy of the base after the command was stopped at `steps` instructions."""
        if steps not in self.cache:
            d = self.fresh("probe")
            run(self.elf, d, self.cmd, steps)
            self.cache[steps] = state(d)
            self.n += 1
        return self.cache[steps]

    def boundaries(self, lo, hi, out):
        if self.at(lo) == self.at(hi):
            return
        if hi - lo == 1:
            out.append(hi)
            return
        mid = (lo + hi) // 2
        self.boundaries(lo, mid, out)
        self.boundaries(mid, hi, out)

    def after_follow(self, d):
        for c in self.follow:
            run(self.elf, d, c)
        return rows(self.elf, d)


def scenario(elf, work, name, setup, cmd, follow, nrandom, verbose, coarse=0):
    os.makedirs(work, exist_ok=True)
    base = os.path.join(work, "base")
    shutil.rmtree(base, ignore_errors=True)
    os.makedirs(base)
    for c in setup:
        if c[0] == "@txn-to":       # empty transactions until the next transaction id is c[1]
            rc, out = run(elf, base, ["txn"])
            nxt = [int(l.split("|")[1]) for l in out.splitlines() if l.startswith("लेनस्थितिः")][0]
            run(elf, base, ["txn", str(int(c[1]) - nxt)])
        elif c[0] == "@state":      # mark transaction id c[1] as c[2] in the manifest (3 = aborted)
            set_state(os.path.join(base, "कोषसूची"), int(c[1]), int(c[2]))
        else:
            run(elf, base, c)
    sw = Sweep(elf, work, base, cmd, follow)
    # the finished run: its instruction count and the "after" rows
    done = sw.fresh("done")
    vf = os.path.join(work, "verdict")
    rc, out = run(elf, done, cmd, BIG, vf)
    total = None
    for line in open(vf).read().splitlines():
        if line.startswith("steps "):
            total = int(line.split()[1])
    assert total, out
    sw.cache[total] = state(done)
    old_rows = rows(elf, sw.fresh("old"))
    new_rows = rows(elf, copy(done, os.path.join(work, "new")))
    old_f = sw.after_follow(sw.fresh("oldf"))
    new_f = sw.after_follow(copy(done, os.path.join(work, "newf")))
    bounds = []
    if coarse:
        # quick mode: no bisection. Nothing is written before the files have been read, which a read-only
        # command shows the cost of; `coarse` stops are spread from there to the end, and each distinct
        # state they leave is checked once.
        rc, out = run(elf, sw.fresh("ro"), ["txn"], BIG, vf)
        lo = [int(l.split()[1]) for l in open(vf).read().splitlines() if l.startswith("steps ")][0] * 9 // 10
        seen = {sw.at(0)}
        for i in range(1, coarse + 1):
            n = lo + (total - lo) * i // (coarse + 1)
            if sw.at(n) not in seen:
                seen.add(sw.at(n))
                bounds.append(n)
    else:
        sw.boundaries(0, total, bounds)
    points = [(b, "%s %d" % ("state" if coarse else "write", i + 1)) for i, b in enumerate(bounds)]
    known = {sw.at(0)} | {sw.at(b) for b in bounds}
    rnd = random.Random(20261209)
    for _ in range(nrandom):
        points.append((rnd.randrange(1, total), "random"))
    bad = []
    if CHECK_RUNNER:
        for b in bounds:
            for n in (b - 1, b):
                d = sw.fresh("interp")
                run(elf, d, cmd, n, interp=True)
                if state(d) != sw.at(n):
                    bad.append((n, "runner", "the interpreter and the native runner leave different files"))
    journal = None
    jrows = None
    for steps, what in points:
        d = sw.fresh("crash")
        run(elf, d, cmd, steps)
        wal = os.path.join(d, WAL)
        if journal is None and os.path.exists(wal) and open(wal, "rb").read(8) == MAGIC:
            journal = open(wal, "rb").read()
            # what this journal leads to (a multi-step command such as the freeze writes more than one)
            jrows = rows(elf, copy(d, os.path.join(work, "jrows")))
        if what == "random" and state(d) not in known:
            bad.append((steps, what, "a state that no write boundary produced"))
            continue
        r = rows(elf, copy(d, os.path.join(work, "crash_rows")))
        if r == old_rows:
            side = "old"
        elif r == new_rows:
            side = "new"
        else:
            bad.append((steps, what, "rows are neither the old nor the new set"))
            if verbose:
                print("   ", steps, what, "\n      got: ", r.replace("\n", " ; ")[-300:])
            continue
        f = sw.after_follow(d)
        want = old_f if side == "old" else new_f
        if f != want:
            bad.append((steps, what, "after the follow-up commands the rows differ from the %s copy" % side))
            if verbose:
                print("   ", steps, what, side, "\n      got:  ", f.replace("\n", " ; ")[-400:],
                      "\n      want: ", want.replace("\n", " ; ")[-400:])
        elif verbose:
            print("   ", steps, what, "->", side)
    jtext = ""
    if JOURNAL_CHECKS:
        if journal is None:
            bad.append((0, "journal", "no stop left a journal in the WAL file"))
        else:
            # the directory exactly as a stop right after the journal's own write leaves it: untouched files + journal
            def with_wal(tag, data):
                d = sw.fresh(tag)
                open(os.path.join(d, WAL), "wb").write(data)
                return d
            flipped = bytearray(journal); flipped[len(journal) - 20] ^= 0x40
            cases = [("whole journal", journal, jrows), ("journal cut short by one octet", journal[:-1], old_rows),
                     ("journal cut in half", journal[:len(journal) // 2], old_rows),
                     ("one bit changed in the last image", bytes(flipped), old_rows)]
            for label, data, want in cases:
                d = with_wal("jcase", data)
                if rows(elf, d) != want:
                    bad.append((0, "journal", label + ": wrong rows at the next start"))
                elif label == "whole journal" and os.path.getsize(os.path.join(d, WAL)) != 8:
                    bad.append((0, "journal", "the WAL file was not emptied after the journal was written out"))
            jtext = " | journal %d octets, 4 journal cases" % len(journal)
    print("%-14s total %d insns | %s %d | points %d | runs %d | failures %d" %
          (name, total, "distinct states seen" if coarse else "file writes", len(bounds), len(points), sw.n, len(bad)) + jtext)
    for b in bad[:12]:
        print("    FAIL at %d (%s): %s" % b)
    return len(bad)


SCENARIOS = {
    # name: (setup commands, the command that is stopped, follow-up commands)
    "insert": ([["insert", "101", "5", "1"], ["insert", "102", "6", "2"]],
               ["insert", "200", "7", "1"],
               [["insert", "300", "8", "2"], ["update", "101", "55"], ["delete", "102"]]),
    "update": ([["insert", "101", "5", "1"], ["insert", "102", "6", "2"], ["insert", "110", "9", "3"]],
               ["update", "102", "66"],
               [["insert", "300", "8", "2"], ["update", "101", "55"], ["delete", "110"]]),
    "delete": ([["insert", "101", "5", "1"], ["insert", "102", "6", "2"], ["insert", "110", "9", "3"]],
               ["delete", "102"],
               [["insert", "300", "8", "2"], ["update", "101", "55"], ["insert", "301", "1", "1"]]),
    # the same on a directory encrypted at rest (key file kept in the directory): the journal is an encrypted image
    "update-encrypted": ([["tde-init", "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f"],
                          ["insert", "101", "5", "1"], ["insert", "102", "6", "2"], ["insert", "110", "9", "3"]],
                         ["update", "102", "66"],
                         [["insert", "300", "8", "2"], ["update", "101", "55"], ["delete", "110"]]),
    "first-insert": ([], ["insert", "200", "7", "1"], [["insert", "300", "8", "2"]]),
    "bench-ops": ([["insert", "9001", "5", "1"]], ["bench-ops", "300"],
                  [["insert", "9300", "8", "2"], ["delete", "9001"]]),
    # the write that finds the next transaction id past 1,023 first freezes the table (4 steps, see
    # लेनहिमीकरणम् in src/kosha.t1), then does its own work
    "freeze": ([["bench-ops", "300"], ["insert", "9001", "11", "1"], ["insert", "9002", "22", "1"],
                ["insert", "9003", "33", "2"], ["delete", "9002"], ["update", "9003", "777"], ["@txn-to", "1020"],
                ["insert", "9101", "1", "2"], ["insert", "9102", "2", "2"], ["insert", "9103", "3", "2"],
                ["insert", "9104", "4", "2"]],
               ["insert", "9200", "5", "3"],
               [["update", "9001", "12"], ["delete", "9101"], ["insert", "9300", "1", "1"]]),
    # the same with the bulk load's transaction (id 1) aborted: its 300 rows are dead, and step 1 of the
    # freeze has to mark id 1 committed before any row is rewritten under it
    "freeze-aborted": ([["bench-ops", "300"], ["insert", "9001", "11", "1"], ["insert", "9002", "22", "1"],
                        ["insert", "9003", "33", "2"], ["delete", "9002"], ["update", "9003", "777"],
                        ["@txn-to", "1024"], ["@state", "1", "3"]],
                       ["insert", "9200", "5", "3"],
                       [["update", "9001", "12"], ["delete", "9003"], ["insert", "9300", "1", "1"]]),
    "freeze-small": ([["insert", "9001", "11", "1"], ["insert", "9002", "22", "1"], ["insert", "9003", "33", "2"],
                      ["delete", "9002"], ["update", "9003", "777"], ["@txn-to", "1024"]],
                     ["insert", "9200", "5", "3"],
                     [["update", "9001", "12"], ["delete", "9003"]]),
    # a full table (32,768 rows on 64 pages): the freeze rewrites every page file, one at a time
    "freeze-full": ([["insert", "40000", "1", "1"], ["bench-ops", "32767"], ["@txn-to", "1024"]],
                    ["update", "40000", "8"],
                    [["update", "40000", "9"], ["delete", "40000"]]),
    "vacuum": ([["insert", "101", "5", "1"], ["insert", "102", "6", "2"], ["update", "101", "7"],
                ["delete", "102"], ["insert", "103", "1", "1"]],
               ["vacuum"],
               [["insert", "300", "8", "2"], ["update", "101", "55"]]),
}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--elf", default="build/kosha_t1.elf")
    ap.add_argument("--work")
    ap.add_argument("--scenario", action="append")
    ap.add_argument("--random", type=int, default=0)
    ap.add_argument("--coarse", type=int, default=0)
    ap.add_argument("--journal-checks", action="store_true")
    ap.add_argument("--runner", choices=["native", "yantra"], default="native")
    ap.add_argument("--check-runner", action="store_true")
    ap.add_argument("--key-file")
    ap.add_argument("--list", action="store_true")
    ap.add_argument("-v", action="store_true")
    a = ap.parse_args()
    if a.list:
        print(" ".join(SCENARIOS))
        return
    global JOURNAL_CHECKS, RUNNER, CHECK_RUNNER
    JOURNAL_CHECKS, RUNNER, CHECK_RUNNER = a.journal_checks, a.runner, a.check_runner
    if a.key_file:
        ENV_KEY.update(YANTRA_INPUT=os.path.abspath(a.key_file), YANTRA_INPUT_NAME="kosha_master.pem")
    work = a.work or tempfile.mkdtemp(prefix="kosha_crash.")
    fails = 0
    for name in (a.scenario or [n for n in SCENARIOS if n != "freeze-full"]):   # that one takes minutes
        setup, cmd, follow = SCENARIOS[name]
        fails += scenario(os.path.abspath(a.elf), os.path.join(work, name), name, setup, cmd, follow,
                          a.random, a.v, a.coarse)
    if not a.work:
        shutil.rmtree(work, ignore_errors=True)
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
