#!/usr/bin/env python3
"""Crash sweep for the KoshaDB CLI engine (build/kosha_t1.elf).

A run is ended by the machine's step budget (YANTRA_STEPS), which is a real stop of the process: no code of
the engine runs afterwards. The sweep finds every instruction count at which the files in the data directory
change (each is one file write), and for the state left behind by a stop after each of those writes it
checks that

  * the next start shows either the rows from before the command or the rows after it, nothing else - and
    the index, department and text files it leaves are, octet for octet, those of the same side (v0.9.8:
    they are part of the same commit as the row pages and the manifest; not compared when the directory is
    encrypted, where every write of a file gives other octets, and not for the freeze scenarios, which are
    several commits in a row), and
  * a fixed list of further commands then gives the same rows as it gives on the untouched "before" copy
    or on the finished "after" copy (so no id is reused in a way that brings back a row of the stopped
    command, and no committed row disappears later).

Usage:  tools/crash/sweep.py [--elf build/kosha_t1.elf] [--work DIR] [--scenario NAME ...] [--random N]
        [--coarse N]       (quick: N evenly spaced stops instead of finding every file write)
        [--runner yantra]  (run everything in the interpreter; the default runs the native image, which is faster)
        [--check-runner]   (compare interpreter and native runner at every file write found)
        [--journal-checks] (also: at the stop right after the journal file was written, the journal is damaged
                            in every way a cut-short write can leave it - cut in the header, in a record header,
                            in a name, in an image, before and inside the sums at the end; the full length with
                            zeros from each of those offsets on; single changed bits. Each must start as the
                            state that stop has without its journal, with the WAL records still replayed.)
        [--key-file PEM]   (data files encrypted at rest: the key is handed over through YANTRA_INPUT)
        [--list]
Exit status 0 when every state passes; 1 otherwise. Prints one line per scenario.
"""
import argparse, hashlib, os, random, shutil, subprocess, sys, tempfile

BIG = 4_000_000_000
ENV_KEY = {}
WAL = "कोषअग्रलेखः"
JFILE = "कोषदैनिकी"
MAGIC = b"KOSHAJN2"
STORE_FILES = ("कोषवृक्षः", "कोषविभागः", "कोषपाठः")
FILE_CHECK = True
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
    if FILE_CHECK and not ENV_KEY and not os.path.exists(os.path.join(d, "कोषगुप्तिः")):
        for n in STORE_FILES:
            f = os.path.join(d, n)
            if os.path.isfile(f):
                keep.append("~file %s %s" % (n, hashlib.sha256(open(f, "rb").read()).hexdigest()[:16]))
    return "\n".join(sorted(keep))


def journal_targets(journal):
    """File names of the images in a plain journal (overflow pages: the page prefix plus one octet).
    v0.9.9: the journal of a commit of one row page or of the manifest is that file's image itself."""
    import struct
    if journal[-16:-8] == b"KOSHAJ1S":
        # v0.9.9, encrypted directory: the sealed image of the target, "KOSHAJ1S", the target (page + 1, 101)
        target = struct.unpack_from("<Q", journal, len(journal) - 8)[0]
        if target == 101:
            return ["कोषसूची".encode()]
        journal = b"EGAP\0\0\0\0" + struct.pack("<Q", target - 1)
    if journal[:8] == b"EGAP\0\0\0\0":
        page = struct.unpack_from("<Q", journal, 8)[0]
        prefix = "कोषपृष्ठम्".encode()
        return [prefix + ("०१२३४५६७"[page]).encode() if page < 8 else prefix + bytes([page])]
    if journal[:8] in (b"HSOK\0\0\0\0", b"ISOK\0\0\0\0"):
        return ["कोषसूची".encode()]
    names, at = [], 32
    for _ in range(struct.unpack_from("<Q", journal, 16)[0]):
        kind, nl, dl = struct.unpack_from("<QQQ", journal, at)
        name = journal[at + 24:at + 24 + nl]
        names.append(name + bytes([kind]) if kind else name)
        at += 24 + nl + dl
    return names


NOT_TARGETS = {"कोषदैनिकी", "गुप्तक्रमाः", "कोषअग्रलेखः", "कोषपृष्ठसार", "pg.log", "कोषगुप्तिः"}


def changed_targets(before, after):
    """v0.9.9: the files of an encrypted journal (it cannot be parsed here): those the next start rewrote,
    i.e. the files that differ between the directory with the whole journal and the same directory after a
    start applied it (every write of an encrypted file gives other octets). The journal, the write-order
    table, the WAL file, the page summary and the marker are not targets."""
    out = []
    for n in sorted(set(os.listdir(before)) | set(os.listdir(after))):   # files the start created count too
        if n in NOT_TARGETS:
            continue
        a, b = os.path.join(before, n), os.path.join(after, n)
        if not os.path.isfile(a) and not os.path.isfile(b):
            continue
        if not os.path.isfile(a) or not os.path.isfile(b) or open(a, "rb").read() != open(b, "rb").read():
            out.append(n.encode())
    return out


def torn_cases(journal, plain):
    """Every way a cut-short write of the journal file can look (see tools/crash/sweep_pg.py, same list)."""
    import struct
    n = len(journal)
    offs = {"empty file": 0, "cut inside the magic": 4, "cut after the magic": 8, "cut inside the header": 20,
            "cut at the end of the header": 32, "cut in the middle": n // 2, "cut 17 octets short": n - 17,
            "cut inside the sums": n - 9, "cut one octet short": n - 1}
    if journal[:8] == b"KOSHAJS2" or (plain and journal[:8] == MAGIC):   # v0.9.10: KOSHAJS2, same layout
        cnt = struct.unpack_from("<Q", journal, 16)[0]
        at, starts = 32, []
        for _ in range(cnt):
            kind, nl, dl = struct.unpack_from("<QQQ", journal, at)
            starts.append((at, nl, dl))
            at += 24 + nl + dl
        assert at == n - 16, "journal does not parse"
        f, l = starts[0], starts[-1]
        offs.update({"cut inside the first record header": f[0] + 10, "cut inside the first name": f[0] + 24 + f[1] // 2,
                     "cut inside the first image": f[0] + 24 + f[1] + f[2] // 2, "cut before the last record": l[0],
                     "cut inside the last record header": l[0] + 12, "cut inside the last image": l[0] + 24 + l[1] + l[2] // 2,
                     "cut before the sums": n - 16})
    cases = [(k, journal[:v]) for k, v in offs.items()]
    for k, v in offs.items():
        if 0 < v < n and journal[v:] != bytes(n - v):
            cases.append((k.replace("cut", "zeros from") + " (full length)", journal[:v] + bytes(n - v)))
    for label, pos in (("bit changed in the header", 17), ("bit changed in the middle", n // 2),
                       ("bit changed in the last image", n - 20), ("bit changed in the sums", n - 3)):
        b = bytearray(journal); b[pos] ^= 0x10
        cases.append((label, bytes(b)))
    cases.append(("followed by 100 more octets", journal + bytes(range(100))))
    return cases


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
    # a command of several commits (the freeze: vacuum checkpoint, then page rewrites, then its own write)
    # has states in between whose rows are the old ones while the index file is already compacted
    global FILE_CHECK
    FILE_CHECK = name not in MULTI_STEP
    os.makedirs(work, exist_ok=True)
    base = os.path.join(work, "base")
    shutil.rmtree(base, ignore_errors=True)
    os.makedirs(base)
    # v0.9.9: a setup that edits the manifest (@state) runs on a plain directory, which is then encrypted
    # with the master key (tde-encrypt), so that such a scenario can run with --key-file too
    key = dict(ENV_KEY)
    later = key and any(c[0] == "@state" for c in setup)
    if later:
        ENV_KEY.clear()
    for c in setup:
        if c[0] == "@txn-to":       # empty transactions until the next transaction id is c[1]
            rc, out = run(elf, base, ["txn"])
            nxt = [int(l.split("|")[1]) for l in out.splitlines() if l.startswith("लेनस्थितिः")][0]
            run(elf, base, ["txn", str(int(c[1]) - nxt)])
        elif c[0] == "@state":      # mark transaction id c[1] as c[2] in the manifest (3 = aborted)
            set_state(os.path.join(base, "कोषसूची"), int(c[1]), int(c[2]))
        else:
            run(elf, base, c)
    if later:
        ENV_KEY.update(key)
        rc, out = run(elf, base, ["tde-encrypt"])
        assert "गुप्तानि" in out and os.path.exists(os.path.join(base, "कोषगुप्तिः")), out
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
        jf = os.path.join(d, JFILE)
        if journal is None and what != "random" and os.path.exists(jf) and os.path.getsize(jf) > 64:
            journal = open(jf, "rb").read()
            jstop = copy(d, os.path.join(work, "jstop"))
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
            bad.append((0, "journal", "no stop left a journal in the journal file"))
        else:
            # the directory exactly as the stop right after the journal's own write left it (the WAL file still
            # holds its records), with the journal file damaged. What it has to start as: the same directory
            # with an empty journal file, which itself must be the old or the new state.
            def with_journal(tag, data):
                d = copy(jstop, os.path.join(work, tag))
                open(os.path.join(d, JFILE), "wb").write(data)
                return d
            # v0.9.9: a plain journal is either a KOSHAJN2 journal or one row page / the manifest as it is
            plain = not ENV_KEY and not os.path.exists(os.path.join(jstop, "कोषगुप्तिः"))
            empty_len = 8 if plain else 64
            want = rows(elf, with_journal("jnone", b""))
            if want not in (old_rows, new_rows):
                bad.append((0, "journal", "without its journal the stop is neither the old nor the new state"))
            if jrows not in (old_rows, new_rows) and name not in MULTI_STEP:
                bad.append((0, "journal", "with its whole journal the stop is neither the old nor the new state"))
            cases = torn_cases(journal, plain)
            for label, data in cases:
                d = with_journal("jcase", data)
                if rows(elf, d) != want:
                    bad.append((0, "journal", label + ": wrong state at the next start"))
                elif len(data) > 8 and os.path.getsize(os.path.join(d, JFILE)) != empty_len:
                    bad.append((0, "journal", label + ": the damaged journal was not removed"))
            d = with_journal("jcase", journal)
            if rows(elf, d) != jrows or os.path.getsize(os.path.join(d, JFILE)) != empty_len:
                bad.append((0, "journal", "whole journal: wrong state, or the journal file was not emptied"))
            # a file write that was cut short while the journal was being written out: with the whole journal
            # still there, each of its files in turn is cut in half, emptied, or missing - the start repairs it
            # (v0.9.9: on an encrypted directory too, the files found by changed_targets)
            ntarget = 0
            # v0.9.10: a sealed journal of several files (KOSHAJS2) is parsed like a plain one
            sealed = journal[-16:-8] == b"KOSHAJ1S" or journal[:8] == b"KOSHAJS2"
            targets = journal_targets(journal) if plain or sealed else changed_targets(jstop, d)
            if not targets:
                bad.append((0, "journal", "no file of the journal found to cut short"))
            if True:
                for tname in targets:
                    for how in ("half", "empty", "missing"):
                        d = with_journal("jcase", journal)
                        tf = os.path.join(os.fsencode(d), tname)
                        old = open(tf, "rb").read() if os.path.exists(tf) else b""
                        if how == "missing":
                            if os.path.exists(tf):
                                os.remove(tf)
                        else:
                            open(tf, "wb").write(old[:len(old) // 2] if how == "half" else b"")
                        ntarget += 1
                        if rows(elf, d) != jrows:
                            bad.append((0, "journal", "file of the journal %s (%r): not repaired at the next start" % (how, tname[-12:])))
            jtext = " | journal %d octets, %d journal cases, %d cut-short file cases" % (len(journal), len(cases) + 1, ntarget)
    print("%-14s total %d insns | %s %d | points %d | runs %d | failures %d" %
          (name, total, "distinct states seen" if coarse else "file writes", len(bounds), len(points), sw.n, len(bad)) + jtext)
    for b in bad[:12]:
        print("    FAIL at %d (%s): %s" % b)
    return len(bad)


MULTI_STEP = ("freeze", "freeze-aborted", "freeze-small", "freeze-full")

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
