#!/usr/bin/env python3
"""Crash sweep for the pgwire server (build/kosha_pg.elf): a psql session whose server is stopped by the
machine's step budget (YANTRA_STEPS) somewhere inside COMMIT.

The server's instruction count for a given session is the same every time, so the sweep can find, by
bisection, every instruction count at which a file in the data directory changes. For the state left by a
stop after each of those file writes it starts a new server on a copy and checks that

  * SELECT * FROM t returns the rows from before the transaction or the rows after it, nothing else - and,
    in the scenarios that name more queries (texts, vectors, graph, dynamic tables), all of them together
    show the state before or the state after, never a mixture of stores;
  * the CLI engine reads the same rows from that directory;
  * a further session of writes then gives the same rows as on the untouched or the finished copy.

Usage: tools/crash/sweep_pg.py --psql /path/to/psql [--elf build/kosha_pg.elf] [--cli build/kosha_t1.elf]
       [--port 16300] [--work DIR] [--scenario NAME ...] [--points N] [--coarse N] [-v]
       [--key-file PEM]   (data files encrypted at rest: the key reaches every process through YANTRA_INPUT,
                           as scripts/kosha-serve --key-file hands it over; it is never in the data directory)
       [--torn]           (also: at the stop that leaves a whole journal, damage the journal file in every
                           way a cut-short write can and require the state before the commit)
--points N checks only N of the file-write boundaries, spread evenly (0 = all). --coarse N is the quick
mode: N evenly spaced stops instead of finding every file write. Ports: one, 16300 by default.
Exit status 0 when every state passes, 1 otherwise.
"""
import argparse, hashlib, os, shutil, subprocess, sys, tempfile, time

BIG = 4_000_000_000
ENV_KEY = {}
JFILE = "कोषदैनिकी"


def state(d):
    h = hashlib.sha256()
    for n in sorted(os.listdir(d)):
        f = os.path.join(d, n)
        if os.path.isfile(f) and n != "pg.log":
            h.update(n.encode() + b"\0" + hashlib.sha256(open(f, "rb").read()).digest())
    return h.hexdigest()


def copy(src, dst):
    shutil.rmtree(dst, ignore_errors=True)
    shutil.copytree(src, dst)
    return dst


class Rig:
    def __init__(self, a, work):
        self.elf, self.cli, self.psql, self.port, self.work = a.elf, a.cli, a.psql, a.port, work
        self.sessions = 0
        self.coarse = a.coarse
        self.torn = a.torn
        self.queries = []
        self.password = None              # v0.9.9: set when the scenario's directory has a role catalog

    def serve(self, d, sql, steps=BIG, verdict=None):
        """One server process on directory d, one psql session with the statements in sql. Returns psql's output."""
        err = os.path.join(self.work, "srv.err")
        env = dict(os.environ, YANTRA_STEPS=str(steps), YANTRA_FILES=d, **ENV_KEY)
        if verdict:
            env["YANTRA_VERDICT"] = verdict
        with open(err, "w") as ef:
            srv = subprocess.Popen(["yantra-run", "--files", d, "--record-events", os.path.join(self.work, "ev.log"),
                                    "--listen", "127.0.0.1:%d" % self.port, self.elf],
                                   env=env, stdout=subprocess.DEVNULL, stderr=ef)
        up = False
        for _ in range(400):
            if "socket: listening" in open(err).read():
                up = True
                break
            if srv.poll() is not None:
                break
            time.sleep(0.02)
        out = ""
        if up:
            args = [self.psql, "host=127.0.0.1 port=%d user=x dbname=kosha sslmode=disable connect_timeout=5" % self.port, "-At"]
            for q in sql:
                args += ["-c", q]
            penv = dict(os.environ, PGPASSWORD=self.password) if self.password else None
            p = subprocess.run(args, capture_output=True, timeout=120, env=penv)
            out = p.stdout.decode("utf-8", "replace") + p.stderr.decode("utf-8", "replace")
        try:
            srv.wait(timeout=60)
        except subprocess.TimeoutExpired:
            srv.kill()
            srv.wait()
        self.sessions += 1
        return out

    def rows(self, d):
        """What a new server shows: table t, then every further query of the scenario under its own heading."""
        out = self.serve(d, ["SELECT * FROM t;"] + [x for q in self.queries for x in ("SELECT 987654321;", q)])
        parts = out.split("987654321\n")
        text = "\n".join(sorted(l for l in parts[0].splitlines() if l.strip()))
        for q, part in zip(self.queries, parts[1:]):
            text += "\n-- " + q + "\n" + "\n".join(l for l in part.splitlines() if l.strip())
        return text

    def t_rows(self, text):
        return text.split("\n-- ")[0]

    def cli_rows(self, d):
        env = dict(os.environ, YANTRA_STEPS=str(BIG), YANTRA_FILES=d, **ENV_KEY)
        p = subprocess.run(["yantra-run", "--files", d, self.cli, "select", "0"], env=env, capture_output=True)
        keep = [l.split(" | पृष्ठम्")[0] for l in p.stdout.decode("utf-8", "replace").splitlines() if l.startswith("पङ्क्तिः ")]
        # "पङ्क्तिः 101 | 25000 | 1" -> "101|25000|1"
        return "\n".join(sorted(k[len("पङ्क्तिः "):].replace(" | ", "|") for k in keep))


SCENARIOS = {
    # name: (statements run once to prepare, the transaction that is stopped, a later session of writes)
    "transfer": (["INSERT INTO t VALUES (104, 500, 2);"],
                 ["BEGIN;", "UPDATE t SET val1 = 24000 WHERE id = 101;", "UPDATE t SET val1 = 27500 WHERE id = 102;",
                  "INSERT INTO t VALUES (200, 1, 1);", "COMMIT;"],
                 ["UPDATE t SET val1 = 5 WHERE id = 103;", "INSERT INTO t VALUES (300, 8, 2);", "DELETE FROM t WHERE id = 104;"]),
    "two-updates": ([],
                    ["BEGIN;", "UPDATE t SET val1 = 1 WHERE id = 101;", "UPDATE t SET val1 = 2 WHERE id = 103;", "COMMIT;"],
                    ["INSERT INTO t VALUES (300, 8, 2);", "UPDATE t SET val1 = 9 WHERE id = 102;"]),
    "delete-last-on-page": (["INSERT INTO t VALUES (200, 7, 1);"],
                            ["BEGIN;", "DELETE FROM t WHERE id = 200;", "UPDATE t SET val1 = 3 WHERE id = 101;",
                             "INSERT INTO t VALUES (209, 4, 2);", "COMMIT;"],
                            ["INSERT INTO t VALUES (208, 8, 2);", "UPDATE t SET val1 = 9 WHERE id = 102;"]),
    # v0.9.22: in a directory of an older CLI the first UPDATE of row 102 moves it from page 6 to page 38
    # (two pages and the manifest); the preparing UPDATE does that, so the stopped one changes one row page
    # only. From v0.9.23 the CLI puts row 102 on page 38 itself.
    "single-file": (["UPDATE t SET val1 = val1 + 0 WHERE id = 102;"],
                    ["UPDATE t SET val1 = 77 WHERE id = 102;"],
                    ["INSERT INTO t VALUES (300, 8, 2);"]),
    # one COMMIT that changes two row pages, the manifest, the text store, the vector store, the graph store
    # and a dynamic table: every store has to be on the same side of it
    "all-stores": (["CREATE TABLE led (id INT, amt INT);", "INSERT INTO led VALUES (1, 10);",
                    "INSERT INTO vecs VALUES (101, '[1, 2, 3, 4]');", "UPDATE t SET name = 'alpha' WHERE id = 101;",
                    "SELECT * FROM cypher('g', $$ CREATE (:S {id: 101, val: 5}) $$) AS (v agtype);",
                    "SELECT * FROM cypher('g', $$ CREATE (:S {id: 102, val: 6}) $$) AS (v agtype);"],
                   ["BEGIN;", "UPDATE t SET val1 = 1 WHERE id = 101;", "UPDATE t SET val1 = 2 WHERE id = 103;",
                    "UPDATE t SET name = 'beta' WHERE id = 102;", "INSERT INTO vecs VALUES (102, '[5, 6, 7, 8]');",
                    "SELECT * FROM cypher('g', $$ CREATE (101)-[:KNOWS {w: 3}]->(102) $$) AS (e agtype);",
                    "INSERT INTO led VALUES (2, 20);", "COMMIT;"],
                   ["UPDATE t SET val1 = 5 WHERE id = 102;", "INSERT INTO led VALUES (3, 30);",
                    "INSERT INTO vecs VALUES (103, '[9, 9, 9, 9]');"],
                   ["SELECT id, name FROM t WHERE id = 102;", "SELECT id, name FROM t WHERE id = 101;",
                    "SELECT id, dist FROM vecs ORDER BY emb <-> '[0, 0, 0, 0]' LIMIT 5;",
                    "SELECT * FROM cypher('g', $$ MATCH (a {id: 101})-[:KNOWS*1..2]->(b) RETURN b $$) AS (v agtype);",
                    "SELECT * FROM led;"]),
    # a dynamic-table store that has grown past its main file (more than 512 rows): one save writes a segment
    # file, the main file and the totals file, here together with a row page of table t and the manifest
    # v0.9.9: the role catalog, the ring-fence rules and the security log are saved as one commit (and each
    # login's counter as a commit of one file): a role is there with its password and department, or not
    "role": ([],
             ["CREATE ROLE rone WRITER DEPT 1 PASSWORD 'ronepw';"],
             ["CREATE ROLE rtwo READER DEPT 2 PASSWORD 'rtwopw';"],
             ["SELECT * FROM pg_roles;"],
             {"auth": ("x", "xpw"), "journal_of": "कोषअधिकारः"}),
    # v0.9.10: role statements inside a transaction block: the role catalog is written by the COMMIT, in the
    # same commit as the rows - the role and the row change are both there, or neither
    "role-txn": ([],
                 ["BEGIN;", "UPDATE t SET val1 = 1 WHERE id = 101;",
                  "CREATE ROLE rone WRITER DEPT 1 PASSWORD 'ronepw';", "COMMIT;"],
                 ["CREATE ROLE rtwo READER DEPT 2 PASSWORD 'rtwopw';"],
                 ["SELECT * FROM pg_roles;"],
                 {"auth": ("x", "xpw"), "journal_of": "कोषअधिकारः"}),
    "grown-table": (["CREATE TABLE big (id INT, amt INT);", "BEGIN;"]
                    + ["INSERT INTO big VALUES (%d, %d);" % (i, 7 * i) for i in range(1, 531)] + ["COMMIT;"],
                    ["BEGIN;", "INSERT INTO big VALUES (531, 3717);", "INSERT INTO big VALUES (532, 3724);",
                     "UPDATE t SET val1 = 9 WHERE id = 101;", "COMMIT;"],
                    ["INSERT INTO big VALUES (533, 1);", "UPDATE t SET val1 = 5 WHERE id = 102;"],
                    ["SELECT * FROM big WHERE id = 1;", "SELECT * FROM big WHERE id = 530;",
                     "SELECT * FROM big WHERE id = 531;", "SELECT * FROM big WHERE id = 532;",
                     "SELECT * FROM big WHERE id = 533;"]),
}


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


# the login counter is rewritten by every password login (by the reading session too), not by the journal
def journal_written(d, journal):
    """Plain KOSHAJN2 journal: for each record, whether its file in d already holds the record's image."""
    import struct
    if journal[:8] != b"KOSHAJN2":
        return []
    out, at = [], 32
    for _ in range(struct.unpack_from("<Q", journal, 16)[0]):
        kind, nl, dl = struct.unpack_from("<QQQ", journal, at)
        name = journal[at + 24:at + 24 + nl]
        f = os.path.join(os.fsencode(d), name + bytes([kind]) if kind else name)
        out.append(os.path.exists(f) and open(f, "rb").read() == journal[at + 24 + nl:at + 24 + nl + dl])
        at += 24 + nl + dl
    return out


NOT_TARGETS = {"कोषदैनिकी", "गुप्तक्रमाः", "कोषअग्रलेखः", "कोषपृष्ठसार", "pg.log", "कोषगुप्तिः", "कोषसत्रगणकः"}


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
    """Every way a cut-short write of the journal file can look: cut at an offset of each class (header, first
    record header, middle of an image, start and middle of the last record, the sums at the end), the full
    length with zeros from such an offset on, and single changed bits. With a master key the file is one
    encrypted image and the offsets are taken by position only."""
    import struct
    n = len(journal)
    offs = {"empty file": 0, "cut inside the magic": 4, "cut after the magic": 8, "cut inside the header": 20,
            "cut at the end of the header": 32, "cut in the middle": n // 2, "cut 17 octets short": n - 17,
            "cut inside the sums": n - 9, "cut one octet short": n - 1}
    if journal[:8] == b"KOSHAJS2" or (plain and journal[:8] == b"KOSHAJN2"):   # v0.9.10: KOSHAJS2 too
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


def scenario(rig, name, npoints, verbose):
    prep, txn, follow = SCENARIOS[name][:3]
    rig.queries = SCENARIOS[name][3] if len(SCENARIOS[name]) > 3 else []
    extra = SCENARIOS[name][4] if len(SCENARIOS[name]) > 4 else {}
    rig.password = extra["auth"][1] if "auth" in extra else None
    work = os.path.join(rig.work, name)
    os.makedirs(work, exist_ok=True)
    base = os.path.join(work, "base")
    shutil.rmtree(base, ignore_errors=True)
    os.makedirs(base)
    env = dict(os.environ, YANTRA_STEPS="200000000", YANTRA_FILES=base, **ENV_KEY)
    subprocess.run(["yantra-run", "--files", base, rig.cli], env=env, capture_output=True)   # rows 101, 102, 103
    if "auth" in extra:
        # the first ADMIN (64 PBKDF2 iterations, so that the many logins of the sweep stay cheap)
        subprocess.run(["yantra-run", "--files", base, rig.cli, "auth-init", extra["auth"][0], extra["auth"][1], "64"],
                       env=env, capture_output=True)
    if prep:
        rig.serve(base, prep)
    cache = {}

    def at(steps):
        if steps not in cache:
            d = copy(base, os.path.join(work, "probe"))
            rig.serve(d, txn, steps)
            cache[steps] = state(d)
        return cache[steps]

    done = copy(base, os.path.join(work, "done"))
    vf = os.path.join(work, "verdict")
    rig.serve(done, txn, BIG, vf)
    total = [int(l.split()[1]) for l in open(vf).read().splitlines() if l.startswith("steps ")][0]
    cache[total] = state(done)
    # the same session again must cost the same number of instructions, or bisection means nothing
    again = copy(base, os.path.join(work, "again"))
    rig.serve(again, txn, BIG, vf)
    total2 = [int(l.split()[1]) for l in open(vf).read().splitlines() if l.startswith("steps ")][0]
    if rig.password and abs(total2 - total) < 10000 and state(again) == cache[total]:
        # a password login varies by a few instructions with the client's random nonce: the file writes are
        # found a little less exactly, every stop is still a real stop inside the session and is checked
        pass
    elif total2 != total or state(again) != cache[total]:
        print("%-20s NOT REPEATABLE: %d and %d instructions" % (name, total, total2))
        return 1
    old_rows = rig.rows(copy(base, os.path.join(work, "old")))
    new_rows = rig.rows(copy(done, os.path.join(work, "new")))
    oldf = copy(base, os.path.join(work, "oldf")); rig.serve(oldf, follow); old_f = rig.rows(oldf)
    newf = copy(done, os.path.join(work, "newf")); rig.serve(newf, follow); new_f = rig.rows(newf)
    bounds = []

    def find(lo, hi):
        if at(lo) == at(hi):
            return
        if hi - lo == 1:
            bounds.append(hi)
            return
        mid = (lo + hi) // 2
        find(lo, mid)
        find(mid, hi)

    lo = total // 2
    while at(lo) != state(base) and lo > 1:
        lo //= 2
    if rig.coarse:
        # quick mode: the first file write is found by bisection (every stop before it leaves the base state);
        # `coarse` stops are spread from there to the end, and each distinct state they leave is checked once.
        first_lo, first_hi = lo, total
        while first_hi - first_lo > 1:
            mid = (first_lo + first_hi) // 2
            if at(mid) == state(base):
                first_lo = mid
            else:
                first_hi = mid
        seen = {state(base)}
        for i in range(0, rig.coarse + 1):
            n = first_hi + (total - first_hi) * i // (rig.coarse + 1)
            if at(n) not in seen:
                seen.add(at(n))
                bounds.append(n)
    else:
        find(lo, total)
    pick = bounds
    if npoints and len(bounds) > npoints:
        pick = [bounds[round(i * (len(bounds) - 1) / (npoints - 1))] for i in range(npoints)] if npoints > 1 else bounds[:1]
    bad = []
    for steps in pick:
        which = bounds.index(steps) + 1
        d = copy(base, os.path.join(work, "crash"))
        rig.serve(d, txn, steps)
        c = rig.cli_rows(copy(d, os.path.join(work, "crash_cli")))
        r = rig.rows(copy(d, os.path.join(work, "crash_rows")))
        if r == old_rows:
            side = "old"
        elif r == new_rows:
            side = "new"
        else:
            bad.append((steps, which, "rows are neither the old nor the new set: " + r.replace("\n", " ; ")[:160]))
            continue
        if c != rig.t_rows(r):
            bad.append((steps, which, "the CLI reads other rows than the server: " + c.replace("\n", " ; ")[:160]))
            continue
        rig.serve(d, follow)
        f = rig.rows(d)
        if f != (old_f if side == "old" else new_f):
            bad.append((steps, which, "after the later session the rows differ from the %s copy: %s" % (side, f.replace("\n", " ; ")[:160])))
        elif verbose:
            print("    stop at %d (after file write %d of %d) -> %s" % (steps, which, len(bounds), side))
    ttext = ""
    if rig.torn:
        jstop = None
        prev = None
        for steps in bounds:
            d = copy(base, os.path.join(work, "jprobe"))
            rig.serve(d, txn, steps)
            jf = os.path.join(d, JFILE)
            before, prev = prev, steps
            if os.path.exists(jf) and os.path.getsize(jf) > 8 + (56 if ENV_KEY else 0):   # more than an emptied one
                if "journal_of" in extra:
                    # the session writes other commits of these files first (the login saves the role
                    # catalog with its counters) and after (the security log): the journal wanted is the one
                    # that completes the commit - with it the new rows, at the stop before it still the old
                    if not ENV_KEY and extra["journal_of"].encode() not in open(jf, "rb").read():
                        continue
                    if rig.rows(copy(d, os.path.join(work, "jprobe2"))) != new_rows:
                        continue
                    # (a login's nonce moves the stops by some instructions between runs, so a stop can fall
                    # after some of the commit's files were written, with its journal still there)
                    if not ENV_KEY:
                        # a file the commit changes (its image differs from the copy before) already written:
                        # the state right after the journal write is the directory of the stop before (the
                        # file write before the journal's) with this journal in it
                        jd = open(jf, "rb").read()
                        if any(w and not o for w, o in zip(journal_written(d, jd), journal_written(base, jd))):
                            if before is None:
                                continue
                            d = copy(base, os.path.join(work, "jprobe3"))
                            rig.serve(d, txn, before)
                            open(os.path.join(d, JFILE), "wb").write(jd)
                            if any(w and not o for w, o in zip(journal_written(d, jd), journal_written(base, jd))):
                                continue
                            if rig.rows(copy(d, os.path.join(work, "jprobe2"))) != new_rows:
                                continue
                    elif before is not None:
                        # v0.9.10: the stop before can itself fall just after the journal write when the nonce
                        # makes this run a few instructions shorter (the keyed role sweep then found no stop at
                        # all); the stop before that one is far enough from it
                        ok = False
                        for b in [x for x in bounds if x < steps][-2:][::-1]:
                            p = copy(base, os.path.join(work, "jprobe2"))
                            rig.serve(p, txn, b)
                            if rig.rows(p) == old_rows:
                                ok = True
                                break
                        if not ok:
                            continue
                jstop = copy(d, os.path.join(work, "jstop"))
                break
        if jstop is None:
            if len(bounds) > 1 and name != "single-file":
                bad.append((0, 0, "no stop left a journal in the journal file"))
            else:
                ttext = " | one file written by the commit, no journal"
        else:
            journal = open(os.path.join(jstop, JFILE), "rb").read()
            cases = torn_cases(journal, plain=not ENV_KEY)
            for label, data in cases:
                d = copy(jstop, os.path.join(work, "jcase"))
                open(os.path.join(d, JFILE), "wb").write(data)
                r = rig.rows(d)
                if r != old_rows:
                    bad.append((0, 0, "journal %s: not the state before the commit: %s" % (label, r.replace("\n", " ; ")[:200])))
                    continue
                if len(data) > 8 and os.path.getsize(os.path.join(d, JFILE)) != 8 + (56 if ENV_KEY else 0):
                    bad.append((0, 0, "journal %s: the damaged journal was not removed" % label))
                    continue
                rig.serve(d, follow)
                if rig.rows(d) != old_f:
                    bad.append((0, 0, "journal %s: after the later session the state differs from the old copy" % label))
            d = copy(jstop, os.path.join(work, "jcase"))
            if rig.rows(d) != new_rows:
                bad.append((0, 0, "whole journal: not the state after the commit"))
            # a file write that was cut short while the journal was being written out: with the whole journal
            # still there, each of its files in turn is cut in half, emptied, or missing - the start repairs it
            # (v0.9.9: with a master key too, the files found by changed_targets)
            ntarget = 0
            # v0.9.10: a sealed journal of several files (KOSHAJS2) is parsed like a plain one
            sealed = journal[-16:-8] == b"KOSHAJ1S" or journal[:8] == b"KOSHAJS2"
            targets = changed_targets(jstop, d) if ENV_KEY and not sealed else journal_targets(journal)
            if not targets:
                bad.append((0, 0, "no file of the journal found to cut short"))
            if True:
                for tname in targets:
                    for how in ("half", "empty", "missing"):
                        d = copy(jstop, os.path.join(work, "jcase"))
                        tf = os.path.join(os.fsencode(d), tname)
                        old = open(tf, "rb").read() if os.path.exists(tf) else b""
                        if how == "missing":
                            if os.path.exists(tf):
                                os.remove(tf)
                        else:
                            open(tf, "wb").write(old[:len(old) // 2] if how == "half" else b"")
                        ntarget += 1
                        r = rig.rows(d)
                        if r != new_rows:
                            bad.append((0, 0, "file of the journal %s (%r): not repaired at the next start: %s" % (how, tname[-12:], r.replace("\n", " ; ")[:160])))
            ttext = " | journal %d octets, %d damaged-journal cases, %d cut-short file cases" % (len(journal), len(cases), ntarget)
    print("%-20s total %d insns | %s %d | stops checked %d | failures %d%s" %
          (name, total, "distinct states seen" if rig.coarse else "file writes", len(bounds), len(pick), len(bad), ttext))
    for b in bad[:12]:
        print("    FAIL: stop at %d (after file write %d): %s" % b)
    return len(bad)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--elf", default="build/kosha_pg.elf")
    ap.add_argument("--cli", default="build/kosha_t1.elf")
    ap.add_argument("--psql", required=True)
    ap.add_argument("--port", type=int, default=16300)
    ap.add_argument("--work")
    ap.add_argument("--scenario", action="append")
    ap.add_argument("--points", type=int, default=0)
    ap.add_argument("--coarse", type=int, default=0)
    ap.add_argument("--key-file")
    ap.add_argument("--torn", action="store_true")
    ap.add_argument("-v", action="store_true")
    a = ap.parse_args()
    a.elf, a.cli = os.path.abspath(a.elf), os.path.abspath(a.cli)
    if a.key_file:
        ENV_KEY.update(YANTRA_INPUT=os.path.abspath(a.key_file), YANTRA_INPUT_NAME="kosha_master.pem")
    work = a.work or tempfile.mkdtemp(prefix="kosha_crash_pg.")
    os.makedirs(work, exist_ok=True)
    rig = Rig(a, work)
    fails = 0
    for name in (a.scenario or list(SCENARIOS)):
        fails += scenario(rig, name, a.points, a.v)
    print("server sessions run: %d" % rig.sessions)
    if not a.work:
        shutil.rmtree(work, ignore_errors=True)
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
