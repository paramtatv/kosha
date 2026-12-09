#!/usr/bin/env python3
"""Crash sweep for the pgwire server (build/kosha_pg.elf): a psql session whose server is stopped by the
machine's step budget (YANTRA_STEPS) somewhere inside COMMIT.

The server's instruction count for a given session is the same every time, so the sweep can find, by
bisection, every instruction count at which a file in the data directory changes. For the state left by a
stop after each of those file writes it starts a new server on a copy and checks that

  * SELECT * FROM t returns the rows from before the transaction or the rows after it, nothing else;
  * the CLI engine reads the same rows from that directory;
  * a further session of writes then gives the same rows as on the untouched or the finished copy.

Usage: tools/crash/sweep_pg.py --psql /path/to/psql [--elf build/kosha_pg.elf] [--cli build/kosha_t1.elf]
       [--port 16300] [--work DIR] [--scenario NAME ...] [--points N] [--coarse N] [-v]
--points N checks only N of the file-write boundaries, spread evenly (0 = all). --coarse N is the quick
mode: N evenly spaced stops instead of finding every file write. Ports: one, 16300 by default.
Exit status 0 when every state passes, 1 otherwise.
"""
import argparse, hashlib, os, shutil, subprocess, sys, tempfile, time

BIG = 4_000_000_000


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

    def serve(self, d, sql, steps=BIG, verdict=None):
        """One server process on directory d, one psql session with the statements in sql. Returns psql's output."""
        err = os.path.join(self.work, "srv.err")
        env = dict(os.environ, YANTRA_STEPS=str(steps), YANTRA_FILES=d)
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
            p = subprocess.run(args, capture_output=True, timeout=120)
            out = p.stdout.decode("utf-8", "replace") + p.stderr.decode("utf-8", "replace")
        try:
            srv.wait(timeout=60)
        except subprocess.TimeoutExpired:
            srv.kill()
            srv.wait()
        self.sessions += 1
        return out

    def rows(self, d):
        out = self.serve(d, ["SELECT * FROM t;"])
        return "\n".join(sorted(l for l in out.splitlines() if l.strip()))

    def cli_rows(self, d):
        env = dict(os.environ, YANTRA_STEPS=str(BIG), YANTRA_FILES=d)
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
    "single-file": ([],
                    ["UPDATE t SET val1 = 77 WHERE id = 102;"],
                    ["INSERT INTO t VALUES (300, 8, 2);"]),
}


def scenario(rig, name, npoints, verbose):
    prep, txn, follow = SCENARIOS[name]
    work = os.path.join(rig.work, name)
    os.makedirs(work, exist_ok=True)
    base = os.path.join(work, "base")
    shutil.rmtree(base, ignore_errors=True)
    os.makedirs(base)
    env = dict(os.environ, YANTRA_STEPS="20000000", YANTRA_FILES=base)
    subprocess.run(["yantra-run", "--files", base, rig.cli], env=env, capture_output=True)   # rows 101, 102, 103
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
    if total2 != total or state(again) != cache[total]:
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
        # quick mode: no bisection. The same session without its last statement shows what everything
        # before the commit costs; `coarse` stops are spread from there to the end, and each distinct
        # state they leave is checked once.
        pre = copy(base, os.path.join(work, "pre"))
        rig.serve(pre, txn[:-1], BIG, vf)
        pre_steps = [int(l.split()[1]) for l in open(vf).read().splitlines() if l.startswith("steps ")][0]
        lo = max(lo, min(pre_steps, total) * 9 // 10)
        seen = {state(base)}
        for i in range(1, rig.coarse + 1):
            n = lo + (total - lo) * i // (rig.coarse + 1)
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
        if c != r:
            bad.append((steps, which, "the CLI reads other rows than the server: " + c.replace("\n", " ; ")[:160]))
            continue
        rig.serve(d, follow)
        f = rig.rows(d)
        if f != (old_f if side == "old" else new_f):
            bad.append((steps, which, "after the later session the rows differ from the %s copy: %s" % (side, f.replace("\n", " ; ")[:160])))
        elif verbose:
            print("    stop at %d (after file write %d of %d) -> %s" % (steps, which, len(bounds), side))
    print("%-20s total %d insns | %s %d | stops checked %d | failures %d" %
          (name, total, "distinct states seen" if rig.coarse else "file writes", len(bounds), len(pick), len(bad)))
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
    ap.add_argument("-v", action="store_true")
    a = ap.parse_args()
    a.elf, a.cli = os.path.abspath(a.elf), os.path.abspath(a.cli)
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
